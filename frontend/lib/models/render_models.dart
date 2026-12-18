/// Modelos de contrato para renderização final de mídia (MP4, MP3, WAV),
/// espelhando shared/schemas/render.schema.json.
enum RenderFormat {
  mp4('mp4', 'MP4 (Vídeo + Áudio)'),
  mp3('mp3', 'MP3 (Áudio)'),
  wav('wav', 'WAV (Áudio PCM)');

  const RenderFormat(this.extension, this.label);

  final String extension;
  final String label;

  static RenderFormat fromJson(String value) => RenderFormat.values.firstWhere(
        (e) => e.name == value,
        orElse: () => throw ArgumentError('RenderFormat inválido: $value'),
      );
}

enum RenderRangeMode {
  entire,
  range;

  static RenderRangeMode fromJson(String value) =>
      RenderRangeMode.values.firstWhere(
        (e) => e.name == value,
        orElse: () => throw ArgumentError('RenderRangeMode inválido: $value'),
      );
}

class RenderSettings {
  const RenderSettings({
    required this.format,
    required this.outputPath,
    this.rangeMode = RenderRangeMode.entire,
    this.rangeInFrame,
    this.rangeOutFrame,
    this.videoBitrateKbps = 8000,
    this.audioBitrateKbps = 192,
    this.fps,
    this.sampleRate = 48000,
    this.sequenceId,
    this.jobId,
  });

  final RenderFormat format;
  final String outputPath;
  final RenderRangeMode rangeMode;
  final int? rangeInFrame;
  final int? rangeOutFrame;
  final int? videoBitrateKbps;
  final int? audioBitrateKbps;
  final double? fps;
  final int sampleRate;
  final String? sequenceId;
  final String? jobId;

  RenderSettings copyWith({
    RenderFormat? format,
    String? outputPath,
    RenderRangeMode? rangeMode,
    int? rangeInFrame,
    int? rangeOutFrame,
    int? videoBitrateKbps,
    int? audioBitrateKbps,
    double? fps,
    int? sampleRate,
    String? sequenceId,
    String? jobId,
    bool clearRange = false,
    bool clearVideoBitrate = false,
    bool clearAudioBitrate = false,
    bool clearFps = false,
    bool clearSequenceId = false,
    bool clearJobId = false,
  }) {
    return RenderSettings(
      format: format ?? this.format,
      outputPath: outputPath ?? this.outputPath,
      rangeMode: rangeMode ?? this.rangeMode,
      rangeInFrame: clearRange ? null : (rangeInFrame ?? this.rangeInFrame),
      rangeOutFrame: clearRange ? null : (rangeOutFrame ?? this.rangeOutFrame),
      videoBitrateKbps: clearVideoBitrate
          ? null
          : (videoBitrateKbps ?? this.videoBitrateKbps),
      audioBitrateKbps: clearAudioBitrate
          ? null
          : (audioBitrateKbps ?? this.audioBitrateKbps),
      fps: clearFps ? null : (fps ?? this.fps),
      sampleRate: sampleRate ?? this.sampleRate,
      sequenceId: clearSequenceId ? null : (sequenceId ?? this.sequenceId),
      jobId: clearJobId ? null : (jobId ?? this.jobId),
    );
  }

  factory RenderSettings.fromJson(Map<String, dynamic> json) => RenderSettings(
        format: RenderFormat.fromJson(json['format'] as String),
        outputPath: json['output_path'] as String,
        rangeMode: json['range_mode'] != null
            ? RenderRangeMode.fromJson(json['range_mode'] as String)
            : RenderRangeMode.entire,
        rangeInFrame: (json['range_in_frame'] as num?)?.toInt(),
        rangeOutFrame: (json['range_out_frame'] as num?)?.toInt(),
        videoBitrateKbps: (json['video_bitrate_kbps'] as num?)?.toInt(),
        audioBitrateKbps: (json['audio_bitrate_kbps'] as num?)?.toInt(),
        fps: (json['fps'] as num?)?.toDouble(),
        sampleRate: (json['sample_rate'] as num?)?.toInt() ?? 48000,
        sequenceId: json['sequence_id'] as String?,
        jobId: json['job_id'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'format': format.name,
        'output_path': outputPath,
        'range_mode': rangeMode.name,
        'range_in_frame': rangeInFrame,
        'range_out_frame': rangeOutFrame,
        'video_bitrate_kbps': videoBitrateKbps,
        'audio_bitrate_kbps': audioBitrateKbps,
        'fps': fps,
        'sample_rate': sampleRate,
        'sequence_id': sequenceId,
        'job_id': jobId,
      };
}

class RenderResult {
  const RenderResult({
    required this.jobId,
    required this.outputPath,
    required this.format,
    required this.durationSec,
    required this.durationFrames,
    this.videoBitrateKbps,
    this.audioBitrateKbps,
    this.fps,
  });

  final String jobId;
  final String outputPath;
  final RenderFormat format;
  final double durationSec;
  final int durationFrames;
  final int? videoBitrateKbps;
  final int? audioBitrateKbps;
  final double? fps;

  factory RenderResult.fromJson(Map<String, dynamic> json) => RenderResult(
        jobId: json['job_id'] as String,
        outputPath: json['output_path'] as String,
        format: RenderFormat.fromJson(json['format'] as String),
        durationSec: (json['duration_sec'] as num).toDouble(),
        durationFrames: (json['duration_frames'] as num).toInt(),
        videoBitrateKbps: (json['video_bitrate_kbps'] as num?)?.toInt(),
        audioBitrateKbps: (json['audio_bitrate_kbps'] as num?)?.toInt(),
        fps: (json['fps'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'job_id': jobId,
        'output_path': outputPath,
        'format': format.name,
        'duration_sec': durationSec,
        'duration_frames': durationFrames,
        'video_bitrate_kbps': videoBitrateKbps,
        'audio_bitrate_kbps': audioBitrateKbps,
        'fps': fps,
      };
}

class RenderProgress {
  const RenderProgress({
    required this.jobId,
    required this.progress,
    required this.currentTimeSec,
    required this.totalTimeSec,
    this.status = 'rendering',
  });

  final String jobId;
  final double progress;
  final double currentTimeSec;
  final double totalTimeSec;
  final String status;

  factory RenderProgress.fromJson(Map<String, dynamic> json) {
    final rawProgress = (json['progress'] as num?)?.toDouble() ?? 0.0;
    return RenderProgress(
      jobId: json['job_id'] as String,
      progress: rawProgress.clamp(0.0, 1.0).toDouble(),
      currentTimeSec: (json['current_time_sec'] as num?)?.toDouble() ?? 0.0,
      totalTimeSec: (json['total_time_sec'] as num?)?.toDouble() ?? 0.0,
      status: (json['status'] as String?) ?? 'rendering',
    );
  }

  Map<String, dynamic> toJson() => {
        'job_id': jobId,
        'progress': progress,
        'current_time_sec': currentTimeSec,
        'total_time_sec': totalTimeSec,
        'status': status,
      };
}
