import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../core/timecode.dart';
import '../../models/project_models.dart';
import '../../state/shortcut_manager.dart' as app_shortcuts;
import '../../state/timeline_controller.dart';
import 'waveform_painter.dart';

class _ClipDragPayload {
  const _ClipDragPayload({
    required this.clipId,
    required this.isVideo,
    required this.widthPx,
    required this.durationFrames,
    required this.label,
  });

  final String clipId;
  final bool isVideo;
  final double widthPx;
  final int durationFrames;
  final String label;
}

class TimelinePanel extends StatefulWidget {
  const TimelinePanel({
    super.key,
    required this.controller,
    this.onAutoSilencePressed,
    this.onExportXmlPressed,
    this.shortcuts,
    this.height,
    this.headerWrapper,
  });

  final TimelineController controller;
  final VoidCallback? onAutoSilencePressed;
  final VoidCallback? onExportXmlPressed;
  final app_shortcuts.ShortcutManager? shortcuts;
  final double? height;
  final Widget Function(Widget header)? headerWrapper;

  @override
  State<TimelinePanel> createState() => _TimelinePanelState();
}

class _TimelinePanelState extends State<TimelinePanel> {
  static const double _topBreathingHeight = 40.0;
  static const double _bottomBreathingHeight = 44.0;

  final ScrollController _hScroll = ScrollController();
  final ScrollController _vScroll = ScrollController();
  final ScrollController _headerVScroll = ScrollController();
  bool _syncingVScroll = false;
  Offset? _marqueeStart;
  Offset? _marqueeCurrent;
  double _trimStartGlobalX = 0.0;
  int _trimInitialFrame = 0;
  double _trackResizeStartY = 0.0;
  double _trackResizeInitialH = 58.0;
  String? _tappedSelectedClipId;
  String? _hoverDragClipCandidateId;
  String? _hoverReplaceClipId;
  double? _lastZoom;
  bool _skipNextZoomAnchor = false;

  @override
  void initState() {
    super.initState();
    widget.controller.playheadNotifier.addListener(_onControllerTick);
    widget.controller.zoomToFitTrigger.addListener(_onZoomToFitRequested);
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
    _hScroll.addListener(_onHorizontalScroll);
    _vScroll.addListener(() => _syncVerticalScroll(_vScroll, _headerVScroll));
    _headerVScroll.addListener(() => _syncVerticalScroll(_headerVScroll, _vScroll));
  }

  void _syncVerticalScroll(ScrollController source, ScrollController target) {
    if (_syncingVScroll ||
        !source.hasClients ||
        !target.hasClients ||
        !source.position.hasPixels ||
        !target.position.hasContentDimensions) {
      return;
    }
    _syncingVScroll = true;
    target.jumpTo(source.offset.clamp(0.0, target.position.maxScrollExtent));
    _syncingVScroll = false;
  }

  @override
  void didUpdateWidget(covariant TimelinePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.playheadNotifier.removeListener(_onControllerTick);
      oldWidget.controller.zoomToFitTrigger.removeListener(_onZoomToFitRequested);
      widget.controller.playheadNotifier.addListener(_onControllerTick);
      widget.controller.zoomToFitTrigger.addListener(_onZoomToFitRequested);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    widget.controller.playheadNotifier.removeListener(_onControllerTick);
    widget.controller.zoomToFitTrigger.removeListener(_onZoomToFitRequested);
    _hScroll.removeListener(_onHorizontalScroll);
    _hScroll.dispose();
    _vScroll.dispose();
    _headerVScroll.dispose();
    super.dispose();
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (_hoverDragClipCandidateId == null && _hoverReplaceClipId == null) {
      return false;
    }
    final nextReplaceId =
        HardwareKeyboard.instance.isAltPressed ? _hoverDragClipCandidateId : null;
    if (nextReplaceId != _hoverReplaceClipId && mounted) {
      setState(() => _hoverReplaceClipId = nextReplaceId);
      if (nextReplaceId != null) {
        widget.controller.clearSnapGuide();
      }
    }
    return false;
  }

  Clip? _findClipAtFrame(Track track, int frame) {
    for (final c in track.clips) {
      if (frame >= c.startFrame && frame < c.endFrame) return c;
    }
    return null;
  }

  void _onZoomToFitRequested() {
    final ctrl = widget.controller;
    final dur = ctrl.sequence.durationFrames;
    if (dur <= 0) {
      _skipNextZoomAnchor = true;
      ctrl.setZoom(2.0);
      if (_hScroll.hasClients && _hScroll.position.hasContentDimensions) {
        _hScroll.jumpTo(0.0);
      }
      return;
    }
    if (!_hScroll.hasClients || !_hScroll.position.hasViewportDimension) return;
    final viewportW = _hScroll.position.viewportDimension;
    final targetW = math.max(100.0, viewportW - 32.0);
    final fitZoom = (targetW / dur).clamp(0.005, 16.0);
    _skipNextZoomAnchor = true;
    ctrl.setZoom(fitZoom);
    if (_hScroll.position.hasContentDimensions) {
      _hScroll.jumpTo(0.0);
    }
  }

  void _onHorizontalScroll() {
    if (mounted) setState(() {});
  }

  void _onControllerTick() {
    final ctrl = widget.controller;
    if (!_hScroll.hasClients ||
        !_hScroll.position.hasViewportDimension ||
        !_hScroll.position.hasContentDimensions ||
        !_hScroll.position.hasPixels) {
      return;
    }

    final pos = _hScroll.position;
    final viewportW = pos.viewportDimension;
    final maxExtent = pos.maxScrollExtent;
    final playheadX = ctrl.playheadFrame * ctrl.zoomPixelsPerFrame;
    final cur = _hScroll.offset;

    if (!ctrl.isPlaying) {
      // Mantém uma margem de 48px das bordas ao arrastar a agulha ou pular cortes
      const edgeMargin = 48.0;
      if (playheadX > cur + viewportW - edgeMargin) {
        final target = (playheadX - viewportW + edgeMargin).clamp(0.0, maxExtent);
        if ((target - cur).abs() >= 1.0) _hScroll.jumpTo(target);
      } else if (playheadX < cur + edgeMargin && cur > 0) {
        final target = (playheadX - edgeMargin).clamp(0.0, maxExtent);
        if ((target - cur).abs() >= 1.0) _hScroll.jumpTo(target);
      }
      return;
    }

    if (ctrl.scrollMode == TimelineScrollMode.off) return;

    if (ctrl.scrollMode == TimelineScrollMode.center) {
      final target = (playheadX - viewportW / 2).clamp(0.0, maxExtent);
      if ((target - cur).abs() >= 1.0) {
        _hScroll.jumpTo(target);
      }
    } else if (ctrl.scrollMode == TimelineScrollMode.page) {
      if (playheadX >= cur + viewportW - 24 || playheadX < cur) {
        final target = (playheadX - 24).clamp(0.0, maxExtent);
        _hScroll.jumpTo(target);
      }
    }
  }

