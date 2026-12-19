import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/project_models.dart';
import '../models/render_models.dart';
import '../state/timeline_controller.dart';
import 'ipc_client.dart';

/// Serviço de alto nível que conecta a UI Flutter ao sidecar Python via IPC.
class BackendService {
  BackendService({this._client});

  PythonIpcClient? _client;
  int _renderJobSeq = 0;

  bool get isConnected => _client?.isRunning ?? false;

  String generateRenderJobId() {
    _renderJobSeq++;
    return 'render-${DateTime.now().microsecondsSinceEpoch}-$_renderJobSeq';
  }

  String generateProxyJobId() {
    _renderJobSeq++;
    return 'proxy-${DateTime.now().microsecondsSinceEpoch}-$_renderJobSeq';
  }

  Future<void> ensureStarted() async {
    if (_client != null && _client!.isRunning) return;

    final sep = Platform.pathSeparator;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final bundledBackend = File(
      Platform.isWindows
          ? '$exeDir${sep}backend${sep}prisma_cut_backend.exe'
          : '$exeDir${sep}backend${sep}prisma_cut_backend',
    );
    final bundledBinDir = Directory('$exeDir${sep}bin');
    final env = <String, String>{};
    if (bundledBinDir.existsSync()) {
      final curPath = Platform.environment['PATH'] ?? '';
      env['PATH'] = '${bundledBinDir.path}${Platform.isWindows ? ';' : ':'}$curPath';
    }

    if (bundledBackend.existsSync()) {
      _client = PythonIpcClient(
        pythonExecutable: bundledBackend.path,
        backendEntrypoint: '',
      );
      await _client!.start(
        workingDirectory: bundledBackend.parent.path,
        environment: env.isEmpty ? null : env,
      );
      await _client!.call('ping');
      return;
    }

    final repoRoot = _resolveRepoRoot();
    final pythonExe = Platform.isWindows
        ? '$repoRoot\\backend\\.venv\\Scripts\\python.exe'
        : '$repoRoot/backend/.venv/bin/python';
    final entrypoint = Platform.isWindows
        ? '$repoRoot\\backend\\src\\main.py'
        : '$repoRoot/backend/src/main.py';

    _client = PythonIpcClient(
      pythonExecutable: File(pythonExe).existsSync() ? pythonExe : 'python',
      backendEntrypoint: entrypoint,
    );
    await _client!.start(
      workingDirectory: '$repoRoot${sep}backend${sep}src',
      environment: env.isEmpty ? null : env,
    );
    await _client!.call('ping');
  }

