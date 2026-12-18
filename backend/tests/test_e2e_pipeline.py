"""Testes de integração ponta a ponta (E2E) e regressão de caminhos com acentos/espaços."""

from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import xml.etree.ElementTree as ET

import pytest

from media_processor import find_binary
from xml_exporter import path_to_pathurl


def _create_synthetic_av_clip(ffmpeg_bin: str, output_path: Path) -> None:
    """Gera um MP4 sintético (5,5s @ 30fps) com fala -> silêncio (1,5s) -> fala."""
    output_path.parent.mkdir(parents=True, exist_ok=True)
    # 2s tom 440Hz + 1.5s silêncio + 2s tom 520Hz = 5.5s
    filter_complex = (
        "sine=frequency=440:sample_rate=16000:duration=2.0,volume=0.5[a1];"
        "anullsrc=channel_layout=mono:sample_rate=16000:duration=1.5[a2];"
        "sine=frequency=520:sample_rate=16000:duration=2.0,volume=0.5[a3];"
        "[a1][a2][a3]concat=n=3:v=0:a=1[aout]"
    )
    cmd = [
        ffmpeg_bin,
        "-y",
        "-f",
        "lavfi",
        "-i",
        "testsrc=duration=5.5:size=640x360:rate=30",
        "-filter_complex",
        filter_complex,
        "-map",
        "0:v",
        "-map",
        "[aout]",
        "-c:v",
        "libx264",
        "-preset",
        "ultrafast",
        "-pix_fmt",
        "yuv420p",
        "-c:a",
        "aac",
        "-b:a",
        "96k",
        str(output_path),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        pytest.fail(f"Falha ao gerar vídeo sintético com FFmpeg:\n{proc.stderr}")


def _rpc(
    proc: subprocess.Popen[str],
    req_id: int,
    method: str,
    params: dict,
) -> dict:
    assert proc.stdin is not None
    assert proc.stdout is not None
    payload = json.dumps({"id": req_id, "method": method, "params": params}, ensure_ascii=False)
    proc.stdin.write(payload + "\n")
    proc.stdin.flush()
    line = proc.stdout.readline()
    assert line, f"Sidecar encerrou sem responder para {method}"
    resp = json.loads(line)
    assert "error" not in resp, f"Erro IPC em {method}: {resp.get('error')}"
    return resp["result"]


def test_e2e_ipc_pipeline_with_accents_and_spaces(tmp_path: Path) -> None:
    """Valida o fluxo completo via JSON-RPC real em caminhos com acentos e espaços."""
    ffmpeg_bin = find_binary("ffmpeg")

    media_dir = tmp_path / "Vídeos de Teste"
    proxy_dir = tmp_path / "Cache de Proxies (Ação)"
    export_dir = tmp_path / "Exportação Final"
    export_dir.mkdir(parents=True, exist_ok=True)

    video_path = media_dir / "gravação com acentuação.mp4"
    _create_synthetic_av_clip(ffmpeg_bin, video_path)

    backend_src = Path(__file__).resolve().parents[1] / "src"
    proc = subprocess.Popen(
        [sys.executable, str(backend_src / "main.py")],
        cwd=str(backend_src),
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
    )

    try:
        # 1. Ping
        ping_res = _rpc(proc, 1, "ping", {})
        assert ping_res["status"] == "ok"

        # 2. Importar mídia (probe)
        asset = _rpc(
            proc,
            2,
            "media.probe",
            {
                "file_path": str(video_path),
                "sequence_timebase": 30,
                "sequence_ntsc": False,
                "asset_id": "asset-e2e-1",
            },
        )
        assert asset["id"] == "asset-e2e-1"
        assert asset["type"] == "video"
        assert asset["width"] == 640
        assert asset["height"] == 360
        assert asset["fps_num"] == 30
        assert asset["duration_frames"] >= 150

        # 3. Gerar proxy em pasta com acentos/espaços
        proxy_res = _rpc(
            proc,
            3,
            "media.generate_proxy",
            {
                "file_path": str(video_path),
                "output_dir": str(proxy_dir),
                "height": 360,
            },
        )
        proxy_file = Path(proxy_res["proxy_path"])
        assert proxy_file.is_file()
        assert proxy_file.stat().st_size > 0

        # 4. Gerar waveform
        wf_res = _rpc(
            proc,
            4,
            "audio.waveform",
            {"file_path": str(video_path), "samples_per_bin": 256},
        )
        assert wf_res["bin_count"] > 0
        assert len(wf_res["mins"]) == wf_res["bin_count"]
        assert len(wf_res["maxs"]) == wf_res["bin_count"]

        # 5. Detectar silêncios (2 trechos de fala separados por 1.5s de silêncio)
        silence_res = _rpc(
            proc,
            5,
            "audio.detect_silence",
            {
                "file_path": str(video_path),
                "asset_id": asset["id"],
                "threshold_db": -35.0,
                "min_silence_ms": 500,
                "padding_before_ms": 50,
                "padding_after_ms": 50,
                "use_vad": True,
                "ripple_delete": True,
                "timebase": 30,
                "ntsc": False,
            },
        )
        detected_clips = silence_res["clips"]
        assert len(detected_clips) == 2

        # 6. Simular edições: Navalha no 1º clipe + Trim e Volume no 2º clipe
        c0 = detected_clips[0]
        c1 = detected_clips[1]
        mid_delta = (c0["end_frame"] - c0["start_frame"]) // 2
        assert mid_delta > 2

        # Navalha (split) no clipe 0
        c0_a = {
            "id": "v-0a",
            "asset_id": asset["id"],
            "start_frame": c0["start_frame"],
            "end_frame": c0["start_frame"] + mid_delta,
            "in_frame": c0["in_frame"],
            "out_frame": c0["in_frame"] + mid_delta,
            "volume_db": 0.0,
            "linked_clip_id": "a-0a",
        }
        c0_b = {
            "id": "v-0b",
            "asset_id": asset["id"],
            "start_frame": c0["start_frame"] + mid_delta,
            "end_frame": c0["end_frame"],
            "in_frame": c0["in_frame"] + mid_delta,
            "out_frame": c0["out_frame"],
            "volume_db": 0.0,
            "linked_clip_id": "a-0b",
        }
        # Trim frontal de 5 frames + ajuste de volume no clipe 1
        trim = 5
        c1_trimmed = {
            "id": "v-1",
            "asset_id": asset["id"],
            "start_frame": c1["start_frame"] + trim,
            "end_frame": c1["end_frame"],
            "in_frame": c1["in_frame"] + trim,
            "out_frame": c1["out_frame"],
            "volume_db": -4.5,
            "linked_clip_id": "a-1",
        }

        video_clips = [c0_a, c0_b, c1_trimmed]
        audio_clips = [
            {**vc, "id": vc["linked_clip_id"], "linked_clip_id": vc["id"]}
            for vc in video_clips
        ]

        project_payload = {
            "id": "proj-e2e",
            "name": "Projeto E2E Acentuação",
            "assets": [asset],
            "sequence": {
                "id": "seq-e2e",
                "name": "Sequência Principal",
                "timebase": 30,
                "ntsc": False,
                "width": 640,
                "height": 360,
                "video_tracks": [
                    {"id": "vt1", "index": 0, "name": "V1", "muted": False, "volume_db": 0.0, "clips": video_clips}
                ],
                "audio_tracks": [
                    {"id": "at1", "index": 0, "name": "A1", "muted": False, "volume_db": -2.0, "clips": audio_clips}
                ],
            },
        }

        # 7. Exportar XML em caminho com acentos e espaços
        xml_out = export_dir / "projeto final acentuado.xml"
        export_res = _rpc(
            proc,
            6,
            "xml.export_premiere",
            {"project": project_payload, "output_path": str(xml_out)},
        )
        assert Path(export_res["output_path"]).is_file()
        assert export_res["clip_count"] == 6

        xml_text = xml_out.read_text(encoding="utf-8")
        assert "<!DOCTYPE xmeml>" in xml_text
        root = ET.fromstring(xml_text.split("<!DOCTYPE xmeml>\n", 1)[1])

        pathurls = [el.text for el in root.findall(".//pathurl") if el.text]
        assert pathurls
        assert all("%20" in u and "grava%C3%A7%C3%A3o" in u for u in pathurls)

        clipitems = root.findall(".//clipitem")
        assert len(clipitems) == 6
    finally:
        if proc.stdin:
            proc.stdin.close()
        proc.wait(timeout=5)


def test_pathurl_regression_special_characters_cross_platform() -> None:
    """Garante codificação correta de pathurl para acentos e espaços no Windows e macOS."""
    win_url = path_to_pathurl(r"C:\Usuários\Edição & Áudio\vídeo (final) #1.mp4")
    assert win_url == "file://localhost/C%3A/Usu%C3%A1rios/Edi%C3%A7%C3%A3o%20%26%20%C3%81udio/v%C3%ADdeo%20%28final%29%20%231.mp4"

    mac_url = path_to_pathurl("/Users/João/Filmes/Edição 01/corte final.mp4")
    assert mac_url == "file://localhost/Users/Jo%C3%A3o/Filmes/Edi%C3%A7%C3%A3o%2001/corte%20final.mp4"
