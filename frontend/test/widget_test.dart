import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:editor_de_cortes/core/theme.dart';
import 'package:editor_de_cortes/main.dart';
import 'package:editor_de_cortes/models/project_models.dart';
import 'package:editor_de_cortes/services/preferences_service.dart';
import 'package:editor_de_cortes/services/update_service.dart';
import 'package:editor_de_cortes/state/timeline_controller.dart';
import 'package:editor_de_cortes/ui/inspector/inspector_panel.dart';
import 'package:editor_de_cortes/ui/media_bin/media_bin_panel.dart';
import 'package:editor_de_cortes/ui/player/preview_panel.dart';
import 'package:editor_de_cortes/ui/presets/presets_panel.dart';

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

Future<void> _flushIo(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump();
  }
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

Project _sampleProject() {
  return Project(
    name: 'Projeto Teste',
    assets: const [
      MediaAsset(
        id: 'a1',
        type: MediaType.video,
        filePath: r'C:\media\intro_clip.mp4',
        durationFrames: 90,
      ),
      MediaAsset(
        id: 'a2',
        type: MediaType.audio,
        filePath: r'C:\media\voiceover.wav',
        durationFrames: 60,
      ),
      MediaAsset(
        id: 'a3',
        type: MediaType.image,
        filePath: r'C:\media\logo.png',
        durationFrames: 150,
      ),
    ],
    sequence: Sequence(
      name: 'Seq 01',
      timebase: 30,
      ntsc: false,
      width: 1920,
      height: 1080,
      videoTracks: [
        Track(
          id: 'v1',
          index: 0,
          name: 'V1',
          clips: [
            Clip(
              id: 'c1',
              assetId: 'a1',
              startFrame: 0,
              endFrame: 30,
              inFrame: 0,
              outFrame: 30,
              posX: 40,
              posY: -20,
              volumeDb: -3.0,
            ),
            Clip(
              id: 'c2',
              assetId: 'a1',
              startFrame: 30,
              endFrame: 60,
              inFrame: 30,
              outFrame: 60,
            ),
          ],
        ),
      ],
      audioTracks: const [
        Track(id: 'a1_trk', index: 0, name: 'A1'),
      ],
    ),
  );
}

