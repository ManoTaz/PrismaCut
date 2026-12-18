import 'dart:async';
import 'dart:io';

import 'package:editor_de_cortes/core/theme.dart';
import 'package:editor_de_cortes/main.dart';
import 'package:editor_de_cortes/models/project_models.dart';
import 'package:editor_de_cortes/models/render_models.dart';
import 'package:editor_de_cortes/services/backend_service.dart';
import 'package:editor_de_cortes/services/ipc_client.dart';
import 'package:editor_de_cortes/ui/render_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeIpcClient extends PythonIpcClient {
  _FakeIpcClient()
      : super(pythonExecutable: 'python', backendEntrypoint: 'main.py');

  final List<({String method, Map<String, dynamic>? params, Duration? timeout})>
      calls = [];

  final StreamController<Map<String, dynamic>> _fakeNotifications =
      StreamController<Map<String, dynamic>>.broadcast();

  Completer<Map<String, dynamic>>? pendingRenderCompleter;
  bool cancelReturnValue = true;

  @override
  bool get isRunning => true;

  @override
  Stream<Map<String, dynamic>> get notifications => _fakeNotifications.stream;

  void emitNotification(Map<String, dynamic> msg) {
    _fakeNotifications.add(msg);
  }

  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? params,
    Duration? timeout = const Duration(seconds: 180),
  ]) async {
    calls.add((method: method, params: params, timeout: timeout));
    if (method == 'media.render') {
      final completer = Completer<Map<String, dynamic>>();
      pendingRenderCompleter = completer;
      return completer.future;
    }
    if (method == 'media.render_cancel') {
      return {
        'cancelled': cancelReturnValue,
        'job_id': params?['job_id'],
      };
    }
    return {};
  }

  @override
  Future<void> dispose() async {
    await _fakeNotifications.close();
  }
}

Project _buildSampleProject({int durationFrames = 150}) {
  return Project(
    name: 'Projeto Render',
    assets: [
      MediaAsset(
        id: 'v1_asset',
        type: MediaType.video,
        filePath: r'C:\media\clip.mp4',
        width: 1920,
        height: 1080,
        fpsNum: 30,
        fpsDen: 1,
        channels: 2,
        durationFrames: durationFrames,
      ),
    ],
    sequence: Sequence(
      id: 'seq-main',
      name: 'Sequência Principal',
      timebase: 30,
      ntsc: false,
      width: 1920,
      height: 1080,
      videoTracks: [
        Track(
          id: 'v1',
          index: 0,
          name: 'V1',
          clips: durationFrames > 0
              ? [
                  Clip(
                    id: 'c1',
                    assetId: 'v1_asset',
                    startFrame: 0,
                    endFrame: durationFrames,
                    inFrame: 0,
                    outFrame: durationFrames,
                  ),
                ]
              : const [],
        ),
      ],
      audioTracks: const [
        Track(id: 'a1', index: 0, name: 'A1'),
      ],
    ),
    compositions: [
      Sequence(
        id: 'comp-2',
        name: 'Corte Vertical',
        timebase: 24,
        ntsc: false,
        width: 1080,
        height: 1920,
        videoTracks: [
          Track(
            id: 'cv1',
            index: 0,
            name: 'V1',
            clips: durationFrames > 0
                ? [
                    Clip(
                      id: 'cc1',
                      assetId: 'v1_asset',
                      startFrame: 0,
                      endFrame: 96,
                      inFrame: 0,
                      outFrame: 96,
                    ),
                  ]
                : const [],
          ),
        ],
      ),
    ],
  );
}

File _layoutConfigFile() {
  final sep = Platform.pathSeparator;
  if (Platform.isWindows) {
    final appData = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    return File('$appData${sep}EditorDeCortes${sep}layout.json');
  }
  final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
  if (Platform.isMacOS) {
    return File('$home/Library/Application Support/EditorDeCortes/layout.json');
  }
  return File('$home/.config/editor_de_cortes/layout.json');
}

