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


_gpu_probe_lock = threading.Lock()
_gpu_probe_done = False
_cached_gpu_encoder: str | None = None


def _detect_gpu_encoder(ffmpeg_bin: str) -> str | None:
    """Detecta e valida um encoder H.264 por GPU disponível (com cache por sessão)."""
    global _gpu_probe_done, _cached_gpu_encoder
    with _gpu_probe_lock:
        if _gpu_probe_done:
            return _cached_gpu_encoder
        try:
            res = run_managed([ffmpeg_bin, "-hide_banner", "-encoders"], capture_output=True, text=True, check=False, timeout=5.0)
            out = res.stdout or ""
            candidates = ["h264_nvenc", "h264_qsv", "h264_amf", "h264_videotoolbox"]
            for enc in candidates:
                if enc not in out:
                    continue
                probe = run_managed(
                    [
                        ffmpeg_bin,
                        "-v",
                        "error",
                        "-f",
                        "lavfi",
                        "-i",
                        "color=c=black:s=64x64:d=0.1",
                        "-frames:v",
                        "1",
                        "-c:v",
                        enc,
                        "-f",
                        "null",
                        "-",
                    ],
                    capture_output=True,
                    text=True,
                    check=False,
                    timeout=5.0,
                )
                if probe.returncode == 0:
                    _cached_gpu_encoder = enc
                    break
        except Exception:  # noqa: BLE001
            _cached_gpu_encoder = None
        finally:
            _gpu_probe_done = True
        return _cached_gpu_encoder


def _build_proxy_cmd(
    ffmpeg_bin: str,
    src: Path,
    tmp_path: Path,
    *,
    height: int,
    gop_size: int,
    threads: int,
    gpu_encoder: str | None,
    use_progress: bool,
) -> list[str]:
    cmd: list[str] = [ffmpeg_bin, "-y"]
    if gpu_encoder is not None:
        cmd.extend(["-hwaccel", "auto"])
    else:
        cmd.extend(["-threads", str(threads)])

    cmd.extend([
        "-i",
        str(src),
        "-vf",
        f"scale=-2:'min(ih,{height})'",
        "-pix_fmt",
        "yuv420p",
    ])

    if gpu_encoder == "h264_nvenc":
        cmd.extend(["-c:v", "h264_nvenc", "-preset", "p1", "-tune", "ll", "-rc", "constqp", "-qp", "28"])
    elif gpu_encoder == "h264_qsv":
        cmd.extend(["-c:v", "h264_qsv", "-preset", "veryfast", "-global_quality", "28"])
    elif gpu_encoder == "h264_amf":
        cmd.extend(["-c:v", "h264_amf", "-quality", "speed", "-rc", "cqp", "-qp_i", "28", "-qp_p", "28"])
    elif gpu_encoder == "h264_videotoolbox":
        cmd.extend(["-c:v", "h264_videotoolbox", "-realtime", "true", "-q:v", "55"])
    else:
        cmd.extend(["-c:v", "libx264", "-preset", "ultrafast", "-tune", "fastdecode", "-crf", "28"])

    cmd.extend([
        "-g",
        str(gop_size),
        "-keyint_min",
        str(gop_size),
        "-an",
        "-movflags",
        "+faststart",
    ])
    if use_progress:
        cmd.extend(["-progress", "pipe:1", "-nostats"])
    cmd.append(str(tmp_path))
    return cmd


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
    speed_mode: str = "balanced",
    use_gpu: bool = True,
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
    cpu_count = os.cpu_count() or 4
    if speed_mode == "turbo":
        # Modo Turbo sensato: ~75% dos núcleos (teto 8) para não travar o sistema
        threads = max(2, min(8, (cpu_count * 3) // 4))
    else:
        threads = max(2, min(4, cpu_count // 2))

    gpu_encoder = _detect_gpu_encoder(ffmpeg_bin) if use_gpu else None
    use_progress = (
        (progress_callback is not None and duration_sec is not None and duration_sec > 0.0)
        or cancel_event is not None
    )

    def _run_attempt(enc: str | None) -> None:
        cmd = _build_proxy_cmd(
            ffmpeg_bin,
            src,
            tmp_path,
            height=height,
            gop_size=gop_size,
            threads=threads,
            gpu_encoder=enc,
            use_progress=use_progress,
        )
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

    try:
        if cancel_event is not None and cancel_event.is_set():
            raise ProxyCancelledError("Geração de proxy cancelada.")
        try:
            _run_attempt(gpu_encoder)
        except ProxyCancelledError:
            raise
        except Exception:
            if gpu_encoder is None or (cancel_event is not None and cancel_event.is_set()):
                raise
            tmp_path.unlink(missing_ok=True)
            _run_attempt(None)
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
    max_frames: int = 48,
) -> list[dict[str, object]]:
    """Extrai miniaturas espaçadas para preview na timeline (fast-seek em vídeos longos)."""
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
        if safe_dur > 30.0:
            count = min(max_frames, max(1, int(safe_dur / step)))
            for idx in range(count):
                ts = min(safe_dur - 0.1, idx * step)
                out_frame = dst_dir / f"thumb_{idx + 1:04d}.jpg"
                cmd = [
                    ffmpeg_bin,
                    "-y",
                    "-ss",
                    f"{max(0.0, ts):.3f}",
                    "-i",
                    str(src),
                    "-frames:v",
                    "1",
                    "-vf",
                    f"scale=-2:{height}",
                    "-q:v",
                    "6",
                    str(out_frame),
                ]
                run_managed(cmd, capture_output=True, text=True, check=False)
        else:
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
