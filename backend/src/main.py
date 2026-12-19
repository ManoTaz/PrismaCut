"""Ponto de entrada do sidecar Python (IPC JSON-RPC via stdin/stdout)."""

from __future__ import annotations

import json
import sys
import threading
import uuid
from collections.abc import Callable
from typing import Any

from audio_engine import (
    SilenceConfig,
    compute_waveform_peaks,
    detect_speech_segments,
    extract_pcm_mono,
    segments_to_clips,
)
from media_processor import (
    RenderJobControl,
    extract_filmstrip,
    extract_thumbnail,
    generate_proxy,
    probe_media,
    render_timeline,
    terminate_all_subprocesses,
)
from models import Project, RenderProgress, RenderSettings, frames_to_seconds
from xml_exporter import export_premiere_xml

Handler = Callable[[dict[str, Any]], Any]

_stdout_lock = threading.Lock()
_jobs_lock = threading.Lock()
_active_jobs: dict[str, RenderJobControl] = {}
_proxy_jobs: dict[str, _ProxyJobControl] = {}
_proxy_semaphore = threading.Semaphore(1)
_worker_threads: set[threading.Thread] = set()


class _ProxyJobControl:
    def __init__(self, job_id: str) -> None:
        self.job_id = job_id
        self.cancel_event = threading.Event()
        self._proc_lock = threading.Lock()
        self._proc: Any = None

    def attach_process(self, proc: Any) -> None:
        with self._proc_lock:
            self._proc = proc
        if self.cancel_event.is_set() and proc is not None:
            try:
                proc.kill()
            except Exception:  # noqa: BLE001
                pass

    def cancel(self) -> None:
        self.cancel_event.set()
        with self._proc_lock:
            proc = self._proc
        if proc is not None and proc.poll() is None:
            try:
                proc.kill()
            except Exception:  # noqa: BLE001
                pass


def _handle_ping(_params: dict[str, Any]) -> dict[str, str]:
    return {"status": "ok", "version": "0.1.0"}


def _handle_media_probe(params: dict[str, Any]) -> dict[str, Any]:
    asset = probe_media(
        file_path=params["file_path"],
        sequence_timebase=int(params.get("sequence_timebase", 30)),
        sequence_ntsc=bool(params.get("sequence_ntsc", False)),
        asset_id=params.get("asset_id"),
    )
    return asset.model_dump()


def _handle_media_generate_proxy(
    params: dict[str, Any],
    *,
    job_control: _ProxyJobControl | None = None,
) -> dict[str, str]:
    job_id = params.get("job_id")
    raw_dur = params.get("duration_sec")
    duration_sec = float(raw_dur) if raw_dur is not None else None

    def _emit_proxy_progress(pct: float) -> None:
        if isinstance(job_id, str) and job_id:
            _write_json_line(
                {
                    "method": "media.proxy_progress",
                    "params": {"job_id": job_id, "progress": pct},
                }
            )

    proxy_path = generate_proxy(
        input_path=params["file_path"],
        output_dir=params["output_dir"],
        height=int(params.get("height", 480)),
        gop_size=int(params.get("gop_size", 15)),
        overwrite=bool(params.get("overwrite", False)),
        speed_mode=str(params.get("speed_mode", "balanced")),
        use_gpu=bool(params.get("use_gpu", True)),
        duration_sec=duration_sec,
        progress_callback=_emit_proxy_progress if isinstance(job_id, str) and job_id else None,
        cancel_event=job_control.cancel_event if job_control is not None else None,
        on_process_started=job_control.attach_process if job_control is not None else None,
    )
    return {"proxy_path": str(proxy_path)}


def _handle_media_proxy_cancel(params: dict[str, Any]) -> dict[str, Any]:
    job_id = str(params.get("job_id") or "")
    with _jobs_lock:
        target = _proxy_jobs.get(job_id)
    if target is None:
        return {"cancelled": False, "job_id": job_id}
    target.cancel()
    return {"cancelled": True, "job_id": job_id}


