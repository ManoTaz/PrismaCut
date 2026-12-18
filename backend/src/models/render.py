"""Modelos canônicos de renderização/exportação final espelhando shared/schemas/render.schema.json."""

from __future__ import annotations

import math
from typing import Literal

from pydantic import BaseModel, Field, model_validator

RenderFormat = Literal["mp4", "mp3", "wav"]
RenderRangeMode = Literal["entire", "range"]


class RenderSettings(BaseModel):
    """Parâmetros de renderização/exportação final da timeline."""

    format: RenderFormat
    output_path: str = Field(min_length=1)
    range_mode: RenderRangeMode = "entire"
    range_in_frame: int | None = Field(default=None, ge=0)
    range_out_frame: int | None = Field(default=None, ge=1)
    video_bitrate_kbps: int | None = Field(default=8000, ge=200, le=100000)
    audio_bitrate_kbps: int | None = Field(default=192, ge=32, le=512)
    fps: float | None = Field(default=None, gt=0.0, le=240.0)
    sample_rate: Literal[44100, 48000] = 48000
    sequence_id: str | None = None
    job_id: str | None = None

    @model_validator(mode="after")
    def validate_render_settings(self) -> RenderSettings:
        if not self.output_path.strip():
            raise ValueError("output_path não pode ser vazio.")
        if self.fps is not None and not math.isfinite(self.fps):
            raise ValueError("fps deve ser um número finito.")
        if self.range_mode == "range":
            if self.range_in_frame is None or self.range_out_frame is None:
                raise ValueError(
                    "range_in_frame e range_out_frame são obrigatórios quando range_mode == 'range'."
                )
            if self.range_out_frame <= self.range_in_frame:
                raise ValueError("range_out_frame deve ser maior que range_in_frame.")
        return self


class RenderResult(BaseModel):
    """Resultado retornado após conclusão da renderização final."""

    job_id: str
    output_path: str
    format: RenderFormat
    duration_sec: float = Field(ge=0.0)
    duration_frames: int = Field(ge=1)
    video_bitrate_kbps: int | None = None
    audio_bitrate_kbps: int | None = None
    fps: float | None = None


class RenderProgress(BaseModel):
    """Notificação de progresso enviada via JSON-RPC durante a renderização."""

    job_id: str
    progress: float = Field(ge=0.0, le=1.0)
    current_time_sec: float = Field(ge=0.0)
    total_time_sec: float = Field(ge=0.0)
    status: str = "rendering"
