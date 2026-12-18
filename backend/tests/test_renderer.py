"""Testes reais com FFmpeg/FFprobe para o motor de renderização e IPC."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

import pytest

from main import dispatch_request
from media_processor import MAX_INPUTS_PER_PASS, find_binary, render_timeline
from models import (
    Clip,
    MediaAsset,
    Project,
    RenderProgress,
    RenderSettings,
    Sequence,
    Track,
)

BACKEND_SRC = Path(__file__).resolve().parents[1] / "src"


def _run_ffprobe(path: Path) -> dict:
    ffprobe_bin = find_binary("ffprobe")
    cmd = [
        ffprobe_bin,
        "-v",
        "quiet",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        str(path),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, check=True)
    return json.loads(res.stdout)


def _measure_mean_volume_db(path: Path, start_sec: float | None = None, dur_sec: float | None = None) -> float:
    ffmpeg_bin = find_binary("ffmpeg")
    cmd = [ffmpeg_bin, "-v", "info"]
    if start_sec is not None:
        cmd.extend(["-ss", f"{start_sec:.3f}"])
    if dur_sec is not None:
        cmd.extend(["-t", f"{dur_sec:.3f}"])
    cmd.extend(["-i", str(path), "-af", "volumedetect", "-f", "null", "NUL" if os.name == "nt" else "/dev/null"])
    res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", check=True)
    match = re.search(r"mean_volume:\s*(-?\d+(?:\.\d+)?)\s*dB", res.stderr)
    assert match is not None, f"mean_volume não encontrado no stderr:\n{res.stderr}"
    return float(match.group(1))


def _sample_rgb_pixel(path: Path, timestamp_sec: float, x: int, y: int) -> tuple[int, int, int]:
    ffmpeg_bin = find_binary("ffmpeg")
    probe = _run_ffprobe(path)
    v_stream = next(s for s in probe["streams"] if s["codec_type"] == "video")
    w = int(v_stream["width"])
    cmd = [
        ffmpeg_bin,
        "-v",
        "quiet",
        "-ss",
        f"{timestamp_sec:.3f}",
        "-i",
        str(path),
        "-frames:v",
        "1",
        "-f",
        "rawvideo",
        "-pix_fmt",
        "rgb24",
        "pipe:1",
    ]
    raw = subprocess.run(cmd, capture_output=True, check=True).stdout
    offset = (y * w + x) * 3
    return raw[offset], raw[offset + 1], raw[offset + 2]


def _make_solid_av(
    path: Path,
    *,
    color: str = "red",
    width: int = 320,
    height: int = 240,
    fps: int = 30,
    duration_sec: float = 2.0,
    tone_hz: int | None = 440,
    sample_rate: int = 48000,
) -> Path:
    ffmpeg_bin = find_binary("ffmpeg")
    cmd = [
        ffmpeg_bin,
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


def _make_wav_tone(path: Path, *, freq_hz: int = 440, duration_sec: float = 2.0, sample_rate: int = 48000) -> Path:
    ffmpeg_bin = find_binary("ffmpeg")
    cmd = [
        ffmpeg_bin,
        "-y",
        "-f",
        "lavfi",
        "-i",
        f"sine=frequency={freq_hz}:sample_rate={sample_rate}:duration={duration_sec:.3f}",
        "-ac",
        "2",
        "-c:a",
        "pcm_s16le",
        str(path),
    ]
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return path


def _make_png(path: Path, *, color: str = "blue", width: int = 120, height: int = 80, alpha: str | None = None) -> Path:
    ffmpeg_bin = find_binary("ffmpeg")
    src = f"color=c={color}@{alpha}:s={width}x{height}:d=1" if alpha else f"color=c={color}:s={width}x{height}:d=1"
    cmd = [
        ffmpeg_bin,
        "-y",
        "-f",
        "lavfi",
        "-i",
        src,
        "-frames:v",
        "1",
        "-pix_fmt",
        "rgba",
        str(path),
    ]
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return path


def test_render_mp4_mp3_wav_formats_bitrate_fps_and_range(tmp_path: Path) -> None:
    src_video = _make_solid_av(tmp_path / "src.mp4", color="red", width=320, height=240, fps=30, duration_sec=2.0)

    project = Project(
        name="RenderFormats",
        assets=[
            MediaAsset(
                id="a1",
                type="video",
                file_path=str(src_video),
                width=320,
                height=240,
                fps_num=30,
                fps_den=1,
                sample_rate=48000,
                channels=2,
                duration_frames=60,
            )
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
                    name="V1",
                    clips=[Clip(id="vc1", asset_id="a1", start_frame=0, end_frame=60, in_frame=0, out_frame=60)],
                )
            ],
            audio_tracks=[
                Track(
                    id="a1t",
                    index=0,
                    name="A1",
                    clips=[Clip(id="ac1", asset_id="a1", start_frame=0, end_frame=60, in_frame=0, out_frame=60)],
                )
            ],
        ),
    )

    # 1) MP4 low bitrate @ 24fps, entire timeline (2.0s)
    mp4_low = tmp_path / "out_low.mp4"
    res_low = render_timeline(
        project,
        RenderSettings(
            format="mp4",
            output_path=str(mp4_low),
            range_mode="entire",
            video_bitrate_kbps=400,
            audio_bitrate_kbps=96,
            fps=24,
            sample_rate=48000,
        ),
    )
    assert res_low.duration_frames == 60
    assert res_low.duration_sec == pytest.approx(2.0, abs=1e-4)
    p_low = _run_ffprobe(mp4_low)
    v_low = next(s for s in p_low["streams"] if s["codec_type"] == "video")
    a_low = next(s for s in p_low["streams"] if s["codec_type"] == "audio")
    assert v_low["codec_name"] == "h264"
    assert v_low["r_frame_rate"] == "24/1"
    assert a_low["codec_name"] == "aac"
    assert float(p_low["format"]["duration"]) == pytest.approx(2.0, abs=0.08)

    # 2) MP4 high bitrate @ 60fps, range [15, 45) -> 1.0s
    mp4_high = tmp_path / "out_high.mp4"
    res_high = render_timeline(
        project,
        RenderSettings(
            format="mp4",
            output_path=str(mp4_high),
            range_mode="range",
            range_in_frame=15,
            range_out_frame=45,
            video_bitrate_kbps=4000,
            audio_bitrate_kbps=256,
            fps=60,
            sample_rate=48000,
        ),
    )
    assert res_high.duration_frames == 30
    assert res_high.duration_sec == pytest.approx(1.0, abs=1e-4)
    p_high = _run_ffprobe(mp4_high)
    v_high = next(s for s in p_high["streams"] if s["codec_type"] == "video")
    a_high = next(s for s in p_high["streams"] if s["codec_type"] == "audio")
    assert v_high["r_frame_rate"] == "60/1"
    assert int(v_high["bit_rate"]) > int(v_low["bit_rate"]) * 2
    assert int(a_high["bit_rate"]) > int(a_low["bit_rate"])
    assert float(p_high["format"]["duration"]) == pytest.approx(1.0, abs=0.08)

    # 3) MP3 96 kbps vs 320 kbps
    mp3_96 = tmp_path / "out_96.mp3"
    mp3_320 = tmp_path / "out_320.mp3"
    render_timeline(
        project,
        RenderSettings(format="mp3", output_path=str(mp3_96), audio_bitrate_kbps=96, sample_rate=44100),
    )
    render_timeline(
        project,
        RenderSettings(format="mp3", output_path=str(mp3_320), audio_bitrate_kbps=320, sample_rate=44100),
    )
    p_m96 = _run_ffprobe(mp3_96)
    p_m320 = _run_ffprobe(mp3_320)
    assert len(p_m96["streams"]) == 1
    assert p_m96["streams"][0]["codec_name"] == "mp3"
    assert int(p_m96["streams"][0]["sample_rate"]) == 44100
    assert int(p_m320["streams"][0]["bit_rate"]) > int(p_m96["streams"][0]["bit_rate"]) * 2
    assert float(p_m96["format"]["duration"]) == pytest.approx(2.0, abs=0.1)

    # 4) WAV PCM 16-bit
    wav_out = tmp_path / "out.wav"
    res_wav = render_timeline(
        project,
        RenderSettings(
            format="wav",
            output_path=str(wav_out),
            range_mode="range",
            range_in_frame=0,
            range_out_frame=30,
            sample_rate=48000,
        ),
    )
    assert res_wav.audio_bitrate_kbps is None
    assert res_wav.fps is None
    p_wav = _run_ffprobe(wav_out)
    assert len(p_wav["streams"]) == 1
    assert p_wav["streams"][0]["codec_name"] == "pcm_s16le"
    assert int(p_wav["streams"][0]["sample_rate"]) == 48000
    assert float(p_wav["format"]["duration"]) == pytest.approx(1.0, abs=0.05)


def test_render_multitrack_overlay_trims_gaps_and_odd_dimensions(tmp_path: Path) -> None:
    # Build a 2s video where 0..1s is red and 1..2s is blue (to verify trim in_frame=30)
    ffmpeg_bin = find_binary("ffmpeg")
    red_part = _make_solid_av(tmp_path / "part_red.mp4", color="red", width=640, height=360, fps=30, duration_sec=1.0, tone_hz=None)
    blue_part = _make_solid_av(tmp_path / "part_blue.mp4", color="blue", width=640, height=360, fps=30, duration_sec=1.0, tone_hz=None)
    split_src = tmp_path / "red_then_blue.mp4"
    concat_file = tmp_path / "prep_concat.txt"
    concat_file.write_text(
        f"file '{red_part.as_posix()}'\nfile '{blue_part.as_posix()}'\n",
        encoding="utf-8",
    )
    subprocess.run(
        [ffmpeg_bin, "-y", "-f", "concat", "-safe", "0", "-i", str(concat_file), "-c", "copy", str(split_src)],
        capture_output=True,
        check=True,
    )

    green_overlay = _make_solid_av(tmp_path / "green.mp4", color="green", width=320, height=240, fps=25, duration_sec=2.0, tone_hz=None)
    png_badge = _make_png(tmp_path / "badge.png", color="white", width=80, height=80)

    # Sequence has odd dimensions 321x241 -> padded to 322x242 for libx264
    # Timeline (90 frames = 3.0s @ 30fps):
    # - V1: [0, 30) uses red_then_blue trimmed to in_frame=30..60 (BLUE!)
    #       [30, 60) GAP -> black!
    #       [60, 90) uses red_then_blue in_frame=0..30 (RED!)
    # - V2: [15, 45) green overlay scaled 0.5 at center (overlaps end of V1 clip1 and start of gap)
    # - V3: [60, 90) white PNG badge offset right (pos_x=80)
    project = Project(
        name="OverlayAndTrims",
        assets=[
            MediaAsset(id="v_rb", type="video", file_path=str(split_src), width=640, height=360, duration_frames=60),
            MediaAsset(id="v_green", type="video", file_path=str(green_overlay), width=320, height=240, duration_frames=60),
            MediaAsset(id="img_badge", type="image", file_path=str(png_badge), width=80, height=80, duration_frames=150),
            MediaAsset(id="missing_disabled", type="video", file_path=str(tmp_path / "does_not_exist.mp4"), duration_frames=30),
        ],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=321,
            height=241,
            video_tracks=[
                Track(
                    id="v1",
                    index=0,
                    name="V1",
                    clips=[
                        Clip(id="c1", asset_id="v_rb", start_frame=0, end_frame=30, in_frame=30, out_frame=60),
                        Clip(id="c2", asset_id="v_rb", start_frame=60, end_frame=90, in_frame=0, out_frame=30),
                        Clip(id="c_dis", asset_id="missing_disabled", start_frame=0, end_frame=30, in_frame=0, out_frame=30, disabled=True),
                    ],
                ),
                Track(
                    id="v2",
                    index=1,
                    name="V2",
                    clips=[
                        Clip(id="c_ov", asset_id="v_green", start_frame=15, end_frame=45, in_frame=0, out_frame=30, scale=0.5),
                    ],
                ),
                Track(
                    id="v3",
                    index=2,
                    name="V3",
                    clips=[
                        Clip(id="c_img", asset_id="img_badge", start_frame=60, end_frame=90, in_frame=0, out_frame=30, pos_x=80.0),
                    ],
                ),
            ],
            audio_tracks=[],
        ),
    )

    out_mp4 = tmp_path / "layers.mp4"
    res = render_timeline(project, RenderSettings(format="mp4", output_path=str(out_mp4)))
    assert res.duration_frames == 90

    probe = _run_ffprobe(out_mp4)
    v_stream = next(s for s in probe["streams"] if s["codec_type"] == "video")
    a_stream = next(s for s in probe["streams"] if s["codec_type"] == "audio")
    assert v_stream["width"] == 322
    assert v_stream["height"] == 242
    assert a_stream["codec_name"] == "aac"
    assert float(probe["format"]["duration"]) == pytest.approx(3.0, abs=0.08)

    # t=0.25s: V1 trimmed blue visible at center & corner
    r, g, b = _sample_rgb_pixel(out_mp4, 0.25, 160, 120)
    assert b > 180 and r < 40 and g < 40

    # t=0.75s: V2 green centered (scale=0.5), V1 blue in corner
    r, g, b = _sample_rgb_pixel(out_mp4, 0.75, 160, 120)
    assert g > 100 and r < 40 and b < 40
    rc, gc, bc = _sample_rgb_pixel(out_mp4, 0.75, 20, 120)
    assert bc > 180 and rc < 40 and gc < 40

    # t=1.25s: V1 gap (black in corner), V2 green still in center
    r, g, b = _sample_rgb_pixel(out_mp4, 1.25, 160, 120)
    assert g > 100 and r < 40 and b < 40
    rc, gc, bc = _sample_rgb_pixel(out_mp4, 1.25, 20, 120)
    assert rc < 20 and gc < 20 and bc < 20

    # t=1.75s: pure gap (black everywhere)
    r, g, b = _sample_rgb_pixel(out_mp4, 1.75, 160, 120)
    assert r < 20 and g < 20 and b < 20

    # t=2.50s: V1 red at left/center, white PNG badge at pos_x=+80 (x=240, y=120)
    r, g, b = _sample_rgb_pixel(out_mp4, 2.50, 80, 120)
    assert r > 180 and g < 40 and b < 40
    rw, gw, bw = _sample_rgb_pixel(out_mp4, 2.50, 240, 120)
    assert rw > 200 and gw > 200 and bw > 200


def test_render_audio_volume_mute_solo_silent_fallback_and_no_audio_video(tmp_path: Path) -> None:
    tone = _make_wav_tone(tmp_path / "tone.wav", freq_hz=440, duration_sec=3.0)
    silent_vid = _make_solid_av(tmp_path / "silent_vid.mp4", color="yellow", width=320, height=240, duration_sec=1.0, tone_hz=None)

    # 3 seconds: [0..1s) at 0dB, [1..2s) at -12dB, [2..3s) at -100dB (silenced <= -96dB)
    project = Project(
        name="VolumeTest",
        assets=[
            MediaAsset(id="tone", type="audio", file_path=str(tone), sample_rate=48000, channels=2, duration_frames=90),
            MediaAsset(id="svid", type="video", file_path=str(silent_vid), width=320, height=240, channels=None, duration_frames=30),
            MediaAsset(id="missing_muted", type="audio", file_path=str(tmp_path / "missing.wav"), duration_frames=30),
        ],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=320,
            height=240,
            video_tracks=[],
            audio_tracks=[
                Track(
                    id="a1",
                    index=0,
                    name="A1",
                    volume_db=0.0,
                    clips=[
                        Clip(id="c_0db", asset_id="tone", start_frame=0, end_frame=30, in_frame=0, out_frame=30, volume_db=0.0),
                        Clip(id="c_m12", asset_id="tone", start_frame=30, end_frame=60, in_frame=30, out_frame=60, volume_db=-12.0),
                        Clip(id="c_m100", asset_id="tone", start_frame=60, end_frame=90, in_frame=60, out_frame=90, volume_db=-100.0),
                    ],
                ),
                Track(
                    id="a2_muted",
                    index=1,
                    name="A2",
                    muted=True,
                    clips=[
                        Clip(id="c_muted", asset_id="missing_muted", start_frame=0, end_frame=30, in_frame=0, out_frame=30),
                    ],
                ),
                Track(
                    id="a3_silent_vid",
                    index=2,
                    name="A3",
                    clips=[
                        # Video with no audio stream and channels=None must be gracefully skipped
                        Clip(id="c_svid", asset_id="svid", start_frame=0, end_frame=30, in_frame=0, out_frame=30),
                    ],
                ),
            ],
        ),
    )

    out_wav = tmp_path / "volumes.wav"
    render_timeline(project, RenderSettings(format="wav", output_path=str(out_wav), sample_rate=48000))

    db_0 = _measure_mean_volume_db(out_wav, start_sec=0.1, dur_sec=0.8)
    db_m12 = _measure_mean_volume_db(out_wav, start_sec=1.1, dur_sec=0.8)
    db_m100 = _measure_mean_volume_db(out_wav, start_sec=2.1, dur_sec=0.8)

    assert (db_0 - db_m12) == pytest.approx(12.0, abs=1.0)
    assert db_m100 <= -80.0

    # Solo track test + image-only silent fallback to MP3/WAV
    png = _make_png(tmp_path / "only_img.png", color="cyan", width=320, height=240)
    img_project = Project(
        name="SilentImg",
        assets=[MediaAsset(id="img", type="image", file_path=str(png), width=320, height=240, duration_frames=30)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=320,
            height=240,
            video_tracks=[Track(id="v1", index=0, clips=[Clip(id="ci", asset_id="img", start_frame=0, end_frame=30, in_frame=0, out_frame=30)])],
            audio_tracks=[],
        ),
    )
    silent_mp3 = tmp_path / "silent.mp3"
    render_timeline(img_project, RenderSettings(format="mp3", output_path=str(silent_mp3)))
    p_silent = _run_ffprobe(silent_mp3)
    assert p_silent["streams"][0]["codec_name"] == "mp3"
    assert float(p_silent["format"]["duration"]) == pytest.approx(1.0, abs=0.1)


def test_render_nested_and_multicam_compositions(tmp_path: Path) -> None:
    cam1 = _make_solid_av(tmp_path / "cam1.mp4", color="red", width=320, height=240, duration_sec=1.0, tone_hz=None)
    cam2 = _make_solid_av(tmp_path / "cam2.mp4", color="green", width=320, height=240, duration_sec=1.0, tone_hz=None)
    comp_tone = _make_wav_tone(tmp_path / "comp_tone.wav", freq_hz=520, duration_sec=1.0)

    comp_seq = Sequence(
        id="comp-1",
        name="MulticamComp",
        timebase=30,
        ntsc=False,
        width=320,
        height=240,
        video_tracks=[
            Track(id="cv1", index=0, name="Cam1", clips=[Clip(id="cc1", asset_id="cam1", start_frame=0, end_frame=30, in_frame=0, out_frame=30)]),
            Track(id="cv2", index=1, name="Cam2", clips=[Clip(id="cc2", asset_id="cam2", start_frame=0, end_frame=30, in_frame=0, out_frame=30)]),
        ],
        audio_tracks=[
            Track(id="ca1", index=0, name="Audio1", volume_db=-6.0, clips=[Clip(id="ca_c1", asset_id="comp_tone", start_frame=0, end_frame=30, in_frame=0, out_frame=30)]),
        ],
    )

    project = Project(
        name="CompProject",
        assets=[
            MediaAsset(id="cam1", type="video", file_path=str(cam1), width=320, height=240, duration_frames=30),
            MediaAsset(id="cam2", type="video", file_path=str(cam2), width=320, height=240, duration_frames=30),
            MediaAsset(id="comp_tone", type="audio", file_path=str(comp_tone), sample_rate=48000, channels=2, duration_frames=30),
            MediaAsset(id="comp_asset", type="composition", file_path="comp://comp-1", composition_id="comp-1", width=320, height=240, duration_frames=30),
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
                            id="outer_mc",
                            asset_id="comp_asset",
                            start_frame=0,
                            end_frame=30,
                            in_frame=0,
                            out_frame=30,
                            is_multicam=True,
                            active_camera_track_index=1,
                        )
                    ],
                )
            ],
            audio_tracks=[],
        ),
        compositions=[comp_seq],
    )

    out_mc = tmp_path / "multicam.mp4"
    render_timeline(project, RenderSettings(format="mp4", output_path=str(out_mc)))

    # Active camera index 1 is Cam2 (green), NOT Cam1 (red)
    r, g, b = _sample_rgb_pixel(out_mc, 0.5, 160, 120)
    assert g > 100 and r < 40 and b < 40

    # Audio from comp.audio_tracks must be present with -6 dB track gain applied
    src_db = _measure_mean_volume_db(comp_tone)
    mean_db = _measure_mean_volume_db(out_mc)
    assert mean_db > -40.0
    assert (src_db - mean_db) == pytest.approx(6.0, abs=1.0)

    # Direct sequence_id targeting the composition itself also works
    out_comp_direct = tmp_path / "comp_direct.wav"
    res_direct = render_timeline(
        project,
        RenderSettings(format="wav", output_path=str(out_comp_direct), sequence_id="comp-1"),
    )
    assert res_direct.duration_frames == 30

    # Cyclic composition check
    cyclic_comp = Sequence(
        id="comp-cyc",
        name="Cyclic",
        timebase=30,
        ntsc=False,
        width=320,
        height=240,
        video_tracks=[
            Track(id="cyc_v", index=0, clips=[Clip(id="cyc_c", asset_id="cyc_asset", start_frame=0, end_frame=30, in_frame=0, out_frame=30)])
        ],
    )
    cyclic_project = Project(
        name="Cyclic",
        assets=[MediaAsset(id="cyc_asset", type="composition", file_path="comp://comp-cyc", composition_id="comp-cyc", duration_frames=30)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=320,
            height=240,
            video_tracks=[Track(id="v1", index=0, clips=[Clip(id="c0", asset_id="cyc_asset", start_frame=0, end_frame=30, in_frame=0, out_frame=30)])],
        ),
        compositions=[cyclic_comp],
    )
    with pytest.raises(ValueError, match="cíclica"):
        render_timeline(cyclic_project, RenderSettings(format="mp4", output_path=str(tmp_path / "cyc.mp4")))


def test_render_chunked_stress_over_100_cuts(tmp_path: Path) -> None:
    src = _make_solid_av(tmp_path / "src_stress.mp4", color="blue", width=160, height=120, fps=30, duration_sec=2.0, tone_hz=440)
    num_cuts = 105  # 105 video + 105 audio = 210 inputs >> MAX_INPUTS_PER_PASS (24)
    assert num_cuts * 2 > MAX_INPUTS_PER_PASS

    cut_frames = 3  # 0.1s per cut -> 10.5s total, wait: keep fast with 2 frames each -> 210 frames = 7.0s
    cut_frames = 2
    total_frames = num_cuts * cut_frames  # 210 frames = 7.0s @ 30fps

    v_clips = [
        Clip(
            id=f"vc_{i}",
            asset_id="src",
            start_frame=i * cut_frames,
            end_frame=(i + 1) * cut_frames,
            in_frame=(i % 10) * cut_frames,
            out_frame=(i % 10) * cut_frames + cut_frames,
        )
        for i in range(num_cuts)
    ]
    a_clips = [
        Clip(
            id=f"ac_{i}",
            asset_id="src",
            start_frame=i * cut_frames,
            end_frame=(i + 1) * cut_frames,
            in_frame=(i % 10) * cut_frames,
            out_frame=(i % 10) * cut_frames + cut_frames,
        )
        for i in range(num_cuts)
    ]

    project = Project(
        name="Stress105Cuts",
        assets=[MediaAsset(id="src", type="video", file_path=str(src), width=160, height=120, channels=2, duration_frames=60)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=160,
            height=120,
            video_tracks=[Track(id="v1", index=0, clips=v_clips)],
            audio_tracks=[Track(id="a1", index=0, clips=a_clips)],
        ),
    )

    progress_events: list[RenderProgress] = []
    out_mp4 = tmp_path / "stress_105.mp4"
    res = render_timeline(
        project,
        RenderSettings(format="mp4", output_path=str(out_mp4), video_bitrate_kbps=600),
        progress_callback=progress_events.append,
    )
    assert res.duration_frames == total_frames
    expected_sec = total_frames / 30.0
    assert res.duration_sec == pytest.approx(expected_sec, abs=1e-4)

    probe = _run_ffprobe(out_mp4)
    v_stream = next(s for s in probe["streams"] if s["codec_type"] == "video")
    a_stream = next(s for s in probe["streams"] if s["codec_type"] == "audio")
    v_dur = float(v_stream.get("duration") or probe["format"]["duration"])
    a_dur = float(a_stream.get("duration") or probe["format"]["duration"])
    assert v_dur == pytest.approx(expected_sec, abs=0.08)
    assert a_dur == pytest.approx(expected_sec, abs=0.08)
    assert abs(v_dur - a_dur) < 0.08
    assert progress_events[0].progress == 0.0
    assert progress_events[-1].progress == 1.0
    assert progress_events[-1].status == "completed"


def test_ipc_dispatch_render_and_live_subprocess_progress_and_cancel(tmp_path: Path) -> None:
    wav_src = _make_wav_tone(tmp_path / "ipc_tone.wav", freq_hz=440, duration_sec=2.0)
    vid_src = _make_solid_av(tmp_path / "ipc_vid.mp4", color="red", width=640, height=360, duration_sec=5.0, tone_hz=440)

    # 1) Synchronous dispatch_request validation error & valid render
    small_project = Project(
        name="IpcSync",
        assets=[MediaAsset(id="w1", type="audio", file_path=str(wav_src), sample_rate=48000, channels=2, duration_frames=60)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=320,
            height=240,
            audio_tracks=[Track(id="a1", index=0, clips=[Clip(id="c1", asset_id="w1", start_frame=0, end_frame=60, in_frame=0, out_frame=60)])],
        ),
    )

    out_wav = tmp_path / "sync_ipc.wav"
    resp = dispatch_request(
        json.dumps(
            {
                "id": 10,
                "method": "media.render",
                "params": {
                    "project": small_project.model_dump(),
                    "settings": {"format": "wav", "output_path": str(out_wav)},
                },
            }
        )
    )
    assert resp["id"] == 10
    assert resp["result"]["format"] == "wav"
    assert Path(resp["result"]["output_path"]).is_file()

    bad_seq_resp = dispatch_request(
        json.dumps(
            {
                "id": 11,
                "method": "media.render",
                "params": {
                    "project": small_project.model_dump(),
                    "settings": {"format": "wav", "output_path": str(out_wav), "sequence_id": "non-existent"},
                },
            }
        )
    )
    assert bad_seq_resp["error"]["code"] == -32000

    # 2) Live subprocess: emit render.progress notifications and complete
    env = dict(os.environ)
    env["PYTHONPATH"] = str(BACKEND_SRC)
    env["PYTHONIOENCODING"] = "utf-8"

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
    try:
        assert proc.stdin is not None and proc.stdout is not None
        out_live = tmp_path / "live_out.mp3"
        req = {
            "id": 101,
            "method": "media.render",
            "params": {
                "project": small_project.model_dump(),
                "settings": {"format": "mp3", "output_path": str(out_live), "job_id": "job-live-1"},
            },
        }
        proc.stdin.write(json.dumps(req) + "\n")
        proc.stdin.flush()

        progress_msgs: list[dict] = []
        final_resp: dict | None = None
        while True:
            line = proc.stdout.readline()
            assert line != "", f"EOF inesperado do sidecar: stderr={proc.stderr.read() if proc.stderr else ''}"
            msg = json.loads(line)
            if msg.get("method") == "render.progress":
                progress_msgs.append(msg["params"])
            elif msg.get("id") == 101:
                final_resp = msg
                break

        assert final_resp is not None
        assert "result" in final_resp
        assert final_resp["result"]["job_id"] == "job-live-1"
        assert len(progress_msgs) >= 2
        assert all(0.0 <= p["progress"] <= 1.0 for p in progress_msgs)
        assert progress_msgs[-1]["progress"] == 1.0
        assert out_live.is_file()
    finally:
        if proc.stdin:
            proc.stdin.close()
        proc.wait(timeout=5)

    # 3) Live subprocess: start long MP4 render and cancel via media.render_cancel
    long_project = Project(
        name="LongCancel",
        assets=[MediaAsset(id="v1", type="video", file_path=str(vid_src), width=640, height=360, channels=2, duration_frames=150)],
        sequence=Sequence(
            id="seq-main",
            name="Main",
            timebase=30,
            ntsc=False,
            width=1280,
            height=720,
            video_tracks=[Track(id="v1", index=0, clips=[Clip(id="vc", asset_id="v1", start_frame=0, end_frame=150, in_frame=0, out_frame=150)])],
            audio_tracks=[Track(id="a1", index=0, clips=[Clip(id="ac", asset_id="v1", start_frame=0, end_frame=150, in_frame=0, out_frame=150)])],
        ),
    )

    proc2 = subprocess.Popen(
        [sys.executable, "-u", "-m", "main"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        env=env,
        cwd=str(BACKEND_SRC),
    )
    try:
        assert proc2.stdin is not None and proc2.stdout is not None
        out_cancel = tmp_path / "cancelled.mp4"
        proc2.stdin.write(
            json.dumps(
                {
                    "id": 201,
                    "method": "media.render",
                    "params": {
                        "project": long_project.model_dump(),
                        "settings": {"format": "mp4", "output_path": str(out_cancel), "job_id": "job-cancel-1"},
                    },
                }
            )
            + "\n"
        )
        proc2.stdin.flush()

        # Wait for the initial render.progress notification before sending cancel
        first_line = proc2.stdout.readline()
        first_msg = json.loads(first_line)
        assert first_msg["method"] == "render.progress"
        assert first_msg["params"]["job_id"] == "job-cancel-1"

        time.sleep(0.05)
        proc2.stdin.write(
            json.dumps({"id": 202, "method": "media.render_cancel", "params": {"job_id": "job-cancel-1"}}) + "\n"
        )
        proc2.stdin.flush()

        responses: dict[int, dict] = {}
        while len(responses) < 2:
            line = proc2.stdout.readline()
            assert line != "", "EOF inesperado durante cancelamento"
            msg = json.loads(line)
            if "id" in msg:
                responses[msg["id"]] = msg

        assert responses[202]["result"] == {"cancelled": True, "job_id": "job-cancel-1"}
        assert responses[201]["error"]["code"] == -32000
        assert "cancel" in responses[201]["error"]["message"].lower()
        assert not out_cancel.exists()
    finally:
        if proc2.stdin:
            proc2.stdin.close()
        proc2.wait(timeout=5)
