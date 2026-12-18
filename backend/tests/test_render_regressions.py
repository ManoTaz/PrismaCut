"""Testes de regressão para bugs descobertos durante validação adversarial de render."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from pathlib import Path

import pytest

from media_processor import MAX_INPUTS_PER_PASS, find_binary, render_timeline
from models import Clip, MediaAsset, Project, RenderSettings, Sequence, Track

BACKEND_SRC = Path(__file__).resolve().parents[1] / "src"


def _ffprobe_json(path: Path) -> dict:
    ffprobe_bin = find_binary("ffprobe")
    res = subprocess.run(
        [
            ffprobe_bin,
            "-v",
            "quiet",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
            str(path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )
    return json.loads(res.stdout)


def _decode_all_rgb_frames(path: Path, width: int, height: int) -> list[bytes]:
    ffmpeg_bin = find_binary("ffmpeg")
    raw = subprocess.run(
        [
            ffmpeg_bin,
            "-v",
            "quiet",
            "-i",
            str(path),
            "-f",
            "rawvideo",
            "-pix_fmt",
            "rgb24",
            "pipe:1",
        ],
        capture_output=True,
        check=True,
    ).stdout
    frame_bytes = width * height * 3
    assert len(raw) % frame_bytes == 0
    return [raw[i : i + frame_bytes] for i in range(0, len(raw), frame_bytes)]


def _pixel_from_frame(frame_rgb: bytes, width: int, x: int, y: int) -> tuple[int, int, int]:
    off = (y * width + x) * 3
    return frame_rgb[off], frame_rgb[off + 1], frame_rgb[off + 2]


def _make_solid_av(
    path: Path,
    *,
    color: str = "red",
    width: int = 320,
    height: int = 240,
    fps: int = 30,
    duration_sec: float = 2.0,
    tone_hz: int | None = 440,
) -> Path:
    ffmpeg_bin = find_binary("ffmpeg")
    cmd = [
        ffmpeg_bin,
        "-y",
        "-f",
        "lavfi",
        "-i",
        f"color=c={color}:s={width}x{height}:r={fps}:d={duration_sec:.6f}",
    ]
    if tone_hz is not None:
        cmd.extend(
            [
                "-f",
                "lavfi",
                "-i",
                f"sine=frequency={tone_hz}:sample_rate=48000:duration={duration_sec:.6f},volume=0.5",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
                "-preset",
                "ultrafast",
                "-c:a",
                "aac",
                "-b:a",
                "128k",
            ]
        )
    else:
        cmd.extend(["-c:v", "libx264", "-pix_fmt", "yuv420p", "-preset", "ultrafast", "-an"])
    cmd.append(str(path))
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return path


def _make_png(path: Path, *, color: str = "green", width: int = 80, height: int = 80) -> Path:
    ffmpeg_bin = find_binary("ffmpeg")
    subprocess.run(
        [
            ffmpeg_bin,
            "-y",
            "-f",
            "lavfi",
            "-i",
            f"color=c={color}:s={width}x{height}:d=1",
            "-frames:v",
            "1",
            "-pix_fmt",
            "rgba",
            str(path),
        ],
        capture_output=True,
        text=True,
        check=True,
    )
    return path


def _find_descendant_ffmpeg_pids(root_pid: int) -> list[int]:
    if os.name != "nt":
        return []
    ps = (
        "$procs = Get-CimInstance Win32_Process | Select-Object ProcessId,ParentProcessId,Name; "
        "$byParent = @{}; "
        "foreach ($p in $procs) { "
        "$ppid = [int]$p.ParentProcessId; "
        "if (-not $byParent.ContainsKey($ppid)) { $byParent[$ppid] = @() }; "
        "$byParent[$ppid] += $p }; "
        f"$q = New-Object System.Collections.Queue; $q.Enqueue({root_pid}); "
        "$seen = New-Object System.Collections.Generic.HashSet[int]; "
        "while ($q.Count -gt 0) { $cur = $q.Dequeue(); "
        "if ($byParent.ContainsKey($cur)) { foreach ($c in $byParent[$cur]) { "
        "$cid = [int]$c.ProcessId; if ($seen.Add($cid)) { $q.Enqueue($cid); "
        "if ($c.Name -ieq 'ffmpeg.exe') { Write-Output $cid } } } } }"
    )
    res = subprocess.run(["powershell", "-NoProfile", "-Command", ps], capture_output=True, text=True)
    return [int(line.strip()) for line in res.stdout.splitlines() if line.strip().isdigit()]


def _list_running_ffmpeg_pids() -> set[int]:
    if os.name != "nt":
        return set()
    res = subprocess.run(
        ["powershell", "-NoProfile", "-Command", "Get-Process -Name ffmpeg -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id"],
        capture_output=True,
        text=True,
    )
    return {int(line.strip()) for line in res.stdout.splitlines() if line.strip().isdigit()}


def test_regression_setpts_does_not_drop_frames_at_fractional_second_offsets(tmp_path: Path) -> None:
    """
    Bug: `_build_pass_args` em `renderer.py` formata `rel_start_sec` com 6 casas decimais
    (`setpts=PTS-STARTPTS+{rel_start_sec:.6f}/TB`). Quando `(ov_start - pass_start) / fps`
    arredonda para baixo (ex.: 1/30 -> 0.033333, 4/30 -> 0.133333, 2/24 -> 0.083333),
    `rel_start_sec / TB` resulta em `k - 1e-5` e o FFmpeg trunca para o frame inteiro
    anterior (`k - 1`), deslocando o clipe 1 frame para trás e deixando o último frame
    do clipe preto (`eof_action=pass`).
    """
    src = _make_solid_av(tmp_path / "src.mp4", color="red", width=160, height=120, fps=30, duration_sec=1.0, tone_hz=None)
    img = _make_png(tmp_path / "green.png", color="green", width=160, height=120)

    # Caso 1: 4 cortes contíguos de 4 frames @ 30fps (o corte [4, 8) inicia em 4/30 = 0.133333s)
    proj_4cuts = Project(
        name="FractionalOffset4Cuts",
        assets=[MediaAsset(id="v1", type="video", file_path=str(src), width=160, height=120, duration_frames=30)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=160,
            height=120,
            video_tracks=[
                Track(
                    id="v1",
                    index=0,
                    clips=[
                        Clip(
                            id=f"c{i}",
                            asset_id="v1",
                            start_frame=i * 4,
                            end_frame=(i + 1) * 4,
                            in_frame=i * 4,
                            out_frame=(i + 1) * 4,
                        )
                        for i in range(4)
                    ],
                )
            ],
        ),
    )
    out_4cuts = tmp_path / "out_4cuts.mp4"
    render_timeline(proj_4cuts, RenderSettings(format="mp4", output_path=str(out_4cuts)))
    frames_4 = _decode_all_rgb_frames(out_4cuts, 160, 120)
    assert len(frames_4) == 16
    bad_4 = [idx for idx, fr in enumerate(frames_4) if _pixel_from_frame(fr, 160, 80, 60)[0] < 180]
    assert bad_4 == [], f"Frames pretos/descartados nos cortes contínuos @30fps: {bad_4}"

    # Caso 2: Clipes de 1 frame de imagem @30fps e @24fps
    for tb in (30, 24):
        proj_1f = Project(
            name=f"SingleFrameImg_{tb}",
            assets=[MediaAsset(id="im", type="image", file_path=str(img), width=160, height=120, duration_frames=10)],
            sequence=Sequence(
                id="seq-main",
                name="Main",
                timebase=tb,
                ntsc=False,
                width=160,
                height=120,
                video_tracks=[
                    Track(
                        id="v1",
                        index=0,
                        clips=[
                            Clip(id=f"ci{i}", asset_id="im", start_frame=i, end_frame=i + 1, in_frame=0, out_frame=1)
                            for i in range(5)
                        ],
                    )
                ],
            ),
        )
        out_1f = tmp_path / f"out_1f_{tb}.mp4"
        render_timeline(proj_1f, RenderSettings(format="mp4", output_path=str(out_1f)))
        frames_1f = _decode_all_rgb_frames(out_1f, 160, 120)
        assert len(frames_1f) == 5
        bad_1f = [idx for idx, fr in enumerate(frames_1f) if _pixel_from_frame(fr, 160, 80, 60)[1] < 80]
        assert bad_1f == [], f"Frames de 1 frame perdidos @{tb}fps: {bad_1f}"


def test_regression_chunked_render_with_continuous_overlay_no_dropped_frames(tmp_path: Path) -> None:
    """
    Bug: Renderização em chunks (> MAX_INPUTS_PER_PASS = 24) com cortes de vídeo+áudio e
    overlay contínuo na faixa V2 perde o último frame de todos os clipes cujo início no
    chunk cai em offsets que arredondam para baixo (incluindo os frames finais de cada chunk).
    """
    src = _make_solid_av(tmp_path / "continuous.mp4", color="red", width=320, height=240, fps=30, duration_sec=5.0, tone_hz=440)
    badge = _make_png(tmp_path / "badge.png", color="green", width=80, height=80)

    cuts = 30  # 30*2 + 1 = 61 inputs >> MAX_INPUTS_PER_PASS (24)
    step = 4
    total_frames = cuts * step
    assert cuts * 2 + 1 > MAX_INPUTS_PER_PASS

    project = Project(
        name="ChunkedOverlayNoDrop",
        assets=[
            MediaAsset(id="v1", type="video", file_path=str(src), width=320, height=240, channels=2, duration_frames=150),
            MediaAsset(id="ov", type="image", file_path=str(badge), width=80, height=80, duration_frames=150),
        ],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=320,
            height=240,
            video_tracks=[
                Track(
                    id="v1",
                    index=0,
                    clips=[
                        Clip(
                            id=f"vc{i}",
                            asset_id="v1",
                            start_frame=i * step,
                            end_frame=(i + 1) * step,
                            in_frame=i * step,
                            out_frame=(i + 1) * step,
                        )
                        for i in range(cuts)
                    ],
                ),
                Track(
                    id="v2",
                    index=1,
                    clips=[
                        Clip(
                            id="c_ov",
                            asset_id="ov",
                            start_frame=0,
                            end_frame=total_frames,
                            in_frame=0,
                            out_frame=total_frames,
                            pos_x=80.0,
                        )
                    ],
                ),
            ],
            audio_tracks=[
                Track(
                    id="a1",
                    index=0,
                    clips=[
                        Clip(
                            id=f"ac{i}",
                            asset_id="v1",
                            start_frame=i * step,
                            end_frame=(i + 1) * step,
                            in_frame=i * step,
                            out_frame=(i + 1) * step,
                        )
                        for i in range(cuts)
                    ],
                )
            ],
        ),
    )

    out_mp4 = tmp_path / "chunked_overlay.mp4"
    render_timeline(project, RenderSettings(format="mp4", output_path=str(out_mp4)))

    probe = _ffprobe_json(out_mp4)
    v_stream = next(s for s in probe["streams"] if s["codec_type"] == "video")
    a_stream = next(s for s in probe["streams"] if s["codec_type"] == "audio")
    v_dur = float(v_stream["duration"])
    a_dur = float(a_stream["duration"])
    assert int(v_stream["nb_frames"]) == total_frames
    assert abs(v_dur - a_dur) < 0.05

    frames = _decode_all_rgb_frames(out_mp4, 320, 240)
    assert len(frames) == total_frames
    bad_frames: list[tuple[int, tuple[int, int, int], tuple[int, int, int]]] = []
    for idx, fr in enumerate(frames):
        left_rgb = _pixel_from_frame(fr, 320, 60, 120)
        right_rgb = _pixel_from_frame(fr, 320, 240, 120)
        if not (left_rgb[0] > 180 and left_rgb[1] < 40 and right_rgb[1] > 100 and right_rgb[0] < 40):
            bad_frames.append((idx, left_rgb, right_rgb))
    assert bad_frames == [], f"Frames com fundo V1 ou overlay V2 ausente no render chunked: {bad_frames}"


def test_regression_stdin_close_terminates_ffmpeg_and_removes_partial_output(tmp_path: Path) -> None:
    """
    Bug: Quando `stdin` do sidecar `main.py` é fechado durante um render MP4 ativo no
    Windows, `job.cancel()` termina `ffmpeg.exe` concorrentemente com `_render_worker`,
    mas `out_path.unlink()` falha silenciosamente com `PermissionError` (WinError 32)
    e deixa um `.mp4` parcial corrompido (`moov atom not found`) no disco.
    """
    ffmpeg_bin = find_binary("ffmpeg")
    src = tmp_path / "src_15s.mp4"
    subprocess.run(
        [
            ffmpeg_bin,
            "-y",
            "-f",
            "lavfi",
            "-i",
            "testsrc2=s=1280x720:r=30:d=15",
            "-f",
            "lavfi",
            "-i",
            "sine=f=440:r=48000:d=15",
            "-c:v",
            "libx264",
            "-preset",
            "ultrafast",
            "-c:a",
            "aac",
            str(src),
        ],
        capture_output=True,
        check=True,
    )

    project = Project(
        name="StdinCloseCleanup",
        assets=[MediaAsset(id="v1", type="video", file_path=str(src), width=1280, height=720, channels=2, duration_frames=450)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=1280,
            height=720,
            video_tracks=[Track(id="v1", index=0, clips=[Clip(id="vc", asset_id="v1", start_frame=0, end_frame=450, in_frame=0, out_frame=450)])],
            audio_tracks=[Track(id="a1", index=0, clips=[Clip(id="ac", asset_id="v1", start_frame=0, end_frame=450, in_frame=0, out_frame=450)])],
        ),
    )

    env = dict(os.environ)
    env["PYTHONPATH"] = str(BACKEND_SRC)
    env["PYTHONIOENCODING"] = "utf-8"

    out_mp4 = tmp_path / "partial_after_eof.mp4"
    proc = subprocess.Popen(
        [sys.executable, "-u", "-m", "main"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        env=env,
        cwd=str(BACKEND_SRC),
    )
    spawned_ffmpegs: list[int] = []
    try:
        assert proc.stdin is not None
        proc.stdin.write(
            json.dumps(
                {
                    "id": 1,
                    "method": "media.render",
                    "params": {
                        "project": project.model_dump(),
                        "settings": {"format": "mp4", "output_path": str(out_mp4), "job_id": "eof-cleanup-reg"},
                    },
                }
            )
            + "\n"
        )
        proc.stdin.flush()

        # Aguardar ffmpeg iniciar escrita substancial no arquivo de saída
        deadline = time.monotonic() + 10.0
        while time.monotonic() < deadline:
            if out_mp4.exists() and out_mp4.stat().st_size > 200_000:
                spawned_ffmpegs = _find_descendant_ffmpeg_pids(proc.pid)
                break
            time.sleep(0.05)

        assert out_mp4.exists() and out_mp4.stat().st_size > 200_000, "FFmpeg não iniciou escrita a tempo."

        proc.stdin.close()
        proc.stdin = None
        exit_code = proc.wait(timeout=10)
        assert exit_code == 0

        if spawned_ffmpegs:
            time.sleep(0.2)
            running = _list_running_ffmpeg_pids()
            leaked = [pid for pid in spawned_ffmpegs if pid in running]
            assert leaked == [], f"Processos ffmpeg órfãos após fechamento de stdin: {leaked}"

        assert not out_mp4.exists(), (
            f"Arquivo MP4 parcial corrompido permaneceu no disco após fechamento de stdin "
            f"(tamanho={out_mp4.stat().st_size} bytes)."
        )
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=5)
