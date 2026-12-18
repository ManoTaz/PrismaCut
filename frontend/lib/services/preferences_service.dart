import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/dock_layout.dart';
import '../models/project_models.dart';

class LayoutConfig {
  const LayoutConfig({
    this.mediaBinWidth = 250.0,
    this.presetsWidth = 220.0,
    this.inspectorWidth = 260.0,
    this.audioMeterWidth = 92.0,
    this.silenceWidth = 270.0,
    this.toolbarWidth = 56.0,
    this.toolbarHeight = 46.0,
    this.timelineHeight = 340.0,
    this.showMediaBin = true,
    this.showPresets = true,
    this.showPreview = true,
    this.showInspector = true,
    this.showAudioMeter = true,
    this.showSilence = false,
    this.showToolbar = true,
    this.timelineOnTop = false,
    this.panelOrder = const [
      'media',
      'presets',
      'preview',
      'audioMeter',
      'inspector',
    ],
    this.timelineLeftIds = const ['toolbar'],
    this.timelineRightIds = const [],
    this.dockTree,
  });

  static const List<String> canonicalPanelOrder = [
    'media',
    'presets',
    'preview',
    'audioMeter',
    'silence',
    'toolbar',
    'inspector',
    'timeline',
  ];

  final double mediaBinWidth;
  final double presetsWidth;
  final double inspectorWidth;
  final double audioMeterWidth;
  final double silenceWidth;
  final double toolbarWidth;
  final double toolbarHeight;
  final double timelineHeight;
  final bool showMediaBin;
  final bool showPresets;
  final bool showPreview;
  final bool showInspector;
  final bool showAudioMeter;
  final bool showSilence;
  final bool showToolbar;
  final bool timelineOnTop;
  final List<String> panelOrder;
  final List<String> timelineLeftIds;
  final List<String> timelineRightIds;
  final DockNode? dockTree;

  LayoutConfig copyWith({
    double? mediaBinWidth,
    double? presetsWidth,
    double? inspectorWidth,
    double? audioMeterWidth,
    double? silenceWidth,
    double? toolbarWidth,
    double? toolbarHeight,
    double? timelineHeight,
    bool? showMediaBin,
    bool? showPresets,
    bool? showPreview,
    bool? showInspector,
    bool? showAudioMeter,
    bool? showSilence,
    bool? showToolbar,
    bool? timelineOnTop,
    List<String>? panelOrder,
    List<String>? timelineLeftIds,
    List<String>? timelineRightIds,
    DockNode? dockTree,
    bool clearDockTree = false,
  }) {
    return LayoutConfig(
      mediaBinWidth: mediaBinWidth ?? this.mediaBinWidth,
      presetsWidth: presetsWidth ?? this.presetsWidth,
      inspectorWidth: inspectorWidth ?? this.inspectorWidth,
      audioMeterWidth: audioMeterWidth ?? this.audioMeterWidth,
      silenceWidth: silenceWidth ?? this.silenceWidth,
      toolbarWidth: toolbarWidth ?? this.toolbarWidth,
      toolbarHeight: toolbarHeight ?? this.toolbarHeight,
      timelineHeight: timelineHeight ?? this.timelineHeight,
      showMediaBin: showMediaBin ?? this.showMediaBin,
      showPresets: showPresets ?? this.showPresets,
      showPreview: showPreview ?? this.showPreview,
      showInspector: showInspector ?? this.showInspector,
      showAudioMeter: showAudioMeter ?? this.showAudioMeter,
      showSilence: showSilence ?? this.showSilence,
      showToolbar: showToolbar ?? this.showToolbar,
      timelineOnTop: timelineOnTop ?? this.timelineOnTop,
      panelOrder: panelOrder ?? this.panelOrder,
      timelineLeftIds: timelineLeftIds ?? this.timelineLeftIds,
      timelineRightIds: timelineRightIds ?? this.timelineRightIds,
      dockTree: clearDockTree ? null : (dockTree ?? this.dockTree),
    );
  }

  static List<String> _sanitizeIdList(
    dynamic rawOrder, {
    required List<String> fallback,
    Set<String> exclude = const {},
  }) {
    if (rawOrder is! List) return List<String>.unmodifiable(fallback);
    final validSet = canonicalPanelOrder.toSet();
    final sanitized = <String>[];
    for (final item in rawOrder) {
      final id = item.toString();
      if (validSet.contains(id) &&
          !exclude.contains(id) &&
          !sanitized.contains(id)) {
        sanitized.add(id);
      }
    }
    return List<String>.unmodifiable(sanitized);
  }

