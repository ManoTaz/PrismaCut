"""Motor de análise de áudio: detecção de silêncios e extração de waveforms."""

from .extractor import extract_pcm_mono, extract_pcm_stereo_or_mono
from .silence_detector import (
    SileroVadOnnx,
    SilenceConfig,
    SpeechSegment,
    detect_speech_segments,
    segments_to_clips,
)
from .waveform import WaveformData, compute_waveform_peaks

__all__ = [
    "SileroVadOnnx",
    "SilenceConfig",
    "SpeechSegment",
    "WaveformData",
    "compute_waveform_peaks",
    "detect_speech_segments",
    "extract_pcm_mono",
    "extract_pcm_stereo_or_mono",
    "segments_to_clips",
]
