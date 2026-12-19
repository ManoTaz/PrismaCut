enum MediaDragMode { both, videoOnly, audioOnly }

class MediaDragPayload {
  const MediaDragPayload(
    this.asset, {
    this.mode = MediaDragMode.both,
  });

  final MediaAsset asset;
  final MediaDragMode mode;
}

/// Modelos canônicos da Timeline espelhando shared/schemas/project.schema.json.
enum MediaType {
  video,
  audio,
  image,
  composition;

  static MediaType fromJson(String value) => MediaType.values.firstWhere(
        (e) => e.name == value,
        orElse: () => throw ArgumentError('MediaType inválido: $value'),
      );
}

class MediaAsset {
  const MediaAsset({
    required this.id,
    required this.type,
    required this.filePath,
    this.proxyPath,
    this.compositionId,
    this.width,
    this.height,
    this.fpsNum,
    this.fpsDen,
    this.sampleRate,
    this.channels,
    this.audioStreams,
    required this.durationFrames,
  });

  final String id;
  final MediaType type;
  final String filePath;
  final String? proxyPath;
  final String? compositionId;
  final int? width;
  final int? height;
  final int? fpsNum;
  final int? fpsDen;
  final int? sampleRate;
  final int? channels;
  final int? audioStreams;
  final int durationFrames;

  int get effectiveAudioStreams => audioStreams ?? ((channels ?? 0) > 0 ? 1 : 0);

  factory MediaAsset.fromJson(Map<String, dynamic> json) => MediaAsset(
        id: json['id'] as String,
        type: MediaType.fromJson(json['type'] as String),
        filePath: json['file_path'] as String,
        proxyPath: json['proxy_path'] as String?,
        compositionId: json['composition_id'] as String?,
        width: json['width'] as int?,
        height: json['height'] as int?,
        fpsNum: json['fps_num'] as int?,
        fpsDen: json['fps_den'] as int?,
        sampleRate: json['sample_rate'] as int?,
        channels: json['channels'] as int?,
        audioStreams: json['audio_streams'] as int?,
        durationFrames: json['duration_frames'] as int,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'file_path': filePath,
        'proxy_path': proxyPath,
        'composition_id': compositionId,
        'width': width,
        'height': height,
        'fps_num': fpsNum,
        'fps_den': fpsDen,
        'sample_rate': sampleRate,
        'channels': channels,
        'audio_streams': audioStreams,
        'duration_frames': durationFrames,
      };
}

class TransformPreset {
  const TransformPreset({
    required this.id,
    required this.name,
    this.scale,
    this.posX,
    this.posY,
    this.rotationDeg,
  });

  final String id;
  final String name;
  final double? scale;
  final double? posX;
  final double? posY;
  final double? rotationDeg;

