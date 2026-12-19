"""Exportador de Timeline para Final Cut Pro 7 XML (xmeml v4) compatível com Adobe Premiere Pro."""

from __future__ import annotations

import re
from pathlib import Path
from urllib.parse import quote
import xml.etree.ElementTree as ET
from xml.dom import minidom

from models import Clip, MediaAsset, Project, Track, infer_timebase_and_ntsc

_WINDOWS_DRIVE_RE = re.compile(r"^([A-Za-z]):[\\/](.*)$")


def path_to_pathurl(file_path: str) -> str:
    """Converte um caminho Windows ou macOS/POSIX para pathurl padrão FCP7 XML."""
    win_match = _WINDOWS_DRIVE_RE.match(file_path.strip())
    if win_match:
        drive = win_match.group(1).upper()
        rest = win_match.group(2).replace("\\", "/")
        encoded_rest = quote(rest, safe="/")
        return f"file://localhost/{drive}%3A/{encoded_rest}"

    normalized = file_path.strip().replace("\\", "/")
    if not normalized.startswith("/"):
        normalized = "/" + normalized
    encoded = quote(normalized, safe="/")
    return f"file://localhost{encoded}"


def db_to_linear_gain(db: float) -> float:
    """Converte ganho em decibéis (dB) para escala linear usada pelo Premiere."""
    return 10.0 ** (db / 20.0)


def _add_rate(parent: ET.Element, timebase: int, ntsc: bool) -> None:
    rate = ET.SubElement(parent, "rate")
    ET.SubElement(rate, "timebase").text = str(timebase)
    ET.SubElement(rate, "ntsc").text = "TRUE" if ntsc else "FALSE"


def _add_file_element(
    parent: ET.Element,
    asset: MediaAsset,
    seq_timebase: int,
    seq_ntsc: bool,
    defined_file_ids: set[str],
) -> None:
    file_id = f"file-{asset.id}"
    file_el = ET.SubElement(parent, "file", {"id": file_id})
    if file_id in defined_file_ids:
        return
    defined_file_ids.add(file_id)

    ET.SubElement(file_el, "name").text = Path(asset.file_path).name
    ET.SubElement(file_el, "pathurl").text = path_to_pathurl(asset.file_path)

    if asset.fps_num and asset.fps_den:
        tb, is_ntsc = infer_timebase_and_ntsc(asset.fps_num, asset.fps_den)
    else:
        tb, is_ntsc = seq_timebase, seq_ntsc

    _add_rate(file_el, tb, is_ntsc)
    ET.SubElement(file_el, "duration").text = str(asset.duration_frames)

    media_el = ET.SubElement(file_el, "media")
    if asset.type in ("video", "image"):
        v_el = ET.SubElement(media_el, "video")
        sc = ET.SubElement(v_el, "samplecharacteristics")
        _add_rate(sc, tb, is_ntsc)
        ET.SubElement(sc, "width").text = str(asset.width or 1920)
        ET.SubElement(sc, "height").text = str(asset.height or 1080)

    if asset.type in ("video", "audio") and (asset.channels or asset.type == "audio"):
        a_el = ET.SubElement(media_el, "audio")
        sc = ET.SubElement(a_el, "samplecharacteristics")
        ET.SubElement(sc, "depth").text = "16"
        ET.SubElement(sc, "samplerate").text = str(asset.sample_rate or 48000)
        ET.SubElement(a_el, "channelcount").text = str(asset.channels or 2)


def _add_audio_levels_filter(clipitem: ET.Element, linear_gain: float) -> None:
    flt = ET.SubElement(clipitem, "filter")
    eff = ET.SubElement(flt, "effect")
    ET.SubElement(eff, "name").text = "Audio Levels"
    ET.SubElement(eff, "effectid").text = "audiolevels"
    ET.SubElement(eff, "effectcategory").text = "audiolevels"
    ET.SubElement(eff, "effecttype").text = "audiolevels"
    ET.SubElement(eff, "mediatype").text = "audio"

    param = ET.SubElement(eff, "parameter", {"authoringApp": "PremierePro"})
    ET.SubElement(param, "parameterid").text = "level"
    ET.SubElement(param, "name").text = "Level"
    ET.SubElement(param, "valuemin").text = "0"
    ET.SubElement(param, "valuemax").text = "3.98109"
    ET.SubElement(param, "value").text = f"{max(0.0, linear_gain):.6f}"