  static List<String> _sanitizePanelOrder(
    dynamic rawOrder, {
    required Set<String> dockedInTimelineRow,
  }) {
    final validSet = canonicalPanelOrder
        .where((id) => id != 'timeline')
        .toSet();
    final sanitized = <String>[];
    if (rawOrder is List) {
      for (final item in rawOrder) {
        final id = item.toString();
        if (validSet.contains(id) &&
            !dockedInTimelineRow.contains(id) &&
            !sanitized.contains(id)) {
          sanitized.add(id);
        }
      }
    }

    for (final essential in const [
      'media',
      'presets',
      'preview',
      'audioMeter',
      'inspector',
    ]) {
      if (!dockedInTimelineRow.contains(essential) &&
          !sanitized.contains(essential)) {
        if (essential == 'presets') {
          final mediaIdx = sanitized.indexOf('media');
          if (mediaIdx >= 0) {
            sanitized.insert(mediaIdx + 1, 'presets');
          } else {
            sanitized.insert(0, 'presets');
          }
        } else if (essential == 'audioMeter') {
          final previewIdx = sanitized.indexOf('preview');
          if (previewIdx >= 0) {
            sanitized.insert(previewIdx + 1, 'audioMeter');
          } else {
            sanitized.add('audioMeter');
          }
        } else {
          sanitized.add(essential);
        }
      }
    }

    return List<String>.unmodifiable(sanitized);
  }

  static double _asDouble(dynamic value, double fallback, double min, double max) {
    double? parsed;
    if (value is num) {
      parsed = value.toDouble();
    } else if (value is String) {
      parsed = double.tryParse(value.trim());
    }
    if (parsed == null || parsed.isNaN || parsed.isInfinite) {
      return fallback.clamp(min, max).toDouble();
    }
    return parsed.clamp(min, max).toDouble();
  }

  static bool _asBool(dynamic value, bool fallback) {
    if (value is bool) return value;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      if (lower == 'true') return true;
      if (lower == 'false') return false;
    }
    return fallback;
  }

  factory LayoutConfig.fromJson(Map<String, dynamic> json) {
    final hasTimelineRow =
        json.containsKey('timeline_left_ids') ||
        json.containsKey('timeline_right_ids');
    final leftIds = _sanitizeIdList(
      json['timeline_left_ids'],
      fallback: hasTimelineRow ? const [] : const ['toolbar'],
      exclude: const {'timeline'},
    );
    final rightIds = _sanitizeIdList(
      json['timeline_right_ids'],
      fallback: const [],
      exclude: {'timeline', ...leftIds},
    );
    final dockedInTimelineRow = {...leftIds, ...rightIds};
    return LayoutConfig(
      mediaBinWidth: _asDouble(json['media_bin_width'], 250.0, 180.0, 460.0),
      presetsWidth: _asDouble(json['presets_width'], 220.0, 180.0, 420.0),
      inspectorWidth: _asDouble(json['inspector_width'], 260.0, 200.0, 420.0),
      audioMeterWidth: _asDouble(json['audio_meter_width'], 92.0, 64.0, 220.0),
      silenceWidth: _asDouble(json['silence_width'], 270.0, 210.0, 480.0),
      toolbarWidth: _asDouble(json['toolbar_width'], 56.0, 44.0, 220.0),
      toolbarHeight: _asDouble(json['toolbar_height'], 46.0, 38.0, 96.0),
      timelineHeight: _asDouble(json['timeline_height'], 340.0, 200.0, 560.0),
      showMediaBin: _asBool(json['show_media_bin'], true),
      showPresets: _asBool(json['show_presets'], true),
      showPreview: _asBool(json['show_preview'], true),
      showInspector: _asBool(json['show_inspector'], true),
      showAudioMeter: _asBool(json['show_audio_meter'], true),
      showSilence: _asBool(json['show_silence'], false),
      showToolbar: _asBool(json['show_toolbar'], true),
      timelineOnTop: _asBool(json['timeline_on_top'], false),
      panelOrder: _sanitizePanelOrder(
        json['panel_order'],
        dockedInTimelineRow: dockedInTimelineRow,
      ),
      timelineLeftIds: leftIds,
      timelineRightIds: rightIds,
      dockTree: json['dock_tree'] is Map
          ? DockNode.fromJson(Map<String, dynamic>.from(json['dock_tree'] as Map))
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'media_bin_width': mediaBinWidth,
        'presets_width': presetsWidth,
        'inspector_width': inspectorWidth,
        'audio_meter_width': audioMeterWidth,
        'silence_width': silenceWidth,
        'toolbar_width': toolbarWidth,
        'toolbar_height': toolbarHeight,
        'timeline_height': timelineHeight,
        'show_media_bin': showMediaBin,
        'show_presets': showPresets,
        'show_preview': showPreview,
        'show_inspector': showInspector,
        'show_audio_meter': showAudioMeter,
        'show_silence': showSilence,
        'show_toolbar': showToolbar,
        'timeline_on_top': timelineOnTop,
        'panel_order': panelOrder,
        'timeline_left_ids': timelineLeftIds,
        'timeline_right_ids': timelineRightIds,
        if (dockTree != null) 'dock_tree': dockTree!.toJson(),
      };
}

