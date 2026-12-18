"""Testes unitários e de integração para audio_engine (waveforms, silêncio e FFmpeg PCM)."""

from __future__ import annotations

import json
import wave
from pathlib import Path

import numpy as np

from audio_engine import (
    SilenceConfig,
    SpeechSegment,
    compute_waveform_peaks,
    detect_speech_segments,
    extract_pcm_mono,
    segments_to_clips,
)
from main import dispatch_request


def _make_speech_like_signal(duration_sec: float, sample_rate: int = 16000, amp: float = 0.4) -> np.ndarray:
    t = np.linspace(0, duration_sec, int(duration_sec * sample_rate), endpoint=False, dtype=np.float32)
    # Mistura de harmônicos típicos de voz (180Hz + 360Hz + 720Hz) para ZCR realista
    return amp * (0.5 * np.sin(2 * np.pi * 180 * t) + 0.3 * np.sin(2 * np.pi * 360 * t) + 0.2 * np.sin(2 * np.pi * 720 * t)).astype(np.float32)


def test_compute_waveform_peaks() -> None:
    samples = np.array([0.0, 0.5, -0.8, 0.2, 0.1, -0.1], dtype=np.float32)
    wf = compute_waveform_peaks(samples, sample_rate=16000, samples_per_bin=3)
    assert wf.bin_count == 2
    assert wf.mins == [-0.8, -0.1]
    assert wf.maxs == [0.5, 0.2]


def test_detect_speech_segments_removes_middle_silence() -> None:
    sr = 16000
    speech1 = _make_speech_like_signal(1.0, sr)
    silence = np.zeros(int(1.2 * sr), dtype=np.float32)
    speech2 = _make_speech_like_signal(1.0, sr)
    audio = np.concatenate([speech1, silence, speech2])

    cfg = SilenceConfig(
        threshold_db=-35.0,
        min_silence_ms=500,
        min_speech_ms=100,
        padding_before_ms=50,
        padding_after_ms=50,
        use_vad=True,
    )
    segments = detect_speech_segments(audio, sample_rate=sr, config=cfg)
    assert len(segments) == 2
    assert segments[0].start_ms == 0
    assert 950 <= segments[0].end_ms <= 1150
    assert 2100 <= segments[1].start_ms <= 2250
    assert segments[1].end_ms == 3200


def test_segments_to_clips_ripple_and_split_modes() -> None:
    segments = [
        SpeechSegment(start_ms=0, end_ms=1000),
        SpeechSegment(start_ms=2000, end_ms=3500),
    ]

    ripple_clips = segments_to_clips(segments, asset_id="a1", timebase=30, ripple_delete=True)
    assert len(ripple_clips) == 2
    assert (ripple_clips[0].start_frame, ripple_clips[0].end_frame) == (0, 30)
    assert (ripple_clips[1].start_frame, ripple_clips[1].end_frame) == (30, 75)
    assert (ripple_clips[1].in_frame, ripple_clips[1].out_frame) == (60, 105)

    split_clips = segments_to_clips(segments, asset_id="a1", timebase=30, ripple_delete=False)
    assert (split_clips[1].start_frame, split_clips[1].end_frame) == (60, 105)


def test_ffmpeg_pcm_extraction_and_ipc_on_wav_file(tmp_path: Path) -> None:
    sr = 16000
    speech = _make_speech_like_signal(0.6, sr)
    silence = np.zeros(int(0.8 * sr), dtype=np.float32)
    audio = np.concatenate([speech, silence, speech])
    pcm16 = (np.clip(audio, -1.0, 1.0) * 32767).astype(np.int16)

    wav_path = tmp_path / "sample.wav"
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(pcm16.tobytes())

    extracted = extract_pcm_mono(wav_path, sample_rate=sr)
    assert extracted.size > sr * 1.8

    wf_resp = dispatch_request(json.dumps({
        "id": 10,
        "method": "audio.waveform",
        "params": {"file_path": str(wav_path), "samples_per_bin": 512},
    }))
    assert wf_resp["result"]["bin_count"] > 0

    sil_resp = dispatch_request(json.dumps({
        "id": 11,
        "method": "audio.detect_silence",
        "params": {
            "file_path": str(wav_path),
            "asset_id": "wav-1",
            "min_silence_ms": 400,
            "use_vad": True,
            "ripple_delete": True,
        },
    }))
    assert len(sil_resp["result"]["segments"]) == 2
    assert len(sil_resp["result"]["clips"]) == 2
