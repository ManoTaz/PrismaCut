"""Testes unitários e de integração para o exportador FCP7 XML (Adobe Premiere)."""

from __future__ import annotations

import json
from pathlib import Path
import xml.etree.ElementTree as ET

import pytest

from main import dispatch_request
from models import Clip, MediaAsset, Project, Sequence, Track
from xml_exporter import db_to_linear_gain, generate_premiere_xml, path_to_pathurl


def test_path_to_pathurl_windows_and_macos() -> None:
    win_url = path_to_pathurl(r"D:\Vídeos\Meu Projeto\corte 01.mp4")
    assert win_url == "file://localhost/D%3A/V%C3%ADdeos/Meu%20Projeto/corte%2001.mp4"

    mac_url = path_to_pathurl("/Users/editor/Movies/corte 01.mp4")
    assert mac_url == "file://localhost/Users/editor/Movies/corte%2001.mp4"


def test_db_to_linear_gain() -> None:
    assert db_to_linear_gain(0.0) == pytest.approx(1.0)
    assert db_to_linear_gain(-6.0) == pytest.approx(0.501187, rel=1e-4)
    assert db_to_linear_gain(6.0) == pytest.approx(1.995262, rel=1e-4)


def test_generate_premiere_xml_multitrack_links_images_and_volume() -> None:
    video_asset = MediaAsset(
        id="v-asset",
        type="video",
        file_path=r"C:\Media\aula 01.mp4",
        width=1920,
        height=1080,
        fps_num=30000,
        fps_den=1001,
        sample_rate=48000,
        channels=2,
        duration_frames=900,
    )
    img_asset = MediaAsset(
        id="img-asset",
        type="image",
        file_path=r"C:\Media\logo.png",
        width=1280,
        height=720,
        duration_frames=150,
    )

    project = Project(
        name="Aula Editada",
        assets=[video_asset, img_asset],
        sequence=Sequence(
            name="Sequencia Principal",
            timebase=30,
            ntsc=True,
            width=1920,
            height=1080,
            video_tracks=[
                Track(
                    id="vt1",
                    index=0,
                    name="V1",
                    clips=[
                        Clip(
                            id="vc1",
                            asset_id="v-asset",
                            start_frame=0,
                            end_frame=120,
                            in_frame=30,
                            out_frame=150,
                            linked_clip_id="ac1",
                        ),
                    ],
                ),
                Track(
                    id="vt2",
                    index=1,
                    name="V2",
                    clips=[
                        Clip(
                            id="ic1",
                            asset_id="img-asset",
                            start_frame=10,
                            end_frame=100,
                            in_frame=0,
                            out_frame=90,
                        ),
                    ],
                ),
            ],
            audio_tracks=[
                Track(
                    id="at1",
                    index=0,
                    name="A1",
                    volume_db=-3.0,
                    clips=[
                        Clip(
                            id="ac1",
                            asset_id="v-asset",
                            start_frame=0,
                            end_frame=120,
                            in_frame=30,
                            out_frame=150,
                            volume_db=-3.0,
                            linked_clip_id="vc1",
                        ),
                    ],
                ),
            ],
        ),
    )

    xml_str = generate_premiere_xml(project)
    assert "<!DOCTYPE xmeml>" in xml_str

    root = ET.fromstring(xml_str.split("<!DOCTYPE xmeml>\n", 1)[1])
    assert root.tag == "xmeml"
    assert root.attrib["version"] == "4"

    seq = root.find("sequence")
    assert seq is not None
    assert seq.findtext("duration") == "120"
    assert seq.findtext("rate/timebase") == "30"
    assert seq.findtext("rate/ntsc") == "TRUE"

    v_tracks = seq.findall("media/video/track")
    a_tracks = seq.findall("media/audio/track")
    assert len(v_tracks) == 2
    assert len(a_tracks) == 1

    # Garante que <file id="file-v-asset"> só é definido uma vez com <pathurl>
    files_with_path = [f for f in root.findall(".//file[@id='file-v-asset']") if f.find("pathurl") is not None]
    files_ref_only = [f for f in root.findall(".//file[@id='file-v-asset']") if f.find("pathurl") is None]
    assert len(files_with_path) == 1
    assert len(files_ref_only) == 1

    # Garante link A/V e filtro de volume (-3 + -3 = -6 dB)
    a_clip = a_tracks[0].find("clipitem")
    assert a_clip is not None
    assert len(a_clip.findall("link")) == 2
    level_val = float(a_clip.findtext("filter/effect/parameter/value") or "0")
    assert level_val == pytest.approx(db_to_linear_gain(-6.0), rel=1e-4)


