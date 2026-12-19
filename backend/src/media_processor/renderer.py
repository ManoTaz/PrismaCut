"""Motor de renderização final da timeline via FFmpeg (MP4, MP3, WAV)."""

from __future__ import annotations

import json
import math
import subprocess
import tempfile
import threading
import time
import uuid
from collections import deque
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

from models import (
    MediaAsset,
    Project,
    RenderProgress,
    RenderResult,
    RenderSettings,
    Sequence,
    Track,
    effective_fps,
    frames_to_seconds,
)
from models.timecode import NTSC_TIMEBASES

from .ffmpeg_locator import find_binary

MAX_INPUTS_PER_PASS = 24


class RenderCancelledError(RuntimeError):
    """Exceção lançada quando a renderização é cancelada pelo usuário ou encerramento."""

    def __init__(self, message: str = "Renderização cancelada pelo usuário.") -> None:
        super().__init__(message)


class RenderJobControl:
    """Controle thread-safe de cancelamento e processo FFmpeg ativo para um job."""

    def __init__(self, job_id: str, cancel_event: threading.Event | None = None) -> None:
        self.job_id = job_id
        self.cancel_event = cancel_event or threading.Event()
        self._lock = threading.Lock()
        self._process: subprocess.Popen[str] | None = None

    def is_cancelled(self) -> bool:
        return self.cancel_event.is_set()

    def set_process(self, proc: subprocess.Popen[str]) -> bool:
        """Associa o Popen ativo. Retorna False se o job já foi cancelado."""
        with self._lock:
            if self.cancel_event.is_set():
                return False
            self._process = proc
            return True

    def clear_process(self, proc: subprocess.Popen[str] | None = None) -> None:
        with self._lock:
            if proc is None or self._process is proc:
                self._process = None

    def cancel(self) -> None:
        """Sinaliza cancelamento e encerra qualquer processo FFmpeg em andamento."""
        self.cancel_event.set()
        with self._lock:
            proc = self._process
        _terminate_process(proc)


def _unlink_with_retry(path: Path, retries: int = 20, delay_sec: float = 0.05) -> None:
    """Remove arquivo parcial com retry para contornar locks transitórios no Windows."""
    for attempt in range(retries):
        if not path.exists():
            return
        try:
            path.unlink()
            return
        except PermissionError:
            if attempt == retries - 1:
                return
            time.sleep(delay_sec)
        except OSError:
            return


def _terminate_process(proc: subprocess.Popen[str] | None) -> None:
    if proc is None:
        return
    try:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=1.5)
            except subprocess.TimeoutExpired:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=1.5)
    except OSError:
        pass


@dataclass(frozen=True)
class _FlatVisualItem:
    file_path: str
    media_type: Literal["video", "image"]
    start_frame: int
    end_frame: int
    in_frame: int
    scale: float
    pos_x: float
    pos_y: float
    rotation_deg: float


@dataclass(frozen=True)
class _FlatAudioItem:
    file_path: str
    media_type: Literal["video", "audio"]
    channels: int | None
    start_frame: int
    end_frame: int
    in_frame: int
    volume_db: float
    audio_stream_index: int = 0