void _isolateLayoutFileForTest() {
  final f = _layoutConfigFile();
  final existed = f.existsSync();
  final backup = existed ? f.readAsStringSync() : null;
  if (existed) f.deleteSync();
  addTearDown(() {
    if (backup != null) {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(backup);
    } else if (f.existsSync()) {
      f.deleteSync();
    }
  });
}

Future<void> _flushIo(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
  }
}

void main() {
  group('Render models JSON round-trip', () {
    test('RenderSettings round-trips all fields including range and nulls', () {
      const full = RenderSettings(
        format: RenderFormat.mp4,
        outputPath: r'C:\exports\final.mp4',
        rangeMode: RenderRangeMode.range,
        rangeInFrame: 30,
        rangeOutFrame: 120,
        videoBitrateKbps: 12000,
        audioBitrateKbps: 256,
        fps: 29.97,
        sampleRate: 44100,
        sequenceId: 'comp-2',
        jobId: 'job-123',
      );

      final json = full.toJson();
      expect(json['format'], 'mp4');
      expect(json['output_path'], r'C:\exports\final.mp4');
      expect(json['range_mode'], 'range');
      expect(json['range_in_frame'], 30);
      expect(json['range_out_frame'], 120);
      expect(json['video_bitrate_kbps'], 12000);
      expect(json['audio_bitrate_kbps'], 256);
      expect(json['fps'], 29.97);
      expect(json['sample_rate'], 44100);
      expect(json['sequence_id'], 'comp-2');
      expect(json['job_id'], 'job-123');

      final restored = RenderSettings.fromJson(json);
      expect(restored.format, RenderFormat.mp4);
      expect(restored.outputPath, full.outputPath);
      expect(restored.rangeMode, RenderRangeMode.range);
      expect(restored.rangeInFrame, 30);
      expect(restored.rangeOutFrame, 120);
      expect(restored.videoBitrateKbps, 12000);
      expect(restored.audioBitrateKbps, 256);
      expect(restored.fps, closeTo(29.97, 1e-6));
      expect(restored.sampleRate, 44100);
      expect(restored.sequenceId, 'comp-2');
      expect(restored.jobId, 'job-123');

      final wav = RenderSettings.fromJson({
        'format': 'wav',
        'output_path': '/tmp/out.wav',
      });
      expect(wav.format, RenderFormat.wav);
      expect(wav.rangeMode, RenderRangeMode.entire);
      expect(wav.sampleRate, 48000);
      expect(wav.videoBitrateKbps, isNull);
    });

    test('RenderResult and RenderProgress round-trip and clamp progress', () {
      const result = RenderResult(
        jobId: 'job-1',
        outputPath: r'C:\exports\audio.mp3',
        format: RenderFormat.mp3,
        durationSec: 12.5,
        durationFrames: 375,
        videoBitrateKbps: null,
        audioBitrateKbps: 320,
        fps: null,
      );
      final restoredResult = RenderResult.fromJson(result.toJson());
      expect(restoredResult.jobId, 'job-1');
      expect(restoredResult.format, RenderFormat.mp3);
      expect(restoredResult.durationSec, 12.5);
      expect(restoredResult.durationFrames, 375);
      expect(restoredResult.audioBitrateKbps, 320);
      expect(restoredResult.videoBitrateKbps, isNull);

      final overProgress = RenderProgress.fromJson({
        'job_id': 'job-1',
        'progress': 1.4,
        'current_time_sec': 5.0,
        'total_time_sec': 10.0,
        'status': 'rendering',
      });
      expect(overProgress.progress, 1.0);

      final underProgress = RenderProgress.fromJson({
        'job_id': 'job-1',
        'progress': -0.2,
        'current_time_sec': 0.0,
        'total_time_sec': 10.0,
      });
      expect(underProgress.progress, 0.0);
      expect(underProgress.status, 'rendering');
    });
  });

  group('PythonIpcClient & BackendService render integration', () {
    test('PythonIpcClient ignores malformed lines, emits notifications, and closes on dispose', () async {
      final client = PythonIpcClient(
        pythonExecutable: 'python',
        backendEntrypoint: 'main.py',
      );
      final received = <Map<String, dynamic>>[];
      var streamDone = false;
      final sub = client.notifications.listen(
        received.add,
        onDone: () => streamDone = true,
      );

      // Linhas vazias, texto livre e JSON inválido não devem quebrar a assinatura
      client.handleLineForTest('');
      client.handleLineForTest('   ');
      client.handleLineForTest('FFmpeg warning: non-json log line');
      client.handleLineForTest('{broken json');
      client.handleLineForTest('[1, 2, 3]');
      client.handleLineForTest('{"method": "render.progress", "params": {"job_id": "j1", "progress": 0.5, "current_time_sec": 5.0, "total_time_sec": 10.0}}');
      client.handleLineForTest('{"id": 999, "result": {"ignored": true}}');

      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      expect(received.first['method'], 'render.progress');
      expect((received.first['params'] as Map<String, dynamic>)['job_id'], 'j1');

      await client.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(streamDone, isTrue);
      await sub.cancel();
    });

    test('BackendService.renderMedia generates job_id, filters progress, uses null timeout, and supports cancelRender', () async {
      final fake = _FakeIpcClient();
      final service = BackendService(client: fake);
      addTearDown(service.dispose);

      final proj = _buildSampleProject();
      final progressEvents = <RenderProgress>[];

      final future = service.renderMedia(
        proj,
        const RenderSettings(
          format: RenderFormat.mp4,
          outputPath: r'C:\out\video.mp4',
          sequenceId: 'seq-main',
        ),
        onProgress: progressEvents.add,
      );

      await Future<void>.delayed(Duration.zero);
      expect(fake.calls, hasLength(1));
      final renderCall = fake.calls.first;
      expect(renderCall.method, 'media.render');
      expect(renderCall.timeout, isNull);

      final sentSettings =
          renderCall.params!['settings'] as Map<String, dynamic>;
      final jobId = sentSettings['job_id'] as String?;
      expect(jobId, isNotNull);
      expect(jobId, isNotEmpty);

      // Notificação de outro job deve ser ignorada
      fake.emitNotification({
        'method': 'render.progress',
        'params': {
          'job_id': 'other-job',
          'progress': 0.9,
          'current_time_sec': 4.5,
          'total_time_sec': 5.0,
        },
      });
      fake.emitNotification({
        'method': 'render.progress',
        'params': {
          'job_id': jobId,
          'progress': 0.4,
          'current_time_sec': 2.0,
          'total_time_sec': 5.0,
        },
      });

      await Future<void>.delayed(Duration.zero);
      expect(progressEvents, hasLength(1));
      expect(progressEvents.first.jobId, jobId);
      expect(progressEvents.first.progress, 0.4);

      final cancelled = await service.cancelRender(jobId!);
      expect(cancelled, isTrue);
      expect(fake.calls.last.method, 'media.render_cancel');
      expect(fake.calls.last.params, {'job_id': jobId});

      fake.pendingRenderCompleter!.complete({
        'job_id': jobId,
        'output_path': r'C:\out\video.mp4',
        'format': 'mp4',
        'duration_sec': 5.0,
        'duration_frames': 150,
        'video_bitrate_kbps': 8000,
        'audio_bitrate_kbps': 192,
        'fps': 30.0,
      });

      final res = await future;
      expect(res.jobId, jobId);
      expect(res.durationFrames, 150);
    });
  });

  group('RenderDialog UI behavior', () {
    testWidgets('switches controls per format, syncs output extension, and validates custom range/bitrate', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final proj = _buildSampleProject();
      RenderSettings? captured;

      await tester.pumpWidget(
        MaterialApp(
          theme: EditorTheme.build(),
          home: Scaffold(
            body: RenderDialog(
              project: proj,
              sequence: proj.sequence,
              rangeInFrame: null,
              rangeOutFrame: null,
              onPickOutputPath: ({required format, required suggestedFileName}) async =>
                  'C:\\Exports\\$suggestedFileName',
              onStartRender: (settings, _) async {
                captured = settings;
                return RenderResult(
                  jobId: settings.jobId!,
                  outputPath: settings.outputPath,
                  format: settings.format,
                  durationSec: 2.0,
                  durationFrames: 60,
                );
              },
              onCancelRender: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // MP4 mostra bitrate de vídeo, FPS e bitrate de áudio
      expect(find.text('Bitrate de vídeo'), findsOneWidget);
      expect(find.text('FPS'), findsOneWidget);
      expect(find.text('Bitrate de áudio'), findsOneWidget);

      // Escolhe caminho via picker -> preenche .mp4
      await tester.tap(find.text('Escolher...'));
      await tester.pumpAndSettle();
      expect(find.text(r'C:\Exports\Projeto Render.mp4'), findsOneWidget);

      // Troca para MP3 -> oculta vídeo/FPS e atualiza extensão para .mp3
      await tester.tap(find.text('MP3 (Áudio)'));
      await tester.pumpAndSettle();
      expect(find.text('Bitrate de vídeo'), findsNothing);
      expect(find.text('FPS'), findsNothing);
      expect(find.text('Bitrate de áudio'), findsOneWidget);
      expect(find.text(r'C:\Exports\Projeto Render.mp3'), findsOneWidget);

      // Troca para WAV -> oculta bitrate de áudio, exibe PCM label e atualiza extensão para .wav
      await tester.tap(find.text('WAV (Áudio PCM)'));
      await tester.pumpAndSettle();
      expect(find.text('Bitrate de áudio'), findsNothing);
      expect(find.text('PCM 16-bit estéreo sem perdas'), findsOneWidget);
      expect(find.text(r'C:\Exports\Projeto Render.wav'), findsOneWidget);

      // Volta para MP4 -> restaura .mp4
      await tester.tap(find.text('MP4 (Vídeo + Áudio)'));
      await tester.pumpAndSettle();
      expect(find.text(r'C:\Exports\Projeto Render.mp4'), findsOneWidget);

      // Trecho I/O marcado deve estar desabilitado sem rangeIn/rangeOut
      await tester.tap(find.text('Trecho I/O marcado'));
      await tester.pumpAndSettle();
      expect(find.text('Nenhum I/O marcado'), findsOneWidget);

      // Intervalo personalizado: start >= end mostra erro e impede render
      await tester.tap(find.text('Intervalo personalizado'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Frame inicial'), '90');
      await tester.enterText(
          find.widgetWithText(TextField, 'Frame final'), '30');
      await tester.pumpAndSettle();
      expect(find.text('Informe frames válidos (0 <= início < fim).'),
          findsOneWidget);
      await tester.tap(find.text('Renderizar'));
      await tester.pumpAndSettle();
      expect(captured, isNull);

      // Corrige intervalo válido [30, 90)
      await tester.enterText(
          find.widgetWithText(TextField, 'Frame inicial'), '30');
      await tester.enterText(
          find.widgetWithText(TextField, 'Frame final'), '90');
      await tester.pumpAndSettle();
      expect(find.text('Informe frames válidos (0 <= início < fim).'),
          findsNothing);

      // Seleciona bitrate de vídeo 'Personalizado' e valida faixa [200..100000]
      await tester.tap(find.text('8000 kbps'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Personalizado').last);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Bitrate personalizado (kbps)'),
          '100');
      await tester.pumpAndSettle();
      expect(
          find.text('Bitrate de vídeo deve estar entre 200 e 100000 kbps.'),
          findsOneWidget);
      await tester.tap(find.text('Renderizar'));
      await tester.pumpAndSettle();
      expect(captured, isNull);

      await tester.enterText(
          find.widgetWithText(TextField, 'Bitrate personalizado (kbps)'),
          '3000');
      await tester.pumpAndSettle();
      expect(
          find.text('Bitrate de vídeo deve estar entre 200 e 100000 kbps.'),
          findsNothing);

      // Inicia renderização válida
      await tester.tap(find.text('Renderizar'));
      await tester.pumpAndSettle();
      expect(captured, isNotNull);
      expect(captured!.format, RenderFormat.mp4);
      expect(captured!.rangeMode, RenderRangeMode.range);
      expect(captured!.rangeInFrame, 30);
      expect(captured!.rangeOutFrame, 90);
      expect(captured!.videoBitrateKbps, 3000);
      expect(captured!.sequenceId, 'seq-main');
      expect(captured!.jobId, isNotNull);
      expect(find.text('Renderização concluída com sucesso!'), findsOneWidget);
    });

    testWidgets('Trecho I/O marcado works when valid, tracks progress, blocks dismissal during render, and cancels with job_id', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final proj = _buildSampleProject();
      final activeComp = proj.compositions.first;
      final renderCompleter = Completer<RenderResult>();
      void Function(RenderProgress)? progressSink;
      String? startedJobId;
      String? cancelledJobId;

      await tester.pumpWidget(
        MaterialApp(
          theme: EditorTheme.build(),
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  showDialog<RenderResult>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => RenderDialog(
                      project: proj,
                      sequence: activeComp,
                      rangeInFrame: 12,
                      rangeOutFrame: 60,
                      initialOutputPath: r'C:\out\comp.mp4',
                      onStartRender: (settings, onProgress) {
                        startedJobId = settings.jobId;
                        progressSink = onProgress;
                        expect(settings.sequenceId, 'comp-2');
                        expect(settings.rangeMode, RenderRangeMode.range);
                        expect(settings.rangeInFrame, 12);
                        expect(settings.rangeOutFrame, 60);
                        return renderCompleter.future;
                      },
                      onCancelRender: (jobId) async {
                        cancelledJobId = jobId;
                        return true;
                      },
                    ),
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Trecho I/O marcado'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Renderizar'));
      await tester.pump();

      expect(startedJobId, isNotNull);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      expect(find.text('Cancelar'), findsOneWidget);

      // PopScope bloqueia fechamento com Esc durante renderização ativa
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(RenderDialog), findsOneWidget);

      // Atualiza progresso
      progressSink!(RenderProgress(
        jobId: startedJobId!,
        progress: 0.55,
        currentTimeSec: 1.1,
        totalTimeSec: 2.0,
      ));
      await tester.pump();
      expect(find.text('55%'), findsOneWidget);

      // Cancela renderização
      await tester.tap(find.text('Cancelar'));
      await tester.pump();
      expect(cancelledJobId, startedJobId);
      expect(find.text('Cancelando...'), findsOneWidget);

      renderCompleter.completeError(
        IpcException(-32000, 'Renderização cancelada pelo usuário.'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Renderização cancelada pelo usuário.'), findsOneWidget);

      // Após finalizar/cancelar, Fechar fecha o diálogo normalmente
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(find.byType(RenderDialog), findsNothing);
    });
  });

  group('EditorWorkspacePage render button & responsive layout', () {
    testWidgets('shows Renderizar... adjacent to Exportar XML without overflow at 800x600 and 1024x700 and opens RenderDialog', (tester) async {
      _isolateLayoutFileForTest();
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1.0;

      final proj = _buildSampleProject(durationFrames: 0);

      for (final size in const [Size(800, 600), Size(1024, 700)]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: EditorTheme.build(),
            home: EditorWorkspacePage(
              key: ValueKey('${size.width}x${size.height}'),
              initialProject: proj,
            ),
          ),
        );
        await _flushIo(tester);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull,
            reason: 'Sem overflow em ${size.width}x${size.height}');
        expect(find.text('Renderizar...'), findsOneWidget);
        expect(find.text('Exportar XML'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Renderizar...')).dx,
          lessThan(tester.getTopLeft(find.text('Exportar XML')).dx),
        );

        await tester.tap(find.text('Renderizar...'));
        await tester.pumpAndSettle();
        expect(find.byType(RenderDialog), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(const SizedBox.shrink());
        await _flushIo(tester);
      }
    });
  });
}