  String _resolveRepoRoot() {
    final sep = Platform.pathSeparator;
    final rootsToSearch = <Directory>[
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];

    for (final startDir in rootsToSearch) {
      var dir = startDir.absolute;
      for (var i = 0; i < 12; i++) {
        final entrypoint = File('${dir.path}${sep}backend${sep}src${sep}main.py');
        if (entrypoint.existsSync()) return dir.path;
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return Directory.current.path;
  }

  Future<MediaAsset> probeMedia(
    String filePath, {
    int sequenceTimebase = 30,
    bool sequenceNtsc = false,
  }) async {
    await ensureStarted();
    final res = await _client!.call('media.probe', {
      'file_path': filePath,
      'sequence_timebase': sequenceTimebase,
      'sequence_ntsc': sequenceNtsc,
    });
    return MediaAsset.fromJson(res);
  }

  Future<String> generateProxy(
    String filePath,
    String outputDir, {
    int height = 480,
    bool overwrite = false,
    String speedMode = 'balanced',
    bool useGpu = true,
    String? jobId,
    double? durationSec,
    ValueChanged<double>? onProgress,
  }) async {
    await ensureStarted();
    final resolvedJobId = jobId ?? generateProxyJobId();
    StreamSubscription<Map<String, dynamic>>? sub;
    if (onProgress != null) {
      sub = _client!.notifications.listen((msg) {
        if (msg['method'] != 'media.proxy_progress') return;
        final params = msg['params'];
        if (params is! Map<String, dynamic>) return;
        if (params['job_id'] != resolvedJobId) return;
        final rawPct = params['progress'];
        if (rawPct is num) {
          onProgress(rawPct.toDouble().clamp(0.0, 1.0));
        }
      });
    }
    try {
      final res = await _client!.call(
        'media.generate_proxy',
        {
          'file_path': filePath,
          'output_dir': outputDir,
          'height': height,
          'overwrite': overwrite,
          'speed_mode': speedMode,
          'use_gpu': useGpu,
          'job_id': resolvedJobId,
          if (durationSec != null && durationSec > 0) 'duration_sec': durationSec,
        },
        const Duration(minutes: 30),
      );
      return res['proxy_path'] as String;
    } finally {
      await sub?.cancel();
    }
  }

  Future<bool> cancelProxy(String jobId) async {
    if (!isConnected) return false;
    final res = await _client!.call('media.proxy_cancel', {'job_id': jobId});
    return res['cancelled'] == true;
  }

  Future<List<({double timeSec, String path})>> extractFilmstrip(
    String filePath,
    String outputDir, {
    required double durationSec,
    int height = 72,
    double intervalSec = 2.0,
    int maxFrames = 24,
  }) async {
    await ensureStarted();
    final res = await _client!.call(
      'media.extract_filmstrip',
      {
        'file_path': filePath,
        'output_dir': outputDir,
        'duration_sec': durationSec,
        'height': height,
        'interval_sec': intervalSec,
        'max_frames': maxFrames,
      },
      const Duration(minutes: 10),
    );
    final raw = res['frames'] as List<dynamic>? ?? const [];
    return [
      for (final item in raw)
        (
          timeSec: ((item as Map<String, dynamic>)['time_sec'] as num).toDouble(),
          path: item['path'] as String,
        ),
    ];
  }

  Future<WaveformPeaks> extractWaveform(
    String filePath, {
    int samplesPerBin = 256,
    int audioStreamIndex = 0,
  }) async {
    await ensureStarted();
    final res = await _client!.call(
      'audio.waveform',
      {
        'file_path': filePath,
        'samples_per_bin': samplesPerBin,
        'audio_stream_index': audioStreamIndex,
      },
      const Duration(minutes: 15),
    );
    return WaveformPeaks.fromJson(res);
  }

  Future<List<Clip>> detectSilence({
    required String filePath,
    required String assetId,
    int audioStreamIndex = 0,
    double thresholdDb = -40.0,
    int minSilenceMs = 500,
    int paddingBeforeMs = 100,
    int paddingAfterMs = 150,
    bool useVad = true,
    bool rippleDelete = true,
    int timebase = 30,
    bool ntsc = false,
    int? rangeInFrame,
    int? rangeOutFrame,
  }) async {
    await ensureStarted();
    final res = await _client!.call('audio.detect_silence', {
      'file_path': filePath,
      'asset_id': assetId,
      'audio_stream_index': audioStreamIndex,
      'threshold_db': thresholdDb,
      'min_silence_ms': minSilenceMs,
      'padding_before_ms': paddingBeforeMs,
      'padding_after_ms': paddingAfterMs,
      'use_vad': useVad,
      'ripple_delete': rippleDelete,
      'timebase': timebase,
      'ntsc': ntsc,
      'range_in_frame': ?rangeInFrame,
      'range_out_frame': ?rangeOutFrame,
    });
    final rawClips = res['clips'] as List<dynamic>;
    return rawClips.map((e) => Clip.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<String> exportPremiereXml(Project project, String outputPath) async {
    await ensureStarted();
    final res = await _client!.call('xml.export_premiere', {
      'project': project.toJson(),
      'output_path': outputPath,
    });
    return res['output_path'] as String;
  }

  Future<RenderResult> renderMedia(
    Project project,
    RenderSettings settings, {
    void Function(RenderProgress progress)? onProgress,
  }) async {
    await ensureStarted();
    final jobId = (settings.jobId != null && settings.jobId!.trim().isNotEmpty)
        ? settings.jobId!
        : generateRenderJobId();
    final effectiveSettings = settings.copyWith(jobId: jobId);

    StreamSubscription<Map<String, dynamic>>? sub;
    if (onProgress != null) {
      sub = _client!.notifications.listen((msg) {
        if (msg['method'] != 'render.progress') return;
        final rawParams = msg['params'];
        if (rawParams is! Map<String, dynamic>) return;
        if (rawParams['job_id'] != jobId) return;
        try {
          onProgress(RenderProgress.fromJson(rawParams));
        } catch (_) {
          // Ignora notificação de progresso malformada
        }
      });
    }

    try {
      final res = await _client!.call(
        'media.render',
        {
          'project': project.toJson(),
          'settings': effectiveSettings.toJson(),
        },
        null,
      );
      return RenderResult.fromJson(res);
    } finally {
      await sub?.cancel();
    }
  }

  Future<bool> cancelRender(String jobId) async {
    if (!isConnected) return false;
    final res = await _client!.call('media.render_cancel', {
      'job_id': jobId,
    });
    return (res['cancelled'] as bool?) ?? false;
  }

  Future<void> dispose() async {
    await _client?.dispose();
    _client = null;
  }
}
