"""Inspeção de arquivos de mídia via ffprobe."""

from __future__ import annotations

import json
import subprocess
import uuid
from fractions import Fraction
from pathlib import Path
from typing import Any

from models import MediaAsset, MediaType, seconds_to_frames

from .ffmpeg_locator import find_binary

IMAGE_EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".bmp", ".tiff", ".tif"}
IMAGE_CODECS = {"png", "mjpeg", "webp", "bmp", "tiff", "gif"}


def _parse_fraction(raw: str | None) -> tuple[int, int] | None:
    if not raw or raw in ("0/0", "N/A"):
        return None
    try:
        frac = Fraction(raw)
        if frac <= 0:
            return None
        return frac.numerator, frac.denominator
    except (ValueError, ZeroDivisionError):
        return None


def parse_ffprobe_payload(
    file_path: str,
    payload: dict[str, Any],
    sequence_timebase: int = 30,
    sequence_ntsc: bool = False,
    asset_id: str | None = None,
    default_image_seconds: float = 5.0,
) -> MediaAsset:
    """Converte o JSON retornado pelo ffprobe em um MediaAsset canônico."""
    streams = payload.get("streams", [])
    fmt = payload.get("format", {})

    video_stream = next((s for s in streams if s.get("codec_type") == "video"), None)
    all_audio_streams = [s for s in streams if s.get("codec_type") == "audio"]
    audio_stream = all_audio_streams[0] if all_audio_streams else None

    suffix = Path(file_path).suffix.lower()
    is_image = False
    if video_stream is not None:
        codec_name = str(video_stream.get("codec_name", "")).lower()
        nb_frames = video_stream.get("nb_frames")
        if suffix in IMAGE_EXTENSIONS or (codec_name in IMAGE_CODECS and nb_frames in (None, "1", 1)):
            is_image = True

    if is_image:
        media_type: MediaType = "image"
    elif video_stream is not None:
        media_type = "video"
    elif audio_stream is not None:
        media_type = "audio"
    else:
        raise ValueError(f"Arquivo sem streams de vídeo, áudio ou imagem suportados: {file_path}")

    width = int(video_stream["width"]) if video_stream and video_stream.get("width") else None
    height = int(video_stream["height"]) if video_stream and video_stream.get("height") else None

    fps_num: int | None = None
    fps_den: int | None = None
    if media_type == "video" and video_stream is not None:
        parsed_fps = _parse_fraction(video_stream.get("avg_frame_rate")) or _parse_fraction(
            video_stream.get("r_frame_rate")
        )
        if parsed_fps:
            fps_num, fps_den = parsed_fps

    sample_rate = (
        int(audio_stream["sample_rate"])
        if audio_stream and audio_stream.get("sample_rate")
        else None
    )
    channels = (
        int(audio_stream["channels"])
        if audio_stream and audio_stream.get("channels")
        else None
    )

    if media_type == "image":
        duration_sec = default_image_seconds
    else:
        raw_dur = fmt.get("duration") or (video_stream or audio_stream or {}).get("duration")
        duration_sec = float(raw_dur) if raw_dur is not None else 0.0

    duration_frames = max(1, seconds_to_frames(duration_sec, sequence_timebase, sequence_ntsc))

    return MediaAsset(
        id=asset_id or str(uuid.uuid4()),
        type=media_type,
        file_path=str(file_path),
        width=width,
        height=height,
        fps_num=fps_num,
        fps_den=fps_den,
        sample_rate=sample_rate,
        channels=channels,
        audio_streams=len(all_audio_streams),
        duration_frames=duration_frames,
    )


def probe_media(
    file_path: str | Path,
    sequence_timebase: int = 30,
    sequence_ntsc: bool = False,
    asset_id: str | None = None,
) -> MediaAsset:
    """Executa o ffprobe em um arquivo local e retorna seu MediaAsset."""
    path = Path(file_path)
    if not path.is_file():
        raise FileNotFoundError(f"Arquivo de mídia não encontrado: {path}")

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
    result = subprocess.run(cmd, capture_output=True, text=True, check=True)
    payload = json.loads(result.stdout)
    return parse_ffprobe_payload(
        file_path=str(path),
        payload=payload,
        sequence_timebase=sequence_timebase,
        sequence_ntsc=sequence_ntsc,
        asset_id=asset_id,
    )
