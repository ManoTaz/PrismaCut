"""Localização multiplataforma dos binários ffmpeg e ffprobe."""

from __future__ import annotations

import os
import shutil
from pathlib import Path


def find_binary(name: str) -> str:
    """Retorna o caminho completo do binário (ffmpeg/ffprobe) no sistema."""
    found = shutil.which(name)
    if found:
        return found

    exe_name = f"{name}.exe" if os.name == "nt" else name
    candidates: list[Path] = []

    if os.name == "nt":
        local_app_data = os.environ.get("LOCALAPPDATA")
        if local_app_data:
            winget_links = Path(local_app_data) / "Microsoft" / "WinGet" / "Links" / exe_name
            candidates.append(winget_links)
            winget_pkgs = Path(local_app_data) / "Microsoft" / "WinGet" / "Packages"
            if winget_pkgs.exists():
                for match in winget_pkgs.rglob(exe_name):
                    candidates.append(match)
                    break
        candidates.append(Path("C:/ffmpeg/bin") / exe_name)
    else:
        candidates.extend([
            Path("/opt/homebrew/bin") / exe_name,
            Path("/usr/local/bin") / exe_name,
            Path("/usr/bin") / exe_name,
        ])

    for candidate in candidates:
        if candidate.is_file():
            return str(candidate)

    raise FileNotFoundError(
        f"Binário '{name}' não encontrado no PATH nem nos diretórios padrão."
    )