def _build_link_index(
    project: Project,
) -> tuple[dict[str, tuple[str, int, str]], dict[str, list[str]]]:
    """Mapeia clip_id -> (mediatype, trackindex_1based, clipitem_id) e grupos de vínculo."""
    index: dict[str, tuple[str, int, str]] = {}
    groups: dict[str, list[str]] = {}
    for t_idx, track in enumerate(project.sequence.video_tracks, start=1):
        for clip in track.clips:
            index[clip.id] = ("video", t_idx, f"clipitem-{clip.id}")
            if clip.link_group_id:
                groups.setdefault(clip.link_group_id, []).append(clip.id)
    for t_idx, track in enumerate(project.sequence.audio_tracks, start=1):
        for clip in track.clips:
            index[clip.id] = ("audio", t_idx, f"clipitem-{clip.id}")
            if clip.link_group_id:
                groups.setdefault(clip.link_group_id, []).append(clip.id)
    return index, groups


def _add_clip_links(
    clipitem: ET.Element,
    clip: Clip,
    mediatype: str,
    track_index_1based: int,
    link_data: tuple[dict[str, tuple[str, int, str]], dict[str, list[str]]],
) -> None:
    link_index, groups = link_data
    partner_ids: list[str] = []
    if clip.linked_clip_id and clip.linked_clip_id in link_index:
        partner_ids.append(clip.linked_clip_id)
    if clip.link_group_id and clip.link_group_id in groups:
        for member_id in groups[clip.link_group_id]:
            if member_id != clip.id and member_id not in partner_ids and member_id in link_index:
                partner_ids.append(member_id)

    if not partner_ids:
        return

    own_item_id = f"clipitem-{clip.id}"
    entries = [(mediatype, track_index_1based, own_item_id)]
    for pid in partner_ids:
        entries.append(link_index[pid])

    for m_type, t_idx, item_id in entries:
        link_el = ET.SubElement(clipitem, "link")
        ET.SubElement(link_el, "linkclipref").text = item_id
        ET.SubElement(link_el, "mediatype").text = m_type
        ET.SubElement(link_el, "trackindex").text = str(t_idx)
        ET.SubElement(link_el, "clipindex").text = "1"


