import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme.dart';
import '../../core/timecode.dart';
import '../../models/project_models.dart';
import '../../state/timeline_controller.dart';
import '../widgets/panel_header.dart';

class _TrackPlayerSlot {
  _TrackPlayerSlot() {
    player = Player();
    videoController = VideoController(player);
  }

  late final Player player;
  late final VideoController videoController;
  String? loadedPath;
  String? activeClipId;

  Future<void> dispose() async {
    await player.dispose();
  }
}

class _AudioPlayerSlot {
  _AudioPlayerSlot() : player = Player();

  final Player player;
  String? loadedPath;
  String? activeClipId;
  int? loadedAudioStreamIndex;

  Future<void> dispose() async {
    await player.dispose();
  }
}

class PreviewPanel extends StatefulWidget {
  const PreviewPanel({
    super.key,
    required this.controller,
    this.enableNativePlayer = true,
    this.headerWrapper,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final TimelineController controller;
  final bool enableNativePlayer;
  final Widget Function(Widget header)? headerWrapper;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  State<PreviewPanel> createState() => _PreviewPanelState();
}

class _PreviewPanelState extends State<PreviewPanel> {
  final Map<String, _TrackPlayerSlot> _trackPlayers = {};
  final Map<String, _AudioPlayerSlot> _audioPlayers = {};
  Timer? _playbackTimer;
  DateTime? _lastTick;
  double _frameAccumulator = 0.0;
  bool _syncInFlight = false;
  bool _syncPending = false;
  bool _forceSeekOnNextSync = false;
  bool _showGuides = false;
  String? _directEditClipId;
  double _directDragX = 0.0;
  double _directDragY = 0.0;
  String _lastActiveLayerSig = '';
  int _lastManualSeekSerial = 0;

  @override
  void initState() {
    super.initState();
    _lastManualSeekSerial = widget.controller.manualSeekSerial;
    widget.controller.addListener(_onControllerChanged);
    widget.controller.playheadNotifier.addListener(_onPlayheadChanged);
  }

  @override
  void didUpdateWidget(covariant PreviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.playheadNotifier.removeListener(_onPlayheadChanged);
      widget.controller.addListener(_onControllerChanged);
      widget.controller.playheadNotifier.addListener(_onPlayheadChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.playheadNotifier.removeListener(_onPlayheadChanged);
    _playbackTimer?.cancel();
    for (final slot in _trackPlayers.values) {
      slot.dispose();
    }
    _trackPlayers.clear();
    for (final slot in _audioPlayers.values) {
      slot.dispose();
    }
    _audioPlayers.clear();
    super.dispose();
  }

  void _onControllerChanged() {
    _syncPlaybackTimer();
    if (widget.enableNativePlayer) {
      _scheduleSync();
    }
  }

  void _onPlayheadChanged() {
    if (!widget.enableNativePlayer) return;
    final ctrl = widget.controller;
    if (ctrl.manualSeekSerial != _lastManualSeekSerial) {
      _lastManualSeekSerial = ctrl.manualSeekSerial;
      _forceSeekOnNextSync = true;
      _scheduleSync();
      return;
    }
    if (!ctrl.isPlaying || ctrl.playbackSpeed < 0) {
      _scheduleSync();
      return;
    }
    final sig = _activeLayersAtPlayhead().map((l) => '${l.playerKey}:${l.clip.id}').join('|');
    if (sig != _lastActiveLayerSig) {
      _lastActiveLayerSig = sig;
      _scheduleSync();
    }
  }

  void _scheduleSync() {
    if (_syncInFlight) {
      _syncPending = true;
      return;
    }
    _runCoalescedSync();
  }

  Future<void> _runCoalescedSync() async {
    _syncInFlight = true;
    try {
      do {
        _syncPending = false;
        await _syncTrackPlayers();
      } while (_syncPending && mounted);
    } finally {
      _syncInFlight = false;
    }
  }

  void _syncPlaybackTimer() {
    final ctrl = widget.controller;
    if (ctrl.isPlaying && _playbackTimer == null) {
      _lastTick = DateTime.now();
      _frameAccumulator = 0.0;
      _playbackTimer = Timer.periodic(const Duration(milliseconds: 16), (_) => _onTick());
    } else if (!ctrl.isPlaying && _playbackTimer != null) {
      _playbackTimer?.cancel();
      _playbackTimer = null;
      _lastTick = null;
    }
  }

  void _onTick() {
    final ctrl = widget.controller;
    if (!ctrl.isPlaying) return;

    final now = DateTime.now();
    final dtSec = now.difference(_lastTick ?? now).inMicroseconds / 1e6;
    _lastTick = now;

    final fps = TimecodeMath.effectiveFps(ctrl.sequence.timebase, ntsc: ctrl.sequence.ntsc);
    _frameAccumulator += dtSec * fps * ctrl.playbackSpeed;

    final deltaFrames = _frameAccumulator.truncate();
    if (deltaFrames == 0) return;
    _frameAccumulator -= deltaFrames;

    final nextFrame = ctrl.playheadFrame + deltaFrames;
    final maxFrame = ctrl.sequence.durationFrames;
    final hasValidRange = ctrl.rangeInFrame != null &&
        ctrl.rangeOutFrame != null &&
        ctrl.rangeOutFrame! > ctrl.rangeInFrame!;

    if (ctrl.loopEnabled) {
      int? wrappedFrame;
      if (hasValidRange) {
        final rIn = ctrl.rangeInFrame!;
        final rOut = ctrl.rangeOutFrame!;
        if (ctrl.playbackSpeed > 0 && nextFrame >= rOut) {
          wrappedFrame = rIn;
        } else if (ctrl.playbackSpeed < 0 && nextFrame < rIn) {
          wrappedFrame = rOut - 1;
        }
      } else if (maxFrame > 0) {
        if (ctrl.playbackSpeed > 0 && nextFrame >= maxFrame) {
          wrappedFrame = 0;
        } else if (ctrl.playbackSpeed < 0 && nextFrame <= 0) {
          wrappedFrame = maxFrame - 1;
        }
      }
      if (wrappedFrame != null) {
        _frameAccumulator = 0.0;
        _forceSeekOnNextSync = true;
        ctrl.setPlayhead(wrappedFrame, fromPlaybackTicker: true);
        if (widget.enableNativePlayer) {
          _scheduleSync();
        }
        return;
      }
    } else {
      if (nextFrame <= 0 && ctrl.playbackSpeed < 0) {
        ctrl.setPlayhead(0, fromPlaybackTicker: true);
        ctrl.setPlaying(false, speed: 1.0);
        return;
      }
      if (maxFrame > 0 && nextFrame >= maxFrame && ctrl.playbackSpeed > 0) {
        ctrl.setPlayhead(maxFrame, fromPlaybackTicker: true);
        ctrl.setPlaying(false, speed: 1.0);
        return;
      }
    }
    ctrl.setPlayhead(nextFrame, notifyTimeline: false, fromPlaybackTicker: true);
  }

  List<({String playerKey, Track track, Clip clip, Clip? outerClip, MediaAsset asset, int sourceFrame})> _activeLayersAtPlayhead() {
    final ctrl = widget.controller;
    final seq = ctrl.sequence;
    final frame = ctrl.playheadFrame;
    final assetsById = {for (final a in ctrl.project.assets) a.id: a};
    final compsById = {for (final c in ctrl.project.compositions) c.id: c};
    final active = <({String playerKey, Track track, Clip clip, Clip? outerClip, MediaAsset asset, int sourceFrame})>[];
    final anyVideoSolo = seq.videoTracks.any((t) => t.solo);

    for (final track in seq.videoTracks) {
      if (track.muted || (anyVideoSolo && !track.solo)) continue;
      for (final clip in track.clips) {
        if (clip.disabled) continue;
        if (frame >= clip.startFrame && frame < clip.endFrame) {
          final asset = assetsById[clip.assetId];
          if (asset == null) continue;
          final localFrame = clip.inFrame + (frame - clip.startFrame);
          if (asset.type == MediaType.composition && asset.compositionId != null) {
            final comp = compsById[asset.compositionId];
            if (comp == null) continue;
            final camTracks = (clip.isMulticam && clip.activeCameraTrackIndex != null)
                ? [
                    if (clip.activeCameraTrackIndex! >= 0 &&
                        clip.activeCameraTrackIndex! < comp.videoTracks.length)
                      comp.videoTracks[clip.activeCameraTrackIndex!],
                  ]
                : comp.videoTracks;
            for (final ct in camTracks) {
              if (ct.muted) continue;
              for (final cc in ct.clips) {
                if (cc.disabled) continue;
                if (localFrame >= cc.startFrame && localFrame < cc.endFrame) {
                  final innerAsset = assetsById[cc.assetId];
                  if (innerAsset != null) {
                    active.add((
                      playerKey: '${track.id}:${comp.id}:${ct.id}',
                      track: track,
                      clip: cc,
                      outerClip: clip,
                      asset: innerAsset,
                      sourceFrame: cc.inFrame + (localFrame - cc.startFrame),
                    ));
                  }
                }
              }
            }
          } else {
            active.add((
              playerKey: track.id,
              track: track,
              clip: clip,
              outerClip: null,
              asset: asset,
              sourceFrame: localFrame,
            ));
          }
        }
      }
    }
    return active;
  }

  Future<void> _syncTrackPlayers() async {
    final forceSeek = _forceSeekOnNextSync;
    _forceSeekOnNextSync = false;
    final ctrl = widget.controller;
    final seq = ctrl.sequence;
    final fps = TimecodeMath.effectiveFps(seq.timebase, ntsc: seq.ntsc);
    final activeLayers = _activeLayersAtPlayhead();
    final activeTrackIds = <String>{};
    final anyAudioSolo = seq.audioTracks.any((t) => t.solo);

    for (final layer in activeLayers) {
      if (layer.asset.type != MediaType.video) continue;
      activeTrackIds.add(layer.playerKey);

      final slot = _trackPlayers.putIfAbsent(layer.playerKey, _TrackPlayerSlot.new);
      final mediaPath = (layer.asset.proxyPath != null && File(layer.asset.proxyPath!).existsSync())
          ? layer.asset.proxyPath!
          : layer.asset.filePath;

      if (slot.loadedPath != mediaPath) {
        slot.loadedPath = mediaPath;
        await slot.player.open(Media(mediaPath), play: false);
      }

      final targetPos = Duration(milliseconds: ((layer.sourceFrame / fps) * 1000).round());

      if (forceSeek || slot.activeClipId != layer.clip.id || !ctrl.isPlaying || ctrl.playbackSpeed < 0) {
        slot.activeClipId = layer.clip.id;
        await slot.player.seek(targetPos);
      }

      // Faixas de vídeo nunca reproduzem áudio embutido; todo o áudio vem das faixas A1..An
      await slot.player.setVolume(0.0);

      if (ctrl.isPlaying && ctrl.playbackSpeed > 0) {
        await slot.player.setRate(ctrl.playbackSpeed);
        await slot.player.play();
      } else {
        await slot.player.pause();
      }
    }

    for (final entry in _trackPlayers.entries) {
      if (!activeTrackIds.contains(entry.key)) {
        await entry.value.player.pause();
      }
    }

    // Todas as faixas de áudio da timeline (inclusive vinculadas a vídeo)
    final activeAudioTrackIds = <String>{};
    final assetsById = {for (final a in ctrl.project.assets) a.id: a};
    for (final track in seq.audioTracks) {
      if (track.muted || (anyAudioSolo && !track.solo)) continue;
      Clip? activeClip;
      for (final c in track.clips) {
        if (!c.disabled && ctrl.playheadFrame >= c.startFrame && ctrl.playheadFrame < c.endFrame) {
          activeClip = c;
          break;
        }
      }
      if (activeClip == null) continue;
      final asset = assetsById[activeClip.assetId];
      if (asset == null) continue;

      activeAudioTrackIds.add(track.id);
      final slot = _audioPlayers.putIfAbsent(track.id, _AudioPlayerSlot.new);
      if (slot.loadedPath != asset.filePath) {
        slot.loadedPath = asset.filePath;
        slot.loadedAudioStreamIndex = null;
        await slot.player.open(Media(asset.filePath), play: false);
      }

      if (slot.loadedAudioStreamIndex != activeClip.audioStreamIndex) {
        final realTracks = slot.player.state.tracks.audio
            .where((t) => t.id != 'auto' && t.id != 'no')
            .toList();
        if (realTracks.isNotEmpty) {
          final targetIdx = activeClip.audioStreamIndex.clamp(0, realTracks.length - 1);
          await slot.player.setAudioTrack(realTracks[targetIdx]);
          slot.loadedAudioStreamIndex = activeClip.audioStreamIndex;
        }
      }

      final sourceFrame = activeClip.inFrame + (ctrl.playheadFrame - activeClip.startFrame);
      final targetPos = Duration(milliseconds: ((sourceFrame / fps) * 1000).round());
      if (forceSeek || slot.activeClipId != activeClip.id || !ctrl.isPlaying || ctrl.playbackSpeed < 0) {
        slot.activeClipId = activeClip.id;
        await slot.player.seek(targetPos);
      }

      final totalDb = track.volumeDb + activeClip.volumeDb;
      final linearVol = ctrl.playbackSpeed < 0 ? 0.0 : math.pow(10.0, totalDb / 20.0).toDouble();
      await slot.player.setVolume((linearVol * 100.0).clamp(0.0, 200.0));

      if (ctrl.isPlaying && ctrl.playbackSpeed > 0) {
        await slot.player.setRate(ctrl.playbackSpeed);
        await slot.player.play();
      } else {
        await slot.player.pause();
      }
    }

    for (final entry in _audioPlayers.entries) {
      if (!activeAudioTrackIds.contains(entry.key)) {
        await entry.value.player.pause();
      }
    }
  }

  Widget _buildTransformedLayer(
    ({String playerKey, Track track, Clip clip, Clip? outerClip, MediaAsset asset, int sourceFrame}) layer,
    double sx,
    double sy, {
    bool isDirectEditing = false,
  }) {
    final tClip = layer.outerClip ?? layer.clip;
    Widget child;
    if (layer.asset.type == MediaType.image && File(layer.asset.filePath).existsSync()) {
      child = Image.file(File(layer.asset.filePath), fit: BoxFit.contain);
    } else if (layer.asset.type == MediaType.video &&
        widget.enableNativePlayer &&
        _trackPlayers.containsKey(layer.playerKey)) {
      child = Video(
        controller: _trackPlayers[layer.playerKey]!.videoController,
        controls: NoVideoControls,
        fill: Colors.transparent,
      );
    } else {
      child = Center(
        child: Text(
          '${layer.track.name}: ${layer.asset.filePath.split(RegExp(r'[\\/]')).last}',
          style: const TextStyle(fontSize: 12, color: EditorTheme.textSecondary),
        ),
      );
    }

    if (isDirectEditing) {
      child = Container(
        decoration: BoxDecoration(
          border: Border.all(color: EditorTheme.selection, width: 2),
        ),
        child: child,
      );
    }

    return Transform.translate(
      offset: Offset(tClip.posX * sx, tClip.posY * sy),
      child: Transform.rotate(
        angle: tClip.rotationDeg * math.pi / 180.0,
        child: Transform.scale(
          scale: tClip.scale,
          child: child,
        ),
      ),
    );
  }

  Widget _buildGuidesOverlay() {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: Container(width: 1, color: Colors.white30)),
          Center(child: Container(height: 1, color: Colors.white30)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white24, width: 1),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final seq = ctrl.sequence;

    return ValueListenableBuilder<int>(
      valueListenable: ctrl.playheadNotifier,
      builder: (context, playheadFrame, _) {
        final layers = _activeLayersAtPlayhead();
        final timecode = TimecodeMath.framesToTimecode(playheadFrame, seq.timebase);
        final hasValidRange = ctrl.rangeInFrame != null &&
            ctrl.rangeOutFrame != null &&
            ctrl.rangeOutFrame! > ctrl.rangeInFrame!;
        final ioDurationTc = hasValidRange
            ? TimecodeMath.framesToTimecode(
                ctrl.rangeOutFrame! - ctrl.rangeInFrame!,
                seq.timebase,
              )
            : null;
        final speedActive = ctrl.isPlaying || ctrl.playbackSpeed != 1.0;
        final fpsLabel = seq.ntsc
            ? (seq.timebase * 1000 / 1001).toStringAsFixed(2)
            : '${seq.timebase}';

        final header = PanelHeader(
          title: 'Monitor',
          icon: Icons.monitor_outlined,
          trailing: Tooltip(
            message: 'Alterar resolução da sequência',
            child: InkWell(
              onTap: () => _showResolutionDialog(context, seq),
              borderRadius: BorderRadius.circular(3),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${seq.width}x${seq.height} • $fpsLabel fps',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10,
                          fontFamily: 'monospace',
                          color: EditorTheme.accentBlue,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.edit_outlined,
                        size: 10,
                        color: EditorTheme.accentBlue,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          onMoveLeft: widget.onMoveLeft,
          onMoveRight: widget.onMoveRight,
          onClose: widget.onClose,
        );

        return Container(
      color: EditorTheme.bgVoid,
      child: Column(
        children: [
          widget.headerWrapper != null ? widget.headerWrapper!(header) : header,
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: seq.width / seq.height,
                child: Container(
                  margin: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: EditorTheme.playerStage,
                    border: Border.all(color: EditorTheme.border),
                  ),
                  child: layers.isEmpty
                      ? const Center(
                          child: Text(
                            'Sem mídia ativa no playhead',
                            style: TextStyle(color: EditorTheme.textMuted, fontSize: 11),
                          ),
                        )
                      : ClipRect(
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final sx = constraints.maxWidth / math.max(1, seq.width);
                              final sy = constraints.maxHeight / math.max(1, seq.height);
                              final editableLayers = [
                                for (final l in layers)
                                  if (!l.track.locked) l,
                              ];
                              final selectedLayer = editableLayers
                                  .where((l) => ctrl.selectedClipIds.contains((l.outerClip ?? l.clip).id))
                                  .lastOrNull;
                              final activeEditLayer = _directEditClipId == null
                                  ? null
                                  : editableLayers
                                      .where((l) => (l.outerClip ?? l.clip).id == _directEditClipId)
                                      .firstOrNull;
                              final activeEditClip = activeEditLayer == null
                                  ? null
                                  : (activeEditLayer.outerClip ?? activeEditLayer.clip);

                              return MouseRegion(
                                cursor: activeEditClip != null
                                    ? SystemMouseCursors.move
                                    : SystemMouseCursors.basic,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onDoubleTap: () {
                                    if (activeEditClip != null) {
                                      setState(() => _directEditClipId = null);
                                      return;
                                    }
                                    final targetLayer = selectedLayer ?? editableLayers.lastOrNull;
                                    if (targetLayer == null) return;
                                    final targetClip = targetLayer.outerClip ?? targetLayer.clip;
                                    ctrl.selectClip(targetClip.id, additive: false, includeLinked: true);
                                    setState(() => _directEditClipId = targetClip.id);
                                  },
                                  onPanStart: activeEditClip == null
                                      ? null
                                      : (_) {
                                          _directDragX = activeEditClip.posX;
                                          _directDragY = activeEditClip.posY;
                                          ctrl.beginUndoGroup();
                                        },
                                  onPanUpdate: activeEditClip == null
                                      ? null
                                      : (d) {
                                          _directDragX += d.delta.dx / math.max(0.01, sx);
                                          _directDragY += d.delta.dy / math.max(0.01, sy);
                                          ctrl.setClipTransform(
                                            activeEditClip.id,
                                            posX: _directDragX.roundToDouble(),
                                            posY: _directDragY.roundToDouble(),
                                          );
                                        },
                                  onPanEnd: activeEditClip == null
                                      ? null
                                      : (_) => ctrl.endUndoGroup(),
                                  onPanCancel: activeEditClip == null
                                      ? null
                                      : () => ctrl.endUndoGroup(),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      for (final layer in layers)
                                        _buildTransformedLayer(
                                          layer,
                                          sx,
                                          sy,
                                          isDirectEditing: activeEditClip != null &&
                                              (layer.outerClip ?? layer.clip).id == activeEditClip.id,
                                        ),
                                      if (_showGuides) _buildGuidesOverlay(),
                                      if (activeEditClip != null)
                                        Positioned(
                                          left: 8,
                                          top: 8,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: EditorTheme.bgVoid.withValues(alpha: 0.88),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: EditorTheme.selection),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                const Icon(
                                                  Icons.open_with,
                                                  size: 12,
                                                  color: EditorTheme.selection,
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  'H: ${activeEditClip.posX.round()}  V: ${activeEditClip.posY.round()} px • Duplo clique para sair',
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    fontFamily: 'monospace',
                                                    color: EditorTheme.textPrimary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                ),
              ),
            ),
          ),
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: const BoxDecoration(
              color: EditorTheme.bgPanel,
              border: Border(top: BorderSide(color: EditorTheme.border)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '$timecode / ${TimecodeMath.framesToTimecode(seq.durationFrames, seq.timebase)}',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: EditorTheme.accentBlue,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Ir para o Início (Home)',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.first_page, size: 18),
                            onPressed: ctrl.goToStart,
                          ),
                          IconButton(
                            tooltip: 'Retroceder (J)',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.fast_rewind, size: 18),
                            onPressed: () => ctrl.shuttle(forward: false),
                          ),
                          IconButton(
                            tooltip: '1 frame para trás',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.skip_previous, size: 18),
                            onPressed: () => ctrl.stepFrame(-1),
                          ),
                          IconButton(
                            tooltip: ctrl.isPlaying ? 'Pause (Espaço/K)' : 'Play (Espaço)',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            visualDensity: VisualDensity.compact,
                            icon: Icon(ctrl.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled),
                            iconSize: 26,
                            onPressed: () => ctrl.setPlaying(!ctrl.isPlaying, speed: 1.0),
                          ),
                          IconButton(
                            tooltip: '1 frame para frente',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.skip_next, size: 18),
                            onPressed: () => ctrl.stepFrame(1),
                          ),
                          IconButton(
                            tooltip: 'Acelerar (L)',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.fast_forward, size: 18),
                            onPressed: () => ctrl.shuttle(forward: true),
                          ),
                          IconButton(
                            tooltip: 'Ir para o Fim (End)',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.last_page, size: 18),
                            onPressed: ctrl.goToEnd,
                          ),
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: speedActive
                                  ? EditorTheme.accentBlue.withValues(alpha: 0.2)
                                  : EditorTheme.bgDark,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: speedActive
                                    ? EditorTheme.accentBlue.withValues(alpha: 0.7)
                                    : EditorTheme.border,
                              ),
                            ),
                            child: Text(
                              '${ctrl.playbackSpeed}x',
                              style: TextStyle(
                                fontSize: 10,
                                fontFamily: 'monospace',
                                fontWeight: speedActive ? FontWeight.w600 : FontWeight.normal,
                                color: speedActive ? EditorTheme.accentBlue : EditorTheme.textSecondary,
                              ),
                            ),
                          ),
                          if (ioDurationTc != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: EditorTheme.accentAmber.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: EditorTheme.accentAmber.withValues(alpha: 0.55)),
                              ),
                              child: Text(
                                'I/O $ioDurationTc',
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 10,
                                  color: EditorTheme.accentAmber,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Loop de Reprodução (Alt+L)',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.repeat,
                              size: 17,
                              color: ctrl.loopEnabled ? EditorTheme.accentBlue : EditorTheme.textSecondary,
                            ),
                            onPressed: ctrl.toggleLoopPlayback,
                          ),
                          IconButton(
                            tooltip: 'Guias de Centro / Margem Segura',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.center_focus_weak,
                              size: 17,
                              color: _showGuides ? EditorTheme.accentBlue : EditorTheme.textSecondary,
                            ),
                            onPressed: () => setState(() => _showGuides = !_showGuides),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
      },
    );
  }

  Future<void> _showResolutionDialog(BuildContext context, Sequence seq) async {
    final widthCtrl = TextEditingController(text: '${seq.width}');
    final heightCtrl = TextEditingController(text: '${seq.height}');
    String? errorText;

    const presets = [
      (label: 'Full HD (16:9)', w: 1920, h: 1080),
      (label: 'Vertical / Reels (9:16)', w: 1080, h: 1920),
      (label: 'Quadrado (1:1)', w: 1080, h: 1080),
      (label: 'Quadrado Compacto', w: 500, h: 500),
      (label: 'HD (720p)', w: 1280, h: 720),
      (label: '4K UHD', w: 3840, h: 2160),
    ];

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text(
                'Resolução do Vídeo (Sequência)',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Predefinições rápidas',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: EditorTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in presets)
                          ActionChip(
                            label: Text(
                              '${p.label} (${p.w}x${p.h})',
                              style: const TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              widthCtrl.text = '${p.w}';
                              heightCtrl.text = '${p.h}';
                              setDialogState(() => errorText = null);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: widthCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Largura (px)',
                              isDense: true,
                            ),
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8),
                          child: Text('×', style: TextStyle(fontSize: 16)),
                        ),
                        Expanded(
                          child: TextField(
                            controller: heightCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Altura (px)',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: EditorTheme.playhead,
                        ),
                      ),
                    ],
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
                    final w = int.tryParse(widthCtrl.text.trim());
                    final h = int.tryParse(heightCtrl.text.trim());
                    if (w == null || h == null || w < 64 || h < 64 || w > 7680 || h > 7680) {
                      setDialogState(() {
                        errorText = 'Informe valores inteiros entre 64 e 7680 px.';
                      });
                      return;
                    }
                    widget.controller.setSequenceResolution(w, h);
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Aplicar'),
                ),
              ],
            );
          },
        );
      },
    );

    widthCtrl.dispose();
    heightCtrl.dispose();
  }
}
