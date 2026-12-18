"""Detecção automática de silêncios com limiar dBFS e suporte a VAD (ONNX Runtime)."""

from __future__ import annotations

import uuid
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import onnxruntime as ort

from models import Clip, seconds_to_frames


@dataclass(frozen=True)
class SilenceConfig:
    """Parâmetros configuráveis para corte automático de silêncios."""

    threshold_db: float = -40.0
    min_silence_ms: int = 500
    min_speech_ms: int = 120
    padding_before_ms: int = 100
    padding_after_ms: int = 150
    use_vad: bool = True
    vad_threshold: float = 0.45
    vad_model_path: str | None = None


@dataclass(frozen=True)
class SpeechSegment:
    """Intervalo de fala detectado em milissegundos."""

    start_ms: int
    end_ms: int

    @property
    def duration_ms(self) -> int:
        return self.end_ms - self.start_ms

    def to_dict(self) -> dict[str, int]:
        return {"start_ms": self.start_ms, "end_ms": self.end_ms}


class SileroVadOnnx:
    """Executor Silero VAD via ONNX Runtime (sem dependência de PyTorch)."""

    def __init__(self, model_path: str | Path, sample_rate: int = 16000) -> None:
        self._session = ort.InferenceSession(
            str(model_path),
            providers=["CPUExecutionProvider"],
        )
        self._sample_rate = sample_rate

    def score_frames(self, frames: np.ndarray) -> np.ndarray:
        """Retorna probabilidade de fala [0.0, 1.0] para cada janela (N, 512)."""
        state = np.zeros((2, 1, 128), dtype=np.float32)
        sr = np.array(self._sample_rate, dtype=np.int64)
        probs = np.zeros(len(frames), dtype=np.float32)

        for idx, chunk in enumerate(frames):
            inp = chunk.reshape(1, -1).astype(np.float32)
            out, state = self._session.run(None, {"input": inp, "state": state, "sr": sr})
            probs[idx] = float(out[0, 0])
        return probs


def _adaptive_noise_vad_mask(frames: np.ndarray, db_frames: np.ndarray) -> np.ndarray:
    """Gate adaptativo de fallback quando o arquivo ONNX do Silero VAD não está presente.

    Distingue fala de ruído de fundo estacionário combinando SNR relativo ao piso de ruído
    (percentil 15) com taxa de cruzamento por zero (ZCR) dentro da faixa típica de voz.
    """
    if len(frames) == 0:
        return np.zeros(0, dtype=bool)

    noise_floor_db = float(np.percentile(db_frames, 15))
    snr_ok = db_frames >= (noise_floor_db + 6.0)

    signs = np.signbit(frames)
    zcr = np.mean(signs[:, 1:] != signs[:, :-1], axis=1)
    voice_zcr = (zcr >= 0.01) & (zcr <= 0.45)

    return snr_ok & voice_zcr


def detect_speech_segments(
    samples: np.ndarray,
    sample_rate: int = 16000,
    config: SilenceConfig | None = None,
) -> list[SpeechSegment]:
    """Detecta segmentos de fala removendo trechos silenciosos."""
    cfg = config or SilenceConfig()
    if samples.size == 0:
        return []

    mono = samples if samples.ndim == 1 else samples.mean(axis=1)
    window_size = 512
    total_duration_ms = int(round((mono.size / sample_rate) * 1000))

    remainder = mono.size % window_size
    if remainder != 0:
        mono = np.pad(mono, (0, window_size - remainder), mode="constant", constant_values=0.0)

    frames = mono.reshape(-1, window_size).astype(np.float32)
    rms = np.sqrt(np.mean(frames * frames, axis=1) + 1e-12)
    db_frames = 20.0 * np.log10(np.maximum(rms, 1e-9))

    active = db_frames >= cfg.threshold_db

    if cfg.use_vad:
        if cfg.vad_model_path and Path(cfg.vad_model_path).is_file():
            vad = SileroVadOnnx(cfg.vad_model_path, sample_rate=sample_rate)
            probs = vad.score_frames(frames)
            vad_mask = probs >= cfg.vad_threshold
        else:
            vad_mask = _adaptive_noise_vad_mask(frames, db_frames)
        active = active & vad_mask

    raw_intervals = _mask_to_intervals_ms(active, window_size, sample_rate, total_duration_ms)
    if not raw_intervals:
        return []

    merged = _merge_short_gaps(raw_intervals, cfg.min_silence_ms)
    filtered = [seg for seg in merged if seg.duration_ms >= cfg.min_speech_ms]
    if not filtered:
        return []

    padded = [
        SpeechSegment(
            start_ms=max(0, seg.start_ms - cfg.padding_before_ms),
            end_ms=min(total_duration_ms, seg.end_ms + cfg.padding_after_ms),
        )
        for seg in filtered
    ]
    return _merge_overlapping(padded)