def _add_clipitem(
    track_el: ET.Element,
    clip: Clip,
    asset: MediaAsset,
    mediatype: str,
    track: Track,
    track_index_1based: int,
    seq_timebase: int,
    seq_ntsc: bool,
    defined_file_ids: set[str],
    link_index: tuple[dict[str, tuple[str, int, str]], dict[str, list[str]]],
    assets_by_id: dict[str, MediaAsset],
    compositions_by_id: dict[str, Sequence],
) -> None:
    clipitem = ET.SubElement(track_el, "clipitem", {"id": f"clipitem-{clip.id}"})
    ET.SubElement(clipitem, "name").text = (
        compositions_by_id[asset.composition_id].name
        if asset.type == "composition" and asset.composition_id in compositions_by_id
        else Path(asset.file_path).name
    )
    ET.SubElement(clipitem, "enabled").text = "FALSE" if clip.disabled else "TRUE"
    ET.SubElement(clipitem, "duration").text = str(asset.duration_frames)
    _add_rate(clipitem, seq_timebase, seq_ntsc)
    ET.SubElement(clipitem, "start").text = str(clip.start_frame)
    ET.SubElement(clipitem, "end").text = str(clip.end_frame)
    ET.SubElement(clipitem, "in").text = str(clip.in_frame)
    ET.SubElement(clipitem, "out").text = str(clip.out_frame)

    if asset.type == "composition" and asset.composition_id in compositions_by_id:
        nested_seq = compositions_by_id[asset.composition_id]
        nested_el = ET.SubElement(
            clipitem,
            "sequence",
            {"id": f"nested-{nested_seq.id}-{clip.id}"},
        )
        _populate_sequence_element(
            nested_el,
            nested_seq,
            assets_by_id,
            compositions_by_id,
            defined_file_ids,
            link_index,
            active_camera_track_index=clip.active_camera_track_index,
            is_multicam=clip.is_multicam,
        )
    else:
        _add_file_element(clipitem, asset, seq_timebase, seq_ntsc, defined_file_ids)

    if mediatype == "audio":
        st = ET.SubElement(clipitem, "sourcetrack")
        ET.SubElement(st, "mediatype").text = "audio"
        ET.SubElement(st, "trackindex").text = str(max(0, clip.audio_stream_index) + 1)

        if track.muted:
            _add_audio_levels_filter(clipitem, 0.0)
        else:
            total_db = clip.volume_db + track.volume_db
            if abs(total_db) > 1e-6:
                _add_audio_levels_filter(clipitem, db_to_linear_gain(total_db))

    if mediatype == "video" and (
        abs(clip.scale - 1.0) > 1e-4
        or abs(clip.pos_x) > 1e-4
        or abs(clip.pos_y) > 1e-4
        or abs(clip.rotation_deg) > 1e-4
    ):
        flt = ET.SubElement(clipitem, "filter")
        eff = ET.SubElement(flt, "effect")
        ET.SubElement(eff, "name").text = "Basic Motion"
        ET.SubElement(eff, "effectid").text = "basic"
        ET.SubElement(eff, "effectcategory").text = "Motion"
        ET.SubElement(eff, "effecttype").text = "motion"
        ET.SubElement(eff, "mediatype").text = "video"

        p_scale = ET.SubElement(eff, "parameter")
        ET.SubElement(p_scale, "parameterid").text = "scale"
        ET.SubElement(p_scale, "name").text = "Scale"
        ET.SubElement(p_scale, "value").text = f"{clip.scale * 100.0:.2f}"

        p_rot = ET.SubElement(eff, "parameter")
        ET.SubElement(p_rot, "parameterid").text = "rotation"
        ET.SubElement(p_rot, "name").text = "Rotation"
        ET.SubElement(p_rot, "value").text = f"{clip.rotation_deg:.2f}"

    if clip.label_color:
        labels_el = ET.SubElement(clipitem, "labels")
        ET.SubElement(labels_el, "label2").text = clip.label_color

    for marker in clip.markers:
        if clip.in_frame <= marker.source_frame < clip.out_frame:
            m_el = ET.SubElement(clipitem, "marker")
            ET.SubElement(m_el, "name").text = marker.title
            ET.SubElement(m_el, "comment").text = marker.description
            ET.SubElement(m_el, "in").text = str(marker.source_frame)
            ET.SubElement(m_el, "out").text = "-1"

    _add_clip_links(clipitem, clip, mediatype, track_index_1based, link_index)


