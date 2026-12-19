"""Testes para media_processor e servidor IPC JSON-RPC."""

import json
from pathlib import Path

from main import dispatch_request
from media_processor import find_binary, parse_ffprobe_payload


def test_find_ffmpeg_and_ffprobe() -> None:
    ffmpeg_path = find_binary("ffmpeg")
    ffprobe_path = find_binary("ffprobe")
    assert Path(ffmpeg_path).is_file()
    assert Path(ffprobe_path).is_file()


def test_parse_ffprobe_video_payload() -> None:
    payload = {
        "streams": [
            {
                "codec_type": "video",
                "codec_name": "h264",
                "width": 1920,
                "height": 1080,
                "avg_frame_rate": "30000/1001",
                "nb_frames": "300",
            },
            {
                "codec_type": "audio",
                "codec_name": "aac",
                "sample_rate": "48000",
                "channels": 2,
            },
        ],
        "format": {"duration": "10.01"},
    }
    asset = parse_ffprobe_payload(
        file_path="C:/media/clip.mp4",
        payload=payload,
        sequence_timebase=30,
        sequence_ntsc=True,
        asset_id="asset-1",
    )
    assert asset.id == "asset-1"
    assert asset.type == "video"
    assert asset.width == 1920
    assert asset.height == 1080
    assert asset.fps_num == 30000
    assert asset.fps_den == 1001
    assert asset.sample_rate == 48000
    assert asset.channels == 2
    assert asset.audio_streams == 1
    assert asset.duration_frames == 300


def test_parse_ffprobe_multi_audio_streams_and_xml_trackindex(tmp_path: Path) -> None:
    from models import Clip, MediaAsset, Project, Sequence, Track
    from xml_exporter import export_premiere_xml

    payload = {
        "streams": [
            {"codec_type": "video", "codec_name": "h264", "width": 1920, "height": 1080, "avg_frame_rate": "30/1"},
            {"codec_type": "audio", "codec_name": "aac", "sample_rate": "48000", "channels": 2},
            {"codec_type": "audio", "codec_name": "aac", "sample_rate": "48000", "channels": 2},
            {"codec_type": "audio", "codec_name": "aac", "sample_rate": "48000", "channels": 2},
        ],
        "format": {"duration": "10.0"},
    }
    asset = parse_ffprobe_payload("C:/media/obs_multi.mkv", payload, asset_id="obs-1")
    assert asset.audio_streams == 3

    proj = Project(
        name="MultiAudio",
        assets=[asset],
        sequence=Sequence(
            name="Seq",
            video_tracks=[Track(id="v1", index=0, name="V1")],
            audio_tracks=[
                Track(id="a1", index=0, name="A1"),
                Track(id="a2", index=1, name="A2", clips=[
                    Clip(id="c2", asset_id="obs-1", start_frame=0, end_frame=150, in_frame=0, out_frame=150, audio_stream_index=1)
                ]),
            ],
        ),
    )
    xml_out = tmp_path / "multi.xml"
    export_premiere_xml(proj, xml_out)
    xml_text = xml_out.read_text(encoding="utf-8")
    assert "<trackindex>2</trackindex>" in xml_text


def test_parse_ffprobe_image_payload() -> None:
    payload = {
        "streams": [
            {
                "codec_type": "video",
                "codec_name": "png",
                "width": 1280,
                "height": 720,
            }
        ],
        "format": {},
    }
    asset = parse_ffprobe_payload(
        file_path="C:/media/logo.png",
        payload=payload,
        sequence_timebase=30,
        sequence_ntsc=False,
        asset_id="img-1",
        default_image_seconds=5.0,
    )
    assert asset.type == "image"
    assert asset.duration_frames == 150


def test_ipc_dispatch_ping_and_unknown_method() -> None:
    resp_ok = dispatch_request(json.dumps({"id": 1, "method": "ping", "params": {}}))
    assert resp_ok["id"] == 1
    assert resp_ok["result"]["status"] == "ok"

    resp_err = dispatch_request(json.dumps({"id": 2, "method": "invalid.cmd"}))
    assert resp_err["id"] == 2
    assert resp_err["error"]["code"] == -32601


def test_generate_proxy_atomic_and_replaces_zero_byte_cache(tmp_path: Path, monkeypatch) -> None:
    from media_processor import proxy as proxy_mod

    src = tmp_path / "heavy_clip.mp4"
    src.write_bytes(b"fake-video")
    out_dir = tmp_path / "proxies"
    out_dir.mkdir()

    # Simula um arquivo cacheado corrompido (0 bytes) de uma execução anterior
    cached_name = proxy_mod._proxy_filename(src, 480)
    corrupt_cached = out_dir / cached_name
    corrupt_cached.write_bytes(b"")

    captured_cmds: list[list[str]] = []

    def fake_run_managed(cmd, **_kwargs):
        cmd_list = [str(c) for c in cmd]
        captured_cmds.append(cmd_list)
        tmp_out = Path(cmd_list[-1])
        assert tmp_out.name.startswith(".tmp_")
        tmp_out.write_bytes(b"valid-proxy-data")
        return None

    monkeypatch.setattr(proxy_mod, "find_binary", lambda _name: "ffmpeg")
    monkeypatch.setattr(proxy_mod, "run_managed", fake_run_managed)

    result = proxy_mod.generate_proxy(src, out_dir, height=480, use_gpu=False)
    assert result == corrupt_cached
    assert result.read_bytes() == b"valid-proxy-data"
    assert not (out_dir / f".tmp_{cached_name}").exists()
    assert len(captured_cmds) == 1
    assert "-threads" in captured_cmds[0]
    assert "yuv420p" in captured_cmds[0]


def test_proxy_cancel_handler_signals_active_job() -> None:
    import main as main_mod

    ctrl = main_mod._ProxyJobControl("proxy-test-1")
    with main_mod._jobs_lock:
        main_mod._proxy_jobs["proxy-test-1"] = ctrl

    try:
        resp = dispatch_request(
            json.dumps({"id": 9, "method": "media.proxy_cancel", "params": {"job_id": "proxy-test-1"}})
        )
        assert resp["id"] == 9
        assert resp["result"]["cancelled"] is True
        assert ctrl.cancel_event.is_set()
    finally:
        with main_mod._jobs_lock:
            main_mod._proxy_jobs.pop("proxy-test-1", None)
