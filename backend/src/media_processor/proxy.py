"""Geração de proxies de baixa qualidade e thumbnails via FFmpeg."""

from __future__ import annotations

import hashlib
import os
import threading
from collections.abc import Callable
from pathlib import Path
from typing import Any

from .ffmpeg_locator import find_binary
from .process_guard import run_managed, run_managed_with_progress


class ProxyCancelledError(RuntimeError):
    """Erro lançado quando a geração de proxy é cancelada pelo usuário."""


def _proxy_filename(input_path: Path, height: int) -> str:
    digest = hashlib.sha1(str(input_path.resolve()).encode("utf-8")).hexdigest()[:12]
    return f"{input_path.stem}_{height}p_{digest}.mp4"


def generate_proxy(
    input_path: str | Path,
    output_dir: str | Path,
    height: int = 480,
    gop_size: int = 15,
    overwrite: bool = False,
    duration_sec: float | None = None,
    progress_callback: Callable[[float], None] | None = None,
    cancel_event: threading.Event | None = None,
    on_process_started: Callable[[Any], None] | None = None,
) -> Path:
    """Gera um vídeo proxy leve e com GOP curto para scrubbing/aceleração/retrocesso rápidos."""
    src = Path(input_path)
    if not src.is_file():
        raise FileNotFoundError(f"Arquivo de entrada não encontrado: {src}")

    out_dir = Path(output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / _proxy_filename(src, height)

    if out_path.exists() and not overwrite and out_path.stat().st_size > 0:
        return out_path

    tmp_path = out_dir / f".tmp_{out_path.name}"
    tmp_path.unlink(missing_ok=True)

    ffmpeg_bin = find_binary("ffmpeg")
    threads = max(2, min(4, (os.cpu_count() or 4) // 2))
    cmd = [
        ffmpeg_bin,
        "-y",
        "-threads",
        str(threads),
        "-i",
        str(src),
        "-vf",
        f"scale=-2:'min(ih,{height})'",
        "-pix_fmt",
        "yuv420p",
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
    ]
    use_progress = (
        (progress_callback is not None and duration_sec is not None and duration_sec > 0.0)
        or cancel_event is not None
    )
    if use_progress:
        cmd.extend(["-progress", "pipe:1", "-nostats"])
    cmd.append(str(tmp_path))

    try:
        if cancel_event is not None and cancel_event.is_set():
            raise ProxyCancelledError("Geração de proxy cancelada.")
        if use_progress:
            last_pct = -0.02

            def _on_line(line: str) -> None:
                nonlocal last_pct
                if progress_callback is None or duration_sec is None or duration_sec <= 0.0:
                    return
                if line.startswith("out_time_us=") or line.startswith("out_time_ms="):
                    raw_val = line.split("=", 1)[1].strip()
                    if raw_val.isdigit():
                        pct = min(0.99, max(0.0, (int(raw_val) / 1_000_000.0) / duration_sec))
                        if pct - last_pct >= 0.02:
                            last_pct = pct
                            progress_callback(pct)

            try:
                run_managed_with_progress(
                    cmd,
                    line_callback=_on_line,
                    cancel_event=cancel_event,
                    on_process_started=on_process_started,
                )
            except InterruptedError as exc:
                raise ProxyCancelledError("Geração de proxy cancelada.") from exc
            if progress_callback is not None and duration_sec is not None and duration_sec > 0.0:
                progress_callback(1.0)
        else:
            run_managed(cmd, capture_output=True, text=True, check=True)
        tmp_path.replace(out_path)
    except Exception:
        tmp_path.unlink(missing_ok=True)
        raise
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
    run_managed(cmd, capture_output=True, text=True, check=True)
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
        run_managed(cmd, capture_output=True, text=True, check=True)
        existing = sorted(dst_dir.glob("thumb_*.jpg"))

    return [
        {"time_sec": round(idx * step, 3), "path": str(frame_path)}
        for idx, frame_path in enumerate(existing)
    ]
