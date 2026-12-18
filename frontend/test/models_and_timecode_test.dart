import 'dart:io';

import 'package:editor_de_cortes/core/timecode.dart';
import 'package:editor_de_cortes/models/dock_layout.dart';
import 'package:editor_de_cortes/models/project_models.dart';
import 'package:editor_de_cortes/services/preferences_service.dart';
import 'package:editor_de_cortes/state/shortcut_manager.dart';
import 'package:editor_de_cortes/ui/widgets/dock_drop_overlay.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  test('TimecodeMath converts seconds and frames deterministically', () {
    expect(TimecodeMath.secondsToFrames(10.0, 30), 300);
    expect(TimecodeMath.framesToSeconds(300, 30), closeTo(10.0, 1e-6));
    expect(TimecodeMath.framesToTimecode(30 * 65 + 12, 30), '00:01:05:12');
    expect(TimecodeMath.effectiveFps(30, ntsc: true), closeTo(29.97002997, 1e-6));
  });

  test('Project JSON serialization round-trip preserves structure', () {
    final project = Project(
      name: 'Teste',
      assets: const [
        MediaAsset(
          id: 'a1',
          type: MediaType.video,
          filePath: 'C:/video.mp4',
          width: 1920,
          height: 1080,
          fpsNum: 30,
          fpsDen: 1,
          durationFrames: 600,
        ),
      ],
      sequence: Sequence(
        name: 'Seq 01',
        videoTracks: [
          Track(
            id: 'v1',
            index: 0,
            clips: [
              Clip(
                id: 'c1',
                assetId: 'a1',
                startFrame: 0,
                endFrame: 120,
                inFrame: 30,
                outFrame: 150,
              ),
            ],
          ),
        ],
      ),
    );

    final restored = Project.fromJson(project.toJson());
    expect(restored.name, 'Teste');
    expect(restored.sequence.durationFrames, 120);
    expect(restored.sequence.videoTracks.first.clips.first.durationFrames, 120);
  });

  test('Clip throws when timeline duration differs from source duration', () {
    expect(
      () => Clip(
        id: 'bad',
        assetId: 'a1',
        startFrame: 0,
        endFrame: 100,
        inFrame: 0,
        outFrame: 90,
      ),
      throwsArgumentError,
    );
  });

  test('Clip.disabled defaults to false and round-trips in JSON and copyWith', () {
    final fromLegacyJson = Clip.fromJson({
      'id': 'c0',
      'asset_id': 'a1',
      'start_frame': 0,
      'end_frame': 60,
      'in_frame': 0,
      'out_frame': 60,
    });
    expect(fromLegacyJson.disabled, isFalse);

    final disabledClip = fromLegacyJson.copyWith(disabled: true);
    expect(disabledClip.disabled, isTrue);

    final json = disabledClip.toJson();
    expect(json['disabled'], isTrue);
    final restored = Clip.fromJson(json);
    expect(restored.disabled, isTrue);
  });

  test('ShortcutManager includes new editing actions with quoteSingle for extractRange', () {
    final mgr = ShortcutManager();
    expect(mgr.activatorFor(ShortcutAction.saveProject).trigger, LogicalKeyboardKey.keyS);
    expect(mgr.activatorFor(ShortcutAction.saveProject).control, isTrue);
    expect(mgr.activatorFor(ShortcutAction.extractRange).trigger, LogicalKeyboardKey.quoteSingle);
    expect(mgr.activatorFor(ShortcutAction.liftRange).trigger, LogicalKeyboardKey.semicolon);
    expect(mgr.activatorFor(ShortcutAction.zoomToFit).trigger, LogicalKeyboardKey.backslash);
    expect(mgr.activatorFor(ShortcutAction.toggleDisableClip).trigger, LogicalKeyboardKey.keyE);
    expect(mgr.activatorFor(ShortcutAction.toggleDisableClip).shift, isTrue);
    expect(ShortcutManager.formatActivator(mgr.activatorFor(ShortcutAction.extractRange)), "'");
    expect(ShortcutManager.formatActivator(mgr.activatorFor(ShortcutAction.clearSelection)), 'Esc');
  });

  test('LayoutConfig migrates legacy layout.json and inserts presets after media', () {
    final legacyDefault = LayoutConfig.fromJson({
      'media_bin_width': 280,
      'inspector_width': 290,
      'timeline_height': 360,
      'show_media_bin': true,
      'show_preview': true,
      'show_inspector': false,
      'panel_order': ['media', 'preview', 'inspector'],
    });
    expect(legacyDefault.panelOrder, ['media', 'presets', 'preview', 'audioMeter', 'inspector']);
    expect(legacyDefault.showPresets, isTrue);
    expect(legacyDefault.presetsWidth, 220.0);
    expect(legacyDefault.showInspector, isFalse);
    expect(legacyDefault.mediaBinWidth, 280.0);
    expect(legacyDefault.timelineLeftIds, ['toolbar']);
    expect(legacyDefault.timelineRightIds, isEmpty);

    final legacyCustom = LayoutConfig.fromJson({
      'panel_order': ['inspector', 'preview', 'media'],
    });
    expect(legacyCustom.panelOrder, ['inspector', 'preview', 'audioMeter', 'media', 'presets']);

    final legacyNoMedia = LayoutConfig.fromJson({
      'panel_order': ['inspector', 'preview'],
    });
    expect(legacyNoMedia.panelOrder, ['inspector', 'preview', 'audioMeter', 'media', 'presets']);
  });

  test('LayoutConfig sanitizes invalid/duplicate panel IDs and clamps dimensions', () {
    final emptyFallback = LayoutConfig.fromJson({
      'panel_order': ['unknown', 'invalid'],
    });
    expect(emptyFallback.panelOrder, ['media', 'presets', 'preview', 'audioMeter', 'inspector']);

    final sanitized = LayoutConfig.fromJson({
      'media_bin_width': 50.0,
      'presets_width': 999.0,
      'inspector_width': 10.0,
      'timeline_height': 1000.0,
      'panel_order': ['inspector', 'bogus', 'inspector', 'media'],
    });
    expect(sanitized.panelOrder, ['inspector', 'media', 'presets', 'preview', 'audioMeter']);
    expect(sanitized.mediaBinWidth, 180.0);
    expect(sanitized.presetsWidth, 420.0);
    expect(sanitized.inspectorWidth, 200.0);
    expect(sanitized.timelineHeight, 560.0);
  });

  test('LayoutConfig toJson/fromJson round-trip and PreferencesService persistence work', () async {
    _isolateLayoutFileForTest();

    const custom = LayoutConfig(
      mediaBinWidth: 295.0,
      presetsWidth: 245.0,
      inspectorWidth: 310.0,
      timelineHeight: 410.0,
      showMediaBin: false,
      showPresets: true,
      showPreview: false,
      showInspector: true,
      timelineOnTop: true,
      panelOrder: ['inspector', 'presets', 'preview', 'media'],
    );

    final roundTrip = LayoutConfig.fromJson(custom.toJson());
    expect(roundTrip.mediaBinWidth, 295.0);
    expect(roundTrip.presetsWidth, 245.0);
    expect(roundTrip.inspectorWidth, 310.0);
    expect(roundTrip.timelineHeight, 410.0);
    expect(roundTrip.showMediaBin, isFalse);
    expect(roundTrip.showPresets, isTrue);
    expect(roundTrip.showPreview, isFalse);
    expect(roundTrip.showInspector, isTrue);
    expect(roundTrip.timelineOnTop, isTrue);
    expect(roundTrip.panelOrder, ['inspector', 'presets', 'preview', 'audioMeter', 'media']);

    await PreferencesService.saveLayout(custom);
    final loaded = await PreferencesService.loadLayout();
    expect(loaded.panelOrder, ['inspector', 'presets', 'preview', 'audioMeter', 'media']);
    expect(loaded.showMediaBin, isFalse);
    expect(loaded.showPresets, isTrue);
    expect(loaded.presetsWidth, 245.0);
    expect(loaded.timelineOnTop, isTrue);

    // Malformed layout.json falls back cleanly to default LayoutConfig
    final layoutFile = _layoutConfigFile();
    layoutFile.writeAsStringSync('{not-valid-json');
    final fallback = await PreferencesService.loadLayout();
    expect(fallback.panelOrder, const LayoutConfig().panelOrder);
    expect(fallback.showPresets, isTrue);
    expect(fallback.presetsWidth, 220.0);
  });

  test('ShortcutManager exposes R3 actions with zero default key conflicts', () {
    final mgr = ShortcutManager();

    final snap = mgr.activatorFor(ShortcutAction.toggleSnapping);
    expect(snap.trigger, LogicalKeyboardKey.keyN);
    expect(snap.control || snap.shift || snap.alt || snap.meta, isFalse);

    final loop = mgr.activatorFor(ShortcutAction.toggleLoop);
    expect(loop.trigger, LogicalKeyboardKey.keyL);
    expect(loop.alt, isTrue);
    expect(loop.control || loop.shift || loop.meta, isFalse);

    final rippleQ = mgr.activatorFor(ShortcutAction.rippleTrimStartToPlayhead);
    expect(rippleQ.trigger, LogicalKeyboardKey.keyQ);
    expect(rippleQ.shift, isTrue);

    final rippleW = mgr.activatorFor(ShortcutAction.rippleTrimEndToPlayhead);
    expect(rippleW.trigger, LogicalKeyboardKey.keyW);
    expect(rippleW.shift, isTrue);

    final prevMarker = mgr.activatorFor(ShortcutAction.jumpPreviousMarker);
    expect(prevMarker.trigger, LogicalKeyboardKey.arrowUp);
    expect(prevMarker.shift, isTrue);

    final nextMarker = mgr.activatorFor(ShortcutAction.jumpNextMarker);
    expect(nextMarker.trigger, LogicalKeyboardKey.arrowDown);
    expect(nextMarker.shift, isTrue);

    final seen = <(int, bool, bool, bool, bool)>{};
    for (final action in ShortcutAction.values) {
      final act = mgr.activatorFor(action);
      final key = (act.trigger.keyId, act.control, act.shift, act.alt, act.meta);
      expect(seen.add(key), isTrue, reason: 'Duplicate default binding for ${action.name}');
    }
    expect(seen.length, ShortcutAction.values.length);
  });

  test('LayoutConfig.fromJson handles stringified, NaN, infinite, and malformed field types safely', () {
    final cfg = LayoutConfig.fromJson({
      'media_bin_width': '250',
      'presets_width': 'not_a_number',
      'inspector_width': double.nan,
      'timeline_height': double.infinity,
      'show_presets': 'false',
      'show_media_bin': 123,
    });

    expect(cfg.mediaBinWidth, 250.0);
    expect(cfg.presetsWidth, 220.0);
    expect(cfg.inspectorWidth, 260.0);
    expect(cfg.timelineHeight, 340.0);
    expect(cfg.showPresets, isFalse);
    expect(cfg.showMediaBin, isTrue);
    expect(cfg.panelOrder, const LayoutConfig().panelOrder);
  });

  test('DockNode suporta acoplamento em 5 zonas, abas e serialização em LayoutConfig', () {
    final base = DockNode.defaultTree();

    // Acoplar presets no centro de media -> grupo com abas
    final tabbed = base.dockPanel(
      draggedId: 'presets',
      targetTabsNodeId: 'slot_media',
      zone: DockDropZone.center,
    );
    expect(tabbed.collectPanelIds(), containsAll(['media', 'presets', 'preview', 'timeline']));

    // Acoplar toolbar abaixo do preview
    final belowPreview = tabbed.dockPanel(
      draggedId: 'toolbar',
      targetTabsNodeId: 'slot_preview',
      zone: DockDropZone.bottom,
    );
    expect(belowPreview.collectPanelIds(), contains('toolbar'));

    // Round-trip em LayoutConfig
    final cfg = LayoutConfig(dockTree: belowPreview);
    final decoded = LayoutConfig.fromJson(cfg.toJson());
    expect(decoded.dockTree, isNotNull);
    expect(decoded.dockTree!.collectPanelIds(), belowPreview.collectPanelIds());
  });

  test('hitTestDockZone identifica corretamente centro, topo, baixo, esquerda e direita', () {
    const size = Size(200, 100);
    expect(hitTestDockZone(const Offset(100, 50), size), DockDropZone.center);
    expect(hitTestDockZone(const Offset(100, 5), size), DockDropZone.top);
    expect(hitTestDockZone(const Offset(100, 95), size), DockDropZone.bottom);
    expect(hitTestDockZone(const Offset(5, 50), size), DockDropZone.left);
    expect(hitTestDockZone(const Offset(195, 50), size), DockDropZone.right);
  });
}
