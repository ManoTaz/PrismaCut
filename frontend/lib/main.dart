import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import 'core/theme.dart';
import 'core/timecode.dart';
import 'models/dock_layout.dart';
import 'models/project_models.dart';
import 'models/render_models.dart';
import 'services/backend_service.dart';
import 'services/preferences_service.dart';
import 'services/update_service.dart';
import 'state/shortcut_manager.dart' as app_shortcuts;
import 'state/timeline_controller.dart';
import 'ui/audio_meter/audio_meter_panel.dart';
import 'ui/inspector/inspector_panel.dart';
import 'ui/media_bin/media_bin_panel.dart';
import 'ui/media_bin/source_preview_dialog.dart';
import 'ui/player/preview_panel.dart';
import 'ui/presets/presets_panel.dart';
import 'ui/render_dialog.dart';
import 'ui/shortcuts_dialog.dart';
import 'ui/silence/silence_panel.dart';
import 'ui/silence_dialog.dart';
import 'ui/update_dialog.dart';
import 'ui/timeline/timeline_panel.dart';
import 'ui/timeline/toolbar_panel.dart';
import 'ui/welcome_screen.dart';
import 'ui/widgets/dock_drop_overlay.dart';
import 'ui/widgets/panel_header.dart';
import 'ui/widgets/prisma_cut_logo.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const EditorDeCortesApp());
}

class EditorDeCortesApp extends StatelessWidget {
  const EditorDeCortesApp({super.key, this.showWelcome = true});

  final bool showWelcome;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Prisma Cut',
      debugShowCheckedModeBanner: false,
      theme: EditorTheme.build(),
      home: showWelcome ? const _AppEntryGate() : const EditorWorkspacePage(),
    );
  }
}

class _AppEntryGate extends StatefulWidget {
  const _AppEntryGate();

  @override
  State<_AppEntryGate> createState() => _AppEntryGateState();
}

class _AppEntryGateState extends State<_AppEntryGate> {
  Project? _activeProject;
  String? _projectFilePath;

  void _createNew(String name, String? filePath) {
    setState(() {
      _projectFilePath = filePath;
      _activeProject = Project(
        name: name,
        sequence: const Sequence(
          name: 'Sequência 01',
          timebase: 30,
          ntsc: false,
          width: 1920,
          height: 1080,
          videoTracks: [
            Track(id: 'v1', index: 0, name: 'V1'),
            Track(id: 'v2', index: 1, name: 'V2'),
          ],
          audioTracks: [
            Track(id: 'a1', index: 0, name: 'A1'),
            Track(id: 'a2', index: 1, name: 'A2'),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_activeProject == null) {
      return WelcomeScreen(
        onCreateProject: _createNew,
        onOpenProject: (proj, path) {
          PreferencesService.addRecentProject(proj.name, path);
          setState(() {
            _activeProject = proj;
            _projectFilePath = path;
          });
        },
      );
    }
    return EditorWorkspacePage(
      initialProject: _activeProject,
      initialFilePath: _projectFilePath,
      onReturnToWelcome: () => setState(() {
        _activeProject = null;
        _projectFilePath = null;
      }),
    );
  }
}

class EditorWorkspacePage extends StatefulWidget {
  const EditorWorkspacePage({
    super.key,
    this.initialProject,
    this.initialFilePath,
    this.onReturnToWelcome,
  });

  final Project? initialProject;
  final String? initialFilePath;
  final VoidCallback? onReturnToWelcome;

  @override
  State<EditorWorkspacePage> createState() => _EditorWorkspacePageState();
}

class _EditorWorkspacePageState extends State<EditorWorkspacePage> {
  late final TimelineController _controller =
      TimelineController(initialProject: widget.initialProject);
  final app_shortcuts.ShortcutManager _shortcuts = app_shortcuts.ShortcutManager();
  final BackendService _backend = BackendService();
  final UpdateService _updateService = UpdateService();
  AppReleaseInfo? _availableUpdate;
  bool _isImporting = false;
  final List<PendingMediaImport> _pendingImports = [];
  final Set<String> _cancelledImportIds = {};
  final Map<String, ({String jobId, double? progress})> _activeProxyByAssetId = {};
  bool _isProcessing = false;
  String? _statusMessage;
  SilenceCutSettings? _lastSilenceSettings;
  LayoutConfig _layout = const LayoutConfig();
  bool _hasUnsavedChanges = false;
  late Project _lastSavedProject;
  late String? _projectFilePath = widget.initialFilePath;
  int _autoSaveSeconds = 120;
  Timer? _autoSaveTimer;
  String? _lastSavedTime;

  @override
  void initState() {
    super.initState();
    _lastSavedProject = _controller.project;
    _controller.addListener(_markDirty);
    _shortcuts.loadPersisted();
    _controller.loadPersistedPresets();
    PreferencesService.loadLayout().then((cfg) {
      if (mounted) setState(() => _layout = cfg);
    });
    _restartAutoSaveTimer();
    _cleanupOldProxies();
    _hydrateProjectWaveforms();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_checkForUpdates(silent: true));
    }
  }

  Future<void> _checkForUpdates({bool silent = false}) async {
    try {
      final info = await _updateService.checkForUpdate();
      if (!mounted) return;
      if (info != null) {
        setState(() => _availableUpdate = info);
        if (!silent) {
          await _openUpdateDialog(info);
        }
      } else if (!silent) {
        _showMessage('Você já está na versão mais recente (v${UpdateService.currentVersion}).');
      }
    } catch (e) {
      if (!silent && mounted) {
        _showMessage('Não foi possível verificar atualizações: $e');
      }
    }
  }

  Future<void> _openUpdateDialog(AppReleaseInfo info) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateDialog(
        release: info,
        updateService: _updateService,
        onInstallStarted: () async {
          await _backend.dispose();
          exit(0);
        },
      ),
    );
  }

  void _updateLayout(LayoutConfig next, {bool persist = true}) {
    setState(() => _layout = next);
    if (persist) {
      PreferencesService.saveLayout(next);
    }
  }

  bool _isPanelVisible(String id) {
    switch (id) {
      case 'media':
        return _layout.showMediaBin;
      case 'presets':
        return _layout.showPresets;
      case 'preview':
        return _layout.showPreview;
      case 'audioMeter':
        return _layout.showAudioMeter;
      case 'silence':
        return _layout.showSilence;
      case 'toolbar':
        return _layout.showToolbar;
      case 'inspector':
        return _layout.showInspector;
      case 'timeline':
        return true;
      default:
        return false;
    }
  }

  void _movePanel(String panelId, int delta) {
    if (delta == 0) return;
    final order = List<String>.from(_layout.panelOrder);
    final idx = order.indexOf(panelId);
    if (idx < 0) return;
    var targetIdx = idx + delta;
    while (targetIdx >= 0 && targetIdx < order.length && !_isPanelVisible(order[targetIdx])) {
      targetIdx += delta;
    }
    if (targetIdx < 0 || targetIdx >= order.length) return;
    final temp = order[idx];
    order[idx] = order[targetIdx];
    order[targetIdx] = temp;
    _updateLayout(_layout.copyWith(panelOrder: order));
  }

  void _markDirty() {
    final dirty = !identical(_controller.project, _lastSavedProject);
    if (_hasUnsavedChanges != dirty) {
      setState(() => _hasUnsavedChanges = dirty);
    }
  }