def _populate_sequence_element(
    seq_el: ET.Element,
    seq: Sequence,
    assets_by_id: dict[str, MediaAsset],
    compositions_by_id: dict[str, Sequence],
    defined_file_ids: set[str],
    link_index: tuple[dict[str, tuple[str, int, str]], dict[str, list[str]]],
    active_camera_track_index: int | None = None,
    is_multicam: bool = False,
) -> None:
    ET.SubElement(seq_el, "name").text = seq.name
    ET.SubElement(seq_el, "duration").text = str(seq.duration_frames)
    _add_rate(seq_el, seq.timebase, seq.ntsc)
    if is_multicam:
        ET.SubElement(seq_el, "ismulticam").text = "TRUE"

    media_el = ET.SubElement(seq_el, "media")

    # Video tracks
    video_el = ET.SubElement(media_el, "video")
    v_fmt = ET.SubElement(video_el, "format")
    v_sc = ET.SubElement(v_fmt, "samplecharacteristics")
    _add_rate(v_sc, seq.timebase, seq.ntsc)
    ET.SubElement(v_sc, "width").text = str(seq.width)
    ET.SubElement(v_sc, "height").text = str(seq.height)
    ET.SubElement(v_sc, "anamorphic").text = "FALSE"
    ET.SubElement(v_sc, "pixelaspectratio").text = "square"
    ET.SubElement(v_sc, "fielddominance").text = "none"

    for t_idx, track in enumerate(seq.video_tracks, start=1):
        track_el = ET.SubElement(video_el, "track")
        if is_multicam and active_camera_track_index is not None:
            enabled = (t_idx - 1) == active_camera_track_index and not track.muted
        else:
            enabled = not track.muted
        ET.SubElement(track_el, "enabled").text = "TRUE" if enabled else "FALSE"
        ET.SubElement(track_el, "locked").text = "TRUE" if track.locked else "FALSE"
        for clip in track.clips:
            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise KeyError(f"Asset '{clip.asset_id}' não encontrado no projeto.")
            _add_clipitem(
                track_el,
                clip,
                asset,
                "video",
                track,
                t_idx,
                seq.timebase,
                seq.ntsc,
                defined_file_ids,
                link_index,
                assets_by_id,
                compositions_by_id,
            )

    # Audio tracks
    audio_el = ET.SubElement(media_el, "audio")
    ET.SubElement(audio_el, "numOutputChannels").text = "2"
    a_fmt = ET.SubElement(audio_el, "format")
    a_sc = ET.SubElement(a_fmt, "samplecharacteristics")
    ET.SubElement(a_sc, "depth").text = "16"
    ET.SubElement(a_sc, "samplerate").text = "48000"

    for t_idx, track in enumerate(seq.audio_tracks, start=1):
        track_el = ET.SubElement(audio_el, "track")
        ET.SubElement(track_el, "enabled").text = "FALSE" if track.muted else "TRUE"
        ET.SubElement(track_el, "locked").text = "TRUE" if track.locked else "FALSE"
        for clip in track.clips:
            asset = assets_by_id.get(clip.asset_id)
            if asset is None:
                raise KeyError(f"Asset '{clip.asset_id}' não encontrado no projeto.")
            _add_clipitem(
                track_el,
                clip,
                asset,
                "audio",
                track,
                t_idx,
                seq.timebase,
                seq.ntsc,
                defined_file_ids,
                link_index,
                assets_by_id,
                compositions_by_id,
            )


def generate_premiere_xml(project: Project) -> str:
    """Gera uma string FCP7 XML (xmeml v4) a partir de um Project canônico."""
    assets_by_id = {asset.id: asset for asset in project.assets}
    compositions_by_id = {comp.id: comp for comp in project.compositions}
    seq = project.sequence
    defined_file_ids: set[str] = set()
    link_index = _build_link_index(project)

    root = ET.Element("xmeml", {"version": "4"})
    seq_el = ET.SubElement(root, "sequence", {"id": "sequence-1"})
    _populate_sequence_element(
        seq_el,
        seq,
        assets_by_id,
        compositions_by_id,
        defined_file_ids,
        link_index,
    )

    raw_bytes = ET.tostring(root, encoding="utf-8")
    parsed = minidom.parseString(raw_bytes)
    pretty = parsed.toprettyxml(indent="  ", encoding="utf-8").decode("utf-8")
    # Garante <!DOCTYPE xmeml> logo após a declaração XML
    lines = pretty.splitlines()
    if lines and lines[0].startswith("<?xml"):
        lines.insert(1, "<!DOCTYPE xmeml>")
    return "\n".join(lines) + "\n"


def export_premiere_xml(project: Project, output_path: str | Path) -> Path:
    """Escreve o arquivo FCP7 XML no disco."""
    dst = Path(output_path)
    dst.parent.mkdir(parents=True, exist_ok=True)
    xml_content = generate_premiere_xml(project)
    dst.write_text(xml_content, encoding="utf-8")
    return dst