void main() {
  testWidgets('EditorDeCortesApp renders welcome and workspace smoke test', (WidgetTester tester) async {
    _isolateLayoutFileForTest();
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const EditorDeCortesApp());
    expect(find.text('Criar Projeto'), findsOneWidget);

    await tester.tap(find.text('Criar Projeto'));
    await tester.pumpAndSettle();

    expect(find.byType(EditorWorkspacePage), findsOneWidget);
    expect(find.text('Seleção [V]'), findsOneWidget);
    expect(find.text('Snap: ON'), findsOneWidget);
    expect(find.text('0 clipes • 00:00:00:00'), findsOneWidget);
    expect(find.text('1920x1080 @ 30fps'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('MediaBinPanel supports type filters, search clear, usage badges at 200px width', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final proj = _sampleProject();
    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: MediaBinPanel(
            width: 200,
            assets: proj.assets,
            filmstrips: const {},
            timebase: 30,
            isImporting: false,
            usageCounts: const {'a1': 2},
            onImportPressed: () {},
            onAddAssetToTimeline: (_) {},
            onPreviewAsset: (_) {},
            onRemoveAsset: (_) {},
            onRelocateAsset: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Presets'), findsNothing);
    expect(find.text('intro_clip.mp4'), findsOneWidget);
    expect(find.text('voiceover.wav'), findsOneWidget);
    expect(find.text('logo.png'), findsOneWidget);
    expect(find.text('2x'), findsOneWidget);

    await tester.tap(find.text('Vídeo'));
    await tester.pumpAndSettle();
    expect(find.text('intro_clip.mp4'), findsOneWidget);
    expect(find.text('voiceover.wav'), findsNothing);
    expect(find.text('logo.png'), findsNothing);

    await tester.tap(find.text('Áudio'));
    await tester.pumpAndSettle();
    expect(find.text('voiceover.wav'), findsOneWidget);
    expect(find.text('intro_clip.mp4'), findsNothing);

    await tester.tap(find.text('Todos'));
    await tester.pumpAndSettle();
    expect(find.text('intro_clip.mp4'), findsOneWidget);
    expect(find.text('voiceover.wav'), findsOneWidget);
    expect(find.text('logo.png'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'logo');
    await tester.pumpAndSettle();
    expect(find.text('logo.png'), findsOneWidget);
    expect(find.text('intro_clip.mp4'), findsNothing);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('intro_clip.mp4'), findsOneWidget);
    expect(find.text('logo.png'), findsOneWidget);
  });

  testWidgets('InspectorPanel summary card, disable switch, copy/paste attributes, and transform helpers work', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = TimelineController(initialProject: _sampleProject());
    addTearDown(ctrl.dispose);
    ctrl.selectClip('c1');

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => InspectorPanel(controller: ctrl),
          ),
        ),
      ),
    );

    expect(find.text('In: 00:00:00:00'), findsOneWidget);
    expect(find.text('Out: 00:00:01:00'), findsOneWidget);
    expect(find.text('Duração: 00:00:01:00 (30f)'), findsOneWidget);
    expect(find.text('Clipe Ativo'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].disabled, isTrue);
    expect(find.text('Clipe Desativado'), findsOneWidget);

    await tester.tap(find.text('Centralizar (0,0)'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].posX, 0.0);
    expect(ctrl.sequence.videoTracks[0].clips[0].posY, 0.0);

    await tester.tap(find.text('-90°'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].rotationDeg, -90.0);

    await tester.tap(find.text('+90°'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].rotationDeg, 0.0);

    await tester.tap(find.text('Copiar Atributos'));
    await tester.pumpAndSettle();
    expect(ctrl.hasCopiedAttributes, isTrue);

    ctrl.selectClip('c2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Colar Atributos'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[1].volumeDb, -3.0);
  });

  testWidgets('Workspace shortcuts update status bar and do not fire while TextField is focused', (WidgetTester tester) async {
    _isolateLayoutFileForTest();
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmpDir = Directory.systemTemp.createTempSync('edc_widget_test_');
    addTearDown(() => tmpDir.deleteSync(recursive: true));
    final imgFile = File('${tmpDir.path}${Platform.pathSeparator}banner.png');
    imgFile.writeAsBytesSync(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    ));

    final emptyClipsProject = Project(
      name: 'Projeto Atalhos',
      assets: [
        MediaAsset(
          id: 'img1',
          type: MediaType.image,
          filePath: imgFile.path,
          durationFrames: 150,
        ),
      ],
      sequence: const Sequence(
        name: 'Seq 01',
        timebase: 30,
        ntsc: false,
        width: 1920,
        height: 1080,
        videoTracks: [Track(id: 'v1', index: 0, name: 'V1')],
        audioTracks: [Track(id: 'a1', index: 0, name: 'A1')],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: EditorWorkspacePage(initialProject: emptyClipsProject),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Seleção [V]'), findsOneWidget);
    expect(find.text('• Não salvo'), findsNothing);

    // Add image asset to timeline (after initial layout so ScrollPosition has viewportDimension)
    await tester.tap(find.byIcon(Icons.playlist_add));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('• Não salvo'), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);

    // Tool shortcuts update status bar
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.pumpAndSettle();
    expect(find.text('Navalha [C]'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.pumpAndSettle();
    expect(find.text('Seleção [V]'), findsOneWidget);

    // Ctrl+A selects all clips and updates status bar selection count + duration
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('1 clipe • 00:00:05:00'), findsOneWidget);

    // Focus Media Bin search TextField: shortcuts like 'c' and Escape must be ignored
    await tester.tap(find.widgetWithText(TextField, 'Buscar mídia...'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Seleção [V]'), findsOneWidget);
    expect(find.text('1 clipe • 00:00:05:00'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('PresetsPanel renders independently, filters, applies, saves, and removes presets', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const p1 = TransformPreset(id: 'p1', name: 'Zoom Facial', scale: 1.35, posX: 0, posY: -40);
    const p2 = TransformPreset(id: 'p2', name: 'Canto Inferior', scale: 0.5, posX: 300, posY: 200);
    final applied = <String>[];
    final removed = <String>[];
    var savedCount = 0;

    Widget buildPanel({required bool canApply}) => MaterialApp(
          theme: EditorTheme.build(),
          home: Scaffold(
            body: PresetsPanel(
              presets: const [p1, p2],
              canApplyToSelection: canApply,
              onApplyPreset: (p) => applied.add(p.id),
              onSaveFromSelection: () => savedCount++,
              onRemovePreset: (p) => removed.add(p.id),
            ),
          ),
        );

    // Sem seleção válida: botão aplicar desabilitado e botão '+' oculto
    await tester.pumpWidget(buildPanel(canApply: false));
    expect(find.text('Presets'), findsOneWidget);
    expect(find.text('Zoom Facial'), findsOneWidget);
    expect(find.text('Canto Inferior'), findsOneWidget);
    expect(find.byIcon(Icons.add), findsNothing);

    await tester.tap(find.byIcon(Icons.auto_fix_high).first);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(applied, isEmpty);

    // Com seleção válida: filtro de busca, aplicar, salvar e excluir funcionam
    await tester.pumpWidget(buildPanel(canApply: true));
    expect(find.byIcon(Icons.add), findsOneWidget);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(savedCount, 1);

    await tester.enterText(find.widgetWithText(TextField, 'Buscar preset...'), 'Zoom');
    await tester.pumpAndSettle();
    expect(find.text('Zoom Facial'), findsOneWidget);
    expect(find.text('Canto Inferior'), findsNothing);

    await tester.tap(find.byIcon(Icons.auto_fix_high));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(applied, ['p1']);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('Canto Inferior'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.delete_outline).last);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(removed, ['p2']);
  });

  testWidgets('EditorWorkspacePage supports 4 modular panels, hide/show, reorder over hidden, layout persistence, and 1024x700', (WidgetTester tester) async {
    _isolateLayoutFileForTest();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmpDir = Directory.systemTemp.createTempSync('edc_modular_test_');
    addTearDown(() {
      PaintingBinding.instance.imageCache.clear();
      try {
        tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final imgFile = File('${tmpDir.path}${Platform.pathSeparator}card.png');
    imgFile.writeAsBytesSync(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    ));

    // Clipes em [30..60] com playhead em 0 para não acionar player nativo em testes unitários
    final proj = Project(
      name: 'Modular Test',
      assets: [
        MediaAsset(id: 'img1', type: MediaType.image, filePath: imgFile.path, durationFrames: 30),
        const MediaAsset(id: 'aud1', type: MediaType.audio, filePath: r'C:\media\a.wav', durationFrames: 30),
      ],
      sequence: Sequence(
        name: 'Seq 01',
        timebase: 30,
        ntsc: false,
        width: 1920,
        height: 1080,
        videoTracks: [
          Track(
            id: 'v1',
            index: 0,
            name: 'V1',
            clips: [Clip(id: 'vc1', assetId: 'img1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
          Track(
            id: 'v2',
            index: 1,
            name: 'V2',
            locked: true,
            clips: [Clip(id: 'vc2', assetId: 'img1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
        ],
        audioTracks: [
          Track(
            id: 'a1',
            index: 0,
            name: 'A1',
            clips: [Clip(id: 'ac1', assetId: 'aud1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: EditorWorkspacePage(key: const ValueKey('with_unlocked'), initialProject: proj),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();

    expect(find.byType(MediaBinPanel), findsOneWidget);
    expect(find.byType(PresetsPanel), findsOneWidget);
    expect(find.byType(PreviewPanel), findsOneWidget);
    expect(find.byType(InspectorPanel), findsOneWidget);

    // Verifica ordem inicial: Mídia -> Presets -> Monitor -> Controles de Efeito
    expect(tester.getTopLeft(find.byType(MediaBinPanel)).dx,
        lessThan(tester.getTopLeft(find.byType(PresetsPanel)).dx));
    expect(tester.getTopLeft(find.byType(PresetsPanel)).dx,
        lessThan(tester.getTopLeft(find.byType(PreviewPanel)).dx));
    expect(tester.getTopLeft(find.byType(PreviewPanel)).dx,
        lessThan(tester.getTopLeft(find.byType(InspectorPanel)).dx));

    // Oculta Presets pelo botão de fechar no cabeçalho do painel
    await tester.tap(
      find.descendant(of: find.byType(PresetsPanel), matching: find.byTooltip('Ocultar painel')),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PresetsPanel), findsNothing);

    // Move Mídia para a direita: deve pular o painel oculto 'presets' e trocar com 'preview'
    await tester.tap(
      find.descendant(
        of: find.byType(MediaBinPanel),
        matching: find.byTooltip('Mover painel para a direita'),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(PreviewPanel)).dx,
        lessThan(tester.getTopLeft(find.byType(MediaBinPanel)).dx));

    // Reexibe Presets pelo menu Layout e oculta/reexibe Mídia pelo menu Layout
    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuItem<String> && w.value == 'toggle_presets'));
    await _flushIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PresetsPanel), findsOneWidget);

    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuItem<String> && w.value == 'toggle_media'));
    await _flushIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(MediaBinPanel), findsNothing);

    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuItem<String> && w.value == 'toggle_media'));
    await _flushIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(MediaBinPanel), findsOneWidget);

    // Persiste layout.json via PreferencesService
    final savedLayout = await tester.runAsync(PreferencesService.loadLayout);
    expect(savedLayout, isNotNull);
    expect(savedLayout!.panelOrder, ['preview', 'presets', 'media', 'audioMeter', 'inspector']);
    expect(savedLayout.showMediaBin, isTrue);
    expect(savedLayout.showPresets, isTrue);

    // Responsividade em 1024x700 com todos os painéis e com Preview oculto (sem overflow)
    tester.view.physicalSize = const Size(1024, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Layout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is PopupMenuItem<String> && w.value == 'toggle_preview'));
    await _flushIo(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PreviewPanel), findsNothing);
    expect(tester.takeException(), isNull);

    // Desmonta antes do teardown para evitar bloqueio de arquivos temporários no Windows
    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('EditorWorkspacePage sets PresetsPanel.canApplyToSelection only for unlocked video clips', (WidgetTester tester) async {
    _isolateLayoutFileForTest();
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmpDir = Directory.systemTemp.createTempSync('edc_can_apply_');
    addTearDown(() {
      PaintingBinding.instance.imageCache.clear();
      try {
        tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final imgFile = File('${tmpDir.path}${Platform.pathSeparator}card.png');
    imgFile.writeAsBytesSync(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    ));

    final lockedAndAudioOnly = Project(
      name: 'Locked & Audio Only',
      assets: [
        MediaAsset(id: 'img1', type: MediaType.image, filePath: imgFile.path, durationFrames: 30),
        const MediaAsset(id: 'aud1', type: MediaType.audio, filePath: r'C:\media\a.wav', durationFrames: 30),
      ],
      sequence: Sequence(
        name: 'Seq 01',
        timebase: 30,
        ntsc: false,
        width: 1920,
        height: 1080,
        videoTracks: [
          Track(
            id: 'v2',
            index: 0,
            name: 'V2',
            locked: true,
            clips: [Clip(id: 'vc_locked', assetId: 'img1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
        ],
        audioTracks: [
          Track(
            id: 'a1',
            index: 0,
            name: 'A1',
            clips: [Clip(id: 'ac1', assetId: 'aud1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: EditorWorkspacePage(key: const ValueKey('locked_only'), initialProject: lockedAndAudioOnly),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();

    // Seleciona apenas clipe bloqueado + clipe de áudio -> canApplyToSelection == false
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tester.widget<PresetsPanel>(find.byType(PresetsPanel)).canApplyToSelection, isFalse);

    final proj = Project(
      name: 'Selection Gate',
      assets: [
        MediaAsset(id: 'img1', type: MediaType.image, filePath: imgFile.path, durationFrames: 30),
        const MediaAsset(id: 'aud1', type: MediaType.audio, filePath: r'C:\media\a.wav', durationFrames: 30),
      ],
      sequence: Sequence(
        name: 'Seq 01',
        timebase: 30,
        ntsc: false,
        width: 1920,
        height: 1080,
        videoTracks: [
          Track(
            id: 'v1',
            index: 0,
            name: 'V1',
            clips: [Clip(id: 'vc1', assetId: 'img1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
          Track(
            id: 'v2',
            index: 1,
            name: 'V2',
            locked: true,
            clips: [Clip(id: 'vc_locked', assetId: 'img1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
        ],
        audioTracks: [
          Track(
            id: 'a1',
            index: 0,
            name: 'A1',
            clips: [Clip(id: 'ac1', assetId: 'aud1', startFrame: 30, endFrame: 60, inFrame: 0, outFrame: 30)],
          ),
        ],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: EditorWorkspacePage(key: const ValueKey('with_unlocked'), initialProject: proj),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();

    // Sem seleção -> canApplyToSelection == false
    expect(tester.widget<PresetsPanel>(find.byType(PresetsPanel)).canApplyToSelection, isFalse);

    // Seleciona tudo (Ctrl+A) -> inclui vc1 (vídeo desbloqueado) => true
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(tester.widget<PresetsPanel>(find.byType(PresetsPanel)).canApplyToSelection, isTrue);

    // Limpa seleção (Esc) -> false
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<PresetsPanel>(find.byType(PresetsPanel)).canApplyToSelection, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('InspectorPanel inline label swatches, 0 dB volume reset, visible markers, and 180px width work', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final base = _sampleProject();
    final clipped = Clip(
      id: 'c1',
      assetId: 'a1',
      startFrame: 10,
      endFrame: 40,
      inFrame: 20,
      outFrame: 50,
      volumeDb: -6.0,
      markers: const [
        ClipMarker(id: 'mk_hidden', sourceFrame: 5, title: 'Oculto'),
        ClipMarker(id: 'mk_vis', sourceFrame: 35, title: 'Ponto Forte'),
      ],
    );
    final proj = Project(
      name: base.name,
      assets: base.assets,
      sequence: Sequence(
        name: base.sequence.name,
        timebase: base.sequence.timebase,
        ntsc: base.sequence.ntsc,
        width: base.sequence.width,
        height: base.sequence.height,
        videoTracks: [
          Track(id: 'v1', index: 0, name: 'V1', clips: [clipped]),
        ],
        audioTracks: base.sequence.audioTracks,
      ),
    );

    final ctrl = TimelineController(initialProject: proj);
    addTearDown(ctrl.dispose);
    ctrl.selectClip('c1');

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => InspectorPanel(controller: ctrl, width: 180),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Inline label swatch + clear
    await tester.tap(find.byTooltip('Rótulo: Mango'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].labelColor, 'Mango');

    await tester.tap(find.byTooltip('Limpar cor do rótulo'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].labelColor, isNull);

    // Volume quick reset '0 dB'
    await tester.tap(find.text('0 dB'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].volumeDb, 0.0);

    // Apenas marcador visível aparece: timelineFrame = 10 + (35 - 20) = 25
    expect(find.text('Marcadores (1)'), findsOneWidget);
    expect(find.text('Ponto Forte'), findsOneWidget);
    expect(find.text('Oculto'), findsNothing);

    await tester.ensureVisible(find.text('Ponto Forte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ponto Forte'));
    await tester.pumpAndSettle();
    expect(ctrl.playheadFrame, 25);

    await tester.tap(find.byTooltip('Remover marcador'));
    await tester.pumpAndSettle();
    expect(ctrl.sequence.videoTracks[0].clips[0].markers.any((m) => m.id == 'mk_vis'), isFalse);
  });

  testWidgets('PreviewPanel loop toggle button toggles controller.loopEnabled', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ctrl = TimelineController(initialProject: _sampleProject());
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => PreviewPanel(
              controller: ctrl,
              enableNativePlayer: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ctrl.loopEnabled, isFalse);
    await tester.tap(find.byIcon(Icons.repeat));
    await tester.pumpAndSettle();
    expect(ctrl.loopEnabled, isTrue);

    await tester.tap(find.byIcon(Icons.repeat));
    await tester.pumpAndSettle();
    expect(ctrl.loopEnabled, isFalse);
  });

  testWidgets('InspectorPanel renders cleanly at 180px width with 4-digit negative coordinates', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final base = _sampleProject();
    final negClip = Clip(
      id: 'c_neg',
      assetId: 'a1',
      startFrame: 0,
      endFrame: 30,
      inFrame: 0,
      outFrame: 30,
      posX: -1920,
      posY: -1080,
    );
    final proj = Project(
      name: base.name,
      assets: base.assets,
      sequence: Sequence(
        name: base.sequence.name,
        timebase: base.sequence.timebase,
        ntsc: base.sequence.ntsc,
        width: base.sequence.width,
        height: base.sequence.height,
        videoTracks: [
          Track(id: 'v1', index: 0, name: 'V1', clips: [negClip]),
        ],
        audioTracks: base.sequence.audioTracks,
      ),
    );

    final ctrl = TimelineController(initialProject: proj);
    addTearDown(ctrl.dispose);
    ctrl.selectClip('c_neg');

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: ctrl,
            builder: (_, _) => InspectorPanel(controller: ctrl, width: 180),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('-1920'), findsOneWidget);
    expect(find.text('-1080'), findsOneWidget);
  });

  testWidgets('EditorWorkspacePage renders cleanly at 800x600 with all 4 panels and imported media asset', (WidgetTester tester) async {
    _isolateLayoutFileForTest();
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final tmpDir = Directory.systemTemp.createTempSync('edc_800x600_');
    addTearDown(() {
      PaintingBinding.instance.imageCache.clear();
      try {
        tmpDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final imgFile = File('${tmpDir.path}${Platform.pathSeparator}sample_clip_800x600.png');
    imgFile.writeAsBytesSync(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    ));

    final proj = Project(
      name: 'Compact 800x600',
      assets: [
        MediaAsset(
          id: 'img1',
          type: MediaType.image,
          filePath: imgFile.path,
          durationFrames: 120,
        ),
      ],
      sequence: const Sequence(
        name: 'Seq 01',
        timebase: 30,
        ntsc: false,
        width: 1920,
        height: 1080,
        videoTracks: [Track(id: 'v1', index: 0, name: 'V1')],
        audioTracks: [Track(id: 'a1', index: 0, name: 'A1')],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: EditorWorkspacePage(initialProject: proj),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(MediaBinPanel), findsOneWidget);
    expect(find.byType(PresetsPanel), findsOneWidget);
    expect(find.byType(PreviewPanel), findsOneWidget);
    expect(find.byType(InspectorPanel), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('EditorWorkspacePage exibe AudioMeter, Toolbar, Exportar XML e Configurações', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: const EditorWorkspacePage(),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Exportar XML'), findsOneWidget);
    expect(find.byTooltip('Configurações'), findsOneWidget);
    expect(find.text('Áudio'), findsOneWidget);
    expect(find.byTooltip('Selecionar Faixa à Frente (A) — segure Shift para trás'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('InspectorPanel scrubby drag ajusta posX e organiza secao Transformar', (tester) async {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'v_scrub',
      type: MediaType.video,
      filePath: '/tmp/v_scrub.mp4',
      channels: 0,
      durationFrames: 60,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);
    final clipId = ctrl.sequence.videoTracks.first.clips.first.id;
    ctrl.selectClip(clipId);

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: SizedBox(
            width: 300,
            height: 700,
            child: InspectorPanel(controller: ctrl, width: 300),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Transformar'), findsOneWidget);
    expect(find.text('Posição'), findsOneWidget);
    expect(find.text('X'), findsOneWidget);
    expect(find.text('Y'), findsOneWidget);

    // Arrasta o primeiro valor "0" (posX) para a direita
    final zeroFinder = find.text('0').first;
    await tester.drag(zeroFinder, const Offset(45, 0));
    await tester.pumpAndSettle();

    expect(ctrl.sequence.videoTracks.first.clips.first.posX, greaterThan(0));
  });

  testWidgets('PreviewPanel duplo clique ativa posicionamento direto por arrasto', (tester) async {
    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'img_preview',
      type: MediaType.image,
      filePath: '/tmp/img_preview.png',
      durationFrames: 60,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);
    ctrl.setPlayhead(10);

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: SizedBox(
            width: 640,
            height: 480,
            child: PreviewPanel(controller: ctrl, enableNativePlayer: false),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final stageFinder = find.byType(AspectRatio);
    final center = tester.getCenter(stageFinder);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    expect(find.textContaining('Duplo clique para sair'), findsOneWidget);

    await tester.drag(stageFinder, const Offset(50, 25));
    await tester.pumpAndSettle();

    final clip = ctrl.sequence.videoTracks.expand((t) => t.clips).first;
    expect(clip.posX, greaterThan(0));
    expect(clip.posY, greaterThan(0));
  });

  testWidgets('Mover a agulha na timeline não marca o projeto como Não salvo', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final emptyProject = Project(
      name: 'Teste Agulha',
      assets: const [],
      sequence: const Sequence(
        name: 'Seq 01',
        timebase: 30,
        ntsc: false,
        width: 1920,
        height: 1080,
        videoTracks: [Track(id: 'v1', index: 0, name: 'V1')],
        audioTracks: [Track(id: 'a1', index: 0, name: 'A1')],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: EditorWorkspacePage(initialProject: emptyProject),
      ),
    );
    await _flushIo(tester);
    await tester.pumpAndSettle();

    expect(find.text('• Não salvo'), findsNothing);

    // Move a agulha clicando no botão de avançar frame do PreviewPanel
    await tester.tap(find.byTooltip('1 frame para frente'));
    await tester.pumpAndSettle();

    expect(find.text('• Não salvo'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await _flushIo(tester);
  });

  testWidgets('MediaBinPanel exibe itens em importação com progresso, porcentagem e bloqueio de arrasto', (tester) async {
    PendingMediaImport? cancelled;
    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: SizedBox(
            width: 260,
            height: 500,
            child: MediaBinPanel(
              assets: const [],
              filmstrips: const {},
              timebase: 30,
              isImporting: true,
              pendingImports: const [
                PendingMediaImport(
                  id: 'imp-1',
                  filePath: '/tmp/video_pesado.mp4',
                  fileName: 'video_pesado.mp4',
                  statusText: 'Gerando proxy...',
                  progress: 0.42,
                ),
              ],
              onCancelImport: (item) => cancelled = item,
              onImportPressed: () {},
              onAddAssetToTimeline: (_) {},
              onPreviewAsset: (_) {},
              onRemoveAsset: (_) {},
              onRelocateAsset: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('video_pesado.mp4'), findsOneWidget);
    expect(find.text('Gerando proxy...'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byType(Draggable<MediaAsset>), findsNothing);

    await tester.tap(find.byTooltip('Cancelar importação'));
    await tester.pump();
    expect(cancelled?.id, 'imp-1');
  });

  test('UpdateService compara versões e extrai instalador .exe da release do GitHub', () {
    expect(UpdateService.compareVersions('1.0.1', '1.0.0'), greaterThan(0));
    expect(UpdateService.compareVersions('v1.2.0', '1.1.9'), greaterThan(0));
    expect(UpdateService.compareVersions('v1.0.0', '1.0.0'), 0);

    final noUpdate = UpdateService.parseLatestReleaseJson(
      {'tag_name': 'v1.0.0', 'assets': []},
      currentVer: '1.0.0',
    );
    expect(noUpdate, isNull);

    final update = UpdateService.parseLatestReleaseJson(
      {
        'tag_name': 'v1.1.0',
        'name': 'Prisma Cut v1.1.0',
        'body': 'Melhorias de importação.',
        'html_url': 'https://github.com/ManoTaz/PrismaCut/releases/tag/v1.1.0',
        'assets': [
          {
            'name': 'PrismaCut-Setup-1.1.0-win64.exe',
            'size': 185000000,
            'browser_download_url':
                'https://github.com/ManoTaz/PrismaCut/releases/download/v1.1.0/PrismaCut-Setup-1.1.0-win64.exe',
          },
        ],
      },
      currentVer: '1.0.0',
    );
    expect(update, isNotNull);
    expect(update!.version, '1.1.0');
    expect(update.assetName, 'PrismaCut-Setup-1.1.0-win64.exe');
    expect(update.downloadUrl, contains('PrismaCut-Setup-1.1.0-win64.exe'));
  });

  test('TimelineController desmembra múltiplas faixas de áudio vinculadas e resolve waveform por stream', () {
    final ctrl = TimelineController();
    const asset = MediaAsset(
      id: 'obs_3a',
      type: MediaType.video,
      filePath: '/tmp/obs.mkv',
      width: 1920,
      height: 1080,
      channels: 2,
      audioStreams: 3,
      durationFrames: 120,
    );
    ctrl.registerAsset(asset);
    ctrl.setWaveform(
      asset.id,
      const WaveformPeaks(sampleRate: 16000, samplesPerBin: 256, mins: [-0.2], maxs: [0.2]),
      audioStreamIndex: 0,
    );
    ctrl.setWaveform(
      asset.id,
      const WaveformPeaks(sampleRate: 16000, samplesPerBin: 256, mins: [-0.8], maxs: [0.8]),
      audioStreamIndex: 2,
    );

    ctrl.addAssetToTimeline(asset, startFrame: 0);

    expect(ctrl.sequence.audioTracks.length, 3);
    final c0 = ctrl.sequence.audioTracks[0].clips.single;
    final c1 = ctrl.sequence.audioTracks[1].clips.single;
    final c2 = ctrl.sequence.audioTracks[2].clips.single;
    expect(c0.audioStreamIndex, 0);
    expect(c1.audioStreamIndex, 1);
    expect(c2.audioStreamIndex, 2);
    expect(c0.linkGroupId, isNotNull);
    expect(c1.linkGroupId, c0.linkGroupId);
    expect(c2.linkGroupId, c0.linkGroupId);
    expect(ctrl.waveformForClip(c0)?.maxs.first, 0.2);
    expect(ctrl.waveformForClip(c1), isNull);
    expect(ctrl.waveformForClip(c2)?.maxs.first, 0.8);

    ctrl.setPlayhead(60);
    ctrl.splitAllAtPlayhead();
    expect(ctrl.sequence.audioTracks[0].clips[1].audioStreamIndex, 0);
    expect(ctrl.sequence.audioTracks[1].clips[1].audioStreamIndex, 1);
    expect(ctrl.sequence.audioTracks[2].clips[1].audioStreamIndex, 2);
  });

  test('TimelineController moveClip com duplicate=true duplica o clipe e mantém o original', () {
    final ctrl = TimelineController();
    const asset = MediaAsset(
      id: 'v_dup',
      type: MediaType.video,
      filePath: '/tmp/v_dup.mp4',
      width: 1920,
      height: 1080,
      channels: 2,
      audioStreams: 1,
      durationFrames: 60,
    );
    ctrl.registerAsset(asset);
    ctrl.addAssetToTimeline(asset, startFrame: 0);

    final origVideo = ctrl.sequence.videoTracks[0].clips.single;
    final origAudio = ctrl.sequence.audioTracks[0].clips.single;

    ctrl.moveClip(
      origVideo.id,
      newStartFrame: 120,
      targetTrackId: ctrl.sequence.videoTracks[1].id,
      targetIsVideo: true,
      duplicate: true,
    );

    expect(ctrl.sequence.videoTracks[0].clips.length, 1);
    expect(ctrl.sequence.videoTracks[0].clips.single.id, origVideo.id);
    expect(ctrl.sequence.videoTracks[1].clips.length, 1);
    expect(ctrl.sequence.audioTracks[0].clips.length, 2);

    final dupVideo = ctrl.sequence.videoTracks[1].clips.single;
    final dupAudio = ctrl.sequence.audioTracks[0].clips.last;
    expect(dupVideo.id, isNot(origVideo.id));
    expect(dupAudio.id, isNot(origAudio.id));
    expect(dupVideo.startFrame, 120);
    expect(dupAudio.startFrame, 120);
    expect(dupVideo.linkedClipId, dupAudio.id);
    expect(dupAudio.linkedClipId, dupVideo.id);
  });

  testWidgets('MediaBinPanel exibe alças Só Vídeo e Só Áudio e addAssetToTrack respeita MediaDragMode', (tester) async {
    final tempFile = File('${Directory.systemTemp.path}${Platform.pathSeparator}av_split_test_${DateTime.now().microsecondsSinceEpoch}.mp4');
    tempFile.writeAsBytesSync(const [0, 1, 2, 3]);
    addTearDown(() {
      if (tempFile.existsSync()) tempFile.deleteSync();
    });

    final ctrl = TimelineController();
    final asset = MediaAsset(
      id: 'av_split',
      type: MediaType.video,
      filePath: tempFile.path,
      width: 1920,
      height: 1080,
      channels: 2,
      audioStreams: 2,
      durationFrames: 60,
    );
    ctrl.registerAsset(asset);

    ctrl.addAssetToTrack(
      asset,
      startFrame: 0,
      targetTrackId: ctrl.sequence.videoTracks.first.id,
      targetIsVideo: true,
      mode: MediaDragMode.videoOnly,
    );
    expect(ctrl.sequence.videoTracks.first.clips.length, 1);
    expect(ctrl.sequence.audioTracks.expand((t) => t.clips), isEmpty);

    ctrl.addAssetToTrack(
      asset,
      startFrame: 100,
      targetTrackId: ctrl.sequence.audioTracks.first.id,
      targetIsVideo: false,
      mode: MediaDragMode.audioOnly,
    );
    expect(ctrl.sequence.videoTracks.first.clips.length, 1);
    expect(ctrl.sequence.audioTracks[0].clips.length, 1);
    expect(ctrl.sequence.audioTracks[1].clips.length, 1);

    await tester.pumpWidget(
      MaterialApp(
        theme: EditorTheme.build(),
        home: Scaffold(
          body: SizedBox(
            width: 260,
            height: 500,
            child: MediaBinPanel(
              assets: [asset],
              filmstrips: const {},
              timebase: 30,
              isImporting: false,
              onImportPressed: () {},
              onAddAssetToTimeline: (_) {},
              onPreviewAsset: (_) {},
              onRemoveAsset: (_) {},
              onRelocateAsset: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byTooltip('Arrastar só vídeo para a timeline'), findsOneWidget);
    expect(find.byTooltip('Arrastar só áudio para a timeline'), findsOneWidget);
    expect(find.byType(Draggable<MediaDragPayload>), findsNWidgets(2));
  });

  test('addAssetToTrack nunca sobrescreve clipe existente e cria faixa ao soltar em __new_track__', () {
    final ctrl = TimelineController();
    const asset = MediaAsset(
      id: 'v_nodestroy',
      type: MediaType.video,
      filePath: '/tmp/v_nodestroy.mp4',
      width: 1920,
      height: 1080,
      channels: 2,
      audioStreams: 1,
      durationFrames: 60,
    );
    ctrl.registerAsset(asset);

    final v1Id = ctrl.sequence.videoTracks[0].id;
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: v1Id, targetIsVideo: true);
    expect(ctrl.sequence.videoTracks[0].clips.length, 1);

    // Solta outro clipe no mesmo frame de V1 -> deve ir para V2, sem apagar o de V1
    ctrl.addAssetToTrack(asset, startFrame: 10, targetTrackId: v1Id, targetIsVideo: true);
    expect(ctrl.sequence.videoTracks[0].clips.length, 1);
    expect(ctrl.sequence.videoTracks[1].clips.length, 1);

    // Solta um terceiro no mesmo frame -> deve criar V3 automaticamente
    ctrl.addAssetToTrack(asset, startFrame: 10, targetTrackId: v1Id, targetIsVideo: true);
    expect(ctrl.sequence.videoTracks.length, 3);
    expect(ctrl.sequence.videoTracks[2].clips.length, 1);

    // Solta direto na zona vazia __new_track__ -> cria V4
    ctrl.addAssetToTrack(asset, startFrame: 0, targetTrackId: '__new_track__', targetIsVideo: true);
    expect(ctrl.sequence.videoTracks.length, 4);
    expect(ctrl.sequence.videoTracks[3].clips.length, 1);
  });
}