def _handle_media_extract_thumbnail(params: dict[str, Any]) -> dict[str, str]:
    thumb_path = extract_thumbnail(
        input_path=params["file_path"],
        output_path=params["output_path"],
        timestamp_sec=float(params.get("timestamp_sec", 0.0)),
        width=int(params.get("width", 320)),
    )
    return {"thumbnail_path": str(thumb_path)}


def _handle_media_extract_filmstrip(params: dict[str, Any]) -> dict[str, Any]:
    frames = extract_filmstrip(
        input_path=params["file_path"],
        output_dir=params["output_dir"],
        duration_sec=float(params.get("duration_sec", 10.0)),
        height=int(params.get("height", 72)),
        interval_sec=float(params.get("interval_sec", 2.0)),
        max_frames=int(params.get("max_frames", 24)),
    )
    return {"frames": frames}


def _handle_audio_waveform(params: dict[str, Any]) -> dict[str, Any]:
    sample_rate = int(params.get("sample_rate", 16000))
    samples_per_bin = int(params.get("samples_per_bin", 256))
    audio_stream_index = int(params.get("audio_stream_index", 0))
    samples = extract_pcm_mono(
        params["file_path"],
        sample_rate=sample_rate,
        audio_stream_index=audio_stream_index,
    )
    waveform = compute_waveform_peaks(
        samples,
        sample_rate=sample_rate,
        samples_per_bin=samples_per_bin,
    )
    return waveform.to_dict()


def _handle_audio_detect_silence(params: dict[str, Any]) -> dict[str, Any]:
    sample_rate = int(params.get("sample_rate", 16000))
    timebase = int(params.get("timebase", 30))
    ntsc = bool(params.get("ntsc", False))
    ripple_delete = bool(params.get("ripple_delete", True))
    audio_stream_index = int(params.get("audio_stream_index", 0))
    samples = extract_pcm_mono(
        params["file_path"],
        sample_rate=sample_rate,
        audio_stream_index=audio_stream_index,
    )

    range_in_frame = params.get("range_in_frame")
    range_out_frame = params.get("range_out_frame")
    offset_frames = 0
    if range_in_frame is not None and range_out_frame is not None:
        in_f = max(0, int(range_in_frame))
        out_f = max(in_f + 1, int(range_out_frame))
        start_sample = max(0, round(frames_to_seconds(in_f, timebase, ntsc) * sample_rate))
        end_sample = min(len(samples), round(frames_to_seconds(out_f, timebase, ntsc) * sample_rate))
        samples = samples[start_sample:end_sample]
        offset_frames = in_f

    cfg = SilenceConfig(
        threshold_db=float(params.get("threshold_db", -40.0)),
        min_silence_ms=int(params.get("min_silence_ms", 500)),
        min_speech_ms=int(params.get("min_speech_ms", 120)),
        padding_before_ms=int(params.get("padding_before_ms", 100)),
        padding_after_ms=int(params.get("padding_after_ms", 150)),
        use_vad=bool(params.get("use_vad", True)),
        vad_threshold=float(params.get("vad_threshold", 0.45)),
        vad_model_path=params.get("vad_model_path"),
    )
    segments = detect_speech_segments(samples, sample_rate=sample_rate, config=cfg)
    clips = segments_to_clips(
        segments=segments,
        asset_id=str(params.get("asset_id", "asset-0")),
        timebase=timebase,
        ntsc=ntsc,
        ripple_delete=ripple_delete,
    )
    if offset_frames > 0:
        clips = [
            c.model_copy(
                update={
                    "in_frame": c.in_frame + offset_frames,
                    "out_frame": c.out_frame + offset_frames,
                    **(
                        {}
                        if ripple_delete
                        else {
                            "start_frame": c.start_frame + offset_frames,
                            "end_frame": c.end_frame + offset_frames,
                        }
                    ),
                }
            )
            for c in clips
        ]
    return {
        "segments": [s.to_dict() for s in segments],
        "clips": [c.model_dump() for c in clips],
    }


