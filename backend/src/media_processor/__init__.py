"""Processamento audiovisual via FFmpeg/FFprobe: metadados e proxies de preview."""

from .ffmpeg_locator import find_binary
from .probe import parse_ffprobe_payload, probe_media
from .process_guard import run_managed, terminate_all_subprocesses
from .proxy import extract_filmstrip, extract_thumbnail, generate_proxy
from .renderer import (
    MAX_INPUTS_PER_PASS,
    RenderCancelledError,
    RenderJobControl,
    render_timeline,
)

__all__ = [
    "MAX_INPUTS_PER_PASS",
    "RenderCancelledError",
    "RenderJobControl",
    "extract_filmstrip",
    "extract_thumbnail",
    "find_binary",
    "generate_proxy",
    "parse_ffprobe_payload",
    "probe_media",
    "render_timeline",
    "run_managed",
    "terminate_all_subprocesses",
]