  String _sanitizeFolderName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_').trim();
    return cleaned.isEmpty ? 'Novo Projeto' : cleaned;
  }

  String? get _projectRootDir =>
      _projectFilePath == null ? null : File(_projectFilePath!).parent.path;

  String get _proxyDirPath {
    final root = _projectRootDir;
    final sep = Platform.pathSeparator;
    return root != null
        ? '$root${sep}proxys'
        : '${Directory.systemTemp.path}${sep}editor_cortes_proxies';
  }

  String get _cacheDirPath {
    final root = _projectRootDir;
    final sep = Platform.pathSeparator;
    return root != null
        ? '$root${sep}cache'
        : '${Directory.systemTemp.path}${sep}editor_cortes_filmstrips';
  }

  Future<void> _hydrateProjectWaveforms() async {
    final filmstripDir = _cacheDirPath;
    final fps = TimecodeMath.effectiveFps(_controller.sequence.timebase, ntsc: _controller.sequence.ntsc);

    for (final asset in _controller.project.assets) {
      if (!File(asset.filePath).existsSync()) continue;
      final streamCount = asset.effectiveAudioStreams;
      for (var sIdx = 0; sIdx < streamCount; sIdx++) {
        final wfKey = TimelineController.waveformKey(asset.id, sIdx);
        if (!_controller.waveforms.containsKey(wfKey)) {
          try {
            final wf = await _backend.extractWaveform(
              asset.filePath,
              audioStreamIndex: sIdx,
            );
            if (!mounted) return;
            _controller.setWaveform(asset.id, wf, audioStreamIndex: sIdx);
          } catch (_) {}
        }
      }
      if (asset.type == MediaType.video && !_controller.filmstrips.containsKey(asset.id)) {
        try {
          final hasProxy = asset.proxyPath != null && File(asset.proxyPath!).existsSync();
          final frames = await _backend.extractFilmstrip(
            hasProxy ? asset.proxyPath! : asset.filePath,
            filmstripDir,
            durationSec: asset.durationFrames / fps,
          );
          if (!mounted) return;
          _controller.setFilmstrip(asset.id, frames);
        } catch (_) {}
      }
    }
  }

  Future<void> _cleanupOldProxies() async {
    try {
      final sep = Platform.pathSeparator;
      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      // Limpa arquivos .tmp_* órfãos na pasta de proxies do projeto atual
      final projectProxyDir = Directory(_proxyDirPath);
      if (await projectProxyDir.exists()) {
        await for (final entity in projectProxyDir.list()) {
          final name = entity.path.split(RegExp(r'[\\/]')).last;
          if (name.startsWith('.tmp_')) {
            await entity.delete(recursive: true);
          }
        }
      }
      // Limpa apenas cache temporário global (projetos não salvos)
      for (final folderName in const ['editor_cortes_proxies', 'editor_cortes_filmstrips']) {
        final dir = Directory('${Directory.systemTemp.path}$sep$folderName');
        if (!await dir.exists()) continue;
        await for (final entity in dir.list()) {
          final name = entity.path.split(RegExp(r'[\\/]')).last;
          if (name.startsWith('.tmp_')) {
            await entity.delete(recursive: true);
            continue;
          }
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete(recursive: true);
          }
        }
      }
    } catch (_) {
      // Ignora falhas de limpeza de cache
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_markDirty);
    _autoSaveTimer?.cancel();
    _backend.dispose();
    _shortcuts.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _restartAutoSaveTimer() {
    _autoSaveTimer?.cancel();
    if (_autoSaveSeconds <= 0) return;
    _autoSaveTimer = Timer.periodic(Duration(seconds: _autoSaveSeconds), (_) {
      _runAutoSave();
    });
  }

  Future<void> _runAutoSave() async {
    final targetPath = _projectFilePath ??
        '${Directory.systemTemp.path}${Platform.pathSeparator}${_sanitizeFolderName(_controller.project.name)}.autosave.edc.json';
    try {
      await File(targetPath).parent.create(recursive: true);
      final jsonStr = const JsonEncoder.withIndent('  ').convert(_controller.project.toJson());
      await File(targetPath).writeAsString(jsonStr);
      final now = DateTime.now();
      final hh = now.hour.toString().padLeft(2, '0');
      final mm = now.minute.toString().padLeft(2, '0');
      if (mounted) {
        setState(() => _lastSavedTime = '$hh:$mm');
      }
    } catch (_) {
      // Silencioso no auto-save para não interromper a edição
    }
  }

  void _updatePendingImport(String id, {String? statusText, double? progress}) {
    final idx = _pendingImports.indexWhere((p) => p.id == id);
    if (idx < 0) return;
    if (mounted) {
      setState(() {
        _pendingImports[idx] = _pendingImports[idx].copyWith(
          statusText: statusText,
          progress: progress,
        );
      });
    }
  }

  void _removePendingImport(String id) {
    if (mounted) {
      setState(() => _pendingImports.removeWhere((p) => p.id == id));
    } else {
      _pendingImports.removeWhere((p) => p.id == id);
    }
  }

  void _cancelPendingImport(PendingMediaImport item) {
    _cancelledImportIds.add(item.id);
    _removePendingImport(item.id);
    _showMessage('Importação cancelada: ${item.fileName}');
  }

  Future<void> _cancelAssetProxy(String assetId) async {
    final active = _activeProxyByAssetId[assetId];
    if (active == null) return;
    setState(() {
      _activeProxyByAssetId.remove(assetId);
    });
    await _backend.cancelProxy(active.jobId);
    _showMessage('Geração de proxy cancelada.');
  }

  Future<void> _startBackgroundProxy(
    MediaAsset asset,
    String filePath,
    double durationSec, {
    int height = 480,
    String speedMode = 'balanced',
    bool useGpu = true,
    bool overwrite = false,
  }) async {
    final jobId = _backend.generateProxyJobId();
    if (mounted) {
      setState(() {
        _activeProxyByAssetId[asset.id] = (jobId: jobId, progress: null);
      });
    }
    try {
      final proxyPath = await _backend.generateProxy(
        filePath,
        _proxyDirPath,
        height: height,
        overwrite: overwrite,
        speedMode: speedMode,
        useGpu: useGpu,
        jobId: jobId,
        durationSec: durationSec,
        onProgress: (p) {
          if (!mounted || !_activeProxyByAssetId.containsKey(asset.id)) return;
          setState(() {
            _activeProxyByAssetId[asset.id] = (jobId: jobId, progress: p);
          });
        },
      );
      if (!mounted || !_activeProxyByAssetId.containsKey(asset.id)) return;
      _controller.updateAssetProxyPath(asset.id, proxyPath);
      _backend
          .extractFilmstrip(
            proxyPath,
            _cacheDirPath,
            durationSec: durationSec,
          )
          .then((frames) {
        if (mounted) _controller.setFilmstrip(asset.id, frames);
      }).catchError((_) {});
    } catch (_) {
      // Se cancelado ou falhar, mantém o arquivo original sem bloquear a edição.
    } finally {
      if (mounted) {
        setState(() {
          _activeProxyByAssetId.remove(asset.id);
        });
      }
    }
  }

  Future<void> _openGenerateProxyDialog(MediaAsset asset) async {
    final fileName = asset.filePath.split(RegExp(r'[\\/]')).last;
    var height = 480;
    var speedMode = 'balanced';
    var useGpu = true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: EditorTheme.bgPanel,
          title: const Text('Gerar Proxy de Vídeo', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: EditorTheme.textSecondary),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  initialValue: height,
                  decoration: const InputDecoration(
                    labelText: 'Qualidade do Proxy',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 360, child: Text('360p (Mais rápido e leve)')),
                    DropdownMenuItem(value: 480, child: Text('480p (Padrão equilibrado)')),
                    DropdownMenuItem(value: 720, child: Text('720p (Alta definição)')),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlgState(() => height = v);
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: speedMode,
                  decoration: const InputDecoration(
                    labelText: 'Velocidade de Processamento',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'balanced',
                      child: Text('Equilíbrio (~50% CPU)'),
                    ),
                    DropdownMenuItem(
                      value: 'turbo',
                      child: Text('Turbo (~75% CPU, sem travar o PC)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setDlgState(() => speedMode = v);
                  },
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: useGpu,
                  onChanged: (v) => setDlgState(() => useGpu = v ?? true),
                  title: const Text(
                    'Usar aceleração por GPU se disponível',
                    style: TextStyle(fontSize: 12.5),
                  ),
                  subtitle: const Text(
                    'NVENC / QuickSync / AMF com fallback automático para CPU',
                    style: TextStyle(fontSize: 10.5, color: EditorTheme.textMuted),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(true),
              icon: const Icon(Icons.speed, size: 15),
              label: const Text('Gerar Proxy'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    final fps = TimecodeMath.effectiveFps(
      _controller.sequence.timebase,
      ntsc: _controller.sequence.ntsc,
    );
    final durationSec = asset.durationFrames / fps;
    unawaited(
      _startBackgroundProxy(
        asset,
        asset.filePath,
        durationSec,
        height: height,
        speedMode: speedMode,
        useGpu: useGpu,
        overwrite: true,
      ),
    );
  }

  Future<void> _importMedia() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: [
        'mp4', 'mov', 'mkv', 'avi', 'webm',
        'wav', 'mp3', 'aac', 'm4a', 'flac',
        'png', 'jpg', 'jpeg', 'webp',
      ],
    );
    if (result == null || result.files.isEmpty) return;
    final paths = result.files.map((f) => f.path).whereType<String>().toList();
    await _importMediaPaths(paths);
  }

  Future<void> _importMediaPaths(List<String> rawPaths) async {
    final paths = rawPaths.where((p) => p.isNotEmpty).toList();
    if (paths.isEmpty) return;

    final baseMicros = DateTime.now().microsecondsSinceEpoch;
    final queued = <PendingMediaImport>[
      for (var i = 0; i < paths.length; i++)
        PendingMediaImport(
          id: 'imp-$baseMicros-$i',
          filePath: paths[i],
          fileName: paths[i].split(RegExp(r'[\\/]')).last,
          statusText: 'Na fila...',
        ),
    ];

    setState(() {
      _isImporting = true;
      _pendingImports.addAll(queued);
      _statusMessage = 'Analisando mídias...';
    });
    try {
      final seq = _controller.sequence;
      final fps = TimecodeMath.effectiveFps(seq.timebase, ntsc: seq.ntsc);
      for (final item in queued) {
        if (_cancelledImportIds.remove(item.id)) {
          continue;
        }
        final path = item.filePath;
        final fileName = item.fileName;
        try {
          if (mounted) setState(() => _statusMessage = 'Inspecionando $fileName...');
          _updatePendingImport(item.id, statusText: 'Inspecionando...', progress: 0.20);

          final asset = await _backend.probeMedia(
            path,
            sequenceTimebase: seq.timebase,
            sequenceNtsc: seq.ntsc,
          );
          if (_cancelledImportIds.remove(item.id)) {
            continue;
          }

          final streamCount = asset.effectiveAudioStreams;
          final streamWaveforms = <int, WaveformPeaks>{};
          if (streamCount > 0) {
            if (mounted) setState(() => _statusMessage = 'Extraindo áudio de $fileName...');
            for (var sIdx = 0; sIdx < streamCount; sIdx++) {
              if (_cancelledImportIds.contains(item.id)) break;
              _updatePendingImport(
                item.id,
                statusText: streamCount > 1
                    ? 'Extraindo áudio (${sIdx + 1}/$streamCount)...'
                    : 'Extraindo áudio...',
                progress: 0.45 + (0.45 * (sIdx + 1) / streamCount),
              );
              streamWaveforms[sIdx] = await _backend.extractWaveform(
                path,
                audioStreamIndex: sIdx,
              );
            }
          }
          if (_cancelledImportIds.remove(item.id)) {
            continue;
          }

          _updatePendingImport(item.id, statusText: 'Adicionando...', progress: 1.0);
          _controller.registerAsset(asset);
          for (final entry in streamWaveforms.entries) {
            _controller.setWaveform(asset.id, entry.value, audioStreamIndex: entry.key);
          }

          if (asset.type == MediaType.video) {
            final durationSec = asset.durationFrames / fps;
            _backend
                .extractFilmstrip(
                  path,
                  _cacheDirPath,
                  durationSec: durationSec,
                )
                .then((frames) {
              if (mounted) _controller.setFilmstrip(asset.id, frames);
            }).catchError((_) {});
          }
        } finally {
          _removePendingImport(item.id);
        }
      }
    } catch (e) {
      _showMessage('Erro ao importar mídia: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isImporting = _pendingImports.isNotEmpty;
          _statusMessage = null;
        });
      }
    }
  }

  Clip? _findSelectedClip() {
    final id = _controller.selectedClipId;
    if (id == null) return null;
    for (final t in [..._controller.sequence.videoTracks, ..._controller.sequence.audioTracks]) {
      for (final c in t.clips) {
        if (c.id == id) return c;
      }
    }
    return null;
  }

  Clip? _findSelectedUnlockedVideoClip() {
    final selectedIds = _controller.selectedClipIds;
    if (selectedIds.isEmpty) return null;
    final primaryId = _controller.selectedClipId;
    Clip? fallback;
    for (final t in _controller.sequence.videoTracks) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (c.id == primaryId) return c;
        if (fallback == null && selectedIds.contains(c.id)) {
          fallback = c;
        }
      }
    }
    return fallback;
  }

  Future<void> _openSavePresetDialogForClip(Clip clip) async {
    final nameCtrl = TextEditingController(text: 'Meu Preset');
    var saveScale = true;
    var savePos = true;
    var saveRot = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: EditorTheme.bgPanel,
          title: const Text('Salvar Preset de Transformação', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nome do Preset',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Escala (${(clip.scale * 100).round()}%)', style: const TextStyle(fontSize: 13)),
                  value: saveScale,
                  onChanged: (v) => setDlgState(() => saveScale = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Posição (${clip.posX.round()}, ${clip.posY.round()} px)',
                    style: const TextStyle(fontSize: 13),
                  ),
                  value: savePos,
                  onChanged: (v) => setDlgState(() => savePos = v ?? true),
                ),
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('Rotação (${clip.rotationDeg.round()}°)', style: const TextStyle(fontSize: 13)),
                  value: saveRot,
                  onChanged: (v) => setDlgState(() => saveRot = v ?? true),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: (!saveScale && !savePos && !saveRot)
                  ? null
                  : () {
                      final name = nameCtrl.text.trim().isEmpty ? 'Preset' : nameCtrl.text.trim();
                      _controller.addTransformPreset(
                        TransformPreset(
                          id: 'preset-${DateTime.now().microsecondsSinceEpoch}',
                          name: name,
                          scale: saveScale ? clip.scale : null,
                          posX: savePos ? clip.posX : null,
                          posY: savePos ? clip.posY : null,
                          rotationDeg: saveRot ? clip.rotationDeg : null,
                        ),
                      );
                      Navigator.of(ctx).pop();
                    },
              child: const Text('Salvar Preset'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runAutoSilence() async {
    final avAssets = _controller.project.assets
        .where((a) => a.type == MediaType.video || a.type == MediaType.audio)
        .toList();
    if (avAssets.isEmpty) {
      _showMessage('Importe um vídeo ou áudio antes de cortar silêncios.');
      return;
    }

    final seq = _controller.sequence;
    final selectedClip = _findSelectedClip();
    final selectedAsset = selectedClip == null
        ? null
        : avAssets.where((a) => a.id == selectedClip.assetId).firstOrNull;
    final hasInOut = _controller.rangeInFrame != null &&
        _controller.rangeOutFrame != null &&
        _controller.rangeOutFrame! > _controller.rangeInFrame!;

    String? selectedClipLabel;
    if (selectedClip != null && selectedAsset != null) {
      final name = selectedAsset.filePath.split(RegExp(r'[\\/]')).last;
      final sTc = TimecodeMath.framesToTimecode(selectedClip.startFrame, seq.timebase);
      final eTc = TimecodeMath.framesToTimecode(selectedClip.endFrame, seq.timebase);
      selectedClipLabel = '$name ($sTc – $eTc)';
    }

    String? rangeLabel;
    if (hasInOut) {
      final inTc = TimecodeMath.framesToTimecode(_controller.rangeInFrame!, seq.timebase);
      final outTc = TimecodeMath.framesToTimecode(_controller.rangeOutFrame!, seq.timebase);
      rangeLabel = '$inTc – $outTc';
    }

    final settings = await showDialog<SilenceCutSettings>(
      context: context,
      builder: (_) => SilenceCutDialog(
        hasSelectedClip: selectedClip != null && selectedAsset != null,
        selectedClipLabel: selectedClipLabel,
        hasInOutRange: hasInOut,
        rangeLabel: rangeLabel,
        assetOptions: [
          for (final a in avAssets)
            (id: a.id, label: a.filePath.split(RegExp(r'[\\/]')).last),
        ],
        initialAssetId: selectedAsset?.id ?? avAssets.first.id,
        initialSettings: _lastSilenceSettings,
      ),
    );
    if (settings == null) return;
    await _applySilenceSettings(settings);
  }

  Future<void> _applySilenceSettings(SilenceCutSettings settings) async {
    final avAssets = _controller.project.assets
        .where((a) => a.type == MediaType.video || a.type == MediaType.audio)
        .toList();
    if (avAssets.isEmpty) {
      _showMessage('Importe um vídeo ou áudio antes de cortar silêncios.');
      return;
    }

    final seq = _controller.sequence;
    final selectedClip = _findSelectedClip();
    final selectedAsset = selectedClip == null
        ? null
        : avAssets.where((a) => a.id == selectedClip.assetId).firstOrNull;
    final hasInOut = _controller.rangeInFrame != null &&
        _controller.rangeOutFrame != null &&
        _controller.rangeOutFrame! > _controller.rangeInFrame!;

    _lastSilenceSettings = settings;

    setState(() {
      _isProcessing = true;
      _statusMessage = 'Detectando silêncios (VAD)...';
    });
    try {
      if (settings.scope == SilenceTargetScope.selectedClip &&
          selectedClip != null &&
          selectedAsset != null) {
        final clips = await _backend.detectSilence(
          filePath: selectedAsset.filePath,
          assetId: selectedAsset.id,
          audioStreamIndex: selectedClip.audioStreamIndex,
          thresholdDb: settings.thresholdDb,
          minSilenceMs: settings.minSilenceMs,
          paddingBeforeMs: settings.paddingBeforeMs,
          paddingAfterMs: settings.paddingAfterMs,
          useVad: settings.useVad,
          rippleDelete: settings.rippleDelete,
          timebase: seq.timebase,
          ntsc: seq.ntsc,
          rangeInFrame: selectedClip.inFrame,
          rangeOutFrame: selectedClip.outFrame,
        );
        _controller.applySilenceCutToClip(selectedClip.id, clips);
        _showMessage('Corte automático aplicado no clipe: ${clips.length} trechos mantidos.');
      } else if (settings.scope == SilenceTargetScope.inOutRange && hasInOut) {
        final rangeIn = _controller.rangeInFrame!;
        final rangeOut = _controller.rangeOutFrame!;
        Clip? hitClip;
        for (final t in [...seq.videoTracks, ...seq.audioTracks]) {
          for (final c in t.clips) {
            if (c.endFrame > rangeIn && c.startFrame < rangeOut) {
              hitClip = c;
              break;
            }
          }
          if (hitClip != null) break;
        }
        if (hitClip == null) {
          _showMessage('Nenhum clipe encontrado dentro do trecho I/O marcado.');
          return;
        }
        final targetAsset = avAssets.where((a) => a.id == hitClip!.assetId).firstOrNull;
        if (targetAsset == null) {
          _showMessage('Mídia do trecho I/O não possui áudio.');
          return;
        }
        final overlapStart = rangeIn > hitClip.startFrame ? rangeIn : hitClip.startFrame;
        final overlapEnd = rangeOut < hitClip.endFrame ? rangeOut : hitClip.endFrame;
        final sourceIn = hitClip.inFrame + (overlapStart - hitClip.startFrame);
        final sourceOut = hitClip.inFrame + (overlapEnd - hitClip.startFrame);

        final rawClips = await _backend.detectSilence(
          filePath: targetAsset.filePath,
          assetId: targetAsset.id,
          thresholdDb: settings.thresholdDb,
          minSilenceMs: settings.minSilenceMs,
          paddingBeforeMs: settings.paddingBeforeMs,
          paddingAfterMs: settings.paddingAfterMs,
          useVad: settings.useVad,
          rippleDelete: settings.rippleDelete,
          timebase: seq.timebase,
          ntsc: seq.ntsc,
          rangeInFrame: sourceIn,
          rangeOutFrame: sourceOut,
        );
        final normalizedClips = settings.rippleDelete
            ? rawClips
            : rawClips
                .map((c) => c.copyWith(
                      startFrame: c.startFrame - sourceIn,
                      endFrame: c.endFrame - sourceIn,
                    ))
                .toList();
        _controller.applySilenceCutToRange(
          overlapStart,
          overlapEnd,
          targetAsset.id,
          normalizedClips,
          rippleDelete: settings.rippleDelete,
        );
        _showMessage('Corte automático aplicado no trecho I/O: ${normalizedClips.length} trechos mantidos.');
      } else {
        final targetAsset = avAssets.where((a) => a.id == settings.assetId).firstOrNull ?? avAssets.first;
        final clips = await _backend.detectSilence(
          filePath: targetAsset.filePath,
          assetId: targetAsset.id,
          thresholdDb: settings.thresholdDb,
          minSilenceMs: settings.minSilenceMs,
          paddingBeforeMs: settings.paddingBeforeMs,
          paddingAfterMs: settings.paddingAfterMs,
          useVad: settings.useVad,
          rippleDelete: settings.rippleDelete,
          timebase: seq.timebase,
          ntsc: seq.ntsc,
        );
        _controller.applySilenceCutClips(targetAsset.id, clips);
        _showMessage('Corte automático aplicado: ${clips.length} trechos de fala mantidos.');
      }
    } catch (e) {
      _showMessage('Erro ao detectar silêncios: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusMessage = null;
        });
      }
    }
  }

  Future<void> _saveProject({bool forceSaveAs = false}) async {
    final sep = Platform.pathSeparator;
    String? outPath = forceSaveAs ? null : _projectFilePath;
    if (outPath == null) {
      final baseDir = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Selecionar Pasta para Salvar o Projeto',
      );
      if (baseDir == null) return;
      final folderName = _sanitizeFolderName(_controller.project.name);
      final projectDir = '$baseDir$sep$folderName';
      outPath = '$projectDir$sep$folderName.edc.json';
    }
    try {
      final projectDir = File(outPath).parent.path;
      final proxyDir = Directory('$projectDir${sep}proxys');
      final cacheDir = Directory('$projectDir${sep}cache');
      await proxyDir.create(recursive: true);
      await cacheDir.create(recursive: true);

      // Migra eventuais proxies temporários para a pasta proxys/ do projeto
      for (final asset in _controller.project.assets) {
        final oldProxy = asset.proxyPath;
        if (oldProxy == null || oldProxy.isEmpty) continue;
        final oldFile = File(oldProxy);
        if (!await oldFile.exists()) continue;
        final fileName = oldProxy.split(RegExp(r'[\\/]')).last;
        final targetProxyPath = '${proxyDir.path}$sep$fileName';
        if (oldFile.path != targetProxyPath) {
          try {
            await oldFile.copy(targetProxyPath);
            if (oldProxy.contains('editor_cortes_proxies')) {
              await oldFile.delete();
            }
            _controller.updateAssetProxyPath(asset.id, targetProxyPath);
          } catch (_) {}
        }
      }

      final jsonStr = const JsonEncoder.withIndent('  ').convert(_controller.project.toJson());
      await File(outPath).writeAsString(jsonStr);
      await PreferencesService.addRecentProject(_controller.project.name, outPath);
      final now = DateTime.now();
      final hh = now.hour.toString().padLeft(2, '0');
      final mm = now.minute.toString().padLeft(2, '0');
      setState(() {
        _projectFilePath = outPath;
        _lastSavedProject = _controller.project;
        _hasUnsavedChanges = false;
        _lastSavedTime = '$hh:$mm';
      });
      _showMessage('Projeto salvo em: $projectDir');
    } catch (e) {
      _showMessage('Erro ao salvar projeto: $e');
    }
  }

  Future<void> _exportXml() async {
    final outPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Exportar XML para Adobe Premiere',
      fileName: 'sequencia_premiere.xml',
      allowedExtensions: ['xml'],
      type: FileType.custom,
    );
    if (outPath == null) return;

    setState(() => _isProcessing = true);
    try {
      final saved = await _backend.exportPremiereXml(_controller.project, outPath);
      _showMessage('XML exportado com sucesso: $saved');
    } catch (e) {
      _showMessage('Erro ao exportar XML: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
          _statusMessage = null;
        });
      }
    }
  }

  Future<void> _openRenderDialog() async {
    final result = await showDialog<RenderResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RenderDialog(
        project: _controller.project,
        sequence: _controller.sequence,
        rangeInFrame: _controller.rangeInFrame,
        rangeOutFrame: _controller.rangeOutFrame,
        onStartRender: (settings, onProgress) => _backend.renderMedia(
          _controller.project,
          settings,
          onProgress: onProgress,
        ),
        onCancelRender: (jobId) => _backend.cancelRender(jobId),
      ),
    );
    if (result != null && mounted) {
      _showMessage('Mídia renderizada com sucesso: ${result.outputPath}');
    }
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _openSourcePreview(MediaAsset asset) {
    showDialog<void>(
      context: context,
      builder: (_) => SourcePreviewDialog(
        asset: asset,
        timebase: _controller.sequence.timebase,
        onInsertToTimeline: () => _controller.addAssetToTimeline(
          asset,
          startFrame: _controller.playheadFrame,
        ),
        onInsertRangeToTimeline: (inFrame, outFrame) =>
            _controller.addAssetRangeToTimeline(
          asset,
          startFrame: _controller.playheadFrame,
          inFrame: inFrame,
          outFrame: outFrame,
        ),
        onInsertWithMode: (inFrame, outFrame, mode) =>
            _controller.addAssetRangeToTimeline(
          asset,
          startFrame: _controller.playheadFrame,
          inFrame: inFrame,
          outFrame: outFrame,
          mode: mode,
        ),
      ),
    );
  }

  Future<void> _openAddMarkerDialogAtPlayhead() async {
    Clip? target = _findSelectedClip();
    if (target == null) {
      final f = _controller.playheadFrame;
      for (final t in [..._controller.sequence.videoTracks, ..._controller.sequence.audioTracks]) {
        for (final c in t.clips) {
          if (f >= c.startFrame && f < c.endFrame) {
            target = c;
            break;
          }
        }
        if (target != null) break;
      }
    }
    if (target == null) {
      _showMessage('Posicione a agulha sobre um clipe ou selecione um clipe para adicionar marcador.');
      return;
    }

    final clip = target;
    final srcFrame = (_controller.playheadFrame >= clip.startFrame &&
            _controller.playheadFrame < clip.endFrame)
        ? clip.inFrame + (_controller.playheadFrame - clip.startFrame)
        : clip.inFrame;

    final titleCtrl = TextEditingController(text: 'Marcador');
    final descCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EditorTheme.bgPanel,
        title: const Text('Adicionar Marcador', style: TextStyle(fontSize: 15)),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(
                  labelText: 'Título',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: descCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Descrição',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final title = titleCtrl.text.trim().isEmpty ? 'Marcador' : titleCtrl.text.trim();
              _controller.addMarkerToClip(
                clip.id,
                sourceFrame: srcFrame,
                title: title,
                description: descCtrl.text.trim(),
              );
              Navigator.of(ctx).pop();
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  Future<void> _relocateAsset(MediaAsset asset) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Relocalizar ${asset.filePath.split(RegExp(r'[\\/]')).last}',
      allowMultiple: false,
    );
    if (result == null || result.files.isEmpty) return;
    final newPath = result.files.first.path;
    if (newPath == null) return;
    _controller.relocateAsset(asset.id, newPath);
    await _hydrateProjectWaveforms();
    _showMessage('Mídia relocalizada com sucesso.');
  }

  Future<void> _confirmReturnToWelcome() async {
    final cb = widget.onReturnToWelcome;
    if (cb == null) return;
    if (!_hasUnsavedChanges) {
      cb();
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EditorTheme.bgPanel,
        title: const Text('Alterações não salvas', style: TextStyle(fontSize: 15)),
        content: const Text(
          'Deseja salvar o projeto antes de voltar para a Tela Inicial?',
          style: TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('Descartar', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: const Text('Salvar e Voltar'),
          ),
        ],
      ),
    );
    if (action == 'discard') {
      cb();
    } else if (action == 'save') {
      await _saveProject();
      if (!_hasUnsavedChanges) cb();
    }
  }

  void _openShortcutsDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => ShortcutsDialog(manager: _shortcuts),
    );
  }

  bool _isTextFieldFocused() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (_isTextFieldFocused()) {
      return KeyEventResult.ignored;
    }
    final bindings = _buildShortcutBindings();
    for (final entry in bindings.entries) {
      if (entry.key.accepts(event, HardwareKeyboard.instance)) {
        entry.value();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  Map<ShortcutActivator, VoidCallback> _buildShortcutBindings() {
    final m = _shortcuts;
    return <ShortcutActivator, VoidCallback>{
      m.activatorFor(app_shortcuts.ShortcutAction.playPause): () =>
          _controller.setPlaying(!_controller.isPlaying, speed: 1.0),
      m.activatorFor(app_shortcuts.ShortcutAction.shuttleReverse): () =>
          _controller.shuttle(forward: false),
      m.activatorFor(app_shortcuts.ShortcutAction.shuttleStop): () =>
          _controller.setPlaying(false, speed: 1.0),
      m.activatorFor(app_shortcuts.ShortcutAction.shuttleForward): () =>
          _controller.shuttle(forward: true),
      m.activatorFor(app_shortcuts.ShortcutAction.stepBackward): () =>
          _controller.stepFrame(-1),
      m.activatorFor(app_shortcuts.ShortcutAction.stepForward): () =>
          _controller.stepFrame(1),
      m.activatorFor(app_shortcuts.ShortcutAction.jumpPreviousCut):
          _controller.jumpToPreviousCut,
      m.activatorFor(app_shortcuts.ShortcutAction.jumpNextCut):
          _controller.jumpToNextCut,
      m.activatorFor(app_shortcuts.ShortcutAction.toolSelect): () =>
          _controller.setTool(EditorTool.select),
      m.activatorFor(app_shortcuts.ShortcutAction.toolRazor): () =>
          _controller.setTool(EditorTool.razor),
      m.activatorFor(app_shortcuts.ShortcutAction.toolTrackSelect): () =>
          _controller.setTool(EditorTool.trackSelect),
      m.activatorFor(app_shortcuts.ShortcutAction.splitAllAtPlayhead):
          _controller.splitAllAtPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.undo): _controller.undo,
      m.activatorFor(app_shortcuts.ShortcutAction.redo): _controller.redo,
      m.activatorFor(app_shortcuts.ShortcutAction.linkUnlink):
          _controller.toggleLinkSelectedClips,
      m.activatorFor(app_shortcuts.ShortcutAction.deleteSelected):
          _controller.deleteSelectedClips,
      m.activatorFor(app_shortcuts.ShortcutAction.rippleDeleteSelected):
          _controller.rippleDeleteSelectedClips,
      m.activatorFor(app_shortcuts.ShortcutAction.zoomIn): () =>
          _controller.setZoom(_controller.zoomPixelsPerFrame * 1.33),
      m.activatorFor(app_shortcuts.ShortcutAction.zoomOut): () =>
          _controller.setZoom(_controller.zoomPixelsPerFrame * 0.75),
      m.activatorFor(app_shortcuts.ShortcutAction.markIn): () =>
          _controller.setRangeIn(_controller.playheadFrame),
      m.activatorFor(app_shortcuts.ShortcutAction.markOut): () =>
          _controller.setRangeOut(_controller.playheadFrame),
      m.activatorFor(app_shortcuts.ShortcutAction.clearInOutRange):
          _controller.clearRange,
      m.activatorFor(app_shortcuts.ShortcutAction.trimStartToPlayhead):
          _controller.trimStartToPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.trimEndToPlayhead):
          _controller.trimEndToPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.camera1): () =>
          _controller.switchMulticamAngleAtPlayhead(0),
      m.activatorFor(app_shortcuts.ShortcutAction.camera2): () =>
          _controller.switchMulticamAngleAtPlayhead(1),
      m.activatorFor(app_shortcuts.ShortcutAction.camera3): () =>
          _controller.switchMulticamAngleAtPlayhead(2),
      m.activatorFor(app_shortcuts.ShortcutAction.camera4): () =>
          _controller.switchMulticamAngleAtPlayhead(3),
      m.activatorFor(app_shortcuts.ShortcutAction.camera5): () =>
          _controller.switchMulticamAngleAtPlayhead(4),
      m.activatorFor(app_shortcuts.ShortcutAction.camera6): () =>
          _controller.switchMulticamAngleAtPlayhead(5),
      m.activatorFor(app_shortcuts.ShortcutAction.camera7): () =>
          _controller.switchMulticamAngleAtPlayhead(6),
      m.activatorFor(app_shortcuts.ShortcutAction.camera8): () =>
          _controller.switchMulticamAngleAtPlayhead(7),
      m.activatorFor(app_shortcuts.ShortcutAction.camera9): () =>
          _controller.switchMulticamAngleAtPlayhead(8),
      m.activatorFor(app_shortcuts.ShortcutAction.addMarker):
          _openAddMarkerDialogAtPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.labelIris): () =>
          _controller.setSelectedClipsLabel('Iris'),
      m.activatorFor(app_shortcuts.ShortcutAction.labelMango): () =>
          _controller.setSelectedClipsLabel('Mango'),
      m.activatorFor(app_shortcuts.ShortcutAction.labelGreen): () =>
          _controller.setSelectedClipsLabel('Green'),
      m.activatorFor(app_shortcuts.ShortcutAction.labelRose): () =>
          _controller.setSelectedClipsLabel('Rose'),
      m.activatorFor(app_shortcuts.ShortcutAction.labelClear): () =>
          _controller.setSelectedClipsLabel(null),
      m.activatorFor(app_shortcuts.ShortcutAction.saveProject): () =>
          _saveProject(),
      m.activatorFor(app_shortcuts.ShortcutAction.copyClips):
          _controller.copySelectedClips,
      m.activatorFor(app_shortcuts.ShortcutAction.pasteClips):
          _controller.pasteClipsAtPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.duplicateClips):
          _controller.duplicateSelectedClips,
      m.activatorFor(app_shortcuts.ShortcutAction.selectAll):
          _controller.selectAllClips,
      m.activatorFor(app_shortcuts.ShortcutAction.clearSelection):
          _controller.clearSelection,
      m.activatorFor(app_shortcuts.ShortcutAction.toggleDisableClip):
          _controller.toggleDisableSelectedClips,
      m.activatorFor(app_shortcuts.ShortcutAction.zoomToFit):
          _controller.requestZoomToFit,
      m.activatorFor(app_shortcuts.ShortcutAction.goToStart):
          _controller.goToStart,
      m.activatorFor(app_shortcuts.ShortcutAction.goToEnd):
          _controller.goToEnd,
      m.activatorFor(app_shortcuts.ShortcutAction.liftRange):
          _controller.liftInOutRange,
      m.activatorFor(app_shortcuts.ShortcutAction.extractRange):
          _controller.extractInOutRange,
      m.activatorFor(app_shortcuts.ShortcutAction.nudgeLeft): () =>
          _controller.nudgeSelectedClips(-1),
      m.activatorFor(app_shortcuts.ShortcutAction.nudgeRight): () =>
          _controller.nudgeSelectedClips(1),
      m.activatorFor(app_shortcuts.ShortcutAction.toggleSnapping):
          _controller.toggleSnapping,
      m.activatorFor(app_shortcuts.ShortcutAction.toggleLoop):
          _controller.toggleLoopPlayback,
      m.activatorFor(app_shortcuts.ShortcutAction.rippleTrimStartToPlayhead):
          _controller.rippleTrimStartToPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.rippleTrimEndToPlayhead):
          _controller.rippleTrimEndToPlayhead,
      m.activatorFor(app_shortcuts.ShortcutAction.jumpPreviousMarker):
          _controller.jumpToPreviousMarker,
      m.activatorFor(app_shortcuts.ShortcutAction.jumpNextMarker):
          _controller.jumpToNextMarker,
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, _shortcuts]),
      builder: (context, _) {
        return Focus(
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: Scaffold(
            appBar: AppBar(
              backgroundColor: EditorTheme.bgDark,
              toolbarHeight: 38,
              titleSpacing: 10,
              shape: const Border(bottom: BorderSide(color: EditorTheme.border)),
              title: Row(
                children: [
                  const PrismaCutLogo(size: 22, borderRadius: 5),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Prisma Cut — ${_controller.project.name}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textPrimary,
                      ),
                    ),
                  ),
                  if (_hasUnsavedChanges) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: EditorTheme.accentAmber.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: EditorTheme.accentAmber.withValues(alpha: 0.5)),
                      ),
                      child: const Text(
                        '• Não salvo',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: EditorTheme.accentAmber,
                        ),
                      ),
                    ),
                  ],
                  if (_lastSavedTime != null) ...[
                    const SizedBox(width: 10),
                    Text(
                      '• Salvo $_lastSavedTime',
                      style: const TextStyle(fontSize: 11, color: EditorTheme.textMuted),
                    ),
                  ],
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Desfazer (Ctrl+Z)',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                  ),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.undo, size: 17),
                  onPressed: _controller.canUndo ? _controller.undo : null,
                ),
                IconButton(
                  tooltip: 'Refazer (Ctrl+Y)',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                  ),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.redo, size: 17),
                  onPressed: _controller.canRedo ? _controller.redo : null,
                ),
                IconButton(
                  tooltip: 'Salvar Projeto (Ctrl+S)',
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(28, 28),
                    padding: EdgeInsets.zero,
                  ),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  icon: Icon(
                    Icons.save_outlined,
                    size: 17,
                    color: _hasUnsavedChanges ? EditorTheme.accentAmber : null,
                  ),
                  onPressed: () => _saveProject(),
                ),
              PopupMenuButton<String>(
                tooltip: 'Projeto',
                onSelected: (val) {
                  if (val == 'save') _saveProject();
                  if (val == 'save_as') _saveProject(forceSaveAs: true);
                  if (val == 'home') _confirmReturnToWelcome();
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'save', child: Text('Salvar')),
                  const PopupMenuItem(value: 'save_as', child: Text('Salvar Como...')),
                  if (widget.onReturnToWelcome != null) ...[
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'home', child: Text('Voltar à Tela Inicial')),
                  ],
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      Icon(Icons.folder_outlined, size: 15, color: EditorTheme.textSecondary),
                      SizedBox(width: 4),
                      Text('Projeto', style: TextStyle(fontSize: 12, color: EditorTheme.textPrimary)),
                      Icon(Icons.arrow_drop_down, size: 16, color: EditorTheme.textMuted),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Personalizar Layout Modular',
                onSelected: (val) {
                  switch (val) {
                    case 'toggle_media':
                      _updateLayout(_layout.copyWith(showMediaBin: !_layout.showMediaBin));
                    case 'toggle_presets':
                      _updateLayout(_layout.copyWith(showPresets: !_layout.showPresets));
                    case 'toggle_preview':
                      _updateLayout(_layout.copyWith(showPreview: !_layout.showPreview));
                    case 'toggle_audio_meter':
                      _updateLayout(_layout.copyWith(showAudioMeter: !_layout.showAudioMeter));
                    case 'toggle_silence':
                      _updateLayout(_layout.copyWith(showSilence: !_layout.showSilence));
                    case 'toggle_toolbar':
                      _updateLayout(_layout.copyWith(showToolbar: !_layout.showToolbar));
                    case 'toggle_inspector':
                      _updateLayout(_layout.copyWith(showInspector: !_layout.showInspector));
                    case 'toggle_timeline_pos':
                      _updateLayout(_layout.copyWith(timelineOnTop: !_layout.timelineOnTop));
                    case 'reset_layout':
                      _updateLayout(LayoutConfig(dockTree: DockNode.defaultTree()));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'toggle_media',
                    child: Text('${_layout.showMediaBin ? "✓ " : ""}Mídia'),
                  ),
                  PopupMenuItem(
                    value: 'toggle_presets',
                    child: Text('${_layout.showPresets ? "✓ " : ""}Presets'),
                  ),
                  PopupMenuItem(
                    value: 'toggle_preview',
                    child: Text('${_layout.showPreview ? "✓ " : ""}Monitor de Preview'),
                  ),
                  PopupMenuItem(
                    value: 'toggle_audio_meter',
                    child: Text('${_layout.showAudioMeter ? "✓ " : ""}Medidor de Áudio'),
                  ),
                  PopupMenuItem(
                    value: 'toggle_silence',
                    child: Text('${_layout.showSilence ? "✓ " : ""}Silêncios (VAD)'),
                  ),
                  PopupMenuItem(
                    value: 'toggle_toolbar',
                    child: Text('${_layout.showToolbar ? "✓ " : ""}Barra de Ferramentas'),
                  ),
                  PopupMenuItem(
                    value: 'toggle_inspector',
                    child: Text('${_layout.showInspector ? "✓ " : ""}Controles de Efeito'),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: 'toggle_timeline_pos',
                    child: Text(_layout.timelineOnTop
                        ? 'Mover Timeline para Embaixo'
                        : 'Mover Timeline para o Topo'),
                  ),
                  const PopupMenuItem(value: 'reset_layout', child: Text('Restaurar Layout Padrão')),
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      Icon(Icons.dashboard_customize_outlined, size: 15, color: EditorTheme.textSecondary),
                      SizedBox(width: 4),
                      Text('Layout', style: TextStyle(fontSize: 12, color: EditorTheme.textPrimary)),
                      Icon(Icons.arrow_drop_down, size: 16, color: EditorTheme.textMuted),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
                child: OutlinedButton.icon(
                  onPressed: _openRenderDialog,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  icon: const Icon(Icons.movie_creation_outlined, size: 14),
                  label: const Text('Renderizar...', style: TextStyle(fontSize: 11.5)),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
                child: FilledButton.icon(
                  onPressed: _exportXml,
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  icon: const Icon(Icons.code, size: 14),
                  label: const Text('Exportar XML', style: TextStyle(fontSize: 11.5)),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Configurações',
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(Icons.settings_outlined, size: 18),
                ),
                onSelected: (val) {
                  if (val == 'mode_center') {
                    _controller.setScrollMode(TimelineScrollMode.center);
                  } else if (val == 'mode_page') {
                    _controller.setScrollMode(TimelineScrollMode.page);
                  } else if (val == 'mode_off') {
                    _controller.setScrollMode(TimelineScrollMode.off);
                  } else if (val.startsWith('autosave_')) {
                    final secs = int.tryParse(val.split('_').last) ?? 120;
                    setState(() => _autoSaveSeconds = secs);
                    _restartAutoSaveTimer();
                  } else if (val == 'check_updates') {
                    unawaited(_checkForUpdates(silent: false));
                  } else if (val == 'shortcuts') {
                    _openShortcutsDialog();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    enabled: false,
                    height: 26,
                    child: Text(
                      'Modo da Timeline',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textSecondary,
                      ),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'mode_center',
                    child: Text(
                      '${_controller.scrollMode == TimelineScrollMode.center ? "✓ " : ""}Modo: Centro',
                    ),
                  ),
                  PopupMenuItem(
                    value: 'mode_page',
                    child: Text(
                      '${_controller.scrollMode == TimelineScrollMode.page ? "✓ " : ""}Modo: Página',
                    ),
                  ),
                  PopupMenuItem(
                    value: 'mode_off',
                    child: Text(
                      '${_controller.scrollMode == TimelineScrollMode.off ? "✓ " : ""}Modo: Livre',
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    enabled: false,
                    height: 26,
                    child: Text(
                      'Auto-Save',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textSecondary,
                      ),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'autosave_0',
                    child: Text('${_autoSaveSeconds == 0 ? "✓ " : ""}Desativado'),
                  ),
                  PopupMenuItem(
                    value: 'autosave_60',
                    child: Text('${_autoSaveSeconds == 60 ? "✓ " : ""}A cada 1 min'),
                  ),
                  PopupMenuItem(
                    value: 'autosave_120',
                    child: Text('${_autoSaveSeconds == 120 ? "✓ " : ""}A cada 2 min'),
                  ),
                  PopupMenuItem(
                    value: 'autosave_300',
                    child: Text('${_autoSaveSeconds == 300 ? "✓ " : ""}A cada 5 min'),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'shortcuts',
                    child: Row(
                      children: [
                        Icon(Icons.keyboard, size: 15),
                        SizedBox(width: 8),
                        Text('Mapa de Atalhos...'),
                      ],
                    ),
                  ),
                  const PopupMenuDivider(),
                  const PopupMenuItem(
                    value: 'check_updates',
                    child: Row(
                      children: [
                        Icon(Icons.system_update_alt, size: 15),
                        SizedBox(width: 8),
                        Text('Verificar Atualizações (v${UpdateService.currentVersion})...'),
                      ],
                    ),
                  ),
                ],
              ),
              if (_availableUpdate != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Tooltip(
                    message: 'Nova versão ${_availableUpdate!.tagName} disponível',
                    child: InkWell(
                      onTap: () => _openUpdateDialog(_availableUpdate!),
                      borderRadius: BorderRadius.circular(5),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: EditorTheme.accent.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: EditorTheme.accent.withValues(alpha: 0.65)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.system_update_alt, size: 13, color: EditorTheme.selection),
                            const SizedBox(width: 5),
                            Text(
                              'Atualizar ${_availableUpdate!.tagName}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: EditorTheme.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (_isProcessing || _isImporting)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_statusMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(
                            _statusMessage!,
                            style: const TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
                          ),
                        ),
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ),
                ),
            ],
          ),
            body: _buildModularBody(),
          ),
        );
      },
    );
  }

  Map<String, int> _computeUsageCounts() {
    final counts = <String, int>{};
    final allSeqs = [_controller.project.sequence, ..._controller.project.compositions];
    for (final seq in allSeqs) {
      for (final t in [...seq.videoTracks, ...seq.audioTracks]) {
        for (final c in t.clips) {
          counts[c.assetId] = (counts[c.assetId] ?? 0) + 1;
        }
      }
    }
    return counts;
  }

  Widget _statusDivider() {
    return Container(
      width: 1,
      height: 12,
      margin: const EdgeInsets.symmetric(horizontal: 10),
      color: EditorTheme.border,
    );
  }

  Widget _buildStatusBar() {
    final seq = _controller.sequence;
    final selectedIds = _controller.selectedClipIds;
    var selectedCount = 0;
    var selectedFrames = 0;
    for (final t in [...seq.videoTracks, ...seq.audioTracks]) {
      for (final c in t.clips) {
        if (selectedIds.contains(c.id)) {
          selectedCount++;
          selectedFrames += c.durationFrames;
        }
      }
    }
    final selectedTc = TimecodeMath.framesToTimecode(selectedFrames, seq.timebase);
    final toolLabel = switch (_controller.activeTool) {
      EditorTool.select => 'Seleção [V]',
      EditorTool.razor => 'Navalha [C]',
      EditorTool.trackSelect => 'Selecionar Faixa [A]',
    };
    final snapOn = _controller.snappingEnabled;
    final fpsLabel = seq.ntsc
        ? TimecodeMath.effectiveFps(seq.timebase, ntsc: true).toStringAsFixed(2)
        : '${seq.timebase}';
    final saveStatus = _hasUnsavedChanges
        ? (_lastSavedTime != null ? 'Não salvo • Auto-save $_lastSavedTime' : 'Não salvo')
        : (_lastSavedTime != null ? 'Salvo $_lastSavedTime' : 'Salvo');

    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: const BoxDecoration(
        color: EditorTheme.bgDark,
        border: Border(top: BorderSide(color: EditorTheme.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Icon(
                    switch (_controller.activeTool) {
                      EditorTool.select => Icons.near_me_outlined,
                      EditorTool.razor => Icons.content_cut,
                      EditorTool.trackSelect => Icons.double_arrow,
                    },
                    size: 12,
                    color: EditorTheme.accentBlue,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    toolLabel,
                    style: const TextStyle(fontSize: 11, color: EditorTheme.textSecondary),
                  ),
                  _statusDivider(),
                  InkWell(
                    onTap: _controller.toggleSnapping,
                    child: Text(
                      snapOn ? 'Snap: ON' : 'Snap: OFF',
                      style: TextStyle(
                        fontSize: 11,
                        color: snapOn ? EditorTheme.accentGreen : EditorTheme.textMuted,
                        fontWeight: snapOn ? FontWeight.w600 : FontWeight.normal,
                      ),
                    ),
                  ),
                  _statusDivider(),
                  Text(
                    '$selectedCount ${selectedCount == 1 ? 'clipe' : 'clipes'} • $selectedTc',
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: EditorTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${seq.width}x${seq.height} @ ${fpsLabel}fps',
            style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: EditorTheme.textMuted),
          ),
          _statusDivider(),
          Text(
            saveStatus,
            style: TextStyle(
              fontSize: 11,
              color: _hasUnsavedChanges ? EditorTheme.accentAmber : EditorTheme.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  double _storedPanelWidth(String id) {
    switch (id) {
      case 'media':
        return _layout.mediaBinWidth;
      case 'presets':
        return _layout.presetsWidth;
      case 'audioMeter':
        return _layout.audioMeterWidth;
      case 'silence':
        return _layout.silenceWidth;
      case 'toolbar':
        return _layout.toolbarWidth;
      case 'inspector':
        return _layout.inspectorWidth;
      default:
        return 220.0;
    }
  }

  LayoutConfig _applyPanelWidthDelta(LayoutConfig cfg, String id, double delta) {
    switch (id) {
      case 'media':
        return cfg.copyWith(mediaBinWidth: (cfg.mediaBinWidth + delta).clamp(120.0, 700.0));
      case 'presets':
        return cfg.copyWith(presetsWidth: (cfg.presetsWidth + delta).clamp(120.0, 700.0));
      case 'audioMeter':
        return cfg.copyWith(audioMeterWidth: (cfg.audioMeterWidth + delta).clamp(52.0, 480.0));
      case 'silence':
        return cfg.copyWith(silenceWidth: (cfg.silenceWidth + delta).clamp(160.0, 700.0));
      case 'toolbar':
        return cfg.copyWith(toolbarWidth: (cfg.toolbarWidth + delta).clamp(44.0, 360.0));
      case 'inspector':
        return cfg.copyWith(inspectorWidth: (cfg.inspectorWidth + delta).clamp(140.0, 700.0));
      default:
        return cfg;
    }
  }

  Widget _buildUpperPanel(
    String id, {
    required double width,
    required Map<String, int> usageCounts,
    required Clip? selectedUnlockedVideoClip,
  }) {
    final Widget rawPanel = switch (id) {
      'media' => MediaBinPanel(
          width: width,
          assets: _controller.project.assets,
          filmstrips: _controller.filmstrips,
          timebase: _controller.sequence.timebase,
          isImporting: _isImporting,
          pendingImports: _pendingImports,
          usageCounts: usageCounts,
          onImportPressed: _importMedia,
          onDropFiles: _importMediaPaths,
          onCancelImport: _cancelPendingImport,
          proxyProgressByAssetId: _activeProxyByAssetId.map((k, v) => MapEntry(k, v.progress)),
          onCancelAssetProxy: _cancelAssetProxy,
          onGenerateProxy: _openGenerateProxyDialog,
          onAddAssetToTimeline: (asset) => _controller.addAssetToTimeline(
            asset,
            startFrame: _controller.playheadFrame,
          ),
          onPreviewAsset: _openSourcePreview,
          onRemoveAsset: (asset) => _controller.removeAsset(asset.id),
          onRelocateAsset: _relocateAsset,
          onRemoveUnusedAssets: () {
            final removed = _controller.removeUnusedAssets();
            if (removed > 0) {
              _showMessage(
                '$removed ${removed == 1 ? 'mídia não usada removida' : 'mídias não usadas removidas'}.',
              );
            }
          },
          onMoveLeft: () => _movePanel('media', -1),
          onMoveRight: () => _movePanel('media', 1),
          onClose: () => _updateLayout(_layout.copyWith(showMediaBin: false)),
        ),
      'presets' => PresetsPanel(
          width: width,
          presets: _controller.presets,
          canApplyToSelection: selectedUnlockedVideoClip != null,
          onApplyPreset: selectedUnlockedVideoClip != null
              ? (preset) => _controller.applyTransformPreset(selectedUnlockedVideoClip.id, preset)
              : null,
          onSaveFromSelection: selectedUnlockedVideoClip != null
              ? () => _openSavePresetDialogForClip(selectedUnlockedVideoClip)
              : null,
          onRemovePreset: (preset) => _controller.removeTransformPreset(preset.id),
          onMoveLeft: () => _movePanel('presets', -1),
          onMoveRight: () => _movePanel('presets', 1),
          onClose: () => _updateLayout(_layout.copyWith(showPresets: false)),
        ),
      'preview' => PreviewPanel(
          controller: _controller,
          onMoveLeft: () => _movePanel('preview', -1),
          onMoveRight: () => _movePanel('preview', 1),
          onClose: () => _updateLayout(_layout.copyWith(showPreview: false)),
        ),
      'audioMeter' => SizedBox(
          width: width,
          child: AudioMeterPanel(
            controller: _controller,
            onMoveLeft: () => _movePanel('audioMeter', -1),
            onMoveRight: () => _movePanel('audioMeter', 1),
            onClose: () => _updateLayout(_layout.copyWith(showAudioMeter: false)),
          ),
        ),
      'silence' => SizedBox(
          width: width,
          child: SilencePanel(
            controller: _controller,
            isProcessing: _isProcessing,
            initialSettings: _lastSilenceSettings,
            onApply: _applySilenceSettings,
            onMoveLeft: () => _movePanel('silence', -1),
            onMoveRight: () => _movePanel('silence', 1),
            onClose: () => _updateLayout(_layout.copyWith(showSilence: false)),
          ),
        ),
      'toolbar' => SizedBox(
          width: width,
          child: ToolbarPanel(
            controller: _controller,
            onAddMarker: _openAddMarkerDialogAtPlayhead,
            onMoveLeft: () => _movePanel('toolbar', -1),
            onMoveRight: () => _movePanel('toolbar', 1),
            onClose: () => _updateLayout(_layout.copyWith(showToolbar: false)),
          ),
        ),
      'inspector' => InspectorPanel(
          controller: _controller,
          width: width,
          onMoveLeft: () => _movePanel('inspector', -1),
          onMoveRight: () => _movePanel('inspector', 1),
          onClose: () => _updateLayout(_layout.copyWith(showInspector: false)),
        ),
      _ => const SizedBox.shrink(),
    };

    return PanelDragScope(
      panelId: id,
      child: DockTargetSlot(
        tabsNodeId: 'slot_$id',
        panelIds: [id],
        onDock: (draggedId, zone) =>
            _onDockPanelToSlot(draggedId, 'slot_$id', zone),
        child: rawPanel,
      ),
    );
  }

  Widget _buildTimelineSideModule(String id, {required double height}) {
    final width = _storedPanelWidth(id);
    final child = switch (id) {
      'toolbar' => ToolbarPanel(
          controller: _controller,
          onAddMarker: _openAddMarkerDialogAtPlayhead,
          onClose: () => _updateLayout(_layout.copyWith(showToolbar: false)),
        ),
      'audioMeter' => AudioMeterPanel(
          controller: _controller,
          onClose: () => _updateLayout(_layout.copyWith(showAudioMeter: false)),
        ),
      'silence' => SilencePanel(
          controller: _controller,
          isProcessing: _isProcessing,
          initialSettings: _lastSilenceSettings,
          onApply: _applySilenceSettings,
          onClose: () => _updateLayout(_layout.copyWith(showSilence: false)),
        ),
      'media' => MediaBinPanel(
          width: width,
          assets: _controller.project.assets,
          filmstrips: _controller.filmstrips,
          timebase: _controller.sequence.timebase,
          isImporting: _isImporting,
          pendingImports: _pendingImports,
          usageCounts: _computeUsageCounts(),
          onImportPressed: _importMedia,
          onDropFiles: _importMediaPaths,
          onCancelImport: _cancelPendingImport,
          proxyProgressByAssetId: _activeProxyByAssetId.map((k, v) => MapEntry(k, v.progress)),
          onCancelAssetProxy: _cancelAssetProxy,
          onGenerateProxy: _openGenerateProxyDialog,
          onAddAssetToTimeline: (asset) => _controller.addAssetToTimeline(
            asset,
            startFrame: _controller.playheadFrame,
          ),
          onPreviewAsset: _openSourcePreview,
          onRemoveAsset: (asset) => _controller.removeAsset(asset.id),
          onRelocateAsset: _relocateAsset,
          onRemoveUnusedAssets: () => _controller.removeUnusedAssets(),
          onClose: () => _updateLayout(_layout.copyWith(showMediaBin: false)),
        ),
      'presets' => PresetsPanel(
          width: width,
          presets: _controller.presets,
          canApplyToSelection: _findSelectedUnlockedVideoClip() != null,
          onApplyPreset: _findSelectedUnlockedVideoClip() != null
              ? (preset) => _controller.applyTransformPreset(
                  _findSelectedUnlockedVideoClip()!.id,
                  preset,
                )
              : null,
          onRemovePreset: (preset) => _controller.removeTransformPreset(preset.id),
          onClose: () => _updateLayout(_layout.copyWith(showPresets: false)),
        ),
      'inspector' => InspectorPanel(
          controller: _controller,
          width: width,
          onClose: () => _updateLayout(_layout.copyWith(showInspector: false)),
        ),
      _ => const SizedBox.shrink(),
    };

    return PanelDragScope(
      panelId: id,
      child: SizedBox(
        width: width,
        height: height,
        child: child,
      ),
    );
  }

  String _panelLabel(String id) => switch (id) {
        'media' => 'Mídia',
        'presets' => 'Presets',
        'preview' => 'Monitor',
        'audioMeter' => 'Áudio',
        'silence' => 'Silêncios',
        'toolbar' => 'Ferramentas',
        'inspector' => 'Controles',
        'timeline' => 'Timeline',
        _ => id,
      };

  IconData _panelIcon(String id) => switch (id) {
        'media' => Icons.perm_media_outlined,
        'presets' => Icons.auto_awesome_mosaic_outlined,
        'preview' => Icons.monitor_outlined,
        'audioMeter' => Icons.graphic_eq,
        'silence' => Icons.auto_fix_high,
        'toolbar' => Icons.build_outlined,
        'inspector' => Icons.tune,
        'timeline' => Icons.view_timeline_outlined,
        _ => Icons.widgets_outlined,
      };

  void _setPanelVisible(String id, bool visible) {
    final next = switch (id) {
      'media' => _layout.copyWith(showMediaBin: visible),
      'presets' => _layout.copyWith(showPresets: visible),
      'preview' => _layout.copyWith(showPreview: visible),
      'audioMeter' => _layout.copyWith(showAudioMeter: visible),
      'silence' => _layout.copyWith(showSilence: visible),
      'toolbar' => _layout.copyWith(showToolbar: visible),
      'inspector' => _layout.copyWith(showInspector: visible),
      _ => _layout,
    };
    _updateLayout(next);
  }

  DockNode _materializeDockTreeFromLegacy() {
    final upperIds = _layout.panelOrder.isEmpty
        ? const ['preview']
        : _layout.panelOrder;
    final upperTotalW = upperIds.fold<double>(
      0.0,
      (sum, id) => sum + (id == 'preview' ? 420.0 : _storedPanelWidth(id)),
    );
    final upperRow = DockSplitNode(
      axis: Axis.horizontal,
      weights: [
        for (final id in upperIds)
          ((id == 'preview' ? 420.0 : _storedPanelWidth(id)) /
              math.max(1.0, upperTotalW)),
      ],
      children: [
        for (final id in upperIds)
          DockTabsNode(id: 'slot_$id', panelIds: [id]),
      ],
    );

    final tlChildren = <DockNode>[
      for (final id in _layout.timelineLeftIds)
        DockTabsNode(id: 'slot_$id', panelIds: [id]),
      const DockTabsNode(id: 'slot_timeline', panelIds: ['timeline']),
      for (final id in _layout.timelineRightIds)
        DockTabsNode(id: 'slot_$id', panelIds: [id]),
    ];
    final timelineSection = tlChildren.length == 1
        ? tlChildren.first
        : DockSplitNode(
            axis: Axis.horizontal,
            weights: [
              for (final id in _layout.timelineLeftIds)
                id == 'toolbar' ? 0.06 : 0.16,
              math.max(
                0.4,
                1.0 -
                    ([
                      ..._layout.timelineLeftIds,
                      ..._layout.timelineRightIds,
                    ].fold<double>(
                      0.0,
                      (s, id) => s + (id == 'toolbar' ? 0.06 : 0.16),
                    )),
              ),
              for (final id in _layout.timelineRightIds)
                id == 'toolbar' ? 0.06 : 0.16,
            ],
            children: tlChildren,
          );

    return DockSplitNode(
      axis: Axis.vertical,
      weights: _layout.timelineOnTop ? const [0.42, 0.58] : const [0.58, 0.42],
      children: _layout.timelineOnTop
          ? [timelineSection, upperRow]
          : [upperRow, timelineSection],
    );
  }

  DockNode? _pruneHiddenDockNode(DockNode node) {
    switch (node) {
      case DockTabsNode():
        final visible = [
          for (final id in node.panelIds)
            if (_isPanelVisible(id)) id,
        ];
        if (visible.isEmpty) return null;
        return DockTabsNode(
          id: node.id,
          panelIds: visible,
          activeIndex: node.activeIndex.clamp(0, visible.length - 1),
        );
      case DockSplitNode():
        final nextChildren = <DockNode>[];
        final nextWeights = <double>[];
        for (var i = 0; i < node.children.length; i++) {
          final pruned = _pruneHiddenDockNode(node.children[i]);
          if (pruned != null) {
            nextChildren.add(pruned);
            nextWeights.add(i < node.weights.length ? node.weights[i] : 1.0);
          }
        }
        if (nextChildren.isEmpty) return null;
        if (nextChildren.length == 1) return nextChildren.first;
        final sum = nextWeights.fold<double>(0.0, (a, b) => a + b);
        return DockSplitNode(
          axis: node.axis,
          children: nextChildren,
          weights: [
            for (final w in nextWeights) w / math.max(0.0001, sum),
          ],
        );
    }
  }

  void _onDockPanelToSlot(
    String draggedId,
    String targetTabsNodeId,
    DockDropZone zone,
  ) {
    final base = _layout.dockTree ?? _materializeDockTreeFromLegacy();
    final nextTree = base.dockPanel(
      draggedId: draggedId,
      targetTabsNodeId: targetTabsNodeId,
      zone: zone,
    );
    _updateLayout(_layout.copyWith(dockTree: nextTree));
  }

  Widget _buildDockLeafContent(
    String id, {
    required double width,
    required double height,
    required Map<String, int> usageCounts,
    required Clip? selectedUnlockedVideoClip,
  }) {
    if (id == 'timeline') {
      return TimelinePanel(
        controller: _controller,
        shortcuts: _shortcuts,
        onAutoSilencePressed: _runAutoSilence,
        onExportXmlPressed: _exportXml,
        headerWrapper: (header) => MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: Draggable<String>(
            data: 'timeline',
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: Material(
              color: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: EditorTheme.bgElevated.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: EditorTheme.accentBlue),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.view_timeline_outlined, size: 13, color: EditorTheme.accentBlue),
                    SizedBox(width: 6),
                    Text(
                      'Timeline',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            child: header,
          ),
        ),
      );
    }

    return switch (id) {
      'media' => MediaBinPanel(
          width: width,
          assets: _controller.project.assets,
          filmstrips: _controller.filmstrips,
          timebase: _controller.sequence.timebase,
          isImporting: _isImporting,
          pendingImports: _pendingImports,
          usageCounts: usageCounts,
          onImportPressed: _importMedia,
          onDropFiles: _importMediaPaths,
          onCancelImport: _cancelPendingImport,
          proxyProgressByAssetId: _activeProxyByAssetId.map((k, v) => MapEntry(k, v.progress)),
          onCancelAssetProxy: _cancelAssetProxy,
          onGenerateProxy: _openGenerateProxyDialog,
          onAddAssetToTimeline: (asset) => _controller.addAssetToTimeline(
            asset,
            startFrame: _controller.playheadFrame,
          ),
          onPreviewAsset: _openSourcePreview,
          onRemoveAsset: (asset) => _controller.removeAsset(asset.id),
          onRelocateAsset: _relocateAsset,
          onRemoveUnusedAssets: () {
            final removed = _controller.removeUnusedAssets();
            if (removed > 0) {
              _showMessage(
                '$removed ${removed == 1 ? 'mídia não usada removida' : 'mídias não usadas removidas'}.',
              );
            }
          },
          onClose: () => _setPanelVisible('media', false),
        ),
      'presets' => PresetsPanel(
          width: width,
          presets: _controller.presets,
          canApplyToSelection: selectedUnlockedVideoClip != null,
          onApplyPreset: selectedUnlockedVideoClip != null
              ? (preset) => _controller.applyTransformPreset(selectedUnlockedVideoClip.id, preset)
              : null,
          onSaveFromSelection: selectedUnlockedVideoClip != null
              ? () => _openSavePresetDialogForClip(selectedUnlockedVideoClip)
              : null,
          onRemovePreset: (preset) => _controller.removeTransformPreset(preset.id),
          onClose: () => _setPanelVisible('presets', false),
        ),
      'preview' => PreviewPanel(
          controller: _controller,
          onClose: () => _setPanelVisible('preview', false),
        ),
      'audioMeter' => AudioMeterPanel(
          controller: _controller,
          onClose: () => _setPanelVisible('audioMeter', false),
        ),
      'silence' => SilencePanel(
          controller: _controller,
          isProcessing: _isProcessing,
          initialSettings: _lastSilenceSettings,
          onApply: _applySilenceSettings,
          onClose: () => _setPanelVisible('silence', false),
        ),
      'toolbar' => ToolbarPanel(
          controller: _controller,
          onAddMarker: _openAddMarkerDialogAtPlayhead,
          onClose: () => _setPanelVisible('toolbar', false),
        ),
      'inspector' => InspectorPanel(
          controller: _controller,
          width: width,
          onClose: () => _setPanelVisible('inspector', false),
        ),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _buildDockNode(
    DockNode node,
    List<int> path, {
    required Map<String, int> usageCounts,
    required Clip? selectedUnlockedVideoClip,
  }) {
    switch (node) {
      case DockTabsNode():
        return LayoutBuilder(
          builder: (context, constraints) {
            final activeId = node.activePanelId;
            final leaf = PanelDragScope(
              panelId: activeId,
              child: _buildDockLeafContent(
                activeId,
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                usageCounts: usageCounts,
                selectedUnlockedVideoClip: selectedUnlockedVideoClip,
              ),
            );
            final content = node.panelIds.length <= 1
                ? leaf
                : Column(
                    children: [
                      DockTabBar(
                        panelIds: node.panelIds,
                        activeIndex: node.activeIndex.clamp(0, node.panelIds.length - 1),
                        labelBuilder: _panelLabel,
                        iconBuilder: _panelIcon,
                        onSelectTab: (idx) {
                          final base = _layout.dockTree!;
                          _updateLayout(
                            _layout.copyWith(dockTree: base.setActiveTab(node.id, idx)),
                          );
                        },
                        onCloseTab: (panelId) => _setPanelVisible(panelId, false),
                      ),
                      Expanded(child: leaf),
                    ],
                  );
            return DockTargetSlot(
              tabsNodeId: node.id,
              panelIds: node.panelIds,
              onDock: (draggedId, zone) =>
                  _onDockPanelToSlot(draggedId, node.id, zone),
              child: content,
            );
          },
        );

      case DockSplitNode():
        return LayoutBuilder(
          builder: (context, constraints) {
            final isHorizontal = node.axis == Axis.horizontal;
            final totalMain = isHorizontal
                ? constraints.maxWidth
                : constraints.maxHeight;
            final splitterBudget =
                node.children.length > 1 ? (node.children.length - 1) * 5.0 : 0.0;
            final usable = math.max(0.0, totalMain - splitterBudget);

            final rawWeights = [
              for (var i = 0; i < node.children.length; i++)
                i < node.weights.length ? node.weights[i] : 1.0,
            ];
            final sumW = math.max(0.0001, rawWeights.fold<double>(0.0, (a, b) => a + b));
            final normWeights = [
              for (final w in rawWeights) w / sumW,
            ];
            final extents = [
              for (final w in normWeights) usable * w,
            ];

            final items = <Widget>[];
            for (var i = 0; i < node.children.length; i++) {
              if (i > 0) {
                final leftIdx = i - 1;
                items.add(
                  MouseRegion(
                    cursor: isHorizontal
                        ? SystemMouseCursors.resizeLeftRight
                        : SystemMouseCursors.resizeUpDown,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragUpdate: isHorizontal
                          ? (d) {
                              if (usable <= 0) return;
                              final liveRoot = _pruneHiddenDockNode(_layout.dockTree!) ??
                                  _layout.dockTree!;
                              var cursor = liveRoot;
                              for (final p in path) {
                                if (cursor is DockSplitNode &&
                                    p >= 0 &&
                                    p < cursor.children.length) {
                                  cursor = cursor.children[p];
                                }
                              }
                              final liveWeights = cursor is DockSplitNode
                                  ? cursor.weights
                                  : normWeights;
                              final liveSum = math.max(
                                0.0001,
                                liveWeights.fold<double>(0.0, (a, b) => a + b),
                              );
                              final nextW = [
                                for (final w in liveWeights) w / liveSum,
                              ];
                              if (leftIdx < 0 || i >= nextW.length) return;
                              final dw = d.delta.dx / usable;
                              final pairSum = nextW[leftIdx] + nextW[i];
                              final minW = math.min(0.03, pairSum * 0.25);
                              nextW[leftIdx] =
                                  (nextW[leftIdx] + dw).clamp(minW, pairSum - minW);
                              nextW[i] = pairSum - nextW[leftIdx];
                              _updateLayout(
                                _layout.copyWith(
                                  dockTree: liveRoot.updateSplitWeights(path, nextW),
                                ),
                                persist: false,
                              );
                            }
                          : null,
                      onHorizontalDragEnd: isHorizontal
                          ? (_) => PreferencesService.saveLayout(_layout)
                          : null,
                      onVerticalDragUpdate: !isHorizontal
                          ? (d) {
                              if (usable <= 0) return;
                              final liveRoot = _pruneHiddenDockNode(_layout.dockTree!) ??
                                  _layout.dockTree!;
                              var cursor = liveRoot;
                              for (final p in path) {
                                if (cursor is DockSplitNode &&
                                    p >= 0 &&
                                    p < cursor.children.length) {
                                  cursor = cursor.children[p];
                                }
                              }
                              final liveWeights = cursor is DockSplitNode
                                  ? cursor.weights
                                  : normWeights;
                              final liveSum = math.max(
                                0.0001,
                                liveWeights.fold<double>(0.0, (a, b) => a + b),
                              );
                              final nextW = [
                                for (final w in liveWeights) w / liveSum,
                              ];
                              if (leftIdx < 0 || i >= nextW.length) return;
                              final dw = d.delta.dy / usable;
                              final pairSum = nextW[leftIdx] + nextW[i];
                              final minW = math.min(0.04, pairSum * 0.25);
                              nextW[leftIdx] =
                                  (nextW[leftIdx] + dw).clamp(minW, pairSum - minW);
                              nextW[i] = pairSum - nextW[leftIdx];
                              _updateLayout(
                                _layout.copyWith(
                                  dockTree: liveRoot.updateSplitWeights(path, nextW),
                                ),
                                persist: false,
                              );
                            }
                          : null,
                      onVerticalDragEnd: !isHorizontal
                          ? (_) => PreferencesService.saveLayout(_layout)
                          : null,
                      child: Container(
                        width: isHorizontal ? 5.0 : double.infinity,
                        height: isHorizontal ? double.infinity : 5.0,
                        color: EditorTheme.bgDark,
                        child: Center(
                          child: Container(
                            width: isHorizontal ? 1.0 : double.infinity,
                            height: isHorizontal ? double.infinity : 1.0,
                            color: EditorTheme.border,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              final childWidget = _buildDockNode(
                node.children[i],
                [...path, i],
                usageCounts: usageCounts,
                selectedUnlockedVideoClip: selectedUnlockedVideoClip,
              );
              items.add(
                SizedBox(
                  width: isHorizontal ? extents[i] : constraints.maxWidth,
                  height: isHorizontal ? constraints.maxHeight : extents[i],
                  child: childWidget,
                ),
              );
            }

            return isHorizontal
                ? Row(children: items)
                : Column(children: items);
          },
        );
    }
  }

  Widget _buildModularBody() {
    final usageCounts = _computeUsageCounts();
    final selectedUnlockedVideoClip = _findSelectedUnlockedVideoClip();

    if (_layout.dockTree != null) {
      var tree = _layout.dockTree!;
      for (final id in LayoutConfig.canonicalPanelOrder) {
        if (_isPanelVisible(id) && !tree.collectPanelIds().contains(id)) {
          tree = tree.ensurePanel(id);
        }
      }
      final pruned = _pruneHiddenDockNode(tree) ??
          const DockTabsNode(id: 'slot_timeline', panelIds: ['timeline']);
      return Column(
        children: [
          Expanded(
            child: _buildDockNode(
              pruned,
              const [],
              usageCounts: usageCounts,
              selectedUnlockedVideoClip: selectedUnlockedVideoClip,
            ),
          ),
          _buildStatusBar(),
        ],
      );
    }

    final visibleIds = [
      for (final id in _layout.panelOrder)
        if (_isPanelVisible(id)) id,
    ];

    final topWorkspace = Expanded(
      child: visibleIds.isEmpty
          ? const Center(
              child: Text(
                'Todos os painéis superiores estão ocultos. Use o menu "Layout" para reexibir.',
                style: TextStyle(color: EditorTheme.textMuted, fontSize: 12),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                final splitterBudget = visibleIds.length > 1 ? (visibleIds.length - 1) * 5.0 : 0.0;
                final availableWidth = math.max(0.0, constraints.maxWidth - splitterBudget);
                final expandedId = visibleIds.length == 1
                    ? visibleIds.first
                    : (_layout.showPreview ? 'preview' : visibleIds.last);
                final fixedIds = [
                  for (final id in visibleIds)
                    if (id != expandedId) id,
                ];
                final minExpanded = visibleIds.length == 1
                    ? 0.0
                    : (expandedId == 'preview' ? 240.0 : 180.0);
                final maxFixedBudget = math.max(0.0, availableWidth - minExpanded);
                final sumFixed = fixedIds.fold<double>(
                  0.0,
                  (sum, id) => sum + _storedPanelWidth(id),
                );
                final scale = (sumFixed > 0 && sumFixed > maxFixedBudget)
                    ? (maxFixedBudget / sumFixed)
                    : 1.0;

                final rowChildren = <Widget>[];
                for (var i = 0; i < visibleIds.length; i++) {
                  final id = visibleIds[i];
                  if (i > 0) {
                    final prevId = visibleIds[i - 1];
                    rowChildren.add(
                      MouseRegion(
                        cursor: SystemMouseCursors.resizeLeftRight,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragUpdate: (d) {
                            final dx = d.delta.dx / math.max(0.1, scale);
                            final expandedIdx = visibleIds.indexOf(expandedId);
                            var next = _layout;
                            if (id == expandedId) {
                              next = _applyPanelWidthDelta(next, prevId, dx);
                            } else if (prevId == expandedId) {
                              next = _applyPanelWidthDelta(next, id, -dx);
                            } else if (expandedIdx >= 0 && i > expandedIdx) {
                              next = _applyPanelWidthDelta(next, prevId, dx);
                              next = _applyPanelWidthDelta(next, id, -dx);
                            } else if (_layout.showPreview) {
                              next = _applyPanelWidthDelta(next, prevId, dx);
                            } else {
                              next = _applyPanelWidthDelta(next, prevId, dx);
                              next = _applyPanelWidthDelta(next, id, -dx);
                            }
                            _updateLayout(next, persist: false);
                          },
                          onHorizontalDragEnd: (_) => PreferencesService.saveLayout(_layout),
                          child: Container(
                            width: 5.0,
                            color: EditorTheme.bgDark,
                            child: Center(
                              child: Container(width: 1, color: EditorTheme.border),
                            ),
                          ),
                        ),
                      ),
                    );
                  }

                  final isExpanded = id == expandedId;
                  final panelWidth = isExpanded ? availableWidth : (_storedPanelWidth(id) * scale);
                  final panel = _buildUpperPanel(
                    id,
                    width: panelWidth,
                    usageCounts: usageCounts,
                    selectedUnlockedVideoClip: selectedUnlockedVideoClip,
                  );
                  rowChildren.add(isExpanded ? Expanded(child: panel) : panel);
                }
                return Row(children: rowChildren);
              },
            ),
    );

    final splitterH = MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) {
          final delta = _layout.timelineOnTop ? d.delta.dy : -d.delta.dy;
          _updateLayout(
            _layout.copyWith(timelineHeight: (_layout.timelineHeight + delta).clamp(200.0, 560.0)),
            persist: false,
          );
        },
        onVerticalDragEnd: (_) => PreferencesService.saveLayout(_layout),
        child: Container(
          height: 5,
          color: EditorTheme.bgDark,
          child: Center(
            child: Container(height: 1, color: EditorTheme.border),
          ),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, bodyConstraints) {
        final maxTimelineHeight = math.max(160.0, bodyConstraints.maxHeight - 160.0);
        final effectiveTimelineHeight = math.min(_layout.timelineHeight, maxTimelineHeight);

        final timelinePanel = TimelinePanel(
          height: effectiveTimelineHeight,
          controller: _controller,
          shortcuts: _shortcuts,
          onAutoSilencePressed: _runAutoSilence,
          onExportXmlPressed: _exportXml,
          headerWrapper: (header) => MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: Draggable<String>(
              data: 'timeline',
              dragAnchorStrategy: pointerDragAnchorStrategy,
              feedback: Material(
                color: Colors.transparent,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: EditorTheme.bgElevated.withValues(alpha: 0.94),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: EditorTheme.accentBlue),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.view_timeline_outlined, size: 13, color: EditorTheme.accentBlue),
                      SizedBox(width: 6),
                      Text(
                        'Timeline',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: EditorTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              child: header,
            ),
          ),
        );

        final visibleLeftIds = [
          for (final id in _layout.timelineLeftIds)
            if (_isPanelVisible(id)) id,
        ];
        final visibleRightIds = [
          for (final id in _layout.timelineRightIds)
            if (_isPanelVisible(id)) id,
        ];

        final timelineRow = SizedBox(
          height: effectiveTimelineHeight,
          child: Row(
            children: [
              for (final id in visibleLeftIds) ...[
                DockTargetSlot(
                  tabsNodeId: 'slot_$id',
                  panelIds: [id],
                  onDock: (draggedId, zone) =>
                      _onDockPanelToSlot(draggedId, 'slot_$id', zone),
                  child: _buildTimelineSideModule(id, height: effectiveTimelineHeight),
                ),
                MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (d) {
                      _updateLayout(_applyPanelWidthDelta(_layout, id, d.delta.dx));
                    },
                    child: Container(
                      width: 4,
                      height: effectiveTimelineHeight,
                      color: EditorTheme.bgDark,
                    ),
                  ),
                ),
              ],
              Expanded(
                child: DockTargetSlot(
                  tabsNodeId: 'slot_timeline',
                  panelIds: const ['timeline'],
                  onDock: (draggedId, zone) =>
                      _onDockPanelToSlot(draggedId, 'slot_timeline', zone),
                  child: timelinePanel,
                ),
              ),
              for (final id in visibleRightIds) ...[
                MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragUpdate: (d) {
                      _updateLayout(_applyPanelWidthDelta(_layout, id, -d.delta.dx));
                    },
                    child: Container(
                      width: 4,
                      height: effectiveTimelineHeight,
                      color: EditorTheme.bgDark,
                    ),
                  ),
                ),
                DockTargetSlot(
                  tabsNodeId: 'slot_$id',
                  panelIds: [id],
                  onDock: (draggedId, zone) =>
                      _onDockPanelToSlot(draggedId, 'slot_$id', zone),
                  child: _buildTimelineSideModule(id, height: effectiveTimelineHeight),
                ),
              ],
            ],
          ),
        );

        return Column(
          children: [
            ...(_layout.timelineOnTop
                ? [timelineRow, splitterH, topWorkspace]
                : [topWorkspace, splitterH, timelineRow]),
            _buildStatusBar(),
          ],
        );
      },
    );
  }
}
