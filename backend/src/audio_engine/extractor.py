"""Extração rápida de áudio PCM bruto via FFmpeg pipe para NumPy."""

from __future__ import annotations

from pathlib import Path

import numpy as np

from media_processor import find_binary, run_managed


def extract_pcm_mono(
    file_path: str | Path,
    sample_rate: int = 16000,
    audio_stream_index: int = 0,
) -> np.ndarray:
    """Extrai o áudio de um arquivo de mídia como array float32 mono [-1.0, 1.0]."""
    path = Path(file_path)
    if not path.is_file():
        raise FileNotFoundError(f"Arquivo de mídia não encontrado: {path}")

    ffmpeg_bin = find_binary("ffmpeg")
    stream_idx = max(0, int(audio_stream_index))
    cmd = [
        ffmpeg_bin,
        "-v",
        "error",
        "-i",
        str(path),
        "-map",
        f"0:a:{stream_idx}?",
        "-vn",
        "-ac",
        "1",
        "-ar",
        str(sample_rate),
        "-f",
        "f32le",
        "pipe:1",
    ]
    result = run_managed(cmd, capture_output=True, check=True)
    if not result.stdout:
        return np.zeros(0, dtype=np.float32)
    return np.frombuffer(result.stdout, dtype=np.float32).copy()


def extract_pcm_stereo_or_mono(
    file_path: str | Path,
    sample_rate: int = 48000,
    channels: int = 2,
    audio_stream_index: int = 0,
) -> np.ndarray:
    """Extrai áudio PCM float32 com shape (num_samples, channels) para waveforms."""
    path = Path(file_path)
    if not path.is_file():
        raise FileNotFoundError(f"Arquivo de mídia não encontrado: {path}")

    ffmpeg_bin = find_binary("ffmpeg")
    stream_idx = max(0, int(audio_stream_index))
    cmd = [
        ffmpeg_bin,
        "-v",
        "error",
        "-i",
        str(path),
        "-map",
        f"0:a:{stream_idx}?",
        "-vn",
        "-ac",
        str(channels),
        "-ar",
        str(sample_rate),
        "-f",
        "f32le",
        "pipe:1",
    ]
    result = run_managed(cmd, capture_output=True, check=True)
    if not result.stdout:
        return np.zeros((0, channels), dtype=np.float32)
    flat = np.frombuffer(result.stdout, dtype=np.float32).copy()
    usable = (len(flat) // channels) * channels
    return flat[:usable].reshape(-1, channels)