def test_ipc_xml_export_premiere(tmp_path: Path) -> None:
    out_xml = tmp_path / "export" / "timeline.xml"
    project = Project(
        name="IPC Export",
        assets=[
            MediaAsset(
                id="a1",
                type="audio",
                file_path="/Users/demo/voz.wav",
                sample_rate=48000,
                channels=1,
                duration_frames=300,
            )
        ],
        sequence=Sequence(
            name="Seq",
            audio_tracks=[
                Track(
                    id="t1",
                    index=0,
                    muted=True,
                    clips=[
                        Clip(
                            id="c1",
                            asset_id="a1",
                            start_frame=0,
                            end_frame=90,
                            in_frame=0,
                            out_frame=90,
                        )
                    ],
                )
            ],
        ),
    )

    resp = dispatch_request(
        json.dumps({
            "id": 99,
            "method": "xml.export_premiere",
            "params": {
                "project": project.model_dump(),
                "output_path": str(out_xml),
            },
        })
    )
    assert resp["result"]["clip_count"] == 1
    assert out_xml.is_file()
    content = out_xml.read_text(encoding="utf-8")
    assert "file://localhost/Users/demo/voz.wav" in content
    assert "<value>0.000000</value>" in content


def test_generate_premiere_xml_nested_composition_and_multicam() -> None:
    cam1 = MediaAsset(
        id="cam1",
        type="video",
        file_path=r"C:\Media\cam1.mp4",
        width=1920,
        height=1080,
        fps_num=30,
        fps_den=1,
        duration_frames=120,
    )
    cam2 = MediaAsset(
        id="cam2",
        type="video",
        file_path=r"C:\Media\cam2.mp4",
        width=1920,
        height=1080,
        fps_num=30,
        fps_den=1,
        duration_frames=120,
    )
    comp_asset = MediaAsset(
        id="comp-asset",
        type="composition",
        file_path="comp://comp-1",
        composition_id="comp-1",
        duration_frames=120,
    )
    comp_seq = Sequence(
        id="comp-1",
        name="MultiCam Comp",
        timebase=30,
        ntsc=False,
        width=1920,
        height=1080,
        video_tracks=[
            Track(
                id="cv1",
                index=0,
                name="V1",
                clips=[
                    Clip(id="cc1", asset_id="cam1", start_frame=0, end_frame=120, in_frame=0, out_frame=120),
                ],
            ),
            Track(
                id="cv2",
                index=1,
                name="V2",
                clips=[
                    Clip(id="cc2", asset_id="cam2", start_frame=0, end_frame=120, in_frame=0, out_frame=120),
                ],
            ),
        ],
    )
    project = Project(
        name="Multicam Project",
        assets=[cam1, cam2, comp_asset],
        compositions=[comp_seq],
        sequence=Sequence(
            name="Main",
            timebase=30,
            ntsc=False,
            video_tracks=[
                Track(
                    id="mv1",
                    index=0,
                    name="V1",
                    clips=[
                        Clip(
                            id="mc-clip",
                            asset_id="comp-asset",
                            start_frame=0,
                            end_frame=120,
                            in_frame=0,
                            out_frame=120,
                            is_multicam=True,
                            active_camera_track_index=1,
                        ),
                    ],
                ),
            ],
        ),
    )

    xml_str = generate_premiere_xml(project)
    root = ET.fromstring(xml_str.split("<!DOCTYPE xmeml>\n", 1)[1])
    nested_seq = root.find(".//clipitem/sequence")
    assert nested_seq is not None
    assert nested_seq.findtext("ismulticam") == "TRUE"
    nested_tracks = nested_seq.findall("./media/video/track")
    assert len(nested_tracks) == 2
    assert nested_tracks[0].findtext("enabled") == "FALSE"
    assert nested_tracks[1].findtext("enabled") == "TRUE"


