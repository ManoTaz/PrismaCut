"""Testes unitários para modelos canônicos e matemática de frames."""

import pytest
from pydantic import ValidationError

from models import (
    Clip,
    MediaAsset,
    Project,
    Sequence,
    Track,
    effective_fps,
    frames_to_seconds,
    frames_to_timecode,
    infer_timebase_and_ntsc,
    seconds_to_frames,
)


def test_effective_fps_ntsc_and_non_ntsc() -> None:
    assert effective_fps(30, ntsc=False) == 30.0
    assert effective_fps(30, ntsc=True) == pytest.approx(29.97002997, rel=1e-6)
    assert effective_fps(24, ntsc=True) == pytest.approx(23.97602397, rel=1e-6)


def test_seconds_and_frames_round_trip() -> None:
    frames = seconds_to_frames(10.0, timebase=30, ntsc=False)
    assert frames == 300
    assert frames_to_seconds(frames, timebase=30, ntsc=False) == pytest.approx(10.0)


def test_infer_timebase_and_ntsc() -> None:
    assert infer_timebase_and_ntsc(30000, 1001) == (30, True)
    assert infer_timebase_and_ntsc(24000, 1001) == (24, True)
    assert infer_timebase_and_ntsc(60, 1) == (60, False)
    assert infer_timebase_and_ntsc(25, 1) == (25, False)


def test_frames_to_timecode() -> None:
    assert frames_to_timecode(0, 30) == "00:00:00:00"
    assert frames_to_timecode(30 * 65 + 12, 30) == "00:01:05:12"


def test_clip_validation_enforces_duration_match() -> None:
    clip = Clip(
        id="c1",
        asset_id="a1",
        start_frame=0,
        end_frame=150,
        in_frame=30,
        out_frame=180,
    )
    assert clip.duration_frames == 150

    with pytest.raises(ValidationError):
        Clip(
            id="c2",
            asset_id="a1",
            start_frame=0,
            end_frame=100,
            in_frame=0,
            out_frame=90,
        )


def test_project_serialization_round_trip() -> None:
    asset = MediaAsset(
        id="a1",
        type="video",
        file_path="C:/videos/demo.mp4",
        width=1920,
        height=1080,
        fps_num=30,
        fps_den=1,
        duration_frames=900,
    )
    clip = Clip(
        id="c1",
        asset_id="a1",
        start_frame=0,
        end_frame=300,
        in_frame=0,
        out_frame=300,
    )
    project = Project(
        name="Projeto Teste",
        assets=[asset],
        sequence=Sequence(
            name="Seq 01",
            timebase=30,
            ntsc=False,
            video_tracks=[Track(id="v1", index=0, name="V1", clips=[clip])],
            audio_tracks=[Track(id="a1", index=0, name="A1")],
        ),
    )

    data = project.model_dump()
    restored = Project.model_validate(data)
    assert restored == project
    assert restored.sequence.duration_frames == 300
