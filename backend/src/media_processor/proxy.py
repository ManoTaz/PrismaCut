"""Geração de proxies de baixa qualidade e thumbnails via FFmpeg."""

from __future__ import annotations

import hashlib
import subprocess
from pathlib import Path

from .ffmpeg_locator import find_binary


def _proxy_filename(input_path: Path, height: int) -> str:
    digest = hashlib.sha1(str(input_path.resolve()).encode("utf-8")).hexdigest()[:12]
    return f"{input_path.stem}_{height}p_{digest}.mp4"


def generate_proxy(
    input_path: str | Path,
    output_dir: str | Path,
    height: int = 480,
    gop_size: int = 15,
    overwrite: bool = False,
) -> Path:
    """Gera um vídeo proxy leve e com GOP curto para scrubbing/aceleração/retrocesso rápidos."""
    src = Path(input_path)
    if not src.is_file():
        raise FileNotFoundError(f"Arquivo de entrada não encontrado: {src}")

    out_dir = Path(output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / _proxy_filename(src, height)

    if out_path.exists() and not overwrite:
        return out_path

    ffmpeg_bin = find_binary("ffmpeg")
    cmd = [
        ffmpeg_bin,
        "-y" if overwrite else "-n",
        "-i",
        str(src),
        "-vf",
        f"scale=-2:{height}",
        "-c:v",
        "libx264",
        "-preset",
        "ultrafast",
        "-tune",
        "fastdecode",
        "-crf",
        "28",
        "-g",
        str(gop_size),
        "-keyint_min",
        str(gop_size),
        "-an",
        "-movflags",
        "+faststart",
        str(out_path),
    ]
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return out_path


def extract_thumbnail(
    input_path: str | Path,
    output_path: str | Path,
    timestamp_sec: float = 0.0,
    width: int = 320,
) -> Path:
    """Extrai um frame em JPEG para exibição no Media Bin ou timeline."""
    src = Path(input_path)
    if not src.is_file():
        raise FileNotFoundError(f"Arquivo de entrada não encontrado: {src}")

    dst = Path(output_path)
    dst.parent.mkdir(parents=True, exist_ok=True)

    ffmpeg_bin = find_binary("ffmpeg")
    cmd = [
        ffmpeg_bin,
        "-y",
        "-ss",
        f"{max(0.0, timestamp_sec):.3f}",
        "-i",
        str(src),
        "-frames:v",
        "1",
        "-vf",
        f"scale={width}:-2",
        str(dst),
    ]
    subprocess.run(cmd, capture_output=True, text=True, check=True)
    return dst


def extract_filmstrip(
    input_path: str | Path,
    output_dir: str | Path,
    duration_sec: float,
    height: int = 72,
    interval_sec: float = 2.0,
    max_frames: int = 24,
) -> list[dict[str, object]]:
    """Extrai miniaturas espaçadas em uma única passada do FFmpeg para preview na timeline."""
    src = Path(input_path)
    if not src.is_file():
        raise FileNotFoundError(f"Arquivo de entrada não encontrado: {src}")

    stat = src.stat()
    key_raw = f"{src.resolve()}:{stat.st_size}:{stat.st_mtime_ns}:{height}:{max_frames}"
    cache_key = hashlib.sha1(key_raw.encode("utf-8")).hexdigest()[:16]
    dst_dir = Path(output_dir) / cache_key
    dst_dir.mkdir(parents=True, exist_ok=True)

    safe_dur = max(0.5, duration_sec)
    step = max(interval_sec, safe_dur / max(1, max_frames))

    existing = sorted(dst_dir.glob("thumb_*.jpg"))
    if not existing:
        ffmpeg_bin = find_binary("ffmpeg")
        pattern = str(dst_dir / "thumb_%04d.jpg")
        cmd = [
            ffmpeg_bin,
            "-y",
            "-i",
            str(src),
            "-vf",
            f"fps=1/{step:.4f},scale=-2:{height}",
            "-q:v",
            "6",
            pattern,
        ]
        subprocess.run(cmd, capture_output=True, text=True, check=True)
        existing = sorted(dst_dir.glob("thumb_*.jpg"))

    return [
        {"time_sec": round(idx * step, 3), "path": str(frame_path)}
        for idx, frame_path in enumerate(existing)
    ]
