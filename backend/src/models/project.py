"""Modelos canônicos da Timeline espelhando shared/schemas/project.schema.json."""

from __future__ import annotations

from typing import Literal
from pydantic import BaseModel, Field, model_validator

MediaType = Literal["video", "audio", "image", "composition"]


class MediaAsset(BaseModel):
    """Representa um arquivo de mídia importado no projeto."""

    id: str
    type: MediaType
    file_path: str
    proxy_path: str | None = None
    composition_id: str | None = None
    width: int | None = None
    height: int | None = None
    fps_num: int | None = None
    fps_den: int | None = None
    sample_rate: int | None = None
    channels: int | None = None
    audio_streams: int | None = None
    duration_frames: int = Field(ge=1)


class ClipMarker(BaseModel):
    """Marcador colado a um frame específico da mídia fonte dentro do clipe."""

    id: str
    source_frame: int = Field(ge=0)
    title: str
    description: str = ""


class Clip(BaseModel):
    """Segmento de mídia posicionado em uma faixa da timeline."""

    id: str
    asset_id: str
    start_frame: int = Field(ge=0)
    end_frame: int = Field(ge=1)
    in_frame: int = Field(ge=0)
    out_frame: int = Field(ge=1)
    volume_db: float = 0.0
    audio_stream_index: int = Field(ge=0, default=0)
    disabled: bool = False
    linked_clip_id: str | None = None
    link_group_id: str | None = None
    is_multicam: bool = False
    active_camera_track_index: int | None = None
    label_color: str | None = None
    scale: float = 1.0
    pos_x: float = 0.0
    pos_y: float = 0.0
    rotation_deg: float = 0.0
    markers: list[ClipMarker] = Field(default_factory=list)

    @property
    def duration_frames(self) -> int:
        return self.end_frame - self.start_frame

    @model_validator(mode="after")
    def validate_frame_bounds(self) -> Clip:
        if self.end_frame <= self.start_frame:
            raise ValueError("end_frame deve ser maior que start_frame.")
        if self.out_frame <= self.in_frame:
            raise ValueError("out_frame deve ser maior que in_frame.")
        if (self.end_frame - self.start_frame) != (self.out_frame - self.in_frame):
            raise ValueError("Duração na timeline (end - start) deve igualar (out - in).")
        return self


class Track(BaseModel):
    """Faixa de vídeo ou áudio na sequência."""

    id: str
    index: int = Field(ge=0)
    name: str = ""
    volume_db: float = 0.0
    muted: bool = False
    solo: bool = False
    locked: bool = False
    height: float = 58.0
    clips: list[Clip] = Field(default_factory=list)


class Sequence(BaseModel):
    """Sequência principal contendo camadas de vídeo e áudio."""

    id: str = "seq-main"
    name: str
    timebase: int = Field(ge=1, default=30)
    ntsc: bool = False
    width: int = Field(ge=1, default=1920)
    height: int = Field(ge=1, default=1080)
    video_tracks: list[Track] = Field(default_factory=list)
    audio_tracks: list[Track] = Field(default_factory=list)

    @property
    def duration_frames(self) -> int:
        max_end = 0
        for track in (*self.video_tracks, *self.audio_tracks):
            for clip in track.clips:
                if clip.end_frame > max_end:
                    max_end = clip.end_frame
        return max_end


class Project(BaseModel):
    """Documento raiz do projeto Editor de Cortes."""

    version: Literal["1.0.0"] = "1.0.0"
    name: str
    assets: list[MediaAsset] = Field(default_factory=list)
    sequence: Sequence
    compositions: list[Sequence] = Field(default_factory=list)