class RecentProjectEntry {
  const RecentProjectEntry({
    required this.name,
    required this.path,
    required this.openedAtIso,
  });

  final String name;
  final String path;
  final String openedAtIso;

  factory RecentProjectEntry.fromJson(Map<String, dynamic> json) => RecentProjectEntry(
        name: json['name'] as String? ?? 'Projeto',
        path: json['path'] as String,
        openedAtIso: json['opened_at'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'path': path,
        'opened_at': openedAtIso,
      };
}

class PreferencesService {
  static Directory _configDir() {
    final sep = Platform.pathSeparator;
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
      return Directory('$appData${sep}EditorDeCortes');
    }
    final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
    if (Platform.isMacOS) {
      return Directory('$home/Library/Application Support/EditorDeCortes');
    }
    return Directory('$home/.config/editor_de_cortes');
  }

  static File _shortcutsFile() => File('${_configDir().path}${Platform.pathSeparator}shortcuts.json');
  static File _recentsFile() => File('${_configDir().path}${Platform.pathSeparator}recent_projects.json');
  static File _presetsFile() => File('${_configDir().path}${Platform.pathSeparator}transform_presets.json');
  static File _layoutFile() => File('${_configDir().path}${Platform.pathSeparator}layout.json');

  static Future<LayoutConfig> loadLayout() async {
    try {
      final f = _layoutFile();
      if (!await f.exists()) return const LayoutConfig();
      final decoded = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return LayoutConfig.fromJson(decoded);
    } catch (_) {
      return const LayoutConfig();
    }
  }

  static Future<void> saveLayout(LayoutConfig config) async {
    try {
      final dir = _configDir();
      if (!await dir.exists()) await dir.create(recursive: true);
      await _layoutFile().writeAsString(
        const JsonEncoder.withIndent('  ').convert(config.toJson()),
      );
    } catch (_) {
      // Ignora erros de escrita de layout
    }
  }

  static Future<List<TransformPreset>> loadTransformPresets() async {
    try {
      final f = _presetsFile();
      if (!await f.exists()) return [];
      final raw = jsonDecode(await f.readAsString()) as List<dynamic>;
      return raw.map((e) => TransformPreset.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveTransformPresets(List<TransformPreset> presets) async {
    try {
      final dir = _configDir();
      if (!await dir.exists()) await dir.create(recursive: true);
      await _presetsFile().writeAsString(
        const JsonEncoder.withIndent('  ').convert(presets.map((p) => p.toJson()).toList()),
      );
    } catch (_) {
      // Ignora erros de escrita de presets
    }
  }

  static Future<Map<String, SingleActivator>> loadShortcuts() async {
    try {
      final f = _shortcutsFile();
      if (!await f.exists()) return {};
      final decoded = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final result = <String, SingleActivator>{};
      for (final entry in decoded.entries) {
        final m = entry.value as Map<String, dynamic>;
        final keyId = m['keyId'] as int?;
        if (keyId == null) continue;
        result[entry.key] = SingleActivator(
          LogicalKeyboardKey(keyId),
          control: m['ctrl'] as bool? ?? false,
          shift: m['shift'] as bool? ?? false,
          alt: m['alt'] as bool? ?? false,
          meta: m['meta'] as bool? ?? false,
        );
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  static Future<void> saveShortcuts(Map<String, SingleActivator> bindings) async {
    try {
      final dir = _configDir();
      if (!await dir.exists()) await dir.create(recursive: true);
      final encoded = <String, dynamic>{
        for (final entry in bindings.entries)
          entry.key: {
            'keyId': entry.value.trigger.keyId,
            'ctrl': entry.value.control,
            'shift': entry.value.shift,
            'alt': entry.value.alt,
            'meta': entry.value.meta,
          },
      };
      await _shortcutsFile().writeAsString(const JsonEncoder.withIndent('  ').convert(encoded));
    } catch (_) {
      // Ignora erros de escrita de preferências
    }
  }

  static Future<List<RecentProjectEntry>> loadRecentProjects() async {
    try {
      final f = _recentsFile();
      if (!await f.exists()) return [];
      final raw = jsonDecode(await f.readAsString()) as List<dynamic>;
      return raw
          .map((e) => RecentProjectEntry.fromJson(e as Map<String, dynamic>))
          .where((e) => File(e.path).existsSync())
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> addRecentProject(String name, String path) async {
    try {
      final dir = _configDir();
      if (!await dir.exists()) await dir.create(recursive: true);
      final existing = await loadRecentProjects();
      final filtered = existing.where((e) => e.path != path).toList();
      final updated = [
        RecentProjectEntry(
          name: name,
          path: path,
          openedAtIso: DateTime.now().toIso8601String(),
        ),
        ...filtered,
      ].take(8).toList();
      await _recentsFile().writeAsString(
        const JsonEncoder.withIndent('  ').convert(updated.map((e) => e.toJson()).toList()),
      );
    } catch (_) {
      // Ignora erros de escrita de recentes
    }
  }
}