  void _handlePointerSignal(PointerSignalEvent event, TimelineController ctrl) {
    if (event is! PointerScrollEvent) return;
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed) {
      final factor = event.scrollDelta.dy < 0 ? 1.15 : 0.87;
      ctrl.setZoom(ctrl.zoomPixelsPerFrame * factor);
      return;
    }
    final deltaX = event.scrollDelta.dx != 0
        ? event.scrollDelta.dx
        : (hw.isShiftPressed || hw.isAltPressed ? event.scrollDelta.dy : 0.0);
    if (deltaX != 0 &&
        _hScroll.hasClients &&
        _hScroll.position.hasPixels &&
        _hScroll.position.hasContentDimensions) {
      final next = (_hScroll.offset + deltaX).clamp(0.0, _hScroll.position.maxScrollExtent);
      _hScroll.jumpTo(next);
    }
  }

  void _selectClipsInMarquee(TimelineController ctrl, double zoom) {
    if (_marqueeStart == null || _marqueeCurrent == null) return;
    final rect = Rect.fromPoints(_marqueeStart!, _marqueeCurrent!);
    if (rect.width < 4 && rect.height < 4) return;

    final seq = ctrl.sequence;
    final hits = <String>[];
    var y = _topBreathingHeight;

    void scanTrack(Track track) {
      for (final c in track.clips) {
        final clipRect = Rect.fromLTWH(
          c.startFrame * zoom,
          y + 4,
          math.max(6.0, c.durationFrames * zoom),
          track.height - 8,
        );
        if (rect.overlaps(clipRect)) {
          hits.add(c.id);
        }
      }
      y += track.height;
    }

    for (final t in seq.videoTracks.reversed) {
      scanTrack(t);
    }
    y += 2.0; // Divider height
    for (final t in seq.audioTracks) {
      scanTrack(t);
    }

    final hw = HardwareKeyboard.instance;
    ctrl.selectClips(hits, additive: hw.isControlPressed || hw.isShiftPressed);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final seq = ctrl.sequence;
    final zoom = ctrl.zoomPixelsPerFrame;
    final prevZoom = _lastZoom;
    _lastZoom = zoom;
    if (prevZoom != null && prevZoom != zoom) {
      if (_skipNextZoomAnchor) {
        _skipNextZoomAnchor = false;
      } else if (_hScroll.hasClients &&
          _hScroll.position.hasViewportDimension &&
          _hScroll.position.hasPixels) {
        final oldOffset = _hScroll.offset;
        final viewportW = _hScroll.position.viewportDimension;
        final oldPlayheadX = ctrl.playheadFrame * prevZoom;
        final screenX = oldPlayheadX - oldOffset;
        final anchorX = (screenX >= 0 && screenX <= viewportW)
            ? screenX
            : viewportW * 0.5;
        final targetOffset = ctrl.playheadFrame * zoom - anchorX;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !_hScroll.hasClients ||
              !_hScroll.position.hasContentDimensions) {
            return;
          }
          _hScroll.jumpTo(
            targetOffset.clamp(0.0, _hScroll.position.maxScrollExtent),
          );
        });
      }
    }
    final timelineFrames = math.max(seq.durationFrames + seq.timebase * 10, seq.timebase * 30);

    return Container(
      height: widget.height,
      decoration: const BoxDecoration(
        color: EditorTheme.bgPanel,
        border: Border(top: BorderSide(color: EditorTheme.border)),
      ),
      child: Column(
        children: [
          _buildTimelineHeader(ctrl),
          _buildSequenceTabs(ctrl),
          const Divider(height: 1),
          Expanded(
            child: Row(
              children: [
                _buildTrackHeaders(ctrl),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, viewportConstraints) {
                      final canvasWidth = math.max(
                        viewportConstraints.maxWidth,
                        timelineFrames * zoom,
                      );
                      return Listener(
                        onPointerSignal: (e) => _handlePointerSignal(e, ctrl),
                        child: Scrollbar(
                          controller: _hScroll,
                          thumbVisibility: true,
                          trackVisibility: true,
                          child: SingleChildScrollView(
                            controller: _hScroll,
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                              width: canvasWidth,
                              child: Stack(
                                children: [
                                  Column(
                                    children: [
                                      GestureDetector(
                                        onTapDown: (d) =>
                                            ctrl.setPlayhead((d.localPosition.dx / zoom).round()),
                                        onHorizontalDragUpdate: (d) =>
                                            ctrl.setPlayhead((d.localPosition.dx / zoom).round()),
                                        child: Container(
                                          height: 26,
                                          width: canvasWidth,
                                          color: EditorTheme.bgVoid,
                                          child: CustomPaint(
                                            painter: TimeRulerPainter(
                                              pixelsPerFrame: zoom,
                                              timebase: seq.timebase,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: GestureDetector(
                                          behavior: HitTestBehavior.translucent,
                                          onTap: () {
                                            final hw = HardwareKeyboard.instance;
                                            if (ctrl.activeTool == EditorTool.select &&
                                                !hw.isControlPressed &&
                                                !hw.isShiftPressed) {
                                              ctrl.clearSelection();
                                            }
                                          },
                                          onPanStart: (d) {
                                        if (ctrl.activeTool != EditorTool.select) return;
                                        setState(() {
                                          _marqueeStart = d.localPosition;
                                          _marqueeCurrent = d.localPosition;
                                        });
                                      },
                                      onPanUpdate: (d) {
                                        if (_marqueeStart == null) return;
                                        setState(() => _marqueeCurrent = d.localPosition);
                                      },
                                      onPanEnd: (_) {
                                        _selectClipsInMarquee(ctrl, zoom);
                                        setState(() {
                                          _marqueeStart = null;
                                          _marqueeCurrent = null;
                                        });
                                      },
                                      child: SingleChildScrollView(
                                        controller: _vScroll,
                                        child: Stack(
                                          children: [
                                            Column(
                                              children: [
                                                _buildEmptyDropZone(
                                                  ctrl,
                                                  isVideo: true,
                                                  width: canvasWidth,
                                                  height: _topBreathingHeight,
                                                ),
                                                for (final track in seq.videoTracks.reversed)
                                                  _buildTrackLane(ctrl, track, isVideo: true, width: canvasWidth),
                                                const Divider(height: 2, color: EditorTheme.border),
                                                for (final track in seq.audioTracks)
                                                  _buildTrackLane(ctrl, track, isVideo: false, width: canvasWidth),
                                                _buildEmptyDropZone(
                                                  ctrl,
                                                  isVideo: false,
                                                  width: canvasWidth,
                                                  height: _bottomBreathingHeight,
                                                ),
                                              ],
                                            ),
                                            if (_marqueeStart != null && _marqueeCurrent != null)
                                              Positioned.fromRect(
                                                rect: Rect.fromPoints(_marqueeStart!, _marqueeCurrent!),
                                                child: IgnorePointer(
                                                  child: Container(
                                                    decoration: BoxDecoration(
                                                      color: EditorTheme.accentBlue.withValues(alpha: 0.2),
                                                      border: Border.all(color: EditorTheme.accentBlue),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (ctrl.rangeInFrame != null || ctrl.rangeOutFrame != null)
                                _buildRangeOverlay(ctrl, zoom, timelineFrames),
                              if (ctrl.activeSnapGuideFrame != null)
                                _buildSnapGuideOverlay(ctrl, ctrl.activeSnapGuideFrame!, zoom),
                              ValueListenableBuilder<int>(
                                valueListenable: ctrl.playheadNotifier,
                                builder: (context, playheadFrame, _) => Positioned(
                                  left: playheadFrame * zoom - 6,
                                  top: 0,
                                  bottom: 0,
                                  width: 14,
                                  child: IgnorePointer(
                                    child: Column(
                                      children: [
                                        Container(
                                          width: 12,
                                          height: 12,
                                          decoration: const BoxDecoration(
                                            color: EditorTheme.playhead,
                                            borderRadius: BorderRadius.vertical(
                                              top: Radius.circular(2),
                                              bottom: Radius.circular(6),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Center(
                                            child: Stack(
                                              alignment: Alignment.center,
                                              children: [
                                                Container(width: 4, color: EditorTheme.bgVoid),
                                                Container(width: 2, color: EditorTheme.playhead),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSequenceTabs(TimelineController ctrl) {
    final tabs = ctrl.openSequences;
    if (tabs.length <= 1) return const SizedBox.shrink();
    return Container(
      height: 30,
      color: EditorTheme.bgDark,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final seq in tabs)
            Padding(
              padding: const EdgeInsets.only(right: 4, top: 4),
              child: InkWell(
                onTap: () => ctrl.switchSequenceTab(seq.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: seq.id == ctrl.activeSequenceId
                        ? EditorTheme.bgPanel
                        : EditorTheme.bgTrackAlt,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                    border: Border.all(
                      color: seq.id == ctrl.activeSequenceId
                          ? EditorTheme.accentBlue
                          : EditorTheme.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        seq.name,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: seq.id == ctrl.activeSequenceId
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: Colors.white,
                        ),
                      ),
                      if (seq.id != ctrl.project.sequence.id) ...[
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => ctrl.closeSequenceTab(seq.id),
                          child: const Icon(Icons.close, size: 13, color: Colors.white60),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSnapGuideOverlay(TimelineController ctrl, int snapFrame, double zoom) {
    final x = snapFrame * zoom;
    return Positioned(
      left: x - 6,
      top: 0,
      bottom: 0,
      width: 12,
      child: IgnorePointer(
        child: Column(
          children: [
            const Icon(Icons.arrow_drop_down, size: 14, color: EditorTheme.accentAmber),
            Expanded(
              child: Center(
                child: Container(width: 2, color: EditorTheme.accentAmber),
              ),
            ),
            const Icon(Icons.arrow_drop_up, size: 14, color: EditorTheme.accentAmber),
          ],
        ),
      ),
    );
  }

  Widget _buildRangeOverlay(TimelineController ctrl, double zoom, int timelineFrames) {
    final startF = ctrl.rangeInFrame ?? 0;
    final endF = ctrl.rangeOutFrame ?? timelineFrames;
    if (endF <= startF) return const SizedBox.shrink();
    return Positioned(
      left: startF * zoom,
      width: math.max(2.0, (endF - startF) * zoom),
      top: 0,
      bottom: 0,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            color: EditorTheme.accentAmber.withValues(alpha: 0.10),
            border: Border.symmetric(
              vertical: BorderSide(color: EditorTheme.accentAmber.withValues(alpha: 0.7), width: 1.5),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTimelineHeader(TimelineController ctrl) {
    final selectedCount = ctrl.selectedClipIds.length;
    final header = Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: EditorTheme.bgDark,
      child: Row(
        children: [
          const Icon(Icons.view_timeline_outlined, size: 13, color: EditorTheme.textSecondary),
          const SizedBox(width: 6),
          Text(
            'Timeline — ${ctrl.sequence.name}',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: EditorTheme.textPrimary,
            ),
          ),
          if (selectedCount > 0) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: EditorTheme.selection.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: EditorTheme.selection.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                '$selectedCount selecionado${selectedCount > 1 ? 's' : ''}',
                style: const TextStyle(fontSize: 10, color: EditorTheme.selection),
              ),
            ),
          ],
        ],
      ),
    );
    return widget.headerWrapper != null ? widget.headerWrapper!(header) : header;
  }

  Future<void> _showRenameTrackDialog(
    TimelineController ctrl,
    Track track, {
    required bool isVideo,
  }) async {
    final nameCtrl = TextEditingController(text: track.name);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EditorTheme.bgPanel,
        title: const Text('Renomear Faixa', style: TextStyle(fontSize: 15)),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nome da Faixa',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onSubmitted: (val) {
            ctrl.renameTrack(track.id, val, isVideo: isVideo);
            Navigator.of(ctx).pop();
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              ctrl.renameTrack(track.id, nameCtrl.text, isVideo: isVideo);
              Navigator.of(ctx).pop();
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showTrackHeaderContextMenu(
    Offset globalPos,
    TimelineController ctrl, {
    Track? track,
    bool isVideo = true,
  }) async {
    final tracks = isVideo ? ctrl.sequence.videoTracks : ctrl.sequence.audioTracks;
    final canRemove = track != null && !track.locked && track.clips.isEmpty && tracks.length > 1;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(globalPos.dx, globalPos.dy, globalPos.dx, globalPos.dy),
      items: [
        if (track != null) ...[
          PopupMenuItem(
            value: 'rename_track',
            enabled: !track.locked,
            child: const Text('Renomear Faixa...'),
          ),
          if (canRemove)
            const PopupMenuItem(
              value: 'remove_track',
              child: Text('Remover Faixa Vazia', style: TextStyle(color: Colors.redAccent)),
            ),
          const PopupMenuDivider(),
        ],
        const PopupMenuItem(value: 'add_video', child: Text('Adicionar Faixa de Vídeo')),
        const PopupMenuItem(value: 'add_audio', child: Text('Adicionar Faixa de Áudio')),
      ],
    );
    if (choice == 'rename_track' && track != null) {
      await _showRenameTrackDialog(ctrl, track, isVideo: isVideo);
    } else if (choice == 'remove_track' && track != null) {
      ctrl.removeTrack(track.id, isVideo: isVideo);
    } else if (choice == 'add_video') {
      ctrl.addVideoTrack();
    } else if (choice == 'add_audio') {
      ctrl.addAudioTrack();
    }
  }

  Future<void> _showClipVolumeDialog(TimelineController ctrl, Clip clip) async {
    var tempDb = clip.volumeDb;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: EditorTheme.bgPanel,
          title: const Text('Volume do Clipe', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${tempDb.toStringAsFixed(1)} dB',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                Slider(
                  value: tempDb.clamp(-60.0, 12.0),
                  min: -60.0,
                  max: 12.0,
                  onChanged: (v) => setDlgState(() => tempDb = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                ctrl.setClipVolumeDb(clip.id, 0.0);
                Navigator.of(ctx).pop();
              },
              child: const Text('Resetar (0 dB)'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                ctrl.setClipVolumeDb(clip.id, tempDb);
                Navigator.of(ctx).pop();
              },
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMulticamDialog(
    TimelineController ctrl,
    Clip clip,
    Sequence comp,
  ) async {
    var isMulticam = clip.isMulticam;
    var activeCam = clip.activeCameraTrackIndex ?? 0;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: EditorTheme.bgPanel,
          title: Text('Múltiplas Câmeras — ${comp.name}', style: const TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Ativar Modo Multicam', style: TextStyle(fontSize: 13)),
                  value: isMulticam,
                  onChanged: (v) => setDlgState(() => isMulticam = v),
                ),
                const SizedBox(height: 8),
                const Text('Câmera Visível:', style: TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 6),
                RadioGroup<int>(
                  groupValue: activeCam,
                  onChanged: (v) {
                    if (isMulticam && v != null) {
                      setDlgState(() => activeCam = v);
                    }
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < comp.videoTracks.length; i++)
                        RadioListTile<int>(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          enabled: isMulticam,
                          title: Text(
                            'Câmera ${i + 1} (${comp.videoTracks[i].name})',
                            style: const TextStyle(fontSize: 13),
                          ),
                          value: i,
                        ),
                    ],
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
                ctrl.setClipMulticam(
                  clip.id,
                  isMulticam: isMulticam,
                  activeCameraTrackIndex: isMulticam ? activeCam : null,
                );
                Navigator.of(ctx).pop();
              },
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showTransformDialog(TimelineController ctrl, Clip clip) async {
    var scale = clip.scale;
    var posX = clip.posX;
    var posY = clip.posY;
    var rot = clip.rotationDeg;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: EditorTheme.bgPanel,
          title: const Text('Transformação (Escala / Posição / Rotação)', style: TextStyle(fontSize: 15)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Escala', style: TextStyle(fontSize: 12)),
                    Text('${(scale * 100).round()}%', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  ],
                ),
                Slider(
                  value: scale.clamp(0.1, 3.0),
                  min: 0.1,
                  max: 3.0,
                  onChanged: (v) {
                    setDlgState(() => scale = v);
                    ctrl.setClipTransform(clip.id, scale: v);
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Posição X', style: TextStyle(fontSize: 12)),
                    Text('${posX.round()} px', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  ],
                ),
                Slider(
                  value: posX.clamp(-1920.0, 1920.0),
                  min: -1920.0,
                  max: 1920.0,
                  onChanged: (v) {
                    setDlgState(() => posX = v);
                    ctrl.setClipTransform(clip.id, posX: v);
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Posição Y', style: TextStyle(fontSize: 12)),
                    Text('${posY.round()} px', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  ],
                ),
                Slider(
                  value: posY.clamp(-1080.0, 1080.0),
                  min: -1080.0,
                  max: 1080.0,
                  onChanged: (v) {
                    setDlgState(() => posY = v);
                    ctrl.setClipTransform(clip.id, posY: v);
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Rotação', style: TextStyle(fontSize: 12)),
                    Text('${rot.round()}°', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                  ],
                ),
                Slider(
                  value: rot.clamp(-180.0, 180.0),
                  min: -180.0,
                  max: 180.0,
                  onChanged: (v) {
                    setDlgState(() => rot = v);
                    ctrl.setClipTransform(clip.id, rotationDeg: v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                setDlgState(() {
                  scale = 1.0;
                  posX = 0.0;
                  posY = 0.0;
                  rot = 0.0;
                });
                ctrl.setClipTransform(clip.id, scale: 1.0, posX: 0.0, posY: 0.0, rotationDeg: 0.0);
              },
              child: const Text('Resetar'),
            ),
            TextButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                await _showSavePresetDialog(
                  ctrl,
                  Clip(
                    id: clip.id,
                    assetId: clip.assetId,
                    startFrame: clip.startFrame,
                    endFrame: clip.endFrame,
                    inFrame: clip.inFrame,
                    outFrame: clip.outFrame,
                    scale: scale,
                    posX: posX,
                    posY: posY,
                    rotationDeg: rot,
                  ),
                );
              },
              child: const Text('Salvar como Preset...'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Fechar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSavePresetDialog(TimelineController ctrl, Clip clip) async {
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
                  title: Text('Posição (${clip.posX.round()}, ${clip.posY.round()} px)',
                      style: const TextStyle(fontSize: 13)),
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
                      ctrl.addTransformPreset(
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

  Future<void> _showLabelPickerDialog(TimelineController ctrl) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EditorTheme.bgPanel,
        title: const Text('Cor do Rótulo (Premiere)', style: TextStyle(fontSize: 15)),
        content: SizedBox(
          width: 360,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in EditorTheme.premiereLabels.entries)
                ActionChip(
                  avatar: CircleAvatar(backgroundColor: entry.value, radius: 7),
                  label: Text(entry.key, style: const TextStyle(fontSize: 11)),
                  onPressed: () {
                    ctrl.setSelectedClipsLabel(entry.key);
                    Navigator.of(ctx).pop();
                  },
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              ctrl.setSelectedClipsLabel(null);
              Navigator.of(ctx).pop();
            },
            child: const Text('Cor Padrão'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showClipMarkerDialog(
    TimelineController ctrl,
    Clip clip, {
    ClipMarker? existing,
  }) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? 'Marcador');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final targetSourceFrame = existing?.sourceFrame ??
        ((ctrl.playheadFrame >= clip.startFrame && ctrl.playheadFrame < clip.endFrame)
            ? clip.inFrame + (ctrl.playheadFrame - clip.startFrame)
            : clip.inFrame);

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: EditorTheme.bgPanel,
        title: Text(existing == null ? 'Adicionar Marcador' : 'Editar Marcador',
            style: const TextStyle(fontSize: 15)),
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
          if (existing != null)
            TextButton(
              onPressed: () {
                ctrl.removeMarker(clip.id, existing.id);
                Navigator.of(ctx).pop();
              },
              child: const Text('Remover', style: TextStyle(color: Colors.redAccent)),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final title = titleCtrl.text.trim().isEmpty ? 'Marcador' : titleCtrl.text.trim();
              final desc = descCtrl.text.trim();
              if (existing == null) {
                ctrl.addMarkerToClip(
                  clip.id,
                  sourceFrame: targetSourceFrame,
                  title: title,
                  description: desc,
                );
              } else {
                ctrl.updateMarker(clip.id, existing.copyWith(title: title, description: desc));
              }
              Navigator.of(ctx).pop();
            },
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showClipContextMenu(
    Offset globalPos,
    TimelineController ctrl,
    Clip clip,
  ) async {
    if (!ctrl.isClipSelected(clip.id)) {
      ctrl.selectClip(clip.id);
    }
    final asset = ctrl.project.assets.where((a) => a.id == clip.assetId).firstOrNull;
    final comp = (asset?.type == MediaType.composition && asset?.compositionId != null)
        ? ctrl.project.compositions.where((c) => c.id == asset!.compositionId).firstOrNull
        : null;

    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(globalPos.dx, globalPos.dy, globalPos.dx, globalPos.dy),
      items: [
        if (comp != null) ...[
          const PopupMenuItem(value: 'open_comp', child: Text('Abrir Composição (Nova Aba)')),
          const PopupMenuItem(value: 'multicam', child: Text('Múltiplas Câmeras...')),
          const PopupMenuDivider(),
        ],
        const PopupMenuItem(value: 'copy', child: Text('Copiar Clipe(s) (Ctrl+C)')),
        if (ctrl.hasClipboardClips)
          const PopupMenuItem(value: 'paste', child: Text('Colar na Agulha (Ctrl+V)')),
        const PopupMenuItem(value: 'duplicate', child: Text('Duplicar Clipe(s) (Ctrl+D)')),
        const PopupMenuItem(value: 'toggle_disable', child: Text('Ativar / Desativar Clipe (Shift+E)')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'copy_attrs', child: Text('Copiar Atributos')),
        PopupMenuItem(
          value: 'paste_attrs',
          enabled: ctrl.hasCopiedAttributes,
          child: const Text('Colar Atributos'),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'split_playhead', child: Text('Cortar na Agulha (S)')),
        const PopupMenuItem(value: 'toggle_link', child: Text('Vincular / Desvincular (Ctrl+L)')),
        const PopupMenuItem(value: 'nest_comp', child: Text('Criar Pré-Composição (Aninhar)')),
        const PopupMenuItem(value: 'label_color', child: Text('Cor do Rótulo (Premiere)...')),
        const PopupMenuItem(value: 'add_marker', child: Text('Adicionar Marcador (M)...')),
        if (asset?.type != MediaType.audio) ...[
          const PopupMenuItem(value: 'transform', child: Text('Transformação (Escala/Posição/Rotação)...')),
          const PopupMenuItem(value: 'save_preset', child: Text('Salvar Preset de Transformação...')),
        ],
        const PopupMenuItem(value: 'clip_volume', child: Text('Ajustar Volume do Clipe...')),
        const PopupMenuItem(value: 'auto_silence', child: Text('Cortar Silêncios neste Clipe')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'ripple_delete', child: Text('Excluir e Fechar Lacuna (Shift+Delete)')),
        const PopupMenuItem(
          value: 'delete',
          child: Text('Excluir Selecionado(s) (Delete)', style: TextStyle(color: Colors.redAccent)),
        ),
      ],
    );
    switch (choice) {
      case 'open_comp':
        if (comp != null) {
          final innerFrame = (ctrl.playheadFrame >= clip.startFrame &&
                  ctrl.playheadFrame <= clip.endFrame)
              ? clip.inFrame + (ctrl.playheadFrame - clip.startFrame)
              : clip.inFrame;
          ctrl.switchSequenceTab(comp.id, targetPlayheadFrame: innerFrame);
        }
      case 'multicam':
        if (comp != null) await _showMulticamDialog(ctrl, clip, comp);
      case 'copy':
        ctrl.copySelectedClips();
      case 'paste':
        ctrl.pasteClipsAtPlayhead();
      case 'duplicate':
        ctrl.duplicateSelectedClips();
      case 'toggle_disable':
        ctrl.toggleDisableSelectedClips();
      case 'copy_attrs':
        ctrl.copyClipAttributes(clip.id);
      case 'paste_attrs':
        ctrl.pasteAttributesToSelected();
      case 'split_playhead':
        ctrl.splitAllAtPlayhead();
      case 'toggle_link':
        ctrl.toggleLinkSelectedClips();
      case 'nest_comp':
        ctrl.createCompositionFromSelection();
      case 'label_color':
        await _showLabelPickerDialog(ctrl);
      case 'add_marker':
        await _showClipMarkerDialog(ctrl, clip);
      case 'transform':
        await _showTransformDialog(ctrl, clip);
      case 'save_preset':
        await _showSavePresetDialog(ctrl, clip);
      case 'clip_volume':
        await _showClipVolumeDialog(ctrl, clip);
      case 'auto_silence':
        widget.onAutoSilencePressed?.call();
      case 'ripple_delete':
        ctrl.rippleDeleteSelectedClips();
      case 'delete':
        ctrl.deleteSelectedClips();
    }
  }

  Widget _buildTrackHeaders(TimelineController ctrl) {
    final seq = ctrl.sequence;
    return GestureDetector(
      onSecondaryTapDown: (d) => _showTrackHeaderContextMenu(d.globalPosition, ctrl),
      child: Container(
        width: 176,
        decoration: const BoxDecoration(
          color: EditorTheme.bgDark,
          border: Border(right: BorderSide(color: EditorTheme.border)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 26),
            Expanded(
              child: SingleChildScrollView(
                controller: _headerVScroll,
                child: Column(
                  children: [
                    const SizedBox(height: _topBreathingHeight),
                    for (final track in seq.videoTracks.reversed)
                      _trackHeaderTile(ctrl, track, isVideo: true),
                    const Divider(height: 2, color: EditorTheme.border),
                    for (final track in seq.audioTracks)
                      _trackHeaderTile(ctrl, track, isVideo: false),
                    const SizedBox(height: _bottomBreathingHeight),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _trackHeaderTile(TimelineController ctrl, Track track, {required bool isVideo}) {
    final compact = track.height < 52;
    final badgeColor = isVideo ? EditorTheme.accentBlue : EditorTheme.accentGreen;

    Widget actionButtons() {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 24,
            height: 24,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: isVideo
                  ? (track.muted ? 'Mostrar faixa' : 'Ocultar faixa')
                  : (track.muted ? 'Ativar faixa' : 'Mutar faixa'),
              icon: Icon(
                isVideo
                    ? (track.muted ? Icons.visibility_off : Icons.visibility)
                    : (track.muted ? Icons.volume_off : Icons.volume_up),
                size: 14,
                color: track.muted ? EditorTheme.playhead : EditorTheme.textSecondary,
              ),
              onPressed: () => ctrl.toggleTrackMute(track.id, isVideo: isVideo),
            ),
          ),
          const SizedBox(width: 2),
          InkWell(
            onTap: () => ctrl.toggleTrackSolo(track.id, isVideo: isVideo),
            borderRadius: BorderRadius.circular(3),
            child: Tooltip(
              message: 'Solo (S)',
              child: Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: track.solo ? EditorTheme.accentAmber : EditorTheme.bgPanel,
                  borderRadius: BorderRadius.circular(3),
                  border: Border.all(
                    color: track.solo ? EditorTheme.accentAmber : EditorTheme.border,
                  ),
                ),
                child: Text(
                  'S',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: track.solo ? Colors.black : EditorTheme.textSecondary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          SizedBox(
            width: 24,
            height: 24,
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: track.locked ? 'Desbloquear faixa' : 'Bloquear faixa',
              icon: Icon(
                track.locked ? Icons.lock : Icons.lock_open,
                size: 13.5,
                color: track.locked ? EditorTheme.accentAmber : EditorTheme.textSecondary,
              ),
              onPressed: () => ctrl.toggleTrackLock(track.id, isVideo: isVideo),
            ),
          ),
        ],
      );
    }

    Widget volumeSlider() {
      return Tooltip(
        message: '${track.volumeDb.toStringAsFixed(1)} dB (Duplo clique: 0 dB)',
        child: GestureDetector(
          onDoubleTap: () => ctrl.setTrackVolumeDb(track.id, 0.0, isVideo: false),
          child: Row(
            children: [
              SizedBox(
                width: 38,
                child: Text(
                  '${track.volumeDb >= 0 ? '+' : ''}${track.volumeDb.toStringAsFixed(1)}dB',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontFamily: 'Consolas',
                    color: EditorTheme.textSecondary,
                  ),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4.5),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                    trackHeight: 2,
                  ),
                  child: Slider(
                    value: track.volumeDb.clamp(-30.0, 12.0),
                    min: -30.0,
                    max: 12.0,
                    onChangeStart: (_) => ctrl.beginUndoGroup(),
                    onChanged: (v) => ctrl.setTrackVolumeDb(track.id, v, isVideo: false),
                    onChangeEnd: (_) => ctrl.endUndoGroup(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (d) => _showTrackHeaderContextMenu(
        d.globalPosition,
        ctrl,
        track: track,
        isVideo: isVideo,
      ),
      child: SizedBox(
        height: track.height,
        child: Stack(
          children: [
            Container(
              height: track.height,
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: compact ? 2 : 5,
              ),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: EditorTheme.border, width: 0.5)),
              ),
              child: compact || isVideo
                  ? Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
                            ),
                            child: Text(
                              track.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: badgeColor,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        actionButtons(),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: badgeColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(3),
                                  border: Border.all(color: badgeColor.withValues(alpha: 0.35)),
                                ),
                                child: Text(
                                  track.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: badgeColor,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            actionButtons(),
                          ],
                        ),
                        const SizedBox(height: 3),
                        SizedBox(height: 16, child: volumeSlider()),
                      ],
                    ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 6,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeUpDown,
                child: GestureDetector(
                  onVerticalDragStart: (d) {
                    _trackResizeStartY = d.globalPosition.dy;
                    _trackResizeInitialH = track.height;
                    ctrl.beginUndoGroup();
                  },
                  onVerticalDragUpdate: (d) {
                    ctrl.setTrackHeightById(
                      track.id,
                      _trackResizeInitialH + (d.globalPosition.dy - _trackResizeStartY),
                      isVideo: isVideo,
                    );
                  },
                  onVerticalDragEnd: (_) => ctrl.endUndoGroup(),
                  child: Container(color: Colors.transparent),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyDropZone(
    TimelineController ctrl, {
    required bool isVideo,
    required double width,
    required double height,
  }) {
    final zoom = ctrl.zoomPixelsPerFrame;
    return Builder(
      builder: (zoneContext) => DragTarget<Object>(
        onWillAcceptWithDetails: (details) {
          final data = details.data;
          if (data is _ClipDragPayload) return data.isVideo == isVideo;
          if (data is MediaDragPayload) {
            if (data.mode == MediaDragMode.audioOnly) {
              return !isVideo && data.asset.effectiveAudioStreams > 0;
            }
            if (data.mode == MediaDragMode.videoOnly) {
              return isVideo &&
                  (data.asset.type == MediaType.video || data.asset.type == MediaType.image);
            }
            return isVideo
                ? (data.asset.type == MediaType.video || data.asset.type == MediaType.image)
                : data.asset.type == MediaType.audio;
          }
          if (data is MediaAsset) {
            return isVideo
                ? (data.type == MediaType.video || data.type == MediaType.image)
                : data.type == MediaType.audio;
          }
          return false;
        },
        onMove: (details) {
          final box = zoneContext.findRenderObject() as RenderBox?;
          final localDx = box != null ? box.globalToLocal(details.offset).dx : 0.0;
          final hoverFrame = math.max(0, (localDx / zoom).round());
          final data = details.data;
          if (data is _ClipDragPayload) {
            ctrl.previewSnapAt(
              hoverFrame,
              excludeClipIds: ctrl.isClipSelected(data.clipId)
                  ? ctrl.selectedClipIds
                  : {data.clipId},
              clipDuration: data.durationFrames,
            );
          } else if (data is MediaDragPayload) {
            ctrl.previewSnapAt(hoverFrame, clipDuration: data.asset.durationFrames);
          } else if (data is MediaAsset) {
            ctrl.previewSnapAt(hoverFrame, clipDuration: data.durationFrames);
          }
        },
        onLeave: (_) => ctrl.clearSnapGuide(),
        onAcceptWithDetails: (details) {
          ctrl.clearSnapGuide();
          final box = zoneContext.findRenderObject() as RenderBox?;
          final localDx = box != null ? box.globalToLocal(details.offset).dx : 0.0;
          final dropFrame = math.max(0, (localDx / zoom).round());
          final data = details.data;
          if (data is MediaDragPayload) {
            ctrl.addAssetToTrack(
              data.asset,
              startFrame: dropFrame,
              targetTrackId: '__new_track__',
              targetIsVideo: isVideo,
              mode: data.mode,
            );
          } else if (data is MediaAsset) {
            ctrl.addAssetToTrack(
              data,
              startFrame: dropFrame,
              targetTrackId: '__new_track__',
              targetIsVideo: isVideo,
            );
          } else if (data is _ClipDragPayload) {
            ctrl.moveClip(
              data.clipId,
              newStartFrame: dropFrame,
              targetTrackId: '__new_track__',
              targetIsVideo: isVideo,
              duplicate: HardwareKeyboard.instance.isAltPressed,
            );
          }
        },
        builder: (context, candidateData, _) {
          final isHovering = candidateData.isNotEmpty;
          return Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: isHovering
                  ? EditorTheme.accent.withValues(alpha: 0.12)
                  : EditorTheme.bgVoid.withValues(alpha: 0.4),
              border: isHovering
                  ? Border.all(color: EditorTheme.accent.withValues(alpha: 0.65), width: 1)
                  : null,
            ),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 12),
            child: isHovering
                ? Text(
                    isVideo ? '+ Nova faixa de vídeo' : '+ Nova faixa de áudio',
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: EditorTheme.selection,
                    ),
                  )
                : null,
          );
        },
      ),
    );
  }

  Widget _buildTrackLane(
    TimelineController ctrl,
    Track track, {
    required bool isVideo,
    required double width,
  }) {
    final zoom = ctrl.zoomPixelsPerFrame;
    final assetsById = {for (final a in ctrl.project.assets) a.id: a};

    return Builder(
      builder: (laneContext) {
        return DragTarget<Object>(
          onWillAcceptWithDetails: (details) {
            if (track.locked) return false;
            final data = details.data;
            if (data is _ClipDragPayload) return data.isVideo == isVideo;
            if (data is MediaDragPayload) {
              if (data.mode == MediaDragMode.audioOnly) {
                return !isVideo && data.asset.effectiveAudioStreams > 0;
              }
              if (data.mode == MediaDragMode.videoOnly) {
                return isVideo &&
                    (data.asset.type == MediaType.video || data.asset.type == MediaType.image);
              }
              return isVideo
                  ? (data.asset.type == MediaType.video || data.asset.type == MediaType.image)
                  : data.asset.type == MediaType.audio;
            }
            if (data is MediaAsset) {
              return isVideo
                  ? (data.type == MediaType.video || data.type == MediaType.image)
                  : data.type == MediaType.audio;
            }
            return false;
          },
          onMove: (details) {
            final box = laneContext.findRenderObject() as RenderBox?;
            final localDx = box != null ? box.globalToLocal(details.offset).dx : 0.0;
            final hoverFrame = math.max(0, (localDx / zoom).round());
            final data = details.data;
            if (data is _ClipDragPayload) {
              ctrl.previewSnapAt(
                hoverFrame,
                excludeClipIds: ctrl.isClipSelected(data.clipId)
                    ? ctrl.selectedClipIds
                    : {data.clipId},
                clipDuration: data.durationFrames,
              );
            } else if (data is MediaDragPayload || data is MediaAsset) {
              final hoveredClip = _findClipAtFrame(track, hoverFrame);
              _hoverDragClipCandidateId = hoveredClip?.id;
              final nextReplaceId =
                  HardwareKeyboard.instance.isAltPressed ? hoveredClip?.id : null;
              if (nextReplaceId != _hoverReplaceClipId) {
                setState(() => _hoverReplaceClipId = nextReplaceId);
              }
              if (nextReplaceId != null) {
                ctrl.clearSnapGuide();
              } else {
                final dur = data is MediaDragPayload
                    ? data.asset.durationFrames
                    : (data as MediaAsset).durationFrames;
                ctrl.previewSnapAt(hoverFrame, clipDuration: dur);
              }
            }
          },
          onLeave: (_) {
            _hoverDragClipCandidateId = null;
            if (_hoverReplaceClipId != null) {
              setState(() => _hoverReplaceClipId = null);
            }
            ctrl.clearSnapGuide();
          },
          onAcceptWithDetails: (details) {
            _hoverDragClipCandidateId = null;
            if (_hoverReplaceClipId != null) {
              setState(() => _hoverReplaceClipId = null);
            }
            ctrl.clearSnapGuide();
            final box = laneContext.findRenderObject() as RenderBox?;
            final localDx = box != null ? box.globalToLocal(details.offset).dx : 0.0;
            final dropFrame = math.max(0, (localDx / zoom).round());
            final data = details.data;
            if (data is MediaDragPayload) {
              if (HardwareKeyboard.instance.isAltPressed) {
                final targetClip = _findClipAtFrame(track, dropFrame);
                if (targetClip != null) {
                  ctrl.replaceClipWithAsset(targetClip.id, data.asset, mode: data.mode);
                  return;
                }
              }
              ctrl.addAssetToTrack(
                data.asset,
                startFrame: dropFrame,
                targetTrackId: track.id,
                targetIsVideo: isVideo,
                mode: data.mode,
              );
            } else if (data is MediaAsset) {
              if (HardwareKeyboard.instance.isAltPressed) {
                final targetClip = _findClipAtFrame(track, dropFrame);
                if (targetClip != null) {
                  ctrl.replaceClipWithAsset(targetClip.id, data);
                  return;
                }
              }
              ctrl.addAssetToTrack(
                data,
                startFrame: dropFrame,
                targetTrackId: track.id,
                targetIsVideo: isVideo,
              );
            } else if (data is _ClipDragPayload) {
              final duplicate = HardwareKeyboard.instance.isAltPressed;
              ctrl.moveClip(
                data.clipId,
                newStartFrame: dropFrame,
                targetTrackId: track.id,
                targetIsVideo: isVideo,
                duplicate: duplicate,
              );
            }
          },
          builder: (context, candidateData, rejectedData) {
            final isHovering = candidateData.isNotEmpty;
            final gap = ctrl.selectedGap;
            final showGap = gap != null && gap.trackId == track.id && gap.isVideo == isVideo;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapDown: (d) {
                final frame = math.max(0, (d.localPosition.dx / zoom).round());
                ctrl.selectGapAt(track.id, isVideo, frame);
              },
              onSecondaryTapDown: (d) async {
                final frame = math.max(0, (d.localPosition.dx / zoom).round());
                ctrl.selectGapAt(track.id, isVideo, frame);
                if (ctrl.selectedGap == null) return;
                final choice = await showMenu<String>(
                  context: context,
                  position: RelativeRect.fromLTRB(
                    d.globalPosition.dx,
                    d.globalPosition.dy,
                    d.globalPosition.dx,
                    d.globalPosition.dy,
                  ),
                  items: const [
                    PopupMenuItem(value: 'remove_gap', child: Text('Remover Espaço Vazio (Ripple Delete)')),
                    PopupMenuItem(value: 'close_all', child: Text('Fechar Todas as Lacunas')),
                  ],
                );
                if (choice == 'remove_gap') {
                  ctrl.removeSelectedGap();
                } else if (choice == 'close_all') {
                  ctrl.closeAllGaps();
                }
              },
              child: Container(
                height: track.height,
                width: width,
                decoration: BoxDecoration(
                  color: isHovering
                      ? EditorTheme.accentBlue.withValues(alpha: 0.14)
                      : (isVideo ? EditorTheme.bgTrack : EditorTheme.bgTrackAlt),
                  border: const Border(bottom: BorderSide(color: EditorTheme.border, width: 0.5)),
                ),
                child: Stack(
                  children: [
                    if (showGap)
                      Positioned(
                        left: gap.startFrame * zoom,
                        width: math.max(4.0, (gap.endFrame - gap.startFrame) * zoom),
                        top: 4,
                        bottom: 4,
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white12,
                            border: Border.all(color: EditorTheme.accentAmber, width: 1.5),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          alignment: Alignment.center,
                          child: const Text(
                            'Espaço Vazio',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10, color: EditorTheme.accentAmber),
                          ),
                        ),
                      ),
                    for (final clip in track.clips)
                      if (!_hScroll.hasClients ||
                          !_hScroll.position.hasViewportDimension ||
                          !_hScroll.position.hasPixels ||
                          (clip.endFrame * zoom >= _hScroll.offset - 200 &&
                              clip.startFrame * zoom <=
                                  _hScroll.offset + _hScroll.position.viewportDimension + 200))
                        _buildClipWidget(
                          ctrl,
                          clip,
                          assetsById[clip.assetId],
                          isVideo,
                          zoom,
                          track.height,
                          trackLocked: track.locked,
                        ),
                    if (track.locked)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.24),
                              border: Border.all(
                                color: EditorTheme.accentAmber.withValues(alpha: 0.25),
                                width: 0.5,
                              ),
                            ),
                            alignment: Alignment.topRight,
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.lock,
                              size: 12,
                              color: EditorTheme.accentAmber.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildVideoClipThumbnails(
    TimelineController ctrl,
    Clip clip,
    MediaAsset? asset,
    double clipLeft,
    double clipWidth,
    double trackHeight,
  ) {
    if (asset == null) return const SizedBox.shrink();

    if (asset.type == MediaType.image && File(asset.filePath).existsSync()) {
      return Positioned.fill(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Opacity(
            opacity: 0.72,
            child: Image.file(
              File(asset.filePath),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      );
    }

    final frames = ctrl.filmstrips[clip.assetId];
    if (frames == null || frames.isEmpty) return const SizedBox.shrink();

    final fps = TimecodeMath.effectiveFps(ctrl.sequence.timebase, ntsc: ctrl.sequence.ntsc);
    final inSec = clip.inFrame / fps;
    final durSec = clip.durationFrames / fps;
    final thumbHeight = math.max(24.0, trackHeight - 8);
    final tileWidth = math.max(32.0, thumbHeight * 16.0 / 9.0);
    final totalTiles = math.max(1, (clipWidth / tileWidth).ceil());

    final scrollOffset = _hScroll.hasClients ? _hScroll.offset : 0.0;
    final viewportWidth = MediaQuery.sizeOf(context).width;
    final visLeft = scrollOffset - clipLeft - 120.0;
    final visRight = visLeft + viewportWidth + 240.0;
    final firstTile = (visLeft / tileWidth).floor().clamp(0, totalTiles - 1);
    final lastTile = (visRight / tileWidth).ceil().clamp(firstTile, totalTiles - 1);

    return Positioned.fill(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Opacity(
          opacity: 0.78,
          child: Stack(
            children: [
              for (var i = firstTile; i <= lastTile; i++)
                Positioned(
                  left: i * tileWidth,
                  top: 0,
                  bottom: 0,
                  width: math.max(1.0, math.min(tileWidth, clipWidth - i * tileWidth)),
                  child: _buildNearestThumb(
                    frames,
                    inSec + ((i + 0.5) / totalTiles) * durSec,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNearestThumb(List<({double timeSec, String path})> frames, double targetSec) {
    var best = frames.first;
    var bestDiff = (best.timeSec - targetSec).abs();
    for (final f in frames) {
      final d = (f.timeSec - targetSec).abs();
      if (d < bestDiff) {
        bestDiff = d;
        best = f;
      }
    }
    return Image.file(
      File(best.path),
      fit: BoxFit.cover,
      cacheHeight: 90,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  Widget _buildClipWidget(
    TimelineController ctrl,
    Clip clip,
    MediaAsset? asset,
    bool isVideo,
    double zoom,
    double trackHeight, {
    bool trackLocked = false,
  }) {
    final left = clip.startFrame * zoom;
    final width = math.max(6.0, clip.durationFrames * zoom);
    final isSelected = ctrl.isClipSelected(clip.id);
    final isLinked = clip.linkedClipId != null || clip.linkGroupId != null;
    final labelOverride =
        clip.labelColor != null ? EditorTheme.premiereLabels[clip.labelColor] : null;
    final baseColor = labelOverride ??
        (!isVideo
            ? EditorTheme.audioClip
            : (asset?.type == MediaType.composition
                ? Colors.teal
                : (asset?.type == MediaType.image ? EditorTheme.imageClip : EditorTheme.videoClip)));
    final wf = !isVideo ? ctrl.waveformForClip(clip) : null;
    final compObj = (asset?.type == MediaType.composition && asset?.compositionId != null)
        ? ctrl.project.compositions.where((c) => c.id == asset!.compositionId).firstOrNull
        : null;
    final baseLabel = compObj?.name ?? (asset?.filePath.split(RegExp(r'[\\/]')).last ?? clip.assetId);
    final isOffline = asset != null &&
        asset.type != MediaType.composition &&
        !File(asset.filePath).existsSync();
    final label = isOffline
        ? '[OFFLINE] $baseLabel'
        : (clip.isMulticam && clip.activeCameraTrackIndex != null)
            ? '$baseLabel [CAM ${clip.activeCameraTrackIndex! + 1}]'
            : baseLabel;
    final durTc = TimecodeMath.framesToTimecode(clip.durationFrames, ctrl.sequence.timebase);
    final tooltipMsg = '$label • $durTc${clip.disabled ? ' (Desativado)' : ''}';

    final clipBody = Opacity(
      opacity: clip.disabled ? 0.42 : 1.0,
      child: Container(
        decoration: BoxDecoration(
          color: baseColor.withValues(alpha: clip.disabled ? 0.55 : 0.92),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isSelected
                ? EditorTheme.bgVoid
                : (clip.disabled ? EditorTheme.border : EditorTheme.borderStrong),
            width: 1,
          ),
        ),
        foregroundDecoration: isSelected
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: EditorTheme.selection, width: 2),
              )
            : null,
        child: Stack(
          children: [
            if (wf != null)
              Positioned.fill(
                child: Builder(
                  builder: (ctx) {
                    final scrollOffset = _hScroll.hasClients ? _hScroll.offset : 0.0;
                    final viewportW = MediaQuery.sizeOf(ctx).width;
                    final visStart = (scrollOffset - left - 64.0).clamp(0.0, width);
                    final visEnd = (scrollOffset - left + viewportW + 64.0).clamp(visStart, width);
                    return CustomPaint(
                      painter: WaveformPainter(
                        peaks: wf,
                        inFrame: clip.inFrame,
                        outFrame: clip.outFrame,
                        timebase: ctrl.sequence.timebase,
                        ntsc: ctrl.sequence.ntsc,
                        visibleStartPx: visStart,
                        visibleEndPx: visEnd,
                      ),
                    );
                  },
                ),
              )
            else if (!isVideo)
              Positioned.fill(
                child: Center(
                  child: Container(
                    height: 1.0,
                    color: EditorTheme.waveform.withValues(alpha: 0.45),
                  ),
                ),
              ),
            if (isVideo && trackHeight >= 56.0 && width >= 36.0)
              _buildVideoClipThumbnails(ctrl, clip, asset, left, width, trackHeight),
            for (final marker in clip.markers)
              if (clip.inFrame <= marker.sourceFrame && marker.sourceFrame < clip.outFrame)
                Positioned(
                  left: ((marker.sourceFrame - clip.inFrame) * zoom - 6).clamp(0.0, math.max(0.0, width - 12)),
                  top: 1,
                  child: Tooltip(
                    message: marker.description.isEmpty
                        ? marker.title
                        : '${marker.title}\n${marker.description}',
                    child: GestureDetector(
                      onTap: () => _showClipMarkerDialog(ctrl, clip, existing: marker),
                      child: const Icon(Icons.bookmark, size: 13, color: EditorTheme.accentAmber),
                    ),
                  ),
                ),
            Positioned(
              left: 4,
              right: 4,
              top: 2,
              child: Align(
                alignment: Alignment.topLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: EditorTheme.bgVoid.withValues(alpha: 0.86),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (clip.disabled)
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: EditorTheme.bgPanel,
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(color: EditorTheme.borderStrong, width: 0.5),
                          ),
                          child: const Text(
                            'OFF',
                            style: TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.bold,
                              color: EditorTheme.textSecondary,
                            ),
                          ),
                        ),
                      if (isOffline)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(Icons.warning_amber_rounded, size: 12, color: EditorTheme.playhead),
                        ),
                      if (isLinked)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(Icons.link, size: 11, color: EditorTheme.textSecondary),
                        ),
                      Flexible(
                        child: Text(
                          clip.volumeDb != 0.0
                              ? '$label (${clip.volumeDb.toStringAsFixed(1)} dB)'
                              : label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10, color: EditorTheme.textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!trackLocked) ...[
              // Trim frontal
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 7,
                child: _HoverTrimHandle(
                  isLeft: true,
                  isSelected: isSelected,
                  onHorizontalDragStart: (d) {
                    _trimStartGlobalX = d.globalPosition.dx;
                    _trimInitialFrame = clip.startFrame;
                    ctrl.beginUndoGroup();
                  },
                  onHorizontalDragUpdate: (d) {
                    final totalDeltaFrames = ((d.globalPosition.dx - _trimStartGlobalX) / zoom).round();
                    ctrl.trimClipStart(clip.id, _trimInitialFrame + totalDeltaFrames);
                  },
                  onHorizontalDragEnd: (_) {
                    ctrl.clearSnapGuide();
                    ctrl.endUndoGroup();
                  },
                ),
              ),
              // Trim traseiro
              Positioned(
                right: 0,
                top: 0,
                bottom: 0,
                width: 7,
                child: _HoverTrimHandle(
                  isLeft: false,
                  isSelected: isSelected,
                  onHorizontalDragStart: (d) {
                    _trimStartGlobalX = d.globalPosition.dx;
                    _trimInitialFrame = clip.endFrame;
                    ctrl.beginUndoGroup();
                  },
                  onHorizontalDragUpdate: (d) {
                    final totalDeltaFrames = ((d.globalPosition.dx - _trimStartGlobalX) / zoom).round();
                    ctrl.trimClipEnd(clip.id, _trimInitialFrame + totalDeltaFrames);
                  },
                  onHorizontalDragEnd: (_) {
                    ctrl.clearSnapGuide();
                    ctrl.endUndoGroup();
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );

    final draggableClip = (ctrl.activeTool == EditorTool.select && !trackLocked)
        ? Draggable<_ClipDragPayload>(
            data: _ClipDragPayload(
              clipId: clip.id,
              isVideo: isVideo,
              widthPx: width,
              durationFrames: clip.durationFrames,
              label: label,
            ),
            feedback: Material(
              color: Colors.transparent,
              child: Container(
                width: width,
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: baseColor.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: EditorTheme.accentAmber, width: 1.5),
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    (ctrl.isClipSelected(clip.id) && ctrl.selectedClipIds.length > 1)
                        ? '$label (+${ctrl.selectedClipIds.length - 1} selecionados)'
                        : label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: Colors.white),
                  ),
                ),
              ),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: clipBody),
            onDragEnd: (_) => ctrl.clearSnapGuide(),
            onDraggableCanceled: (_, _) => ctrl.clearSnapGuide(),
            child: clipBody,
          )
        : clipBody;

    return Positioned(
      left: left,
      top: 4,
      bottom: 4,
      width: width,
      child: RepaintBoundary(
        child: Tooltip(
          message: tooltipMsg,
          waitDuration: const Duration(milliseconds: 500),
          child: DragTarget<TransformPreset>(
            onWillAcceptWithDetails: (_) => isVideo && !trackLocked,
            onAcceptWithDetails: (details) => ctrl.applyTransformPreset(clip.id, details.data),
            builder: (context, candidatePresets, _) {
              final isPresetHover = candidatePresets.isNotEmpty;
              final isReplaceHover = _hoverReplaceClipId == clip.id;
              Widget clipChild = draggableClip;
              if (isReplaceHover) {
                clipChild = Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: EditorTheme.accent, width: 2.5),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: draggableClip,
                    ),
                    Positioned(
                      right: 4,
                      top: 4,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                          decoration: BoxDecoration(
                            color: EditorTheme.accent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: const Text(
                            'Substituir',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              } else if (isPresetHover) {
                clipChild = Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: EditorTheme.accentAmber, width: 2.5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: draggableClip,
                );
              }
              return GestureDetector(
                onDoubleTap: () {
                  if (compObj != null) {
                    final innerFrame = (ctrl.playheadFrame >= clip.startFrame &&
                            ctrl.playheadFrame <= clip.endFrame)
                        ? clip.inFrame + (ctrl.playheadFrame - clip.startFrame)
                        : clip.inFrame;
                    ctrl.switchSequenceTab(compObj.id, targetPlayheadFrame: innerFrame);
                  }
                },
                onSecondaryTapDown: (details) =>
                    _showClipContextMenu(details.globalPosition, ctrl, clip),
                onTapDown: (details) {
                  final hw = HardwareKeyboard.instance;
                  if (ctrl.activeTool == EditorTool.trackSelect) {
                    _tappedSelectedClipId = null;
                    final clickFrame = clip.startFrame + (details.localPosition.dx / zoom).round();
                    ctrl.selectClipsFromFrame(
                      clickFrame,
                      backward: hw.isShiftPressed,
                    );
                    return;
                  }
                  final additive = hw.isControlPressed || hw.isShiftPressed;
                  final ignoreLinks = hw.isAltPressed || !ctrl.linkedSelectionEnabled;
                  final wasSelected = ctrl.selectedClipIds.contains(clip.id);
                  if (ctrl.activeTool == EditorTool.select && !additive && wasSelected) {
                    // Aguarda onTap para desselecionar caso o usuário não arraste
                    _tappedSelectedClipId = clip.id;
                  } else {
                    _tappedSelectedClipId = null;
                    ctrl.selectClip(
                      clip.id,
                      additive: additive,
                      includeLinked: !additive && !ignoreLinks,
                    );
                  }
                  if (ctrl.activeTool == EditorTool.razor && !trackLocked) {
                    final splitFrame = clip.startFrame + (details.localPosition.dx / zoom).round();
                    ctrl.splitAtFrame(clip.id, splitFrame);
                  }
                },
                onTap: () {
                  if (_tappedSelectedClipId == clip.id) {
                    _tappedSelectedClipId = null;
                    ctrl.clearSelection();
                  }
                },
                child: clipChild,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _HoverTrimHandle extends StatefulWidget {
  const _HoverTrimHandle({
    required this.isLeft,
    required this.isSelected,
    required this.onHorizontalDragStart,
    required this.onHorizontalDragUpdate,
    required this.onHorizontalDragEnd,
  });

  final bool isLeft;
  final bool isSelected;
  final GestureDragStartCallback onHorizontalDragStart;
  final GestureDragUpdateCallback onHorizontalDragUpdate;
  final GestureDragEndCallback onHorizontalDragEnd;

  @override
  State<_HoverTrimHandle> createState() => _HoverTrimHandleState();
}

class _HoverTrimHandleState extends State<_HoverTrimHandle> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final showEdge = _hovered || widget.isSelected;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: widget.onHorizontalDragStart,
        onHorizontalDragUpdate: widget.onHorizontalDragUpdate,
        onHorizontalDragEnd: widget.onHorizontalDragEnd,
        child: Align(
          alignment: widget.isLeft ? Alignment.centerLeft : Alignment.centerRight,
          child: Container(
            width: 2,
            color: showEdge ? Colors.white54 : Colors.transparent,
          ),
        ),
      ),
    );
  }
}
