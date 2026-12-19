"""Gerenciamento seguro de subprocessos FFmpeg para evitar processos órfãos."""

from __future__ import annotations

import atexit
import subprocess
import sys
import threading
from collections.abc import Sequence
from typing import Any

_procs_lock = threading.Lock()
_active_procs: set[subprocess.Popen[Any]] = set()

_CREATE_NO_WINDOW = getattr(subprocess, "CREATE_NO_WINDOW", 0) if sys.platform == "win32" else 0


def terminate_all_subprocesses() -> None:
    """Encerra todos os subprocessos ativos (ex.: FFmpeg) no encerramento do sidecar."""
    with _procs_lock:
        snapshot = list(_active_procs)

    for proc in snapshot:
        if proc.poll() is not None:
            continue
        try:
            proc.terminate()
            proc.wait(timeout=1.5)
        except Exception:  # noqa: BLE001
            try:
                proc.kill()
            except Exception:  # noqa: BLE001
                pass


atexit.register(terminate_all_subprocesses)


def run_managed(
    cmd: Sequence[str],
    *,
    capture_output: bool = True,
    text: bool = False,
    check: bool = True,
    timeout: float | None = None,
) -> subprocess.CompletedProcess[Any]:
    """Executa um subprocesso rastreado, garantindo limpeza em erro, timeout ou saída."""
    stdout_pipe = subprocess.PIPE if capture_output else subprocess.DEVNULL
    stderr_pipe = subprocess.PIPE if capture_output else subprocess.DEVNULL

    kwargs: dict[str, Any] = {
        "stdin": subprocess.DEVNULL,
        "stdout": stdout_pipe,
        "stderr": stderr_pipe,
        "text": text,
    }
    if _CREATE_NO_WINDOW:
        kwargs["creationflags"] = _CREATE_NO_WINDOW

    proc = subprocess.Popen(list(cmd), **kwargs)
    with _procs_lock:
        _active_procs.add(proc)

    try:
        stdout_data, stderr_data = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired as exc:
        proc.kill()
        proc.communicate()
        raise subprocess.TimeoutExpired(
            cmd=list(cmd),
            timeout=timeout or 0,
            output=exc.output,
            stderr=exc.stderr,
        ) from exc
    except BaseException:
        if proc.poll() is None:
            proc.kill()
            proc.communicate()
        raise
    finally:
        with _procs_lock:
            _active_procs.discard(proc)

    if check and proc.returncode != 0:
        raise subprocess.CalledProcessError(
            returncode=proc.returncode,
            cmd=list(cmd),
            output=stdout_data,
            stderr=stderr_data,
        )

    return subprocess.CompletedProcess(
        args=list(cmd),
        returncode=proc.returncode,
        stdout=stdout_data,
        stderr=stderr_data,
    )


def run_managed_with_progress(
    cmd: Sequence[str],
    *,
    line_callback: Any,
    cancel_event: threading.Event | None = None,
    on_process_started: Any = None,
) -> None:
    """Executa subprocesso rastreado lendo stdout linha a linha (ex.: `-progress pipe:1`)."""
    if cancel_event is not None and cancel_event.is_set():
        raise InterruptedError("Operação cancelada.")

    kwargs: dict[str, Any] = {
        "stdin": subprocess.DEVNULL,
        "stdout": subprocess.PIPE,
        "stderr": subprocess.PIPE,
        "text": True,
        "bufsize": 1,
    }
    if _CREATE_NO_WINDOW:
        kwargs["creationflags"] = _CREATE_NO_WINDOW

    proc = subprocess.Popen(list(cmd), **kwargs)
    with _procs_lock:
        _active_procs.add(proc)
    if on_process_started is not None:
        on_process_started(proc)

    stderr_chunks: list[str] = []

    def _drain_stderr() -> None:
        if proc.stderr is not None:
            try:
                stderr_chunks.append(proc.stderr.read())
            except Exception:  # noqa: BLE001
                pass

    stderr_thread = threading.Thread(target=_drain_stderr, daemon=True)
    stderr_thread.start()

    try:
        if proc.stdout is not None:
            for raw_line in proc.stdout:
                if cancel_event is not None and cancel_event.is_set():
                    break
                line_callback(raw_line.strip())
        if cancel_event is not None and cancel_event.is_set():
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
            raise InterruptedError("Operação cancelada.")
        returncode = proc.wait()
        stderr_thread.join(timeout=2.0)
        stderr_data = "".join(stderr_chunks)
    except BaseException:
        if proc.poll() is None:
            proc.kill()
            proc.communicate()
        raise
    finally:
        with _procs_lock:
            _active_procs.discard(proc)

    if returncode != 0:
        raise subprocess.CalledProcessError(
            returncode=returncode,
            cmd=list(cmd),
            output="",
            stderr=stderr_data,
        )
