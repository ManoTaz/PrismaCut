"""Geração vetorizada de picos de waveform (min/max) para renderização na UI."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass(frozen=True)
class WaveformData:
    """Picos de waveform normalizados em [-1.0, 1.0]."""

    sample_rate: int
    samples_per_bin: int
    mins: list[float]
    maxs: list[float]

    @property
    def bin_count(self) -> int:
        return len(self.mins)

    def to_dict(self) -> dict:
        return {
            "sample_rate": self.sample_rate,
            "samples_per_bin": self.samples_per_bin,
            "bin_count": self.bin_count,
            "mins": self.mins,
            "maxs": self.maxs,
        }


def compute_waveform_peaks(
    samples: np.ndarray,
    sample_rate: int = 16000,
    samples_per_bin: int = 256,
) -> WaveformData:
    """Calcula pares (min, max) por janela de amostras usando NumPy vetorizado."""
    if samples_per_bin <= 0:
        raise ValueError("samples_per_bin deve ser maior que zero.")

    mono = samples if samples.ndim == 1 else samples.mean(axis=1)
    if mono.size == 0:
        return WaveformData(sample_rate=sample_rate, samples_per_bin=samples_per_bin, mins=[], maxs=[])

    remainder = mono.size % samples_per_bin
    if remainder != 0:
        pad_width = samples_per_bin - remainder
        mono = np.pad(mono, (0, pad_width), mode="constant", constant_values=0.0)

    blocks = mono.reshape(-1, samples_per_bin)
    mins_arr = np.round(blocks.min(axis=1).astype(np.float64), 4)
    maxs_arr = np.round(blocks.max(axis=1).astype(np.float64), 4)

    return WaveformData(
        sample_rate=sample_rate,
        samples_per_bin=samples_per_bin,
        mins=mins_arr.tolist(),
        maxs=maxs_arr.tolist(),
    )
