"""Matemática determinística de frames, timebase e NTSC."""

from __future__ import annotations

import math

NTSC_TIMEBASES = {24, 30, 60}


def effective_fps(timebase: int, ntsc: bool = False) -> float:
    """Retorna a taxa de quadros efetiva considerando a flag NTSC (1000/1001)."""
    if timebase <= 0:
        raise ValueError("timebase deve ser maior que zero.")
    if ntsc and timebase in NTSC_TIMEBASES:
        return timebase * 1000.0 / 1001.0
    return float(timebase)


def seconds_to_frames(seconds: float, timebase: int, ntsc: bool = False) -> int:
    """Converte segundos para frames inteiros de forma determinística."""
    if seconds < 0:
        raise ValueError("seconds não pode ser negativo.")
    fps = effective_fps(timebase, ntsc)
    return int(round(seconds * fps))


def frames_to_seconds(frames: int, timebase: int, ntsc: bool = False) -> float:
    """Converte frames inteiros para segundos."""
    if frames < 0:
        raise ValueError("frames não pode ser negativo.")
    fps = effective_fps(timebase, ntsc)
    return frames / fps


def infer_timebase_and_ntsc(fps_num: int, fps_den: int) -> tuple[int, bool]:
    """Infere (timebase, ntsc) compatível com FCP7 XML a partir de uma fração FPS."""
    if fps_num <= 0 or fps_den <= 0:
        raise ValueError("fps_num e fps_den devem ser positivos.")

    fps = fps_num / fps_den
    candidates = [
        (24, True, 24000 / 1001),
        (24, False, 24.0),
        (25, False, 25.0),
        (30, True, 30000 / 1001),
        (30, False, 30.0),
        (50, False, 50.0),
        (60, True, 60000 / 1001),
        (60, False, 60.0),
    ]
    for tb, is_ntsc, target in candidates:
        if math.isclose(fps, target, abs_tol=0.05):
            return tb, is_ntsc

    return max(1, int(round(fps))), False


def frames_to_timecode(frames: int, timebase: int) -> str:
    """Formata contagem de frames em timecode HH:MM:SS:FF (non-drop-frame)."""
    if frames < 0 or timebase <= 0:
        raise ValueError("frames >= 0 e timebase > 0 são obrigatórios.")
    ff = frames % timebase
    total_seconds = frames // timebase
    ss = total_seconds % 60
    mm = (total_seconds // 60) % 60
    hh = total_seconds // 3600
    return f"{hh:02d}:{mm:02d}:{ss:02d}:{ff:02d}"