def test_clip_disabled_default_and_json_round_trip() -> None:
    default_clip = Clip(
        id="c-default",
        asset_id="a1",
        start_frame=0,
        end_frame=30,
        in_frame=0,
        out_frame=30,
    )
    assert default_clip.disabled is False

    # Compatibilidade retroativa: JSON sem o campo "disabled" deve assumir False
    legacy_json = json.dumps({
        "id": "c-legacy",
        "asset_id": "a1",
        "start_frame": 0,
        "end_frame": 30,
        "in_frame": 0,
        "out_frame": 30,
    })
    legacy_clip = Clip.model_validate_json(legacy_json)
    assert legacy_clip.disabled is False

    disabled_clip = Clip(
        id="c-disabled",
        asset_id="a1",
        start_frame=30,
        end_frame=60,
        in_frame=30,
        out_frame=60,
        disabled=True,
    )
    dumped = disabled_clip.model_dump_json()
    restored = Clip.model_validate_json(dumped)
    assert restored.disabled is True


def test_generate_premiere_xml_clip_enabled_and_disabled() -> None:
    video_asset = MediaAsset(
        id="v-asset",
        type="video",
        file_path=r"C:\Media\clip.mp4",
        width=1920,
        height=1080,
        fps_num=30,
        fps_den=1,
        sample_rate=48000,
        channels=2,
        duration_frames=300,
    )
    project = Project(
        name="Disabled Clips Test",
        assets=[video_asset],
        sequence=Sequence(
            name="Seq",
            timebase=30,
            ntsc=False,
            video_tracks=[
                Track(
                    id="vt1",
                    index=0,
                    name="V1",
                    clips=[
                        Clip(
                            id="v-enabled",
                            asset_id="v-asset",
                            start_frame=0,
                            end_frame=60,
                            in_frame=0,
                            out_frame=60,
                            disabled=False,
                        ),
                        Clip(
                            id="v-disabled",
                            asset_id="v-asset",
                            start_frame=60,
                            end_frame=120,
                            in_frame=60,
                            out_frame=120,
                            disabled=True,
                        ),
                    ],
                ),
            ],
            audio_tracks=[
                Track(
                    id="at1",
                    index=0,
                    name="A1",
                    clips=[
                        Clip(
                            id="a-enabled",
                            asset_id="v-asset",
                            start_frame=0,
                            end_frame=60,
                            in_frame=0,
                            out_frame=60,
                        ),
                        Clip(
                            id="a-disabled",
                            asset_id="v-asset",
                            start_frame=60,
                            end_frame=120,
                            in_frame=60,
                            out_frame=120,
                            disabled=True,
                        ),
                    ],
                ),
            ],
        ),
    )

    xml_str = generate_premiere_xml(project)
    root = ET.fromstring(xml_str.split("<!DOCTYPE xmeml>\n", 1)[1])

    assert root.findtext(".//clipitem[@id='clipitem-v-enabled']/enabled") == "TRUE"
    assert root.findtext(".//clipitem[@id='clipitem-v-disabled']/enabled") == "FALSE"
    assert root.findtext(".//clipitem[@id='clipitem-a-enabled']/enabled") == "TRUE"
    assert root.findtext(".//clipitem[@id='clipitem-a-disabled']/enabled") == "FALSE"
