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
    assert asset.duration_frames == 300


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