def _even_dim(value: int) -> int:
    return max(2, ((value + 1) // 2) * 2)


def _resolve_fps(settings_fps: float | None, seq: Sequence) -> tuple[str, float]:
    if settings_fps is not None:
        fps_val = float(settings_fps)
        for ntsc_num, approx in ((24000, 24000 / 1001), (30000, 30000 / 1001), (60000, 60000 / 1001)):
            if math.isclose(fps_val, approx, abs_tol=0.01):
                return f"{ntsc_num}/1001", fps_val
        rounded = round(fps_val)
        if abs(fps_val - rounded) < 1e-6:
            return str(int(rounded)), float(int(rounded))
        return f"{fps_val:.6g}", fps_val

    if seq.ntsc and seq.timebase in NTSC_TIMEBASES:
        return f"{seq.timebase * 1000}/1001", effective_fps(seq.timebase, True)
    return str(seq.timebase), float(seq.timebase)


def _resolve_target_sequence(project: Project, sequence_id: str | None) -> Sequence:
    if sequence_id is None or sequence_id == project.sequence.id:
        return project.sequence
    for comp in project.compositions:
        if comp.id == sequence_id:
            return comp
    raise ValueError(f"Sequência '{sequence_id}' não encontrada no projeto.")


def _active_tracks(tracks: list[Track], *, force_index: int | None = None) -> list[Track]:
    if force_index is not None:
        if 0 <= force_index < len(tracks):
            t = tracks[force_index]
            return [] if t.muted else [t]
        return []
    any_solo = any(t.solo for t in tracks)
    return [
        t
        for t in sorted(tracks, key=lambda tr: tr.index)
        if not t.muted and (not any_solo or t.solo)
    ]


def _flatten_composition_video(
    comp_id: str,
    outer_start_frame: int,
    outer_ov_start: int,
    outer_ov_end: int,
    outer_in_frame: int,
    is_multicam: bool,
    active_camera_track_index: int | None,
    outer_scale: float,
    outer_pos_x: float,
    outer_pos_y: float,
    outer_rotation_deg: float,
    assets_by_id: dict[str, MediaAsset],
    comps_by_id: dict[str, Sequence],
    visited_comp_ids: frozenset[str],
    out_visual: list[_FlatVisualItem],
) -> None:
    if comp_id in visited_comp_ids:
        raise ValueError(f"Referência cíclica de composição detectada: '{comp_id}'.")
    comp = comps_by_id.get(comp_id)
    if comp is None:
        raise ValueError(f"Composição '{comp_id}' não encontrada no projeto.")

    next_visited = visited_comp_ids | {comp_id}
    local_start = outer_in_frame + (outer_ov_start - outer_start_frame)
    local_end = outer_in_frame + (outer_ov_end - outer_start_frame)

    forced_idx = active_camera_track_index if is_multicam and active_camera_track_index is not None else None
    tracks = _active_tracks(comp.video_tracks, force_index=forced_idx)

    for track in tracks:
        for clip in sorted(track.clips, key=lambda c: (c.start_frame, c.id)):
            if clip.disabled:
                continue
            c_ov_start = max(local_start, clip.start_frame)
            c_ov_end = min(local_end, clip.end_frame)
            if c_ov_end <= c_ov_start:
                continue

            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise ValueError(f"Asset '{clip.asset_id}' não encontrado no projeto.")

            mapped_start = outer_start_frame + (c_ov_start - outer_in_frame)
            mapped_end = outer_start_frame + (c_ov_end - outer_in_frame)
            mapped_in = clip.in_frame + (c_ov_start - clip.start_frame)

            combined_scale = outer_scale * clip.scale
            combined_pos_x = outer_pos_x + clip.pos_x
            combined_pos_y = outer_pos_y + clip.pos_y
            combined_rot = outer_rotation_deg + clip.rotation_deg

            if asset.type == "composition":
                if not asset.composition_id:
                    raise ValueError(f"Asset de composição '{asset.id}' sem composition_id.")
                _flatten_composition_video(
                    comp_id=asset.composition_id,
                    outer_start_frame=mapped_start,
                    outer_ov_start=mapped_start,
                    outer_ov_end=mapped_end,
                    outer_in_frame=mapped_in,
                    is_multicam=clip.is_multicam,
                    active_camera_track_index=clip.active_camera_track_index,
                    outer_scale=combined_scale,
                    outer_pos_x=combined_pos_x,
                    outer_pos_y=combined_pos_y,
                    outer_rotation_deg=combined_rot,
                    assets_by_id=assets_by_id,
                    comps_by_id=comps_by_id,
                    visited_comp_ids=next_visited,
                    out_visual=out_visual,
                )
            elif asset.type in ("video", "image"):
                out_visual.append(
                    _FlatVisualItem(
                        file_path=asset.file_path,
                        media_type=asset.type,
                        start_frame=mapped_start,
                        end_frame=mapped_end,
                        in_frame=mapped_in,
                        scale=combined_scale,
                        pos_x=combined_pos_x,
                        pos_y=combined_pos_y,
                        rotation_deg=combined_rot,
                    )
                )


def _flatten_composition_audio(
    comp_id: str,
    outer_start_frame: int,
    outer_ov_start: int,
    outer_ov_end: int,
    outer_in_frame: int,
    base_gain_db: float,
    assets_by_id: dict[str, MediaAsset],
    comps_by_id: dict[str, Sequence],
    visited_comp_ids: frozenset[str],
    out_audio: list[_FlatAudioItem],
) -> None:
    if comp_id in visited_comp_ids:
        raise ValueError(f"Referência cíclica de composição detectada: '{comp_id}'.")
    comp = comps_by_id.get(comp_id)
    if comp is None:
        raise ValueError(f"Composição '{comp_id}' não encontrada no projeto.")

    next_visited = visited_comp_ids | {comp_id}
    local_start = outer_in_frame + (outer_ov_start - outer_start_frame)
    local_end = outer_in_frame + (outer_ov_end - outer_start_frame)

    covered_linked_ids: set[str] = set()
    covered_link_groups: set[str] = set()

    for v_track in _active_tracks(comp.video_tracks):
        for clip in sorted(v_track.clips, key=lambda c: (c.start_frame, c.id)):
            if clip.disabled:
                continue
            c_ov_start = max(local_start, clip.start_frame)
            c_ov_end = min(local_end, clip.end_frame)
            if c_ov_end <= c_ov_start:
                continue
            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise ValueError(f"Asset '{clip.asset_id}' não encontrado no projeto.")
            if asset.type == "composition":
                if not asset.composition_id:
                    raise ValueError(f"Asset de composição '{asset.id}' sem composition_id.")
                if clip.linked_clip_id:
                    covered_linked_ids.add(clip.linked_clip_id)
                if clip.link_group_id:
                    covered_link_groups.add(clip.link_group_id)
                mapped_start = outer_start_frame + (c_ov_start - outer_in_frame)
                mapped_end = outer_start_frame + (c_ov_end - outer_in_frame)
                mapped_in = clip.in_frame + (c_ov_start - clip.start_frame)
                _flatten_composition_audio(
                    comp_id=asset.composition_id,
                    outer_start_frame=mapped_start,
                    outer_ov_start=mapped_start,
                    outer_ov_end=mapped_end,
                    outer_in_frame=mapped_in,
                    base_gain_db=base_gain_db + clip.volume_db,
                    assets_by_id=assets_by_id,
                    comps_by_id=comps_by_id,
                    visited_comp_ids=next_visited,
                    out_audio=out_audio,
                )

    for a_track in _active_tracks(comp.audio_tracks):
        for clip in sorted(a_track.clips, key=lambda c: (c.start_frame, c.id)):
            if clip.disabled:
                continue
            c_ov_start = max(local_start, clip.start_frame)
            c_ov_end = min(local_end, clip.end_frame)
            if c_ov_end <= c_ov_start:
                continue
            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise ValueError(f"Asset '{clip.asset_id}' não encontrado no projeto.")
            mapped_start = outer_start_frame + (c_ov_start - outer_in_frame)
            mapped_end = outer_start_frame + (c_ov_end - outer_in_frame)
            mapped_in = clip.in_frame + (c_ov_start - clip.start_frame)
            combined_db = base_gain_db + a_track.volume_db + clip.volume_db
            if asset.type == "composition":
                if clip.id in covered_linked_ids or (
                    clip.link_group_id and clip.link_group_id in covered_link_groups
                ):
                    continue
                if not asset.composition_id:
                    raise ValueError(f"Asset de composição '{asset.id}' sem composition_id.")
                _flatten_composition_audio(
                    comp_id=asset.composition_id,
                    outer_start_frame=mapped_start,
                    outer_ov_start=mapped_start,
                    outer_ov_end=mapped_end,
                    outer_in_frame=mapped_in,
                    base_gain_db=combined_db,
                    assets_by_id=assets_by_id,
                    comps_by_id=comps_by_id,
                    visited_comp_ids=next_visited,
                    out_audio=out_audio,
                )
            elif asset.type in ("video", "audio"):
                out_audio.append(
                    _FlatAudioItem(
                        file_path=asset.file_path,
                        media_type=asset.type,
                        channels=asset.channels,
                        start_frame=mapped_start,
                        end_frame=mapped_end,
                        in_frame=mapped_in,
                        volume_db=combined_db,
                        audio_stream_index=clip.audio_stream_index,
                    )
                )


def _flatten_timeline(
    project: Project,
    seq: Sequence,
    win_start: int,
    win_end: int,
    *,
    include_video: bool,
) -> tuple[list[_FlatVisualItem], list[_FlatAudioItem]]:
    assets_by_id = {asset.id: asset for asset in project.assets}
    comps_by_id = {comp.id: comp for comp in project.compositions}

    visual_items: list[_FlatVisualItem] = []
    audio_items: list[_FlatAudioItem] = []

    covered_linked_ids: set[str] = set()
    covered_link_groups: set[str] = set()

    for v_track in _active_tracks(seq.video_tracks):
        for clip in sorted(v_track.clips, key=lambda c: (c.start_frame, c.id)):
            if clip.disabled:
                continue
            ov_start = max(win_start, clip.start_frame)
            ov_end = min(win_end, clip.end_frame)
            if ov_end <= ov_start:
                continue

            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise ValueError(f"Asset '{clip.asset_id}' não encontrado no projeto.")

            clip_in = clip.in_frame + (ov_start - clip.start_frame)
            if asset.type == "composition":
                if not asset.composition_id:
                    raise ValueError(f"Asset de composição '{asset.id}' sem composition_id.")
                if clip.linked_clip_id:
                    covered_linked_ids.add(clip.linked_clip_id)
                if clip.link_group_id:
                    covered_link_groups.add(clip.link_group_id)

                if include_video:
                    _flatten_composition_video(
                        comp_id=asset.composition_id,
                        outer_start_frame=clip.start_frame,
                        outer_ov_start=ov_start,
                        outer_ov_end=ov_end,
                        outer_in_frame=clip.in_frame,
                        is_multicam=clip.is_multicam,
                        active_camera_track_index=clip.active_camera_track_index,
                        outer_scale=clip.scale,
                        outer_pos_x=clip.pos_x,
                        outer_pos_y=clip.pos_y,
                        outer_rotation_deg=clip.rotation_deg,
                        assets_by_id=assets_by_id,
                        comps_by_id=comps_by_id,
                        visited_comp_ids=frozenset({seq.id}),
                        out_visual=visual_items,
                    )
                _flatten_composition_audio(
                    comp_id=asset.composition_id,
                    outer_start_frame=clip.start_frame,
                    outer_ov_start=ov_start,
                    outer_ov_end=ov_end,
                    outer_in_frame=clip.in_frame,
                    base_gain_db=clip.volume_db,
                    assets_by_id=assets_by_id,
                    comps_by_id=comps_by_id,
                    visited_comp_ids=frozenset({seq.id}),
                    out_audio=audio_items,
                )
            elif include_video and asset.type in ("video", "image"):
                visual_items.append(
                    _FlatVisualItem(
                        file_path=asset.file_path,
                        media_type=asset.type,
                        start_frame=ov_start,
                        end_frame=ov_end,
                        in_frame=clip_in,
                        scale=clip.scale,
                        pos_x=clip.pos_x,
                        pos_y=clip.pos_y,
                        rotation_deg=clip.rotation_deg,
                    )
                )

    for a_track in _active_tracks(seq.audio_tracks):
        for clip in sorted(a_track.clips, key=lambda c: (c.start_frame, c.id)):
            if clip.disabled:
                continue
            ov_start = max(win_start, clip.start_frame)
            ov_end = min(win_end, clip.end_frame)
            if ov_end <= ov_start:
                continue

            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise ValueError(f"Asset '{clip.asset_id}' não encontrado no projeto.")

            clip_in = clip.in_frame + (ov_start - clip.start_frame)
            combined_db = a_track.volume_db + clip.volume_db

            if asset.type == "composition":
                if clip.id in covered_linked_ids or (
                    clip.link_group_id and clip.link_group_id in covered_link_groups
                ):
                    continue
                if not asset.composition_id:
                    raise ValueError(f"Asset de composição '{asset.id}' sem composition_id.")
                _flatten_composition_audio(
                    comp_id=asset.composition_id,
                    outer_start_frame=clip.start_frame,
                    outer_ov_start=ov_start,
                    outer_ov_end=ov_end,
                    outer_in_frame=clip.in_frame,
                    base_gain_db=combined_db,
                    assets_by_id=assets_by_id,
                    comps_by_id=comps_by_id,
                    visited_comp_ids=frozenset({seq.id}),
                    out_audio=audio_items,
                )
            elif asset.type in ("video", "audio"):
                audio_items.append(
                    _FlatAudioItem(
                        file_path=asset.file_path,
                        media_type=asset.type,
                        channels=asset.channels,
                        start_frame=ov_start,
                        end_frame=ov_end,
                        in_frame=clip_in,
                        volume_db=combined_db,
                        audio_stream_index=clip.audio_stream_index,
                    )
                )

    return visual_items, audio_items


def _probe_has_audio(ffprobe_bin: str, file_path: str, cache: dict[str, bool]) -> bool:
    if file_path in cache:
        return cache[file_path]
    cmd = [
        ffprobe_bin,
        "-v",
        "quiet",
        "-select_streams",
        "a",
        "-show_entries",
        "stream=index",
        "-of",
        "json",
        file_path,
    ]
    res = subprocess.run(cmd, check=False, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if res.returncode != 0:
        raise RuntimeError(f"Falha ao inspecionar stream de áudio com ffprobe ({file_path}): {res.stderr}")
    payload = json.loads(res.stdout or "{}")
    has_audio = len(payload.get("streams", [])) > 0
    cache[file_path] = has_audio
    return has_audio


def _validate_and_filter_assets(
    visual_items: list[_FlatVisualItem],
    audio_items: list[_FlatAudioItem],
    ffprobe_bin: str,
) -> list[_FlatAudioItem]:
    checked_paths: set[str] = set()
    for v_item in visual_items:
        if v_item.file_path not in checked_paths:
            if not Path(v_item.file_path).is_file():
                raise FileNotFoundError(f"Arquivo de mídia não encontrado: {v_item.file_path}")
            checked_paths.add(v_item.file_path)

    has_audio_cache: dict[str, bool] = {}
    filtered_audio: list[_FlatAudioItem] = []
    for a_item in audio_items:
        if a_item.channels == 0:
            continue
        if a_item.file_path not in checked_paths:
            if not Path(a_item.file_path).is_file():
                raise FileNotFoundError(f"Arquivo de mídia não encontrado: {a_item.file_path}")
            checked_paths.add(a_item.file_path)
        if (
            a_item.media_type == "video"
            and a_item.channels is None
            and not _probe_has_audio(ffprobe_bin, a_item.file_path, has_audio_cache)
        ):
            continue
        filtered_audio.append(a_item)
    return filtered_audio


def _count_intersecting(
    items: list[_FlatVisualItem] | list[_FlatAudioItem],
    start_f: int,
    end_f: int,
) -> int:
    return sum(1 for it in items if it.end_frame > start_f and it.start_frame < end_f)


def _partition_render_windows(
    win_start: int,
    win_end: int,
    visual_items: list[_FlatVisualItem],
    audio_items: list[_FlatAudioItem],
    max_inputs: int = MAX_INPUTS_PER_PASS,
) -> list[tuple[int, int]]:
    total_inputs = len(visual_items) + len(audio_items)
    if total_inputs <= max_inputs:
        return [(win_start, win_end)]

    boundary_set: set[int] = {win_start, win_end}
    for v_it in visual_items:
        boundary_set.add(max(win_start, min(win_end, v_it.start_frame)))
        boundary_set.add(max(win_start, min(win_end, v_it.end_frame)))
    for a_it in audio_items:
        boundary_set.add(max(win_start, min(win_end, a_it.start_frame)))
        boundary_set.add(max(win_start, min(win_end, a_it.end_frame)))

    bounds = sorted(boundary_set)
    windows: list[tuple[int, int]] = []
    idx = 0
    n = len(bounds)
    while idx < n - 1:
        start_f = bounds[idx]
        best_end_idx = idx + 1
        for cand_idx in range(idx + 1, n):
            end_f = bounds[cand_idx]
            count = _count_intersecting(visual_items, start_f, end_f) + _count_intersecting(
                audio_items, start_f, end_f
            )
            if count <= max_inputs:
                best_end_idx = cand_idx
            else:
                break
        windows.append((start_f, bounds[best_end_idx]))
        idx = best_end_idx
    return windows


def _build_pass_args(
    *,
    pass_start: int,
    pass_end: int,
    seq: Sequence,
    visual_items: list[_FlatVisualItem],
    audio_items: list[_FlatAudioItem],
    include_video: bool,
    fps_expr: str,
    sample_rate: int,
    exact_video_frames: int | None = None,
    exact_audio_samples: int | None = None,
) -> tuple[list[str], str, bool, bool]:
    pass_frames = pass_end - pass_start
    pass_dur_sec = frames_to_seconds(pass_frames, seq.timebase, seq.ntsc)

    input_args: list[str] = []
    filter_parts: list[str] = []
    input_idx = 0

    seq_w = seq.width
    seq_h = seq.height
    even_w = _even_dim(seq_w)
    even_h = _even_dim(seq_h)

    if include_video:
        canvas_dur_sec = pass_dur_sec + 0.05
        filter_parts.append(
            f"color=c=black:s={seq_w}x{seq_h}:r={fps_expr}:d={canvas_dur_sec:.9f},format=rgba[vbase]"
        )
        current_v_label = "vbase"
        overlay_idx = 0

        for v_item in visual_items:
            if v_item.end_frame <= pass_start or v_item.start_frame >= pass_end:
                continue
            ov_start = max(pass_start, v_item.start_frame)
            ov_end = min(pass_end, v_item.end_frame)
            if ov_end <= ov_start:
                continue

            rel_start_sec = frames_to_seconds(ov_start - pass_start, seq.timebase, seq.ntsc)
            rel_end_sec = frames_to_seconds(ov_end - pass_start, seq.timebase, seq.ntsc)
            dur_sec = frames_to_seconds(ov_end - ov_start, seq.timebase, seq.ntsc)
            src_in_sec = frames_to_seconds(
                v_item.in_frame + (ov_start - v_item.start_frame), seq.timebase, seq.ntsc
            )
            padded_dur_sec = dur_sec + 0.05

            if v_item.media_type == "image":
                input_args.extend(
                    ["-framerate", fps_expr, "-loop", "1", "-t", f"{padded_dur_sec:.9f}", "-i", v_item.file_path]
                )
            else:
                input_args.extend(
                    ["-ss", f"{src_in_sec:.9f}", "-t", f"{padded_dur_sec:.9f}", "-i", v_item.file_path]
                )

            chain: list[str] = [
                f"fps={fps_expr}",
                "setsar=1",
                f"scale=w={seq_w}:h={seq_h}:force_original_aspect_ratio=decrease",
                "format=rgba",
            ]
            if abs(v_item.scale - 1.0) > 1e-4:
                s_val = max(0.01, v_item.scale)
                chain.append(f"scale=w=max(2\\,round(iw*{s_val:.6f})):h=max(2\\,round(ih*{s_val:.6f}))")
            if abs(v_item.rotation_deg) > 1e-4:
                rad = f"{v_item.rotation_deg:.6f}*PI/180"
                chain.append(f"rotate={rad}:ow=rotw({rad}):oh=roth({rad}):c=none")
            chain.append(f"setpts=PTS-STARTPTS+round(({rel_start_sec:.9f})/TB)")

            vc_label = f"vc{overlay_idx}"
            vo_label = f"vo{overlay_idx}"
            filter_parts.append(f"[{input_idx}:v]{','.join(chain)}[{vc_label}]")

            en_start = max(0.0, rel_start_sec - 1e-5) if rel_start_sec > 0.0 else 0.0
            en_end = max(en_start + 1e-5, rel_end_sec - 1e-5)
            filter_parts.append(
                f"[{current_v_label}][{vc_label}]overlay="
                f"x=(W-w)/2+({v_item.pos_x:.4f}):y=(H-h)/2+({v_item.pos_y:.4f}):"
                f"eof_action=pass:format=rgb:"
                f"enable='gte(t,{en_start:.9f})*lt(t,{en_end:.9f})'[{vo_label}]"
            )
            current_v_label = vo_label
            overlay_idx += 1
            input_idx += 1

        final_v_chain: list[str] = []
        if exact_video_frames is not None:
            final_v_chain.append(f"trim=end_frame={exact_video_frames}")
            final_v_chain.append("setpts=PTS-STARTPTS")
        else:
            final_v_chain.append(f"trim=duration={pass_dur_sec:.9f}")
            final_v_chain.append("setpts=PTS-STARTPTS")
        if even_w != seq_w or even_h != seq_h:
            final_v_chain.append(f"pad={even_w}:{even_h}:0:0:black")
        final_v_chain.append("format=yuv420p")
        filter_parts.append(f"[{current_v_label}]{','.join(final_v_chain)}[vout]")

    # Audio graph
    audio_dur_sec = (
        (exact_audio_samples / sample_rate) + 0.05
        if exact_audio_samples is not None
        else pass_dur_sec + 0.05
    )
    filter_parts.append(
        f"anullsrc=channel_layout=stereo:sample_rate={sample_rate}:d={audio_dur_sec:.9f}[abase]"
    )

    audio_labels: list[str] = []
    audio_clip_idx = 0
    for a_item in audio_items:
        if a_item.end_frame <= pass_start or a_item.start_frame >= pass_end:
            continue
        ov_start = max(pass_start, a_item.start_frame)
        ov_end = min(pass_end, a_item.end_frame)
        if ov_end <= ov_start:
            continue

        rel_start_sec = frames_to_seconds(ov_start - pass_start, seq.timebase, seq.ntsc)
        dur_sec = frames_to_seconds(ov_end - ov_start, seq.timebase, seq.ntsc)
        src_in_sec = frames_to_seconds(
            a_item.in_frame + (ov_start - a_item.start_frame), seq.timebase, seq.ntsc
        )

        input_args.extend(
            ["-ss", f"{src_in_sec:.9f}", "-t", f"{dur_sec:.9f}", "-i", a_item.file_path]
        )

        a_chain: list[str] = [
            f"aresample={sample_rate}",
            "aformat=sample_fmts=fltp:channel_layouts=stereo",
            f"atrim=0:{dur_sec:.9f}",
            "asetpts=PTS-STARTPTS",
        ]
        total_db = a_item.volume_db
        if (not math.isfinite(total_db) and total_db < 0) or total_db <= -96.0:
            a_chain.append("volume=0")
        elif abs(total_db) > 1e-4:
            a_chain.append(f"volume={total_db:.4f}dB")

        delay_samples = round(rel_start_sec * sample_rate)
        if delay_samples > 0:
            a_chain.append(f"adelay={delay_samples}S:all=1")

        ac_label = f"ac{audio_clip_idx}"
        a_stream_idx = max(0, a_item.audio_stream_index)
        filter_parts.append(f"[{input_idx}:a:{a_stream_idx}]{','.join(a_chain)}[{ac_label}]")
        audio_labels.append(f"[{ac_label}]")
        audio_clip_idx += 1
        input_idx += 1

    audio_trim = (
        f"atrim=end_sample={exact_audio_samples}"
        if exact_audio_samples is not None
        else f"atrim=0:{pass_dur_sec:.9f}"
    )
    if audio_labels:
        inputs_expr = "[abase]" + "".join(audio_labels)
        filter_parts.append(
            f"{inputs_expr}amix=inputs={len(audio_labels) + 1}:duration=first:dropout_transition=0:normalize=0,"
            f"{audio_trim},asetpts=PTS-STARTPTS[aout]"
        )
    else:
        filter_parts.append(f"[abase]{audio_trim},asetpts=PTS-STARTPTS[aout]")

    return input_args, ";\n".join(filter_parts), include_video, True


def _run_ffmpeg_with_progress(
    cmd: list[str],
    *,
    job_id: str,
    pass_duration_sec: float,
    total_duration_sec: float,
    progress_offset: float,
    progress_span: float,
    progress_callback: Callable[[RenderProgress], None] | None,
    job_control: RenderJobControl | None,
    cancel_event: threading.Event | None,
    last_emit_state: dict[str, float],
) -> None:
    if (cancel_event is not None and cancel_event.is_set()) or (
        job_control is not None and job_control.is_cancelled()
    ):
        raise RenderCancelledError()

    proc = subprocess.Popen(
        cmd,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
    )

    if job_control is not None and not job_control.set_process(proc):
        _terminate_process(proc)
        raise RenderCancelledError()

    stderr_lines: deque[str] = deque(maxlen=200)

    def _drain_stderr() -> None:
        assert proc.stderr is not None
        try:
            for line in proc.stderr:
                stderr_lines.append(line.rstrip("\r\n"))
        except OSError:
            pass

    stderr_thread = threading.Thread(target=_drain_stderr, daemon=True)
    stderr_thread.start()

    try:
        assert proc.stdout is not None
        for raw_line in proc.stdout:
            if (cancel_event is not None and cancel_event.is_set()) or (
                job_control is not None and job_control.is_cancelled()
            ):
                _terminate_process(proc)
                raise RenderCancelledError()

            line = raw_line.strip()
            if "=" not in line:
                continue
            key, val = line.split("=", 1)
            if key in ("out_time_us", "out_time_ms"):
                if val in ("", "N/A"):
                    continue
                try:
                    us = int(val)
                except ValueError:
                    continue
                if us < 0:
                    continue
                local_sec = us / 1_000_000.0
                if pass_duration_sec > 0.0:
                    local_frac = min(1.0, max(0.0, local_sec / pass_duration_sec))
                else:
                    local_frac = 1.0
                overall = min(1.0, max(0.0, progress_offset + progress_span * local_frac))
                now = time.monotonic()
                if progress_callback is not None and (
                    overall - last_emit_state["progress"] >= 0.01
                    or now - last_emit_state["time"] >= 0.2
                ):
                    last_emit_state["progress"] = overall
                    last_emit_state["time"] = now
                    progress_callback(
                        RenderProgress(
                            job_id=job_id,
                            progress=overall,
                            current_time_sec=min(total_duration_sec, overall * total_duration_sec),
                            total_time_sec=total_duration_sec,
                            status="rendering",
                        )
                    )

        returncode = proc.wait()
    finally:
        _terminate_process(proc)
        if job_control is not None:
            job_control.clear_process(proc)
        if proc.stdout is not None:
            try:
                proc.stdout.close()
            except OSError:
                pass
        stderr_thread.join(timeout=2.0)
        if proc.stderr is not None:
            try:
                proc.stderr.close()
            except OSError:
                pass

    if (cancel_event is not None and cancel_event.is_set()) or (
        job_control is not None and job_control.is_cancelled()
    ):
        raise RenderCancelledError()

    if returncode != 0:
        tail = "\n".join(stderr_lines)
        raise RuntimeError(f"FFmpeg falhou (código {returncode}):\n{tail}")


def _final_encode_args(
    settings: RenderSettings,
    *,
    fps_expr: str,
    video_bitrate_kbps: int,
    audio_bitrate_kbps: int,
) -> list[str]:
    if settings.format == "mp4":
        return [
            "-c:v",
            "libx264",
            "-pix_fmt",
            "yuv420p",
            "-preset",
            "medium",
            "-b:v",
            f"{video_bitrate_kbps}k",
            "-fps_mode",
            "cfr",
            "-r",
            fps_expr,
            "-c:a",
            "aac",
            "-b:a",
            f"{audio_bitrate_kbps}k",
            "-ar",
            str(settings.sample_rate),
            "-ac",
            "2",
            "-movflags",
            "+faststart",
            "-f",
            "mp4",
        ]
    if settings.format == "mp3":
        return [
            "-vn",
            "-c:a",
            "libmp3lame",
            "-b:a",
            f"{audio_bitrate_kbps}k",
            "-ar",
            str(settings.sample_rate),
            "-ac",
            "2",
            "-f",
            "mp3",
        ]
    return [
        "-vn",
        "-c:a",
        "pcm_s16le",
        "-ar",
        str(settings.sample_rate),
        "-ac",
        "2",
        "-f",
        "wav",
    ]


def render_timeline(
    project: Project,
    settings: RenderSettings,
    progress_callback: Callable[[RenderProgress], None] | None = None,
    cancel_event: threading.Event | None = None,
    job_control: RenderJobControl | None = None,
) -> RenderResult:
    """Renderiza a timeline (ou trecho selecionado) para MP4, MP3 ou WAV via FFmpeg."""
    effective_job_id = settings.job_id or (job_control.job_id if job_control else f"render-{uuid.uuid4().hex[:12]}")
    if job_control is None and cancel_event is not None:
        job_control = RenderJobControl(effective_job_id, cancel_event=cancel_event)

    target_seq = _resolve_target_sequence(project, settings.sequence_id)
    if settings.range_mode == "entire":
        win_start = 0
        win_end = target_seq.duration_frames
    else:
        assert settings.range_in_frame is not None and settings.range_out_frame is not None
        win_start = settings.range_in_frame
        win_end = settings.range_out_frame

    if win_end <= win_start:
        raise ValueError("A timeline está vazia ou o intervalo selecionado tem duração zero.")

    render_frames = win_end - win_start
    total_duration_sec = frames_to_seconds(render_frames, target_seq.timebase, target_seq.ntsc)
    include_video = settings.format == "mp4"
    fps_expr, effective_output_fps = _resolve_fps(settings.fps, target_seq)

    video_bitrate_kbps = settings.video_bitrate_kbps if settings.video_bitrate_kbps is not None else 8000
    audio_bitrate_kbps = settings.audio_bitrate_kbps if settings.audio_bitrate_kbps is not None else 192

    visual_items, raw_audio_items = _flatten_timeline(
        project,
        target_seq,
        win_start,
        win_end,
        include_video=include_video,
    )

    ffmpeg_bin = find_binary("ffmpeg")
    ffprobe_bin = find_binary("ffprobe")
    audio_items = _validate_and_filter_assets(visual_items, raw_audio_items, ffprobe_bin)

    out_path = Path(settings.output_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)

    windows = _partition_render_windows(
        win_start,
        win_end,
        visual_items if include_video else [],
        audio_items,
        max_inputs=MAX_INPUTS_PER_PASS,
    )

    last_emit_state: dict[str, float] = {"progress": -1.0, "time": 0.0}
    if progress_callback is not None:
        last_emit_state["progress"] = 0.0
        last_emit_state["time"] = time.monotonic()
        progress_callback(
            RenderProgress(
                job_id=effective_job_id,
                progress=0.0,
                current_time_sec=0.0,
                total_time_sec=total_duration_sec,
                status="rendering",
            )
        )

    try:
        with tempfile.TemporaryDirectory(prefix="edc_render_") as tmp_dir_str:
            tmp_dir = Path(tmp_dir_str)
            encode_args = _final_encode_args(
                settings,
                fps_expr=fps_expr,
                video_bitrate_kbps=video_bitrate_kbps,
                audio_bitrate_kbps=audio_bitrate_kbps,
            )

            if len(windows) == 1:
                single_v_frames = (
                    max(1, round(total_duration_sec * effective_output_fps))
                    if include_video
                    else None
                )
                single_a_samples = max(1, round(total_duration_sec * settings.sample_rate))
                input_args, filter_script, has_v, _ = _build_pass_args(
                    pass_start=win_start,
                    pass_end=win_end,
                    seq=target_seq,
                    visual_items=visual_items,
                    audio_items=audio_items,
                    include_video=include_video,
                    fps_expr=fps_expr,
                    sample_rate=settings.sample_rate,
                    exact_video_frames=single_v_frames,
                    exact_audio_samples=single_a_samples,
                )
                filter_path = tmp_dir / "filter_complex.txt"
                filter_path.write_text(filter_script, encoding="utf-8")

                map_args = ["-map", "[vout]", "-map", "[aout]"] if has_v else ["-map", "[aout]"]
                cmd = [
                    ffmpeg_bin,
                    "-y",
                    *input_args,
                    "-/filter_complex",
                    str(filter_path),
                    *map_args,
                    *encode_args,
                    "-progress",
                    "pipe:1",
                    "-nostats",
                    str(out_path),
                ]
                _run_ffmpeg_with_progress(
                    cmd,
                    job_id=effective_job_id,
                    pass_duration_sec=total_duration_sec,
                    total_duration_sec=total_duration_sec,
                    progress_offset=0.0,
                    progress_span=1.0,
                    progress_callback=progress_callback,
                    job_control=job_control,
                    cancel_event=cancel_event,
                    last_emit_state=last_emit_state,
                )
            else:
                chunk_paths: list[Path] = []
                chunks_total_span = 0.85
                prev_v_frames = 0
                prev_a_samples = 0

                for idx, (w_start, w_end) in enumerate(windows):
                    cum_end_sec = frames_to_seconds(
                        w_end - win_start, target_seq.timebase, target_seq.ntsc
                    )
                    target_a_samples = round(cum_end_sec * settings.sample_rate)
                    chunk_a_samples = max(1, target_a_samples - prev_a_samples)
                    prev_a_samples += chunk_a_samples

                    chunk_v_frames: int | None = None
                    if include_video:
                        target_v_frames = round(cum_end_sec * effective_output_fps)
                        chunk_v_frames = max(1, target_v_frames - prev_v_frames)
                        prev_v_frames += chunk_v_frames

                    input_args, filter_script, has_v, _ = _build_pass_args(
                        pass_start=w_start,
                        pass_end=w_end,
                        seq=target_seq,
                        visual_items=visual_items,
                        audio_items=audio_items,
                        include_video=include_video,
                        fps_expr=fps_expr,
                        sample_rate=settings.sample_rate,
                        exact_video_frames=chunk_v_frames,
                        exact_audio_samples=chunk_a_samples,
                    )
                    filter_path = tmp_dir / f"filter_chunk_{idx:04d}.txt"
                    filter_path.write_text(filter_script, encoding="utf-8")

                    if include_video:
                        chunk_path = tmp_dir / f"chunk_{idx:04d}.mkv"
                        chunk_encode = [
                            "-map",
                            "[vout]",
                            "-map",
                            "[aout]",
                            "-c:v",
                            "libx264",
                            "-preset",
                            "ultrafast",
                            "-crf",
                            "10",
                            "-pix_fmt",
                            "yuv420p",
                            "-fps_mode",
                            "cfr",
                            "-r",
                            fps_expr,
                            "-c:a",
                            "pcm_s16le",
                            "-ar",
                            str(settings.sample_rate),
                            "-ac",
                            "2",
                        ]
                    else:
                        chunk_path = tmp_dir / f"chunk_{idx:04d}.wav"
                        chunk_encode = [
                            "-map",
                            "[aout]",
                            "-vn",
                            "-c:a",
                            "pcm_s16le",
                            "-ar",
                            str(settings.sample_rate),
                            "-ac",
                            "2",
                            "-f",
                            "wav",
                        ]

                    chunk_span = chunks_total_span * ((w_end - w_start) / render_frames)
                    chunk_offset = chunks_total_span * ((w_start - win_start) / render_frames)

                    cmd = [
                        ffmpeg_bin,
                        "-y",
                        *input_args,
                        "-/filter_complex",
                        str(filter_path),
                        *chunk_encode,
                        "-progress",
                        "pipe:1",
                        "-nostats",
                        str(chunk_path),
                    ]
                    chunk_dur_sec = frames_to_seconds(
                        w_end - w_start, target_seq.timebase, target_seq.ntsc
                    )
                    _run_ffmpeg_with_progress(
                        cmd,
                        job_id=effective_job_id,
                        pass_duration_sec=chunk_dur_sec,
                        total_duration_sec=total_duration_sec,
                        progress_offset=chunk_offset,
                        progress_span=chunk_span,
                        progress_callback=progress_callback,
                        job_control=job_control,
                        cancel_event=cancel_event,
                        last_emit_state=last_emit_state,
                    )
                    chunk_paths.append(chunk_path)

                concat_path = tmp_dir / "concat.txt"
                concat_lines = [
                    f"file '{p.as_posix().replace(chr(39), chr(39) + chr(92) + chr(39) + chr(39))}'"
                    for p in chunk_paths
                ]
                concat_path.write_text("\n".join(concat_lines) + "\n", encoding="utf-8")

                concat_cmd = [
                    ffmpeg_bin,
                    "-y",
                    "-f",
                    "concat",
                    "-safe",
                    "0",
                    "-i",
                    str(concat_path),
                    *encode_args,
                    "-progress",
                    "pipe:1",
                    "-nostats",
                    str(out_path),
                ]
                _run_ffmpeg_with_progress(
                    concat_cmd,
                    job_id=effective_job_id,
                    pass_duration_sec=total_duration_sec,
                    total_duration_sec=total_duration_sec,
                    progress_offset=chunks_total_span,
                    progress_span=1.0 - chunks_total_span,
                    progress_callback=progress_callback,
                    job_control=job_control,
                    cancel_event=cancel_event,
                    last_emit_state=last_emit_state,
                )
    except Exception:
        _unlink_with_retry(out_path)
        raise

    if progress_callback is not None:
        progress_callback(
            RenderProgress(
                job_id=effective_job_id,
                progress=1.0,
                current_time_sec=total_duration_sec,
                total_time_sec=total_duration_sec,
                status="completed",
            )
        )

    return RenderResult(
        job_id=effective_job_id,
        output_path=str(out_path),
        format=settings.format,
        duration_sec=total_duration_sec,
        duration_frames=render_frames,
        video_bitrate_kbps=video_bitrate_kbps if settings.format == "mp4" else None,
        audio_bitrate_kbps=audio_bitrate_kbps if settings.format in ("mp4", "mp3") else None,
        fps=effective_output_fps if settings.format == "mp4" else None,
    )