def _handle_xml_export_premiere(params: dict[str, Any]) -> dict[str, Any]:
    project = Project.model_validate(params["project"])
    output_path = export_premiere_xml(project, params["output_path"])
    clip_count = sum(
        len(t.clips) for t in (*project.sequence.video_tracks, *project.sequence.audio_tracks)
    )
    return {
        "output_path": str(output_path),
        "clip_count": clip_count,
    }


def _write_json_line(payload: dict[str, Any]) -> None:
    line = json.dumps(payload, ensure_ascii=False) + "\n"
    with _stdout_lock:
        sys.stdout.write(line)
        sys.stdout.flush()


def _emit_render_progress(progress: RenderProgress) -> None:
    _write_json_line(
        {
            "method": "render.progress",
            "params": progress.model_dump(),
        }
    )


def _run_render_with_control(
    params: dict[str, Any],
    *,
    job_control: RenderJobControl,
    progress_callback: Callable[[RenderProgress], None] | None,
) -> dict[str, Any]:
    project = Project.model_validate(params["project"])
    raw_settings = dict(params["settings"]) if isinstance(params.get("settings"), dict) else params["settings"]
    if isinstance(raw_settings, dict) and not raw_settings.get("job_id"):
        raw_settings["job_id"] = job_control.job_id
    settings = RenderSettings.model_validate(raw_settings)
    result = render_timeline(
        project=project,
        settings=settings,
        progress_callback=progress_callback,
        job_control=job_control,
    )
    return result.model_dump()


def _handle_media_render(params: dict[str, Any]) -> dict[str, Any]:
    raw_settings = params.get("settings")
    job_id = (
        str(raw_settings["job_id"])
        if isinstance(raw_settings, dict) and raw_settings.get("job_id")
        else f"render-{uuid.uuid4().hex[:12]}"
    )
    job_control = RenderJobControl(job_id)
    with _jobs_lock:
        _active_jobs[job_id] = job_control
    try:
        return _run_render_with_control(
            params,
            job_control=job_control,
            progress_callback=None,
        )
    finally:
        with _jobs_lock:
            if _active_jobs.get(job_id) is job_control:
                _active_jobs.pop(job_id, None)


def _handle_media_render_cancel(params: dict[str, Any]) -> dict[str, Any]:
    raw_job_id = params.get("job_id")
    job_id = str(raw_job_id) if raw_job_id else None
    target: RenderJobControl | None = None
    resolved_id = job_id or ""

    with _jobs_lock:
        if job_id is not None:
            target = _active_jobs.get(job_id)
        elif len(_active_jobs) == 1:
            resolved_id, target = next(iter(_active_jobs.items()))

    if target is None:
        return {"cancelled": False, "job_id": resolved_id}

    target.cancel()
    return {"cancelled": True, "job_id": resolved_id}


HANDLERS: dict[str, Handler] = {
    "ping": _handle_ping,
    "media.probe": _handle_media_probe,
    "media.generate_proxy": _handle_media_generate_proxy,
    "media.proxy_cancel": _handle_media_proxy_cancel,
    "media.extract_thumbnail": _handle_media_extract_thumbnail,
    "media.extract_filmstrip": _handle_media_extract_filmstrip,
    "media.render": _handle_media_render,
    "media.render_cancel": _handle_media_render_cancel,
    "audio.waveform": _handle_audio_waveform,
    "audio.detect_silence": _handle_audio_detect_silence,
    "xml.export_premiere": _handle_xml_export_premiere,
}


def dispatch_request(raw_line: str) -> dict[str, Any]:
    """Processa uma linha JSON-RPC e retorna o dicionário de resposta."""
    request_id: Any = None
    try:
        payload = json.loads(raw_line)
        request_id = payload.get("id")
        method = payload.get("method")
        params = payload.get("params") or {}

        if not isinstance(method, str) or method not in HANDLERS:
            return {
                "id": request_id,
                "error": {"code": -32601, "message": f"Método desconhecido: {method}"},
            }

        result = HANDLERS[method](params)
        return {"id": request_id, "result": result}
    except Exception as exc:  # noqa: BLE001
        return {
            "id": request_id,
            "error": {"code": -32000, "message": str(exc)},
        }