def _mask_to_intervals_ms(
    active: np.ndarray,
    window_size: int,
    sample_rate: int,
    total_duration_ms: int,
) -> list[SpeechSegment]:
    intervals: list[SpeechSegment] = []
    in_speech = False
    start_idx = 0

    for idx, is_active in enumerate(active):
        if is_active and not in_speech:
            in_speech = True
            start_idx = idx
        elif not is_active and in_speech:
            in_speech = False
            start_ms = int(round((start_idx * window_size / sample_rate) * 1000))
            end_ms = min(total_duration_ms, int(round((idx * window_size / sample_rate) * 1000)))
            if end_ms > start_ms:
                intervals.append(SpeechSegment(start_ms=start_ms, end_ms=end_ms))

    if in_speech:
        start_ms = int(round((start_idx * window_size / sample_rate) * 1000))
        if total_duration_ms > start_ms:
            intervals.append(SpeechSegment(start_ms=start_ms, end_ms=total_duration_ms))

    return intervals


def _merge_short_gaps(
    intervals: list[SpeechSegment],
    min_silence_ms: int,
) -> list[SpeechSegment]:
    merged: list[SpeechSegment] = [intervals[0]]
    for current in intervals[1:]:
        prev = merged[-1]
        if (current.start_ms - prev.end_ms) < min_silence_ms:
            merged[-1] = SpeechSegment(start_ms=prev.start_ms, end_ms=current.end_ms)
        else:
            merged.append(current)
    return merged


def _merge_overlapping(intervals: list[SpeechSegment]) -> list[SpeechSegment]:
    merged: list[SpeechSegment] = [intervals[0]]
    for current in intervals[1:]:
        prev = merged[-1]
        if current.start_ms <= prev.end_ms:
            merged[-1] = SpeechSegment(
                start_ms=prev.start_ms,
                end_ms=max(prev.end_ms, current.end_ms),
            )
        else:
            merged.append(current)
    return merged


def segments_to_clips(
    segments: list[SpeechSegment],
    asset_id: str,
    timebase: int = 30,
    ntsc: bool = False,
    ripple_delete: bool = True,
) -> list[Clip]:
    """Converte intervalos de fala em clipes da timeline (Ripple Delete ou Split)."""
    clips: list[Clip] = []
    cursor_frame = 0

    for seg in segments:
        in_frame = seconds_to_frames(seg.start_ms / 1000.0, timebase, ntsc)
        out_frame = seconds_to_frames(seg.end_ms / 1000.0, timebase, ntsc)
        duration = out_frame - in_frame
        if duration <= 0:
            continue

        start_frame = cursor_frame if ripple_delete else in_frame
        end_frame = start_frame + duration

        clips.append(
            Clip(
                id=str(uuid.uuid4()),
                asset_id=asset_id,
                start_frame=start_frame,
                end_frame=end_frame,
                in_frame=in_frame,
                out_frame=out_frame,
            )
        )
        cursor_frame = end_frame

    return clips