  factory TransformPreset.fromJson(Map<String, dynamic> json) => TransformPreset(
        id: json['id'] as String,
        name: json['name'] as String,
        scale: (json['scale'] as num?)?.toDouble(),
        posX: (json['pos_x'] as num?)?.toDouble(),
        posY: (json['pos_y'] as num?)?.toDouble(),
        rotationDeg: (json['rotation_deg'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'scale': scale,
        'pos_x': posX,
        'pos_y': posY,
        'rotation_deg': rotationDeg,
      };
}

class ClipMarker {
  const ClipMarker({
    required this.id,
    required this.sourceFrame,
    required this.title,
    this.description = '',
  });

  final String id;
  final int sourceFrame;
  final String title;
  final String description;

  ClipMarker copyWith({
    String? id,
    int? sourceFrame,
    String? title,
    String? description,
  }) {
    return ClipMarker(
      id: id ?? this.id,
      sourceFrame: sourceFrame ?? this.sourceFrame,
      title: title ?? this.title,
      description: description ?? this.description,
    );
  }

  factory ClipMarker.fromJson(Map<String, dynamic> json) => ClipMarker(
        id: json['id'] as String,
        sourceFrame: json['source_frame'] as int,
        title: json['title'] as String,
        description: (json['description'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'source_frame': sourceFrame,
        'title': title,
        'description': description,
      };
}

class Clip {
  Clip({
    required this.id,
    required this.assetId,
    required this.startFrame,
    required this.endFrame,
    required this.inFrame,
    required this.outFrame,
    this.volumeDb = 0.0,
    this.audioStreamIndex = 0,
    this.linkedClipId,
    this.linkGroupId,
    this.isMulticam = false,
    this.activeCameraTrackIndex,
    this.labelColor,
    this.scale = 1.0,
    this.posX = 0.0,
    this.posY = 0.0,
    this.rotationDeg = 0.0,
    this.disabled = false,
    this.markers = const [],
  }) {
    if (endFrame <= startFrame) {
      throw ArgumentError('endFrame deve ser maior que startFrame');
    }
    if (outFrame <= inFrame) {
      throw ArgumentError('outFrame deve ser maior que inFrame');
    }
    if ((endFrame - startFrame) != (outFrame - inFrame)) {
      throw ArgumentError('Duração na timeline deve igualar (outFrame - inFrame)');
    }
  }

  final String id;
  final String assetId;
  final int startFrame;
  final int endFrame;
  final int inFrame;
  final int outFrame;
  final double volumeDb;
  final int audioStreamIndex;
  final String? linkedClipId;
  final String? linkGroupId;
  final bool isMulticam;
  final int? activeCameraTrackIndex;
  final String? labelColor;
  final double scale;
  final double posX;
  final double posY;
  final double rotationDeg;
  final bool disabled;
  final List<ClipMarker> markers;

  int get durationFrames => endFrame - startFrame;

  Clip copyWith({
    String? id,
    String? assetId,
    int? startFrame,
    int? endFrame,
    int? inFrame,
    int? outFrame,
    double? volumeDb,
    int? audioStreamIndex,
    String? linkedClipId,
    String? linkGroupId,
    bool? isMulticam,
    int? activeCameraTrackIndex,
    String? labelColor,
    double? scale,
    double? posX,
    double? posY,
    double? rotationDeg,
    bool? disabled,
    List<ClipMarker>? markers,
    bool clearLinkedClip = false,
    bool clearLinkGroup = false,
    bool clearActiveCamera = false,
    bool clearLabelColor = false,
  }) {
    return Clip(
      id: id ?? this.id,
      assetId: assetId ?? this.assetId,
      startFrame: startFrame ?? this.startFrame,
      endFrame: endFrame ?? this.endFrame,
      inFrame: inFrame ?? this.inFrame,
      outFrame: outFrame ?? this.outFrame,
      volumeDb: volumeDb ?? this.volumeDb,
      audioStreamIndex: audioStreamIndex ?? this.audioStreamIndex,
      linkedClipId: clearLinkedClip ? null : (linkedClipId ?? this.linkedClipId),
      linkGroupId: clearLinkGroup ? null : (linkGroupId ?? this.linkGroupId),
      isMulticam: isMulticam ?? this.isMulticam,
      activeCameraTrackIndex: clearActiveCamera
          ? null
          : (activeCameraTrackIndex ?? this.activeCameraTrackIndex),
      labelColor: clearLabelColor ? null : (labelColor ?? this.labelColor),
      scale: scale ?? this.scale,
      posX: posX ?? this.posX,
      posY: posY ?? this.posY,
      rotationDeg: rotationDeg ?? this.rotationDeg,
      disabled: disabled ?? this.disabled,
      markers: markers ?? this.markers,
    );
  }

  factory Clip.fromJson(Map<String, dynamic> json) => Clip(
        id: json['id'] as String,
        assetId: json['asset_id'] as String,
        startFrame: json['start_frame'] as int,
        endFrame: json['end_frame'] as int,
        inFrame: json['in_frame'] as int,
        outFrame: json['out_frame'] as int,
        volumeDb: (json['volume_db'] as num?)?.toDouble() ?? 0.0,
        audioStreamIndex: (json['audio_stream_index'] as int?) ?? 0,
        linkedClipId: json['linked_clip_id'] as String?,
        linkGroupId: json['link_group_id'] as String?,
        isMulticam: (json['is_multicam'] as bool?) ?? false,
        activeCameraTrackIndex: json['active_camera_track_index'] as int?,
        labelColor: json['label_color'] as String?,
        scale: (json['scale'] as num?)?.toDouble() ?? 1.0,
        posX: (json['pos_x'] as num?)?.toDouble() ?? 0.0,
        posY: (json['pos_y'] as num?)?.toDouble() ?? 0.0,
        rotationDeg: (json['rotation_deg'] as num?)?.toDouble() ?? 0.0,
        disabled: (json['disabled'] as bool?) ?? false,
        markers: (json['markers'] as List<dynamic>? ?? [])
            .map((e) => ClipMarker.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'asset_id': assetId,
        'start_frame': startFrame,
        'end_frame': endFrame,
        'in_frame': inFrame,
        'out_frame': outFrame,
        'volume_db': volumeDb,
        'audio_stream_index': audioStreamIndex,
        'linked_clip_id': linkedClipId,
        'link_group_id': linkGroupId,
        'is_multicam': isMulticam,
        'active_camera_track_index': activeCameraTrackIndex,
        'label_color': labelColor,
        'scale': scale,
        'pos_x': posX,
        'pos_y': posY,
        'rotation_deg': rotationDeg,
        'disabled': disabled,
        'markers': markers.map((m) => m.toJson()).toList(),
      };
}

class Track {
  const Track({
    required this.id,
    required this.index,
    this.name = '',
    this.volumeDb = 0.0,
    this.muted = false,
    this.solo = false,
    this.locked = false,
    this.height = 58.0,
    this.clips = const [],
  });

  final String id;
  final int index;
  final String name;
  final double volumeDb;
  final bool muted;
  final bool solo;
  final bool locked;
  final double height;
  final List<Clip> clips;

  factory Track.fromJson(Map<String, dynamic> json) => Track(
        id: json['id'] as String,
        index: json['index'] as int,
        name: (json['name'] as String?) ?? '',
        volumeDb: (json['volume_db'] as num?)?.toDouble() ?? 0.0,
        muted: (json['muted'] as bool?) ?? false,
        solo: (json['solo'] as bool?) ?? false,
        locked: (json['locked'] as bool?) ?? false,
        height: (json['height'] as num?)?.toDouble() ?? 58.0,
        clips: (json['clips'] as List<dynamic>? ?? [])
            .map((e) => Clip.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'index': index,
        'name': name,
        'volume_db': volumeDb,
        'muted': muted,
        'solo': solo,
        'locked': locked,
        'height': height,
        'clips': clips.map((c) => c.toJson()).toList(),
      };
}

class Sequence {
  const Sequence({
    this.id = 'seq-main',
    required this.name,
    this.timebase = 30,
    this.ntsc = false,
    this.width = 1920,
    this.height = 1080,
    this.videoTracks = const [],
    this.audioTracks = const [],
  });

  final String id;
  final String name;
  final int timebase;
  final bool ntsc;
  final int width;
  final int height;
  final List<Track> videoTracks;
  final List<Track> audioTracks;

  int get durationFrames {
    var maxEnd = 0;
    for (final track in [...videoTracks, ...audioTracks]) {
      for (final clip in track.clips) {
        if (clip.endFrame > maxEnd) {
          maxEnd = clip.endFrame;
        }
      }
    }
    return maxEnd;
  }

  factory Sequence.fromJson(Map<String, dynamic> json) => Sequence(
        id: (json['id'] as String?) ?? 'seq-main',
        name: json['name'] as String,
        timebase: json['timebase'] as int,
        ntsc: json['ntsc'] as bool,
        width: json['width'] as int,
        height: json['height'] as int,
        videoTracks: (json['video_tracks'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
        audioTracks: (json['audio_tracks'] as List<dynamic>? ?? [])
            .map((e) => Track.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'timebase': timebase,
        'ntsc': ntsc,
        'width': width,
        'height': height,
        'video_tracks': videoTracks.map((t) => t.toJson()).toList(),
        'audio_tracks': audioTracks.map((t) => t.toJson()).toList(),
      };
}

class Project {
  const Project({
    this.version = '1.0.0',
    required this.name,
    this.assets = const [],
    required this.sequence,
    this.compositions = const [],
  });

  final String version;
  final String name;
  final List<MediaAsset> assets;
  final Sequence sequence;
  final List<Sequence> compositions;

  factory Project.fromJson(Map<String, dynamic> json) => Project(
        version: (json['version'] as String?) ?? '1.0.0',
        name: json['name'] as String,
        assets: (json['assets'] as List<dynamic>? ?? [])
            .map((e) => MediaAsset.fromJson(e as Map<String, dynamic>))
            .toList(),
        sequence: Sequence.fromJson(json['sequence'] as Map<String, dynamic>),
        compositions: (json['compositions'] as List<dynamic>? ?? [])
            .map((e) => Sequence.fromJson(e as Map<String, dynamic>))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'name': name,
        'assets': assets.map((a) => a.toJson()).toList(),
        'sequence': sequence.toJson(),
        'compositions': compositions.map((c) => c.toJson()).toList(),
      };
}
