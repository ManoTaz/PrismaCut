"""Black-box acceptance tests for final media rendering (MP4/MP3/WAV) and IPC integration."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from types import TracebackType
from typing import Any, Self

import pytest
from pydantic import ValidationError

from models import RenderProgress, RenderResult, RenderSettings

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_ROOT = REPO_ROOT / "backend"
BACKEND_SRC = BACKEND_ROOT / "src"
RENDER_SCHEMA_PATH = REPO_ROOT / "shared" / "schemas" / "render.schema.json"
DART_RENDER_MODELS_PATH = REPO_ROOT / "frontend" / "lib" / "models" / "render_models.dart"


def _run_ffprobe(media_path: Path) -> dict[str, Any]:
    cmd = [
        "ffprobe",
        "-v",
        "quiet",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        str(media_path),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, check=True)
    return json.loads(proc.stdout)


def _measure_volumedetect(
    media_path: Path,
    *,
    start_sec: float,
    duration_sec: float,
) -> tuple[float, float]:
    null_sink = "NUL" if os.name == "nt" else "/dev/null"
    cmd = [
        "ffmpeg",
        "-v",
        "info",
        "-ss",
        f"{start_sec:.3f}",
        "-t",
        f"{duration_sec:.3f}",
        "-i",
        str(media_path),
        "-af",
        "volumedetect",
        "-f",
        "null",
        null_sink,
    ]
    proc = subprocess.run(
        cmd,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )
    mean_match = re.search(r"mean_volume:\s*(-?\d+(?:\.\d+)?)\s*dB", proc.stderr)
    max_match = re.search(r"max_volume:\s*(-?\d+(?:\.\d+)?)\s*dB", proc.stderr)
    assert mean_match is not None, f"mean_volume missing in ffmpeg output:\n{proc.stderr}"
    assert max_match is not None, f"max_volume missing in ffmpeg output:\n{proc.stderr}"
    return float(mean_match.group(1)), float(max_match.group(1))


def _sample_rgb_pixel(media_path: Path, timestamp_sec: float, x: int, y: int) -> tuple[int, int, int]:
    probe = _run_ffprobe(media_path)
    video_stream = next(s for s in probe["streams"] if s["codec_type"] == "video")
    width = int(video_stream["width"])
    cmd = [
        "ffmpeg",
        "-v",
        "quiet",
        "-ss",
        f"{timestamp_sec:.3f}",
        "-i",
        str(media_path),
        "-frames:v",
        "1",
        "-f",
        "rawvideo",
        "-pix_fmt",
        "rgb24",
        "pipe:1",
    ]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    offset = (y * width + x) * 3
    return raw[offset], raw[offset + 1], raw[offset + 2]


def _make_synthetic_av(
    output_path: Path,
    *,
    color: str = "red",
    width: int = 640,
    height: int = 360,
    fps: int = 30,
    duration_sec: float = 3.0,
    tone_hz: int | None = 440,
    sample_rate: int = 48000,
) -> Path:
    cmd = [
        "ffmpeg",
        "-y",
        "-f",
        "lavfi",
        "-i",
        f"color=c={color}:s={width}x{height}:r={fps}:d={duration_sec:.3f}",
    ]
    if tone_hz is not None:
        cmd.extend(
            [
                "-f",
                "lavfi",
                "-i",
                f"sine=frequency={tone_hz}:sample_rate={sample_rate}:duration={duration_sec:.3f}",
                "-c:v",
                "libx264",
                "-preset",
                "ultrafast",
                "-pix_fmt",
                "yuv420p",
                "-c:a",
                "aac",
                "-b:a",
                "128k",
            ]
        )
    else:
        cmd.extend(["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-an"])
    cmd.append(str(output_path))
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return output_path


def _make_synthetic_wav(
    output_path: Path,
    *,
    freq_hz: int = 520,
    duration_sec: float = 3.0,
    sample_rate: int = 48000,
) -> Path:
    cmd = [
        "ffmpeg",
        "-y",
        "-f",
        "lavfi",
        "-i",
        f"sine=frequency={freq_hz}:sample_rate={sample_rate}:duration={duration_sec:.3f}",
        "-ac",
        "2",
        "-c:a",
        "pcm_s16le",
        str(output_path),
    ]
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return output_path


def _make_synthetic_png(
    output_path: Path,
    *,
    color: str = "white",
    width: int = 160,
    height: int = 120,
) -> Path:
    cmd = [
        "ffmpeg",
        "-y",
        "-f",
        "lavfi",
        "-i",
        f"color=c={color}:s={width}x{height}:d=1",
        "-frames:v",
        "1",
        "-pix_fmt",
        "rgba",
        str(output_path),
    ]
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return output_path


class _LiveSidecar:
    """Context manager driving `python -m src.main` over live stdin/stdout JSON-RPC."""

    def __init__(self) -> None:
        self._proc: subprocess.Popen[str] | None = None
        self._next_id = 1

    def __enter__(self) -> Self:
        env = dict(os.environ)
        existing_pp = env.get("PYTHONPATH", "")
        env["PYTHONPATH"] = (
            f"{BACKEND_SRC}{os.pathsep}{existing_pp}" if existing_pp else str(BACKEND_SRC)
        )
        env["PYTHONIOENCODING"] = "utf-8"

        self._proc = subprocess.Popen(
            [sys.executable, "-u", "-m", "src.main"],
            cwd=str(BACKEND_ROOT),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            env=env,
        )
        return self

    def __exit__(
        self,
        exc_type: type[BaseException] | None,
        exc: BaseException | None,
        tb: TracebackType | None,
    ) -> None:
        if self._proc is None:
            return
        if self._proc.stdin:
            self._proc.stdin.close()
        try:
            self._proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self._proc.kill()
            self._proc.wait(timeout=5)

    def call(
        self,
        method: str,
        params: dict[str, Any] | None = None,
    ) -> tuple[dict[str, Any], list[dict[str, Any]]]:
        assert self._proc is not None
        assert self._proc.stdin is not None
        assert self._proc.stdout is not None

        req_id = self._next_id
        self._next_id += 1

        payload = json.dumps(
            {"id": req_id, "method": method, "params": params or {}},
            ensure_ascii=False,
        )
        self._proc.stdin.write(payload + "\n")
        self._proc.stdin.flush()

        notifications: list[dict[str, Any]] = []
        while True:
            line = self._proc.stdout.readline()
            if not line:
                stderr_out = self._proc.stderr.read() if self._proc.stderr else ""
                pytest.fail(f"Sidecar exited unexpectedly during {method}. stderr:\n{stderr_out}")
            msg = json.loads(line)
            if msg.get("id") == req_id:
                assert "error" not in msg, f"JSON-RPC error on {method}: {msg.get('error')}"
                return msg["result"], notifications
            if "method" in msg:
                notifications.append(msg)


def _extract_dart_tojson_keys(dart_source: str, class_name: str) -> set[str]:
    class_match = re.search(rf"class\s+{class_name}\b.*?\n\}}", dart_source, flags=re.DOTALL)
    assert class_match is not None, f"Class {class_name} not found in render_models.dart"
    class_body = class_match.group(0)
    tojson_match = re.search(
        r"Map<String,\s*dynamic>\s+toJson\(\)\s*=>\s*\{(.*?)\};",
        class_body,
        flags=re.DOTALL,
    )
    assert tojson_match is not None, f"toJson() not found in {class_name}"
    return set(re.findall(r"'([a-z0-9_]+)'\s*:", tojson_match.group(1)))


def test_render_schema_matches_backend_and_frontend_contracts() -> None:
    """Validate render.schema.json structure and 1:1 field alignment with Python & Dart models."""
    schema = json.loads(RENDER_SCHEMA_PATH.read_text(encoding="utf-8"))

    assert schema.get("$schema") == "https://json-schema.org/draft/2020-12/schema"
    assert isinstance(schema.get("$id"), str) and schema["$id"]
    assert isinstance(schema.get("title"), str) and schema["title"]

    defs = schema.get("$defs")
    assert isinstance(defs, dict)
    assert set(defs.keys()) >= {
        "RenderFormat",
        "RenderRangeMode",
        "RenderSettings",
        "RenderResult",
        "RenderProgress",
    }

    assert defs["RenderFormat"]["type"] == "string"
    assert defs["RenderFormat"]["enum"] == ["mp4", "mp3", "wav"]
    assert defs["RenderRangeMode"]["type"] == "string"
    assert defs["RenderRangeMode"]["enum"] == ["entire", "range"]

    # Check schema object definitions & required fields against Pydantic models
    model_map = {
        "RenderSettings": RenderSettings,
        "RenderResult": RenderResult,
        "RenderProgress": RenderProgress,
    }
    dart_src = DART_RENDER_MODELS_PATH.read_text(encoding="utf-8")

    for def_name, py_model in model_map.items():
        schema_def = defs[def_name]
        assert schema_def["type"] == "object"
        schema_props = set(schema_def["properties"].keys())
        py_fields = set(py_model.model_fields.keys())
        dart_keys = _extract_dart_tojson_keys(dart_src, def_name)

        assert schema_props == py_fields, f"{def_name}: schema vs Python mismatch"
        assert schema_props == dart_keys, f"{def_name}: schema vs Dart mismatch"

        for req_field in schema_def["required"]:
            assert req_field in schema_props
            field_info = py_model.model_fields[req_field]
            assert field_info.is_required() or field_info.default is not None, (
                f"{def_name}.{req_field} is required in schema but optional/nullable in Python"
            )

    # Check Dart enums match schema enums
    assert re.search(r"enum\s+RenderFormat\s*\{[^}]*\bmp4\b[^}]*\bmp3\b[^}]*\bwav\b", dart_src, re.DOTALL)
    assert re.search(r"enum\s+RenderRangeMode\s*\{[^}]*\bentire\b[^}]*\brange\b", dart_src, re.DOTALL)

    # Check RenderSettings validation rules reflect schema constraints
    assert defs["RenderSettings"]["properties"]["sample_rate"]["enum"] == [44100, 48000]
    with pytest.raises(ValidationError):
        RenderSettings(format="avi", output_path="out.avi")  # type: ignore[arg-type]
    with pytest.raises(ValidationError):
        RenderSettings(format="mp4", output_path="out.mp4", video_bitrate_kbps=50)
    with pytest.raises(ValidationError):
        RenderSettings(format="mp4", output_path="out.mp4", range_mode="range")
    with pytest.raises(ValidationError):
        RenderSettings(
            format="mp4",
            output_path="out.mp4",
            range_mode="range",
            range_in_frame=30,
            range_out_frame=30,
        )


def test_acceptance_r1_formats_bitrate_fps_and_range_via_live_ipc(tmp_path: Path) -> None:
    """R1: Live sidecar renders MP4/MP3/WAV and honors bitrate, FPS, and range_mode."""
    src_video = _make_synthetic_av(
        tmp_path / "source_3s.mp4",
        color="blue",
        width=640,
        height=360,
        fps=30,
        duration_sec=3.0,
        tone_hz=440,
    )

    with _LiveSidecar() as sidecar:
        asset, _ = sidecar.call(
            "media.probe",
            {
                "file_path": str(src_video),
                "sequence_timebase": 30,
                "sequence_ntsc": False,
                "asset_id": "asset-r1",
            },
        )
        total_frames = int(asset["duration_frames"])
        assert total_frames == 90

        project = {
            "version": "1.0.0",
            "name": "Acceptance R1",
            "assets": [asset],
            "sequence": {
                "id": "seq-r1",
                "name": "Main",
                "timebase": 30,
                "ntsc": False,
                "width": 640,
                "height": 360,
                "video_tracks": [
                    {
                        "id": "v1",
                        "index": 0,
                        "name": "V1",
                        "clips": [
                            {
                                "id": "vc1",
                                "asset_id": "asset-r1",
                                "start_frame": 0,
                                "end_frame": 90,
                                "in_frame": 0,
                                "out_frame": 90,
                            }
                        ],
                    }
                ],
                "audio_tracks": [
                    {
                        "id": "a1",
                        "index": 0,
                        "name": "A1",
                        "clips": [
                            {
                                "id": "ac1",
                                "asset_id": "asset-r1",
                                "start_frame": 0,
                                "end_frame": 90,
                                "in_frame": 0,
                                "out_frame": 90,
                            }
                        ],
                    }
                ],
            },
        }

        # 1) MP4: entire timeline (3.0s), 24 fps, low video bitrate (400 kbps)
        mp4_low = tmp_path / "r1_low_24fps.mp4"
        res_low, prog_low = sidecar.call(
            "media.render",
            {
                "project": project,
                "settings": {
                    "format": "mp4",
                    "output_path": str(mp4_low),
                    "range_mode": "entire",
                    "video_bitrate_kbps": 400,
                    "audio_bitrate_kbps": 96,
                    "fps": 24,
                    "sample_rate": 48000,
                    "job_id": "r1-mp4-low",
                },
            },
        )
        assert Path(res_low["output_path"]).is_file()
        assert res_low["format"] == "mp4"
        assert any(n.get("method") == "render.progress" for n in prog_low)
        assert prog_low[-1]["params"]["progress"] == 1.0

        p_low = _run_ffprobe(mp4_low)
        v_low = next(s for s in p_low["streams"] if s["codec_type"] == "video")
        a_low = next(s for s in p_low["streams"] if s["codec_type"] == "audio")
        assert v_low["codec_name"] == "h264"
        assert a_low["codec_name"] == "aac"
        assert v_low["r_frame_rate"] == "24/1"
        assert v_low["avg_frame_rate"] == "24/1"
        dur_low = float(p_low["format"]["duration"])
        assert dur_low == pytest.approx(3.0, abs=0.12)

        # 2) MP4: range [15, 60) -> 1.5s, 60 fps, high video bitrate (4000 kbps)
        mp4_high = tmp_path / "r1_high_60fps_range.mp4"
        res_high, _ = sidecar.call(
            "media.render",
            {
                "project": project,
                "settings": {
                    "format": "mp4",
                    "output_path": str(mp4_high),
                    "range_mode": "range",
                    "range_in_frame": 15,
                    "range_out_frame": 60,
                    "video_bitrate_kbps": 4000,
                    "audio_bitrate_kbps": 256,
                    "fps": 60,
                    "sample_rate": 48000,
                    "job_id": "r1-mp4-high",
                },
            },
        )
        assert Path(res_high["output_path"]).is_file()
        p_high = _run_ffprobe(mp4_high)
        v_high = next(s for s in p_high["streams"] if s["codec_type"] == "video")
        a_high = next(s for s in p_high["streams"] if s["codec_type"] == "audio")
        assert v_high["r_frame_rate"] == "60/1"
        assert v_high["avg_frame_rate"] == "60/1"
        assert int(v_high["bit_rate"]) > int(v_low["bit_rate"]) * 2
        assert int(a_high["bit_rate"]) > int(a_low["bit_rate"])
        dur_high = float(p_high["format"]["duration"])
        assert dur_high == pytest.approx(1.5, abs=0.12)
        assert dur_high < dur_low - 1.0

        # 3) MP3: 96 kbps vs 320 kbps
        mp3_96 = tmp_path / "r1_96.mp3"
        mp3_320 = tmp_path / "r1_320.mp3"
        sidecar.call(
            "media.render",
            {
                "project": project,
                "settings": {
                    "format": "mp3",
                    "output_path": str(mp3_96),
                    "range_mode": "entire",
                    "audio_bitrate_kbps": 96,
                    "sample_rate": 44100,
                },
            },
        )
        sidecar.call(
            "media.render",
            {
                "project": project,
                "settings": {
                    "format": "mp3",
                    "output_path": str(mp3_320),
                    "range_mode": "entire",
                    "audio_bitrate_kbps": 320,
                    "sample_rate": 44100,
                },
            },
        )
        p_mp3_96 = _run_ffprobe(mp3_96)
        p_mp3_320 = _run_ffprobe(mp3_320)
        assert [s["codec_name"] for s in p_mp3_96["streams"]] == ["mp3"]
        assert int(p_mp3_96["streams"][0]["sample_rate"]) == 44100
        assert int(p_mp3_320["streams"][0]["bit_rate"]) > int(p_mp3_96["streams"][0]["bit_rate"]) * 2
        assert float(p_mp3_96["format"]["duration"]) == pytest.approx(3.0, abs=0.15)

        # 4) WAV: range [0, 45) -> 1.5s @ 48kHz PCM
        wav_range = tmp_path / "r1_range.wav"
        sidecar.call(
            "media.render",
            {
                "project": project,
                "settings": {
                    "format": "wav",
                    "output_path": str(wav_range),
                    "range_mode": "range",
                    "range_in_frame": 0,
                    "range_out_frame": 45,
                    "sample_rate": 48000,
                },
            },
        )
        p_wav = _run_ffprobe(wav_range)
        assert [s["codec_name"] for s in p_wav["streams"]] == ["pcm_s16le"]
        assert int(p_wav["streams"][0]["sample_rate"]) == 48000
        assert float(p_wav["format"]["duration"]) == pytest.approx(1.5, abs=0.08)


def test_acceptance_r2_multitrack_overlay_trims_cuts_volume_and_av_sync_via_live_ipc(
    tmp_path: Path,
) -> None:
    """R2: Multi-track video + image overlay, cuts/trims, volume variation, and A/V sync."""
    # Source video: 0..1s red, 1..2s blue (concated cleanly so trim in_frame=30 selects blue)
    red_part = _make_synthetic_av(
        tmp_path / "red.mp4", color="red", width=640, height=360, fps=30, duration_sec=1.0, tone_hz=None
    )
    blue_part = _make_synthetic_av(
        tmp_path / "blue.mp4", color="blue", width=640, height=360, fps=30, duration_sec=1.0, tone_hz=None
    )
    concat_txt = tmp_path / "concat.txt"
    concat_txt.write_text(
        f"file '{red_part.as_posix()}'\nfile '{blue_part.as_posix()}'\n",
        encoding="utf-8",
    )
    vid_rb = tmp_path / "red_blue.mp4"
    subprocess.run(
        ["ffmpeg", "-y", "-f", "concat", "-safe", "0", "-i", str(concat_txt), "-c", "copy", str(vid_rb)],
        capture_output=True,
        check=True,
    )

    overlay_png = _make_synthetic_png(tmp_path / "badge.png", color="white", width=160, height=120)
    tone_wav = _make_synthetic_wav(tmp_path / "tone_3s.wav", freq_hz=520, duration_sec=3.0)

    # Timeline (90 frames = 3.0s @ 30fps):
    # V1: cut1 [0, 30) trimmed to in=30..60 (BLUE); cut2 [30, 90) in=0..60 (RED then BLUE)
    # V2: image overlay [15, 75) white PNG scaled 0.5 at pos_x=+120
    # A1: cut1 [0, 45) at 0.0 dB; cut2 [45, 90) at -12.0 dB
    project = {
        "version": "1.0.0",
        "name": "Acceptance R2",
        "assets": [
            {
                "id": "v_rb",
                "type": "video",
                "file_path": str(vid_rb),
                "width": 640,
                "height": 360,
                "fps_num": 30,
                "fps_den": 1,
                "duration_frames": 60,
            },
            {
                "id": "img_ov",
                "type": "image",
                "file_path": str(overlay_png),
                "width": 160,
                "height": 120,
                "duration_frames": 150,
            },
            {
                "id": "a_tone",
                "type": "audio",
                "file_path": str(tone_wav),
                "sample_rate": 48000,
                "channels": 2,
                "duration_frames": 90,
            },
        ],
        "sequence": {
            "id": "seq-r2",
            "name": "Main",
            "timebase": 30,
            "ntsc": False,
            "width": 640,
            "height": 360,
            "video_tracks": [
                {
                    "id": "vt1",
                    "index": 0,
                    "name": "V1",
                    "clips": [
                        {
                            "id": "v_cut1",
                            "asset_id": "v_rb",
                            "start_frame": 0,
                            "end_frame": 30,
                            "in_frame": 30,
                            "out_frame": 60,
                        },
                        {
                            "id": "v_cut2",
                            "asset_id": "v_rb",
                            "start_frame": 30,
                            "end_frame": 90,
                            "in_frame": 0,
                            "out_frame": 60,
                        },
                    ],
                },
                {
                    "id": "vt2",
                    "index": 1,
                    "name": "V2",
                    "clips": [
                        {
                            "id": "v_img",
                            "asset_id": "img_ov",
                            "start_frame": 15,
                            "end_frame": 75,
                            "in_frame": 0,
                            "out_frame": 60,
                            "scale": 0.5,
                            "pos_x": 120.0,
                            "pos_y": 0.0,
                        }
                    ],
                },
            ],
            "audio_tracks": [
                {
                    "id": "at1",
                    "index": 0,
                    "name": "A1",
                    "volume_db": 0.0,
                    "clips": [
                        {
                            "id": "a_loud",
                            "asset_id": "a_tone",
                            "start_frame": 0,
                            "end_frame": 45,
                            "in_frame": 0,
                            "out_frame": 45,
                            "volume_db": 0.0,
                        },
                        {
                            "id": "a_quiet",
                            "asset_id": "a_tone",
                            "start_frame": 45,
                            "end_frame": 90,
                            "in_frame": 45,
                            "out_frame": 90,
                            "volume_db": -12.0,
                        },
                    ],
                }
            ],
        },
    }

    out_mp4 = tmp_path / "r2_multitrack.mp4"
    with _LiveSidecar() as sidecar:
        res, _ = sidecar.call(
            "media.render",
            {
                "project": project,
                "settings": {
                    "format": "mp4",
                    "output_path": str(out_mp4),
                    "range_mode": "entire",
                    "video_bitrate_kbps": 2000,
                    "audio_bitrate_kbps": 192,
                },
            },
        )
    assert res["duration_frames"] == 90
    assert Path(out_mp4).is_file()

    # Check streams, duration, and A/V sync alignment
    probe = _run_ffprobe(out_mp4)
    v_stream = next(s for s in probe["streams"] if s["codec_type"] == "video")
    a_stream = next(s for s in probe["streams"] if s["codec_type"] == "audio")
    v_dur = float(v_stream.get("duration") or probe["format"]["duration"])
    a_dur = float(a_stream.get("duration") or probe["format"]["duration"])
    assert float(probe["format"]["duration"]) == pytest.approx(3.0, abs=0.12)
    assert abs(v_dur - a_dur) <= 0.1

    # Check trims + overlay compositing visually:
    # t=0.25s: V1 trimmed blue everywhere
    r, g, b = _sample_rgb_pixel(out_mp4, 0.25, 100, 180)
    assert b > 180 and r < 40 and g < 40

    # t=1.50s: V1 cut2 red on left (x=100, y=180), V2 white overlay on right (x=440, y=180)
    r_bg, g_bg, b_bg = _sample_rgb_pixel(out_mp4, 1.50, 100, 180)
    assert r_bg > 180 and g_bg < 40 and b_bg < 40
    r_ov, g_ov, b_ov = _sample_rgb_pixel(out_mp4, 1.50, 440, 180)
    assert r_ov > 200 and g_ov > 200 and b_ov > 200

    # Check audio volume_db variation via volumedetect
    mean_loud, max_loud = _measure_volumedetect(out_mp4, start_sec=0.15, duration_sec=1.2)
    mean_quiet, max_quiet = _measure_volumedetect(out_mp4, start_sec=1.65, duration_sec=1.2)
    assert (mean_loud - mean_quiet) == pytest.approx(12.0, abs=1.5)
    assert (max_loud - max_quiet) == pytest.approx(12.0, abs=1.5)


def test_acceptance_r3_existing_rpcs_ping_probe_and_xml_export_succeed(tmp_path: Path) -> None:
    """R3: Existing ping, media.probe, and xml.export_premiere RPCs continue working alongside render."""
    src_video = _make_synthetic_av(
        tmp_path / "r3_clip.mp4",
        color="green",
        width=640,
        height=360,
        fps=30,
        duration_sec=2.0,
        tone_hz=440,
    )
    xml_out = tmp_path / "r3_export.xml"

    with _LiveSidecar() as sidecar:
        ping_res, _ = sidecar.call("ping")
        assert ping_res["status"] == "ok"

        asset, _ = sidecar.call(
            "media.probe",
            {
                "file_path": str(src_video),
                "sequence_timebase": 30,
                "sequence_ntsc": False,
                "asset_id": "asset-r3",
            },
        )
        assert asset["id"] == "asset-r3"
        assert asset["type"] == "video"
        assert asset["width"] == 640
        assert asset["height"] == 360
        assert asset["fps_num"] == 30
        assert asset["duration_frames"] == 60

        project = {
            "version": "1.0.0",
            "name": "Acceptance R3",
            "assets": [asset],
            "sequence": {
                "id": "seq-r3",
                "name": "Main",
                "timebase": 30,
                "ntsc": False,
                "width": 640,
                "height": 360,
                "video_tracks": [
                    {
                        "id": "v1",
                        "index": 0,
                        "name": "V1",
                        "clips": [
                            {
                                "id": "vc1",
                                "asset_id": "asset-r3",
                                "start_frame": 0,
                                "end_frame": 60,
                                "in_frame": 0,
                                "out_frame": 60,
                                "linked_clip_id": "ac1",
                            }
                        ],
                    }
                ],
                "audio_tracks": [
                    {
                        "id": "a1",
                        "index": 0,
                        "name": "A1",
                        "clips": [
                            {
                                "id": "ac1",
                                "asset_id": "asset-r3",
                                "start_frame": 0,
                                "end_frame": 60,
                                "in_frame": 0,
                                "out_frame": 60,
                                "linked_clip_id": "vc1",
                            }
                        ],
                    }
                ],
            },
        }

        xml_res, _ = sidecar.call(
            "xml.export_premiere",
            {"project": project, "output_path": str(xml_out)},
        )
        assert Path(xml_res["output_path"]).is_file()
        assert xml_res["clip_count"] == 2
        xml_text = xml_out.read_text(encoding="utf-8")
        assert "<!DOCTYPE xmeml>" in xml_text
        root = ET.fromstring(xml_text.split("<!DOCTYPE xmeml>\n", 1)[1])
        assert len(root.findall(".//clipitem")) == 2