def _render_worker(
    request_id: Any,
    params: dict[str, Any],
    job_control: RenderJobControl,
) -> None:
    try:
        result = _run_render_with_control(
            params,
            job_control=job_control,
            progress_callback=_emit_render_progress,
        )
        _write_json_line({"id": request_id, "result": result})
    except Exception as exc:  # noqa: BLE001
        _write_json_line(
            {
                "id": request_id,
                "error": {"code": -32000, "message": str(exc)},
            }
        )
    finally:
        with _jobs_lock:
            if _active_jobs.get(job_control.job_id) is job_control:
                _active_jobs.pop(job_control.job_id, None)
            _worker_threads.discard(threading.current_thread())


def _proxy_worker(
    request_id: Any,
    params: dict[str, Any],
    job_control: _ProxyJobControl,
) -> None:
    try:
        with _proxy_semaphore:
            result = _handle_media_generate_proxy(params, job_control=job_control)
        _write_json_line({"id": request_id, "result": result})
    except Exception as exc:  # noqa: BLE001
        _write_json_line(
            {
                "id": request_id,
                "error": {"code": -32000, "message": str(exc)},
            }
        )
    finally:
        with _jobs_lock:
            if _proxy_jobs.get(job_control.job_id) is job_control:
                _proxy_jobs.pop(job_control.job_id, None)
            _worker_threads.discard(threading.current_thread())


def main() -> None:
    """Loop principal JSON-RPC lendo linhas de stdin e respondendo em stdout."""
    try:
        for line in sys.stdin:
            stripped = line.strip()
            if not stripped:
                continue

            try:
                payload = json.loads(stripped)
            except json.JSONDecodeError:
                _write_json_line(dispatch_request(stripped))
                continue

            if isinstance(payload, dict) and payload.get("method") == "media.render":
                request_id = payload.get("id")
                params = dict(payload.get("params") or {})
                raw_settings = params.get("settings")
                if isinstance(raw_settings, dict):
                    settings_copy = dict(raw_settings)
                    job_id = str(settings_copy.get("job_id") or f"render-{uuid.uuid4().hex[:12]}")
                    settings_copy["job_id"] = job_id
                    params["settings"] = settings_copy
                else:
                    job_id = f"render-{uuid.uuid4().hex[:12]}"

                job_control = RenderJobControl(job_id)
                worker = threading.Thread(
                    target=_render_worker,
                    args=(request_id, params, job_control),
                    daemon=True,
                )
                with _jobs_lock:
                    _active_jobs[job_id] = job_control
                    _worker_threads.add(worker)
                worker.start()
                continue

            if isinstance(payload, dict) and payload.get("method") == "media.generate_proxy":
                request_id = payload.get("id")
                params = dict(payload.get("params") or {})
                job_id = str(params.get("job_id") or f"proxy-{uuid.uuid4().hex[:12]}")
                params["job_id"] = job_id
                proxy_control = _ProxyJobControl(job_id)
                worker = threading.Thread(
                    target=_proxy_worker,
                    args=(request_id, params, proxy_control),
                    daemon=True,
                )
                with _jobs_lock:
                    _proxy_jobs[job_id] = proxy_control
                    _worker_threads.add(worker)
                worker.start()
                continue

            response = dispatch_request(stripped)
            _write_json_line(response)
    finally:
        with _jobs_lock:
            active_snapshot = list(_active_jobs.values())
            proxy_snapshot = list(_proxy_jobs.values())
            threads_snapshot = list(_worker_threads)
        for job in active_snapshot:
            job.cancel()
        for pjob in proxy_snapshot:
            pjob.cancel()
        terminate_all_subprocesses()
        for thread in threads_snapshot:
            thread.join(timeout=5.0)


if __name__ == "__main__":
    main()
