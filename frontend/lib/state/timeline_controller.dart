import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/project_models.dart';
import '../services/preferences_service.dart';

enum EditorTool { select, razor, trackSelect }

enum TimelineScrollMode { center, page, off }

class _TriggerNotifier extends ChangeNotifier {
  void fire() => notifyListeners();
}

class _ClipboardClip {
  const _ClipboardClip({
    required this.clip,
    required this.trackIndex,
    required this.isVideo,
    required this.startOffset,
  });

  final Clip clip;
  final int trackIndex;
  final bool isVideo;
  final int startOffset;
}

class WaveformPeaks {
  const WaveformPeaks({
    required this.sampleRate,
    required this.samplesPerBin,
    required this.mins,
    required this.maxs,
  });

  final int sampleRate;
  final int samplesPerBin;
  final List<double> mins;
  final List<double> maxs;

  factory WaveformPeaks.fromJson(Map<String, dynamic> json) => WaveformPeaks(
        sampleRate: json['sample_rate'] as int,
        samplesPerBin: json['samples_per_bin'] as int,
        mins: (json['mins'] as List<dynamic>).map((e) => (e as num).toDouble()).toList(),
        maxs: (json['maxs'] as List<dynamic>).map((e) => (e as num).toDouble()).toList(),
      );
}

/// Gerencia o estado mutável da timeline com suporte a Undo/Redo, Navalha, Trim e Volume.
class TimelineController extends ChangeNotifier {
  TimelineController({Project? initialProject})
      : _project = initialProject ??
            Project(
              name: 'Novo Projeto',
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

  Project _project;
  final Map<String, WaveformPeaks> _waveforms = {};
  final Map<String, List<({double timeSec, String path})>> _filmstrips = {};
  final List<TransformPreset> _presets = [];
  final List<Project> _undoStack = [];
  final List<Project> _redoStack = [];
  late String _activeSequenceId = _project.sequence.id;
  late final List<String> _openSequenceIds = [_project.sequence.id];
  final ValueNotifier<int> playheadNotifier = ValueNotifier<int>(0);
  final ChangeNotifier zoomToFitTrigger = _TriggerNotifier();
  final List<_ClipboardClip> _clipboardClips = [];
  ({
    double scale,
    double posX,
    double posY,
    double rotationDeg,
    double volumeDb,
    String? labelColor,
  })? _copiedAttributes;

  int _playheadFrame = 0;
  int _manualSeekSerial = 0;
  double _zoomPixelsPerFrame = 2.0;
  double _trackHeight = 58.0;
  EditorTool _activeTool = EditorTool.select;
  final Set<String> _selectedClipIds = {};
  ({int startFrame, int endFrame, String trackId, bool isVideo})? _selectedGap;
  int? _rangeInFrame;
  int? _rangeOutFrame;
  bool _snappingEnabled = true;
  bool _linkedSelectionEnabled = true;
  bool _loopEnabled = false;
  TimelineScrollMode _scrollMode = TimelineScrollMode.center;
  int? _activeSnapGuideFrame;
  bool _isPlaying = false;
  double _playbackSpeed = 1.0;
  int _idCounter = 1;
  bool _inUndoGroup = false;
  bool _disposed = false;

  Project get project => _project;
  String get activeSequenceId => _activeSequenceId;
  List<Sequence> get openSequences {
    final byId = {
      _project.sequence.id: _project.sequence,
      for (final c in _project.compositions) c.id: c,
    };
    return [
      for (final id in _openSequenceIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  Sequence get sequence {
    if (_activeSequenceId == _project.sequence.id) return _project.sequence;
    return _project.compositions.where((c) => c.id == _activeSequenceId).firstOrNull ??
        _project.sequence;
  }
  Map<String, WaveformPeaks> get waveforms => _waveforms;
  Map<String, List<({double timeSec, String path})>> get filmstrips => _filmstrips;
  List<TransformPreset> get presets => List.unmodifiable(_presets);
  int get playheadFrame => _playheadFrame;
  int get manualSeekSerial => _manualSeekSerial;
  double get zoomPixelsPerFrame => _zoomPixelsPerFrame;
  double get trackHeight => _trackHeight;
  EditorTool get activeTool => _activeTool;
  Set<String> get selectedClipIds => Set.unmodifiable(_selectedClipIds);
  String? get selectedClipId => _selectedClipIds.isEmpty ? null : _selectedClipIds.first;
  ({int startFrame, int endFrame, String trackId, bool isVideo})? get selectedGap => _selectedGap;
  int? get rangeInFrame => _rangeInFrame;
  int? get rangeOutFrame => _rangeOutFrame;
  bool get snappingEnabled => _snappingEnabled;
  bool get linkedSelectionEnabled => _linkedSelectionEnabled;
  bool get loopEnabled => _loopEnabled;
  TimelineScrollMode get scrollMode => _scrollMode;
  int? get activeSnapGuideFrame => _activeSnapGuideFrame;
  bool get isPlaying => _isPlaying;
  double get playbackSpeed => _playbackSpeed;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  bool get hasClipboardClips => _clipboardClips.isNotEmpty;
  bool get hasCopiedAttributes => _copiedAttributes != null;

  bool isTrackLocked(String trackId, {required bool isVideo}) {
    final tracks = isVideo ? sequence.videoTracks : sequence.audioTracks;
    for (final t in tracks) {
      if (t.id == trackId) return t.locked;
    }
    return false;
  }

  bool isClipOnLockedTrack(String clipId) {
    final loc = _findClipLocation(clipId);
    return loc?.track.locked ?? false;
  }

  bool isClipSelected(String clipId) => _selectedClipIds.contains(clipId);

  String _nextId(String prefix) => '$prefix-${_idCounter++}-${DateTime.now().microsecondsSinceEpoch}';

  void beginUndoGroup() {
    if (_inUndoGroup) return;
    _pushUndo();
    _inUndoGroup = true;
  }

  void endUndoGroup() {
    _inUndoGroup = false;
  }

  void _pushUndo() {
    if (_inUndoGroup) return;
    _undoStack.add(_project);
    if (_undoStack.length > 50) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    _inUndoGroup = false;
    _redoStack.add(_project);
    _project = _undoStack.removeLast();
    _pruneSelection();
    notifyListeners();
  }

  void redo() {
    if (_redoStack.isEmpty) return;
    _inUndoGroup = false;
    _undoStack.add(_project);
    _project = _redoStack.removeLast();
    _pruneSelection();
    notifyListeners();
  }

  void _pruneSelection() {
    final validIds = <String>{
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
        for (final c in t.clips) c.id,
    };
    _selectedClipIds.removeWhere((id) => !validIds.contains(id));
  }

  void setTool(EditorTool tool) {
    if (_activeTool == tool) return;
    _activeTool = tool;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    zoomToFitTrigger.dispose();
    playheadNotifier.dispose();
    super.dispose();
  }

  void requestZoomToFit() {
    (zoomToFitTrigger as _TriggerNotifier).fire();
  }

  void setPlayhead(int frame, {bool notifyTimeline = true, bool fromPlaybackTicker = false}) {
    final next = math.max(0, frame);
    if (!fromPlaybackTicker) {
      _manualSeekSerial++;
    }
    if (_playheadFrame == next) {
      if (!fromPlaybackTicker) playheadNotifier.notifyListeners();
      return;
    }
    _playheadFrame = next;
    playheadNotifier.value = next;
    if (notifyTimeline) {
      notifyListeners();
    }
  }

  void setSequenceResolution(int width, int height) {
    final w = width.clamp(16, 7680);
    final h = height.clamp(16, 7680);
    if (w == sequence.width && h == sequence.height) return;
    _pushUndo();
    _replaceSequence(Sequence(
      id: sequence.id,
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: w,
      height: h,
      videoTracks: sequence.videoTracks,
      audioTracks: sequence.audioTracks,
    ));
  }

  void selectClipsFromFrame(int frame, {required bool backward}) {
    final hits = <String>{};
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (backward ? (c.startFrame < frame) : (c.endFrame > frame)) {
          hits.add(c.id);
        }
      }
    }
    _selectedGap = null;
    _selectedClipIds
      ..clear()
      ..addAll(hits);
    notifyListeners();
  }

  void addAssetRangeToTimeline(
    MediaAsset asset, {
    required int startFrame,
    required int inFrame,
    required int outFrame,
    MediaDragMode mode = MediaDragMode.both,
  }) {
    final safeStart = math.max(0, startFrame);
    final safeIn = inFrame.clamp(0, math.max(0, asset.durationFrames - 1)).toInt();
    final safeOut = outFrame.clamp(safeIn + 1, math.max(safeIn + 1, asset.durationFrames)).toInt();
    final dur = safeOut - safeIn;

    _pushUndo();
    var vTracks = List<Track>.from(sequence.videoTracks);
    var aTracks = List<Track>.from(sequence.audioTracks);

    if (asset.type == MediaType.video) {
      final includeVideo = mode != MediaDragMode.audioOnly;
      final includeAudio = mode != MediaDragMode.videoOnly;
      final streamCount = includeAudio ? asset.effectiveAudioStreams : 0;
      final hasAudio = streamCount > 0 && aTracks.any((t) => !t.locked);
      final vClipId = includeVideo ? _nextId('vc') : null;
      final groupId = (hasAudio && (streamCount > 1 || includeVideo))
          ? (streamCount > 1 ? _nextId('grp') : null)
          : null;

      final audioIds = hasAudio
          ? _appendAudioStreamClips(
              aTracks,
              asset,
              startFrame: safeStart,
              inFrame: safeIn,
              outFrame: safeOut,
              streamCount: streamCount,
              primaryVideoClipId: vClipId,
              linkGroupId: groupId,
            )
          : const <String>[];

      if (includeVideo && vClipId != null && vTracks.isNotEmpty && !vTracks[0].locked) {
        vTracks[0] = _withAddedClip(
          vTracks[0],
          Clip(
            id: vClipId,
            assetId: asset.id,
            startFrame: safeStart,
            endFrame: safeStart + dur,
            inFrame: safeIn,
            outFrame: safeOut,
            linkedClipId: audioIds.isNotEmpty ? audioIds.first : null,
            linkGroupId: groupId,
          ),
        );
      }
      _selectedClipIds.clear();
      if (vClipId != null) _selectedClipIds.add(vClipId);
      _selectedClipIds.addAll(audioIds);
    } else if (asset.type == MediaType.image) {
      final targetIdx = vTracks.length > 1 ? 1 : 0;
      if (vTracks.isNotEmpty && !vTracks[targetIdx].locked) {
        final iClip = Clip(
          id: _nextId('ic'),
          assetId: asset.id,
          startFrame: safeStart,
          endFrame: safeStart + dur,
          inFrame: safeIn,
          outFrame: safeOut,
        );
        vTracks[targetIdx] = _withAddedClip(vTracks[targetIdx], iClip);
        _selectedClipIds
          ..clear()
          ..add(iClip.id);
      }
    } else if (asset.type == MediaType.audio && aTracks.isNotEmpty && !aTracks[0].locked) {
      final aClip = Clip(
        id: _nextId('ac'),
        assetId: asset.id,
        startFrame: safeStart,
        endFrame: safeStart + dur,
        inFrame: safeIn,
        outFrame: safeOut,
      );
      aTracks[0] = _withAddedClip(aTracks[0], aClip);
      _selectedClipIds
        ..clear()
        ..add(aClip.id);
    }

    _replaceSequence(Sequence(
      id: sequence.id,
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void setZoom(double pixelsPerFrame) {
    _zoomPixelsPerFrame = pixelsPerFrame.clamp(0.005, 16.0);
    notifyListeners();
  }

  Future<void> loadPersistedPresets() async {
    final loaded = await PreferencesService.loadTransformPresets();
    if (_disposed || loaded.isEmpty) return;
    _presets
      ..clear()
      ..addAll(loaded);
    notifyListeners();
  }

  void addTransformPreset(TransformPreset preset) {
    _presets.add(preset);
    PreferencesService.saveTransformPresets(_presets);
    notifyListeners();
  }

  void removeTransformPreset(String presetId) {
    _presets.removeWhere((p) => p.id == presetId);
    PreferencesService.saveTransformPresets(_presets);
    notifyListeners();
  }

  void setClipTransform(
    String clipId, {
    double? scale,
    double? posX,
    double? posY,
    double? rotationDeg,
  }) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;
    _pushUndo();
    _updateClipInTracks(
      target.copyWith(
        scale: scale?.clamp(0.05, 5.0),
        posX: posX,
        posY: posY,
        rotationDeg: rotationDeg,
      ),
    );
  }

  /// Aplica um TransformPreset ao clipe alvo (e a todos selecionados se o alvo fizer parte da seleção).
  void applyTransformPreset(String clipId, TransformPreset preset) {
    final target = _findClip(clipId);
    if (target == null) return;
    final candidates = _selectedClipIds.contains(clipId) ? _selectedClipIds : {clipId};
    final targets = candidates.where((id) => !isClipOnLockedTrack(id)).toSet();
    final hasUnlockedVideoTarget = sequence.videoTracks.any(
      (t) => !t.locked && t.clips.any((c) => targets.contains(c.id)),
    );
    if (!hasUnlockedVideoTarget) return;

    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => targets.contains(c.id)
                        ? c.copyWith(
                            scale: preset.scale ?? c.scale,
                            posX: preset.posX ?? c.posX,
                            posY: preset.posY ?? c.posY,
                            rotationDeg: preset.rotationDeg ?? c.rotationDeg,
                          )
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      id: sequence.id,
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: sequence.audioTracks,
    ));
  }

  void setTrackHeightById(String trackId, double height, {required bool isVideo}) {
    final clamped = height.clamp(36.0, 160.0);
    final vTracks = isVideo
        ? sequence.videoTracks
            .map((t) => t.id == trackId ? _copyTrack(t, height: clamped) : t)
            .toList()
        : sequence.videoTracks;
    final aTracks = !isVideo
        ? sequence.audioTracks
            .map((t) => t.id == trackId ? _copyTrack(t, height: clamped) : t)
            .toList()
        : sequence.audioTracks;
    _replaceSequence(Sequence(
      id: sequence.id,
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void setSelectedClipsLabel(String? labelColor) {
    if (_selectedClipIds.isEmpty) return;
    final hasUnlocked = [...sequence.videoTracks, ...sequence.audioTracks].any(
      (t) => !t.locked && t.clips.any((c) => _selectedClipIds.contains(c.id)),
    );
    if (!hasUnlocked) return;
    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => _selectedClipIds.contains(c.id)
                        ? c.copyWith(
                            labelColor: labelColor,
                            clearLabelColor: labelColor == null,
                          )
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      id: sequence.id,
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  void addMarkerToClip(
    String clipId, {
    required int sourceFrame,
    required String title,
    String description = '',
  }) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;
    _pushUndo();
    final marker = ClipMarker(
      id: _nextId('mk'),
      sourceFrame: sourceFrame,
      title: title,
      description: description,
    );
    _updateClipInTracks(target.copyWith(markers: [...target.markers, marker]));
  }

  void updateMarker(String clipId, ClipMarker updated) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;
    _pushUndo();
    _updateClipInTracks(
      target.copyWith(
        markers: target.markers.map((m) => m.id == updated.id ? updated : m).toList(),
      ),
    );
  }

  void removeMarker(String clipId, String markerId) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;
    _pushUndo();
    _updateClipInTracks(
      target.copyWith(
        markers: target.markers.where((m) => m.id != markerId).toList(),
      ),
    );
  }

  void setTrackHeight(double height) {
    _trackHeight = height.clamp(36.0, 140.0);
    notifyListeners();
  }

  void setFilmstrip(String assetId, List<({double timeSec, String path})> frames) {
    _filmstrips[assetId] = frames;
    notifyListeners();
  }

  void toggleSnapping() {
    _snappingEnabled = !_snappingEnabled;
    if (!_snappingEnabled) _activeSnapGuideFrame = null;
    notifyListeners();
  }

  void toggleLinkedSelection() {
    _linkedSelectionEnabled = !_linkedSelectionEnabled;
    notifyListeners();
  }

  void toggleLoopPlayback() {
    _loopEnabled = !_loopEnabled;
    notifyListeners();
  }

  void setScrollMode(TimelineScrollMode mode) {
    if (_scrollMode == mode) return;
    _scrollMode = mode;
    notifyListeners();
  }

  void cycleScrollMode() {
    switch (_scrollMode) {
      case TimelineScrollMode.center:
        _scrollMode = TimelineScrollMode.page;
      case TimelineScrollMode.page:
        _scrollMode = TimelineScrollMode.off;
      case TimelineScrollMode.off:
        _scrollMode = TimelineScrollMode.center;
    }
    notifyListeners();
  }

  void clearSnapGuide() {
    if (_activeSnapGuideFrame == null) return;
    _activeSnapGuideFrame = null;
    notifyListeners();
  }

  /// Atualiza a linha guia de alinhamento em tempo real durante o arrasto (sem mover ainda).
  void previewSnapAt(int candidateFrame, {Set<String> excludeClipIds = const {}, int? clipDuration}) {
    final prev = _activeSnapGuideFrame;
    snapFrame(
      candidateFrame,
      excludeClipIds: excludeClipIds,
      clipDuration: clipDuration,
      updateGuide: true,
    );
    if (_activeSnapGuideFrame != prev) {
      notifyListeners();
    }
  }

  /// Calcula o encaixe magnético (snap) de um frame candidato às bordas de clipes e agulha.
  int snapFrame(int candidateFrame, {Set<String> excludeClipIds = const {}, int? clipDuration, bool updateGuide = false}) {
    final safeCandidate = math.max(0, candidateFrame);
    if (!_snappingEnabled) {
      if (updateGuide) _activeSnapGuideFrame = null;
      return safeCandidate;
    }

    final threshold = math.max(2, (10 / _zoomPixelsPerFrame).round());
    final anchors = <int>{0, _playheadFrame};
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      for (final c in t.clips) {
        if (excludeClipIds.contains(c.id)) continue;
        anchors.add(c.startFrame);
        anchors.add(c.endFrame);
      }
    }

    int bestStart = safeCandidate;
    int bestDist = threshold + 1;
    int? matchedAnchor;

    for (final anchor in anchors) {
      final dStart = (safeCandidate - anchor).abs();
      if (dStart < bestDist) {
        bestDist = dStart;
        bestStart = anchor;
        matchedAnchor = anchor;
      }
      if (clipDuration != null && clipDuration > 0) {
        final dEnd = (safeCandidate + clipDuration - anchor).abs();
        if (dEnd < bestDist && anchor - clipDuration >= 0) {
          bestDist = dEnd;
          bestStart = anchor - clipDuration;
          matchedAnchor = anchor;
        }
      }
    }
    if (updateGuide) {
      _activeSnapGuideFrame = matchedAnchor;
    }
    return math.max(0, bestStart);
  }

  void selectClips(Iterable<String> clipIds, {bool additive = false}) {
    if (!additive) _selectedClipIds.clear();
    _selectedClipIds.addAll(clipIds);
    notifyListeners();
  }

  void selectAllClips() {
    _selectedGap = null;
    _selectedClipIds
      ..clear()
      ..addAll([
        for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
          for (final c in t.clips) c.id,
      ]);
    notifyListeners();
  }

  void clearSelection() {
    if (_selectedClipIds.isEmpty && _selectedGap == null) return;
    _selectedClipIds.clear();
    _selectedGap = null;
    notifyListeners();
  }

  void goToStart() {
    _isPlaying = false;
    _playheadFrame = 0;
    playheadNotifier.value = 0;
    notifyListeners();
  }

  void goToEnd() {
    _isPlaying = false;
    _playheadFrame = sequence.durationFrames;
    playheadNotifier.value = _playheadFrame;
    notifyListeners();
  }

  void jumpToPreviousCut() {
    final cuts = _collectCutPoints();
    for (var i = cuts.length - 1; i >= 0; i--) {
      if (cuts[i] < _playheadFrame) {
        _isPlaying = false;
        _playheadFrame = cuts[i];
        playheadNotifier.value = _playheadFrame;
        notifyListeners();
        return;
      }
    }
  }

  void jumpToNextCut() {
    final cuts = _collectCutPoints();
    for (final cut in cuts) {
      if (cut > _playheadFrame) {
        _isPlaying = false;
        _playheadFrame = cut;
        playheadNotifier.value = _playheadFrame;
        notifyListeners();
        return;
      }
    }
  }

  List<int> _collectCutPoints() {
    final pts = <int>{0};
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      for (final c in t.clips) {
        pts.add(c.startFrame);
        pts.add(c.endFrame);
      }
    }
    final sorted = pts.toList()..sort();
    return sorted;
  }

  List<int> _collectMarkerTimelineFrames() {
    final frames = <int>{};
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      for (final c in t.clips) {
        for (final m in c.markers) {
          if (c.inFrame <= m.sourceFrame && m.sourceFrame < c.outFrame) {
            frames.add(c.startFrame + (m.sourceFrame - c.inFrame));
          }
        }
      }
    }
    final sorted = frames.toList()..sort();
    return sorted;
  }

  void jumpToPreviousMarker() {
    final markers = _collectMarkerTimelineFrames();
    for (var i = markers.length - 1; i >= 0; i--) {
      if (markers[i] < _playheadFrame) {
        _isPlaying = false;
        _playheadFrame = markers[i];
        playheadNotifier.value = _playheadFrame;
        notifyListeners();
        return;
      }
    }
    if (_isPlaying) {
      _isPlaying = false;
      notifyListeners();
    }
  }

  void jumpToNextMarker() {
    final markers = _collectMarkerTimelineFrames();
    for (final m in markers) {
      if (m > _playheadFrame) {
        _isPlaying = false;
        _playheadFrame = m;
        playheadNotifier.value = _playheadFrame;
        notifyListeners();
        return;
      }
    }
    if (_isPlaying) {
      _isPlaying = false;
      notifyListeners();
    }
  }

  void seekToClipMarker(Clip clip, ClipMarker marker) {
    if (marker.sourceFrame >= clip.inFrame && marker.sourceFrame < clip.outFrame) {
      setPlayhead(clip.startFrame + (marker.sourceFrame - clip.inFrame));
    }
  }

  void selectClip(String? clipId, {bool additive = false, bool includeLinked = true}) {
    _selectedGap = null;
    if (clipId == null) {
      _selectedClipIds.clear();
      notifyListeners();
      return;
    }

    final cluster = includeLinked ? _linkedClusterIds(clipId) : {clipId};
    if (additive) {
      if (_selectedClipIds.contains(clipId)) {
        _selectedClipIds.removeAll(cluster);
      } else {
        _selectedClipIds.addAll(cluster);
      }
    } else {
      _selectedClipIds
        ..clear()
        ..addAll(cluster);
    }
    notifyListeners();
  }

  void selectGapAt(String trackId, bool isVideo, int frame) {
    final track = (isVideo ? sequence.videoTracks : sequence.audioTracks)
        .where((t) => t.id == trackId)
        .firstOrNull;
    if (track == null || track.clips.isEmpty) return;

    final sorted = [...track.clips]..sort((a, b) => a.startFrame.compareTo(b.startFrame));
    int prevEnd = 0;
    for (final c in sorted) {
      if (frame >= prevEnd && frame < c.startFrame && c.startFrame > prevEnd) {
        _selectedClipIds.clear();
        _selectedGap = (startFrame: prevEnd, endFrame: c.startFrame, trackId: trackId, isVideo: isVideo);
        notifyListeners();
        return;
      }
      if (c.endFrame > prevEnd) prevEnd = c.endFrame;
    }
    _selectedGap = null;
    notifyListeners();
  }

  /// Remove uma lacuna específica deslocando todos os clipes posteriores para a esquerda.
  void removeSelectedGap() {
    final gap = _selectedGap;
    if (gap == null) return;
    if (isTrackLocked(gap.trackId, isVideo: gap.isVideo)) return;
    final gapLen = gap.endFrame - gap.startFrame;
    if (gapLen <= 0) return;

    _pushUndo();
    List<Track> shiftAfter(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => c.startFrame >= gap.endFrame
                        ? c.copyWith(
                            startFrame: c.startFrame - gapLen,
                            endFrame: c.endFrame - gapLen,
                          )
                        : c)
                    .toList(),
              ))
        .toList();

    _selectedGap = null;
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: shiftAfter(sequence.videoTracks),
      audioTracks: shiftAfter(sequence.audioTracks),
    ));
  }

  /// Fecha todas as lacunas globais onde nenhuma faixa possui clipe, juntando os blocos.
  void closeAllGaps() {
    final allClips = [
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) ...t.clips,
    ];
    if (allClips.isEmpty) return;

    // Mescla intervalos ocupados em qualquer faixa
    final intervals = allClips.map((c) => (c.startFrame, c.endFrame)).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    final merged = <(int, int)>[];
    for (final iv in intervals) {
      if (merged.isEmpty || iv.$1 > merged.last.$2) {
        merged.add(iv);
      } else if (iv.$2 > merged.last.$2) {
        merged[merged.length - 1] = (merged.last.$1, iv.$2);
      }
    }

    // Calcula quanto cada intervalo ocupado deve ser deslocado para a esquerda
    final shiftForInterval = <(int, int, int)>[];
    var cursor = 0;
    var anyGap = false;
    for (final (s, e) in merged) {
      final shift = s - cursor;
      if (shift > 0) anyGap = true;
      shiftForInterval.add((s, e, shift));
      cursor += (e - s);
    }
    if (!anyGap) return;

    int shiftOf(int startFrame) {
      for (final (s, e, shift) in shiftForInterval) {
        if (startFrame >= s && startFrame < e) return shift;
      }
      return 0;
    }

    var anyUnlockedMoved = false;
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (shiftOf(c.startFrame) > 0) {
          anyUnlockedMoved = true;
          break;
        }
      }
      if (anyUnlockedMoved) break;
    }
    if (!anyUnlockedMoved) return;

    _pushUndo();
    List<Track> compactTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips.map((c) {
                  final sh = shiftOf(c.startFrame);
                  return sh == 0
                      ? c
                      : c.copyWith(startFrame: c.startFrame - sh, endFrame: c.endFrame - sh);
                }).toList(),
              ))
        .toList();

    _selectedGap = null;
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: compactTracks(sequence.videoTracks),
      audioTracks: compactTracks(sequence.audioTracks),
    ));
  }

  void relocateAsset(String assetId, String newFilePath) {
    _pushUndo();
    _project = Project(
      version: _project.version,
      name: _project.name,
      assets: _project.assets
          .map((a) => a.id == assetId
              ? MediaAsset(
                  id: a.id,
                  type: a.type,
                  filePath: newFilePath,
                  proxyPath: a.proxyPath,
                  compositionId: a.compositionId,
                  width: a.width,
                  height: a.height,
                  fpsNum: a.fpsNum,
                  fpsDen: a.fpsDen,
                  sampleRate: a.sampleRate,
                  channels: a.channels,
                  audioStreams: a.audioStreams,
                  durationFrames: a.durationFrames,
                )
              : a)
          .toList(),
      sequence: _project.sequence,
      compositions: _project.compositions,
    );
    notifyListeners();
  }

  void updateAssetProxyPath(String assetId, String? newProxyPath) {
    _project = Project(
      version: _project.version,
      name: _project.name,
      assets: _project.assets
          .map((a) => a.id == assetId
              ? MediaAsset(
                  id: a.id,
                  type: a.type,
                  filePath: a.filePath,
                  proxyPath: newProxyPath,
                  compositionId: a.compositionId,
                  width: a.width,
                  height: a.height,
                  fpsNum: a.fpsNum,
                  fpsDen: a.fpsDen,
                  sampleRate: a.sampleRate,
                  channels: a.channels,
                  audioStreams: a.audioStreams,
                  durationFrames: a.durationFrames,
                )
              : a)
          .toList(),
      sequence: _project.sequence,
      compositions: _project.compositions,
    );
    notifyListeners();
  }

  void removeAsset(String assetId) {
    _pushUndo();
    final updatedAssets = _project.assets.where((a) => a.id != assetId).toList();
    _waveforms.remove(assetId);
    final removedClipIds = <String>{
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
        for (final c in t.clips)
          if (c.assetId == assetId) c.id,
    };
    _selectedClipIds.removeAll(removedClipIds);

    List<Track> cleanTracks(List<Track> tracks) => tracks
        .map((t) => _copyTrack(
              t,
              clips: t.clips
                  .where((c) => c.assetId != assetId)
                  .map((c) => c.linkedClipId != null && removedClipIds.contains(c.linkedClipId)
                      ? c.copyWith(clearLinkedClip: true)
                      : c)
                  .toList(),
            ))
        .toList();

    _project = Project(
      version: _project.version,
      name: _project.name,
      assets: updatedAssets,
      sequence: Sequence(
        name: sequence.name,
        timebase: sequence.timebase,
        ntsc: sequence.ntsc,
        width: sequence.width,
        height: sequence.height,
        videoTracks: cleanTracks(sequence.videoTracks),
        audioTracks: cleanTracks(sequence.audioTracks),
      ),
    );
    notifyListeners();
  }

  int removeUnusedAssets() {
    final usedIds = <String>{};
    for (final seq in [_project.sequence, ..._project.compositions]) {
      for (final t in [...seq.videoTracks, ...seq.audioTracks]) {
        for (final c in t.clips) {
          usedIds.add(c.assetId);
        }
      }
    }
    final unusedIds = <String>{
      for (final a in _project.assets)
        if (!usedIds.contains(a.id)) a.id,
    };
    if (unusedIds.isEmpty) return 0;

    _pushUndo();
    for (final id in unusedIds) {
      _waveforms.remove(id);
      _filmstrips.remove(id);
    }
    _project = Project(
      version: _project.version,
      name: _project.name,
      assets: _project.assets.where((a) => !unusedIds.contains(a.id)).toList(),
      sequence: _project.sequence,
      compositions: _project.compositions,
    );
    notifyListeners();
    return unusedIds.length;
  }

  void setRangeIn(int? frame) {
    _rangeInFrame = frame == null ? null : math.max(0, frame);
    if (_rangeInFrame != null && _rangeOutFrame != null && _rangeOutFrame! <= _rangeInFrame!) {
      _rangeOutFrame = null;
    }
    notifyListeners();
  }

  void setRangeOut(int? frame) {
    _rangeOutFrame = frame == null ? null : math.max(0, frame);
    if (_rangeInFrame != null && _rangeOutFrame != null && _rangeOutFrame! <= _rangeInFrame!) {
      _rangeInFrame = null;
    }
    notifyListeners();
  }

  void clearRange() {
    _rangeInFrame = null;
    _rangeOutFrame = null;
    notifyListeners();
  }

  void setPlaying(bool playing, {double? speed}) {
    _isPlaying = playing;
    if (speed != null) _playbackSpeed = speed;
    notifyListeners();
  }

  void setPlaybackSpeed(double speed) {
    _playbackSpeed = speed;
    notifyListeners();
  }

  void stepFrame(int delta) {
    _isPlaying = false;
    _playheadFrame = math.max(0, _playheadFrame + delta);
    playheadNotifier.value = _playheadFrame;
    notifyListeners();
  }

  /// Controle estilo J/K/L do Premiere para acelerar ou retroceder.
  void shuttle({required bool forward}) {
    const forwardSpeeds = [1.0, 2.0, 4.0, 8.0];
    const reverseSpeeds = [-1.0, -2.0, -4.0, -8.0];

    if (forward) {
      if (!_isPlaying || _playbackSpeed <= 0) {
        _playbackSpeed = 1.0;
      } else {
        final idx = forwardSpeeds.indexOf(_playbackSpeed);
        _playbackSpeed = idx >= 0 && idx + 1 < forwardSpeeds.length
            ? forwardSpeeds[idx + 1]
            : forwardSpeeds.last;
      }
    } else {
      if (!_isPlaying || _playbackSpeed >= 0) {
        _playbackSpeed = -2.0;
      } else {
        final idx = reverseSpeeds.indexOf(_playbackSpeed);
        _playbackSpeed = idx >= 0 && idx + 1 < reverseSpeeds.length
            ? reverseSpeeds[idx + 1]
            : reverseSpeeds.last;
      }
    }
    _isPlaying = true;
    notifyListeners();
  }

  static String waveformKey(String assetId, [int audioStreamIndex = 0]) =>
      audioStreamIndex <= 0 ? assetId : '$assetId#a$audioStreamIndex';

  WaveformPeaks? waveformForClip(Clip clip) =>
      _waveforms[waveformKey(clip.assetId, clip.audioStreamIndex)] ??
      (clip.audioStreamIndex == 0 ? _waveforms[clip.assetId] : null);

  void registerAsset(
    MediaAsset asset, {
    WaveformPeaks? waveform,
    int audioStreamIndex = 0,
  }) {
    final exists = _project.assets.any((a) => a.id == asset.id);
    if (!exists) {
      _project = Project(
        version: _project.version,
        name: _project.name,
        assets: [..._project.assets, asset],
        sequence: _project.sequence,
      );
    }
    if (waveform != null) {
      _waveforms[waveformKey(asset.id, audioStreamIndex)] = waveform;
    }
    notifyListeners();
  }

  void loadProject(Project project) {
    _undoStack.clear();
    _redoStack.clear();
    _waveforms.clear();
    _filmstrips.clear();
    _selectedClipIds.clear();
    _selectedGap = null;
    _clipboardClips.clear();
    _rangeInFrame = null;
    _rangeOutFrame = null;
    _playheadFrame = 0;
    playheadNotifier.value = 0;
    _isPlaying = false;
    _project = project;
    _activeSequenceId = project.sequence.id;
    _openSequenceIds
      ..clear()
      ..add(project.sequence.id);
    notifyListeners();
  }

  void switchSequenceTab(String seqId, {int? targetPlayheadFrame}) {
    if (_activeSequenceId == seqId) {
      if (targetPlayheadFrame != null) {
        _playheadFrame = math.max(0, targetPlayheadFrame);
        playheadNotifier.value = _playheadFrame;
        notifyListeners();
      }
      return;
    }
    if (!_openSequenceIds.contains(seqId)) {
      _openSequenceIds.add(seqId);
    }
    _activeSequenceId = seqId;
    _selectedClipIds.clear();
    _selectedGap = null;
    _isPlaying = false;
    _playheadFrame = math.max(0, targetPlayheadFrame ?? 0);
    playheadNotifier.value = _playheadFrame;
    notifyListeners();
  }

  void closeSequenceTab(String seqId) {
    if (seqId == _project.sequence.id) return;
    _openSequenceIds.remove(seqId);
    if (_activeSequenceId == seqId) {
      _activeSequenceId = _project.sequence.id;
      _selectedClipIds.clear();
      _selectedGap = null;
      _isPlaying = false;
      _playheadFrame = 0;
      playheadNotifier.value = 0;
    }
    notifyListeners();
  }

  /// Cria uma Pré-Composição (Nested Sequence) a partir dos clipes selecionados.
  void createCompositionFromSelection({String? name}) {
    if (_selectedClipIds.isEmpty) return;
    final selectedSet = <String>{
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
        if (!t.locked)
          for (final c in t.clips)
            if (_selectedClipIds.contains(c.id)) c.id,
    };
    if (selectedSet.isEmpty) return;
    final targetVIdx = sequence.videoTracks.indexWhere((t) => !t.locked);
    if (targetVIdx == -1) return;

    int? minStart;
    int? maxEnd;
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (selectedSet.contains(c.id)) {
          minStart = minStart == null ? c.startFrame : math.min(minStart, c.startFrame);
          maxEnd = maxEnd == null ? c.endFrame : math.max(maxEnd, c.endFrame);
        }
      }
    }
    if (minStart == null || maxEnd == null) return;
    final baseStart = minStart;

    _pushUndo();
    final compId = _nextId('comp');
    final compIndex = _project.compositions.length + 1;
    final compName = name ?? 'Pré-Composição $compIndex';

    List<Track> extractTracks(List<Track> tracks, String prefix) {
      final result = <Track>[];
      for (final t in tracks) {
        if (t.locked) continue;
        final chosen = t.clips
            .where((c) => selectedSet.contains(c.id))
            .map((c) => c.copyWith(
                  startFrame: c.startFrame - baseStart,
                  endFrame: c.endFrame - baseStart,
                ))
            .toList();
        if (chosen.isNotEmpty) {
          result.add(Track(
            id: _nextId(prefix),
            index: result.length,
            name: '${prefix.toUpperCase()}${result.length + 1}',
            volumeDb: t.volumeDb,
            muted: t.muted,
            clips: chosen,
          ));
        }
      }
      if (result.isEmpty) {
        result.add(Track(id: _nextId(prefix), index: 0, name: '${prefix.toUpperCase()}1'));
      }
      return result;
    }

    final compSeq = Sequence(
      id: compId,
      name: compName,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: extractTracks(sequence.videoTracks, 'v'),
      audioTracks: extractTracks(sequence.audioTracks, 'a'),
    );

    final duration = math.max(1, maxEnd - minStart);
    final compAsset = MediaAsset(
      id: _nextId('comp_asset'),
      type: MediaType.composition,
      filePath: 'comp://$compId',
      compositionId: compId,
      width: sequence.width,
      height: sequence.height,
      durationFrames: duration,
    );

    // Remove clipes originais (apenas faixas desbloqueadas) e insere o clipe da composição na primeira faixa de vídeo desbloqueada
    List<Track> removeSelected(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? _copyTrack(
                t,
                clips: t.clips
                    .map((c) => c.linkedClipId != null && selectedSet.contains(c.linkedClipId)
                        ? c.copyWith(clearLinkedClip: true)
                        : c)
                    .toList(),
              )
            : _copyTrack(
                t,
                clips: t.clips
                    .where((c) => !selectedSet.contains(c.id))
                    .map((c) => c.linkedClipId != null && selectedSet.contains(c.linkedClipId)
                        ? c.copyWith(clearLinkedClip: true)
                        : c)
                    .toList(),
              ))
        .toList();

    var vTracks = removeSelected(sequence.videoTracks);
    final aTracks = removeSelected(sequence.audioTracks);
    final compClip = Clip(
      id: _nextId('cc'),
      assetId: compAsset.id,
      startFrame: minStart,
      endFrame: minStart + duration,
      inFrame: 0,
      outFrame: duration,
    );
    vTracks[targetVIdx] = _withAddedClip(vTracks[targetVIdx], compClip);

    _selectedClipIds
      ..clear()
      ..add(compClip.id);

    final updatedSeq = Sequence(
      id: sequence.id,
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    );

    _project = Project(
      version: _project.version,
      name: _project.name,
      assets: [..._project.assets, compAsset],
      sequence: _activeSequenceId == _project.sequence.id ? updatedSeq : _project.sequence,
      compositions: [
        if (_activeSequenceId == _project.sequence.id)
          ..._project.compositions
        else
          for (final c in _project.compositions) c.id == updatedSeq.id ? updatedSeq : c,
        compSeq,
      ],
    );
    if (!_openSequenceIds.contains(compId)) {
      _openSequenceIds.add(compId);
    }
    notifyListeners();
  }

  /// Ativa/desativa Múltiplas Câmeras em um clipe de composição e define a faixa de vídeo ativa.
  void setClipMulticam(String clipId, {required bool isMulticam, int? activeCameraTrackIndex}) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;
    _pushUndo();
    _updateClipInTracks(
      target.copyWith(
        isMulticam: isMulticam,
        activeCameraTrackIndex: activeCameraTrackIndex,
        clearActiveCamera: !isMulticam && activeCameraTrackIndex == null,
      ),
    );
  }

  /// Troca a câmera ativa (0..8) da composição sob a agulha atual.
  void switchMulticamAngleAtPlayhead(int cameraIndex) {
    if (cameraIndex < 0) return;
    final assetsById = {for (final a in _project.assets) a.id: a};
    final compsById = {for (final c in _project.compositions) c.id: c};

    Clip? targetClip;
    for (final track in sequence.videoTracks.reversed) {
      if (track.locked) continue;
      for (final clip in track.clips) {
        if (_playheadFrame >= clip.startFrame && _playheadFrame < clip.endFrame) {
          final asset = assetsById[clip.assetId];
          if (asset?.type == MediaType.composition && asset?.compositionId != null) {
            final comp = compsById[asset!.compositionId];
            if (comp != null && cameraIndex < comp.videoTracks.length) {
              targetClip = clip;
              break;
            }
          }
        }
      }
      if (targetClip != null) break;
    }
    if (targetClip == null) return;

    _pushUndo();
    _updateClipInTracks(
      targetClip.copyWith(
        isMulticam: true,
        activeCameraTrackIndex: cameraIndex,
      ),
    );
  }

  void setWaveform(String assetId, WaveformPeaks waveform, {int audioStreamIndex = 0}) {
    _waveforms[waveformKey(assetId, audioStreamIndex)] = waveform;
    notifyListeners();
  }

  void addVideoTrack() {
    _pushUndo();
    final idx = sequence.videoTracks.length;
    final updated = [
      ...sequence.videoTracks,
      Track(id: _nextId('vt'), index: idx, name: 'V${idx + 1}'),
    ];
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: updated,
      audioTracks: sequence.audioTracks,
    ));
  }

  void addAudioTrack() {
    _pushUndo();
    final idx = sequence.audioTracks.length;
    final updated = [
      ...sequence.audioTracks,
      Track(id: _nextId('at'), index: idx, name: 'A${idx + 1}'),
    ];
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: sequence.videoTracks,
      audioTracks: updated,
    ));
  }

  bool removeTrack(String trackId, {required bool isVideo}) {
    final tracks = isVideo ? sequence.videoTracks : sequence.audioTracks;
    if (tracks.length <= 1) return false;
    final idx = tracks.indexWhere((t) => t.id == trackId);
    if (idx == -1) return false;
    final track = tracks[idx];
    if (track.locked || track.clips.isNotEmpty) return false;

    _pushUndo();
    final remaining = <Track>[];
    for (var i = 0; i < tracks.length; i++) {
      if (i == idx) continue;
      remaining.add(_copyTrack(tracks[i], index: remaining.length));
    }
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: isVideo ? remaining : sequence.videoTracks,
      audioTracks: !isVideo ? remaining : sequence.audioTracks,
    ));
    return true;
  }

  void renameTrack(String trackId, String newName, {required bool isVideo}) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final tracks = isVideo ? sequence.videoTracks : sequence.audioTracks;
    final target = tracks.where((t) => t.id == trackId).firstOrNull;
    if (target == null || target.locked || target.name == trimmed) return;

    _pushUndo();
    final updated = tracks
        .map((t) => t.id == trackId ? _copyTrack(t, name: trimmed) : t)
        .toList();
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: isVideo ? updated : sequence.videoTracks,
      audioTracks: !isVideo ? updated : sequence.audioTracks,
    ));
  }

  bool _trackHasOverlap(Track track, int start, int end) {
    return track.clips.any((c) => c.startFrame < end && c.endFrame > start);
  }

  int _resolveFreeVideoTrackIndex(
    List<Track> vTracks,
    int preferredIdx,
    int start,
    int end,
  ) {
    final safeStartIdx = preferredIdx.clamp(0, vTracks.length);
    for (var i = safeStartIdx; i < vTracks.length; i++) {
      if (!vTracks[i].locked && !_trackHasOverlap(vTracks[i], start, end)) {
        return i;
      }
    }
    final idx = vTracks.length;
    vTracks.add(Track(id: _nextId('vt'), index: idx, name: 'V${idx + 1}'));
    return idx;
  }

  List<String> _appendAudioStreamClips(
    List<Track> aTracks,
    MediaAsset asset, {
    required int startFrame,
    required int streamCount,
    int? inFrame,
    int? outFrame,
    int preferredStartTrackIdx = 0,
    String? primaryVideoClipId,
    String? linkGroupId,
    bool avoidOverlap = false,
  }) {
    if (streamCount <= 0) return const [];
    final safeIn = inFrame ?? 0;
    final safeOut = outFrame ?? asset.durationFrames;
    final dur = safeOut - safeIn;
    final endFrame = startFrame + dur;
    final targetIndices = <int>[];
    final clampedPref = preferredStartTrackIdx.clamp(0, aTracks.length);
    bool isEligible(int i) =>
        !aTracks[i].locked &&
        !targetIndices.contains(i) &&
        (!avoidOverlap || !_trackHasOverlap(aTracks[i], startFrame, endFrame));

    for (var i = clampedPref; i < aTracks.length && targetIndices.length < streamCount; i++) {
      if (isEligible(i)) targetIndices.add(i);
    }
    for (var i = 0; i < clampedPref && targetIndices.length < streamCount; i++) {
      if (isEligible(i)) targetIndices.add(i);
    }
    while (targetIndices.length < streamCount) {
      final idx = aTracks.length;
      aTracks.add(Track(id: _nextId('at'), index: idx, name: 'A${idx + 1}'));
      targetIndices.add(idx);
    }

    final createdIds = <String>[];
    for (var sIdx = 0; sIdx < streamCount; sIdx++) {
      final aClipId = _nextId('ac');
      createdIds.add(aClipId);
      final tIdx = targetIndices[sIdx];
      aTracks[tIdx] = _withAddedClip(
        aTracks[tIdx],
        Clip(
          id: aClipId,
          assetId: asset.id,
          startFrame: startFrame,
          endFrame: startFrame + dur,
          inFrame: safeIn,
          outFrame: safeOut,
          audioStreamIndex: sIdx,
          linkedClipId: sIdx == 0 ? primaryVideoClipId : null,
          linkGroupId: linkGroupId,
        ),
      );
    }
    return createdIds;
  }

  void addAssetToTimeline(MediaAsset asset, {int startFrame = 0}) {
    var vTracks = List<Track>.from(sequence.videoTracks);
    var aTracks = List<Track>.from(sequence.audioTracks);

    if (asset.type == MediaType.video) {
      final targetV = vTracks.indexWhere((t) => !t.locked);
      if (targetV == -1) return;
      final streamCount = asset.effectiveAudioStreams;
      final hasAudio = streamCount > 0 && aTracks.any((t) => !t.locked);
      final vClipId = _nextId('vc');
      final groupId = (hasAudio && streamCount > 1) ? _nextId('grp') : null;

      _pushUndo();
      final audioIds = hasAudio
          ? _appendAudioStreamClips(
              aTracks,
              asset,
              startFrame: startFrame,
              streamCount: streamCount,
              primaryVideoClipId: vClipId,
              linkGroupId: groupId,
            )
          : const <String>[];

      final vClip = Clip(
        id: vClipId,
        assetId: asset.id,
        startFrame: startFrame,
        endFrame: startFrame + asset.durationFrames,
        inFrame: 0,
        outFrame: asset.durationFrames,
        linkedClipId: audioIds.isNotEmpty ? audioIds.first : null,
        linkGroupId: groupId,
      );
      vTracks[targetV] = _withAddedClip(vTracks[targetV], vClip);

      _selectedClipIds
        ..clear()
        ..add(vClipId)
        ..addAll(audioIds);
    } else if (asset.type == MediaType.image) {
      var targetIdx = vTracks.length > 1 && !vTracks[1].locked ? 1 : vTracks.indexWhere((t) => !t.locked);
      if (targetIdx == -1) return;
      _pushUndo();
      final iClip = Clip(
        id: _nextId('ic'),
        assetId: asset.id,
        startFrame: startFrame,
        endFrame: startFrame + asset.durationFrames,
        inFrame: 0,
        outFrame: asset.durationFrames,
      );
      vTracks[targetIdx] = _withAddedClip(vTracks[targetIdx], iClip);
      _selectedClipIds
        ..clear()
        ..add(iClip.id);
    } else if (asset.type == MediaType.audio && aTracks.isNotEmpty) {
      final firstUnlocked = aTracks.indexWhere((t) => !t.locked);
      if (firstUnlocked == -1) return;
      final streamCount = math.max(1, asset.effectiveAudioStreams);
      final groupId = streamCount > 1 ? _nextId('grp') : null;
      _pushUndo();
      final audioIds = _appendAudioStreamClips(
        aTracks,
        asset,
        startFrame: startFrame,
        streamCount: streamCount,
        preferredStartTrackIdx: firstUnlocked,
        linkGroupId: groupId,
      );
      _selectedClipIds
        ..clear()
        ..addAll(audioIds);
    } else {
      return;
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Adiciona um asset em uma faixa e frame específicos (ex: drag-and-drop do Media Bin).
  void addAssetToTrack(
    MediaAsset asset, {
    required int startFrame,
    required String targetTrackId,
    required bool targetIsVideo,
    MediaDragMode mode = MediaDragMode.both,
  }) {
    final safeStart = snapFrame(startFrame, clipDuration: asset.durationFrames);
    final safeEnd = safeStart + asset.durationFrames;
    var vTracks = List<Track>.from(sequence.videoTracks);
    var aTracks = List<Track>.from(sequence.audioTracks);
    final createNewTrack = targetTrackId == '__new_track__';

    if (asset.type == MediaType.video && targetIsVideo && mode != MediaDragMode.audioOnly) {
      final int targetV;
      if (createNewTrack || vTracks.isEmpty) {
        final idx = vTracks.length;
        vTracks.add(Track(id: _nextId('vt'), index: idx, name: 'V${idx + 1}'));
        targetV = idx;
      } else {
        final vIdx = vTracks.indexWhere((t) => t.id == targetTrackId);
        final prefV = vIdx >= 0 ? vIdx : 0;
        if (vTracks[prefV].locked) return;
        targetV = _resolveFreeVideoTrackIndex(vTracks, prefV, safeStart, safeEnd);
      }

      final preferredA = aTracks.isEmpty ? 0 : math.min(targetV, aTracks.length - 1);
      final streamCount = mode == MediaDragMode.videoOnly ? 0 : asset.effectiveAudioStreams;
      final hasAudio = streamCount > 0 && aTracks.any((t) => !t.locked);
      final vClipId = _nextId('vc');
      final groupId = (hasAudio && streamCount > 1) ? _nextId('grp') : null;

      _pushUndo();
      final audioIds = hasAudio
          ? _appendAudioStreamClips(
              aTracks,
              asset,
              startFrame: safeStart,
              streamCount: streamCount,
              preferredStartTrackIdx: preferredA,
              primaryVideoClipId: vClipId,
              linkGroupId: groupId,
              avoidOverlap: true,
            )
          : const <String>[];
      vTracks[targetV] = _withAddedClip(
        vTracks[targetV],
        Clip(
          id: vClipId,
          assetId: asset.id,
          startFrame: safeStart,
          endFrame: safeEnd,
          inFrame: 0,
          outFrame: asset.durationFrames,
          linkedClipId: audioIds.isNotEmpty ? audioIds.first : null,
          linkGroupId: groupId,
        ),
      );
      _selectedClipIds
        ..clear()
        ..add(vClipId)
        ..addAll(audioIds);
    } else if (asset.type == MediaType.video && !targetIsVideo && mode == MediaDragMode.audioOnly) {
      final int targetA;
      if (createNewTrack || aTracks.isEmpty) {
        final idx = aTracks.length;
        aTracks.add(Track(id: _nextId('at'), index: idx, name: 'A${idx + 1}'));
        targetA = idx;
      } else {
        final aIdx = aTracks.indexWhere((t) => t.id == targetTrackId);
        targetA = aIdx >= 0 ? aIdx : 0;
        if (aTracks[targetA].locked) return;
      }
      final streamCount = math.max(1, asset.effectiveAudioStreams);
      final groupId = streamCount > 1 ? _nextId('grp') : null;
      _pushUndo();
      final audioIds = _appendAudioStreamClips(
        aTracks,
        asset,
        startFrame: safeStart,
        streamCount: streamCount,
        preferredStartTrackIdx: targetA,
        linkGroupId: groupId,
        avoidOverlap: true,
      );
      _selectedClipIds
        ..clear()
        ..addAll(audioIds);
    } else if (asset.type == MediaType.image && targetIsVideo) {
      final int targetV;
      if (createNewTrack || vTracks.isEmpty) {
        final idx = vTracks.length;
        vTracks.add(Track(id: _nextId('vt'), index: idx, name: 'V${idx + 1}'));
        targetV = idx;
      } else {
        final vIdx = vTracks.indexWhere((t) => t.id == targetTrackId);
        final prefV = vIdx >= 0 ? vIdx : 0;
        if (vTracks[prefV].locked) return;
        targetV = _resolveFreeVideoTrackIndex(vTracks, prefV, safeStart, safeEnd);
      }
      _pushUndo();
      final iClip = Clip(
        id: _nextId('ic'),
        assetId: asset.id,
        startFrame: safeStart,
        endFrame: safeEnd,
        inFrame: 0,
        outFrame: asset.durationFrames,
      );
      vTracks[targetV] = _withAddedClip(vTracks[targetV], iClip);
      _selectedClipIds
        ..clear()
        ..add(iClip.id);
    } else if (asset.type == MediaType.audio && !targetIsVideo) {
      final int targetA;
      if (createNewTrack || aTracks.isEmpty) {
        final idx = aTracks.length;
        aTracks.add(Track(id: _nextId('at'), index: idx, name: 'A${idx + 1}'));
        targetA = idx;
      } else {
        final aIdx = aTracks.indexWhere((t) => t.id == targetTrackId);
        targetA = aIdx >= 0 ? aIdx : 0;
        if (aTracks[targetA].locked) return;
      }
      final streamCount = math.max(1, asset.effectiveAudioStreams);
      final groupId = streamCount > 1 ? _nextId('grp') : null;
      _pushUndo();
      final audioIds = _appendAudioStreamClips(
        aTracks,
        asset,
        startFrame: safeStart,
        streamCount: streamCount,
        preferredStartTrackIdx: targetA,
        linkGroupId: groupId,
        avoidOverlap: true,
      );
      _selectedClipIds
        ..clear()
        ..addAll(audioIds);
    } else {
      if (!createNewTrack && isTrackLocked(targetTrackId, isVideo: targetIsVideo)) return;
      addAssetToTimeline(asset, startFrame: safeStart);
      return;
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Substitui um clipe existente na timeline por outro asset (ex: Alt + Arrastar do Media Bin).
  ///
  /// - Se o novo asset for mais curto, deixa o espaço vazio restante.
  /// - Se o novo asset for mais longo, empurra para frente todos os clipes que começam
  ///   a partir do fim do clipe antigo em todas as faixas (vídeo e áudio).
  /// - Se o clipe de vídeo não tinha áudio e o novo vídeo possuir áudio (em modo `both`),
  ///   adiciona o áudio em uma faixa segura (sem sobrescrever clipes existentes).
  void replaceClipWithAsset(
    String targetClipId,
    MediaAsset asset, {
    MediaDragMode mode = MediaDragMode.both,
  }) {
    final loc = _findClipLocation(targetClipId);
    if (loc == null || loc.track.locked || asset.durationFrames <= 0) return;

    final targetIsVideo = loc.isVideo;
    final oldClip = loc.clip;

    // Validação de compatibilidade entre o clipe alvo e o payload arrastado
    if (targetIsVideo) {
      if (mode == MediaDragMode.audioOnly) return;
      if (asset.type != MediaType.video && asset.type != MediaType.image) return;
    } else {
      if (mode == MediaDragMode.videoOnly) return;
      if (asset.effectiveAudioStreams <= 0) return;
    }

    final oldStart = oldClip.startFrame;
    final oldEnd = oldClip.endFrame;
    final newDuration = asset.durationFrames;
    final newEnd = oldStart + newDuration;
    final delta = newDuration - oldClip.durationFrames;

    var vTracks = List<Track>.from(sequence.videoTracks);
    var aTracks = List<Track>.from(sequence.audioTracks);

    // Coleta clipes de áudio vinculados ao clipe de vídeo alvo (quando substituindo A/V completo)
    final replaceLinkedAudio =
        targetIsVideo && mode == MediaDragMode.both && asset.type == MediaType.video;
    final linkedAudioIds = <String>{};
    int? preferredAudioTrackIdx;
    if (replaceLinkedAudio) {
      for (var i = 0; i < aTracks.length; i++) {
        final track = aTracks[i];
        if (track.locked) continue;
        for (final c in track.clips) {
          final isLinkedById = oldClip.linkedClipId == c.id || c.linkedClipId == oldClip.id;
          final isLinkedByGroup =
              oldClip.linkGroupId != null && c.linkGroupId == oldClip.linkGroupId;
          if (isLinkedById || isLinkedByGroup) {
            linkedAudioIds.add(c.id);
            preferredAudioTrackIdx ??= i;
          }
        }
      }
    }

    _pushUndo();

    // Se o novo arquivo for maior, empurra tudo o que estava à frente (>= oldEnd) em todas as faixas
    if (delta > 0) {
      List<Track> shiftTracks(List<Track> tracks) {
        return tracks.map((t) {
          var changed = false;
          final shiftedClips = t.clips.map((c) {
            if (c.id == oldClip.id || linkedAudioIds.contains(c.id)) {
              return c;
            }
            if (c.startFrame >= oldEnd) {
              changed = true;
              return c.copyWith(
                startFrame: c.startFrame + delta,
                endFrame: c.endFrame + delta,
              );
            }
            return c;
          }).toList();
          return changed ? _copyTrack(t, clips: shiftedClips) : t;
        }).toList();
      }

      vTracks = shiftTracks(vTracks);
      aTracks = shiftTracks(aTracks);
    }

    // Remove os clipes de áudio vinculados antigos (se estiver substituindo A/V completo)
    if (linkedAudioIds.isNotEmpty) {
      aTracks = aTracks.map((t) {
        if (!t.clips.any((c) => linkedAudioIds.contains(c.id))) return t;
        return _copyTrack(
          t,
          clips: t.clips.where((c) => !linkedAudioIds.contains(c.id)).toList(),
        );
      }).toList();
    } else if (targetIsVideo && oldClip.linkedClipId != null) {
      // Substituição apenas do vídeo: remove vínculo unilateral residual no áudio antigo
      aTracks = aTracks.map((t) {
        if (!t.clips.any((c) => c.linkedClipId == oldClip.id)) return t;
        return _copyTrack(
          t,
          clips: t.clips
              .map((c) => c.linkedClipId == oldClip.id ? c.copyWith(clearLinkedClip: true) : c)
              .toList(),
        );
      }).toList();
    }

    final newSelectedIds = <String>[oldClip.id];

    if (targetIsVideo) {
      final vIdx = vTracks.indexWhere((t) => t.id == loc.track.id);
      if (vIdx < 0) return;

      final streamCount = (mode == MediaDragMode.both && asset.type == MediaType.video)
          ? asset.effectiveAudioStreams
          : 0;
      final groupId = streamCount > 1 ? _nextId('grp') : null;

      final audioIds = streamCount > 0
          ? _appendAudioStreamClips(
              aTracks,
              asset,
              startFrame: oldStart,
              streamCount: streamCount,
              preferredStartTrackIdx:
                  preferredAudioTrackIdx ?? (aTracks.isEmpty ? 0 : math.min(vIdx, aTracks.length - 1)),
              primaryVideoClipId: oldClip.id,
              linkGroupId: groupId,
              avoidOverlap: true,
            )
          : const <String>[];

      final updatedVideoClip = oldClip.copyWith(
        assetId: asset.id,
        startFrame: oldStart,
        endFrame: newEnd,
        inFrame: 0,
        outFrame: newDuration,
        linkedClipId: audioIds.isNotEmpty ? audioIds.first : null,
        clearLinkedClip: audioIds.isEmpty,
        linkGroupId: groupId,
        clearLinkGroup: groupId == null,
      );

      final updatedClips = vTracks[vIdx].clips
          .map((c) => c.id == oldClip.id ? updatedVideoClip : c)
          .toList()
        ..sort((a, b) => a.startFrame.compareTo(b.startFrame));
      vTracks[vIdx] = _copyTrack(vTracks[vIdx], clips: updatedClips);
      newSelectedIds.addAll(audioIds);
    } else {
      final aIdx = aTracks.indexWhere((t) => t.id == loc.track.id);
      if (aIdx < 0) return;

      final safeStreamIdx =
          oldClip.audioStreamIndex < asset.effectiveAudioStreams ? oldClip.audioStreamIndex : 0;
      final updatedAudioClip = oldClip.copyWith(
        assetId: asset.id,
        startFrame: oldStart,
        endFrame: newEnd,
        inFrame: 0,
        outFrame: newDuration,
        audioStreamIndex: safeStreamIdx,
      );

      final updatedClips = aTracks[aIdx].clips
          .map((c) => c.id == oldClip.id ? updatedAudioClip : c)
          .toList()
        ..sort((a, b) => a.startFrame.compareTo(b.startFrame));
      aTracks[aIdx] = _copyTrack(aTracks[aIdx], clips: updatedClips);
    }

    _selectedClipIds
      ..clear()
      ..addAll(newSelectedIds);

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Move o clipe (e seu grupo/vínculo A/V) na horizontal e opcionalmente para outra faixa do mesmo tipo.
  void moveClip(
    String clipId, {
    required int newStartFrame,
    String? targetTrackId,
    bool? targetIsVideo,
    bool duplicate = false,
  }) {
    final loc = _findClipLocation(clipId);
    if (loc == null || loc.track.locked) return;

    final createNewTrack = targetTrackId == '__new_track__' && targetIsVideo == loc.isVideo;
    var resolvedTargetTrackId = targetTrackId;
    final changingTrack =
        resolvedTargetTrackId != null &&
        targetIsVideo == loc.isVideo &&
        resolvedTargetTrackId != loc.track.id;
    if (!createNewTrack &&
        resolvedTargetTrackId != null &&
        targetIsVideo == loc.isVideo &&
        isTrackLocked(resolvedTargetTrackId, isVideo: loc.isVideo)) {
      return;
    }

    final rawCluster = _selectedClipIds.contains(clipId)
        ? {
            for (final id in _selectedClipIds) ..._linkedClusterIds(id),
          }
        : _linkedClusterIds(clipId);
    final clusterIds = rawCluster.where((id) => !isClipOnLockedTrack(id)).toSet();
    if (clusterIds.isEmpty) return;

    final snappedStart = snapFrame(
      newStartFrame,
      excludeClipIds: duplicate ? const <String>{} : clusterIds,
      clipDuration: loc.clip.durationFrames,
      updateGuide: true,
    );
    var delta = snappedStart - loc.clip.startFrame;

    // Garante que nenhum clipe do grupo vinculado vá para frame < 0
    for (final id in clusterIds) {
      final c = _findClip(id);
      if (c != null && c.startFrame + delta < 0) {
        delta = -c.startFrame;
      }
    }

    if (delta == 0 && !changingTrack) return;

    _pushUndo();
    final shiftedByTrack = <String, List<Clip>>{};
    final newIdByOldId = duplicate
        ? {for (final id in clusterIds) id: _nextId('c')}
        : const <String, String>{};
    final newGroupByOldGroup = <String, String>{};
    if (duplicate) {
      for (final id in clusterIds) {
        final c = _findClip(id);
        final g = c?.linkGroupId;
        if (g != null && !newGroupByOldGroup.containsKey(g)) {
          newGroupByOldGroup[g] = _nextId('lg');
        }
      }
    }

    var vTracks = List<Track>.from(sequence.videoTracks);
    var aTracks = List<Track>.from(sequence.audioTracks);
    if (createNewTrack) {
      if (loc.isVideo) {
        final idx = vTracks.length;
        final created = Track(id: _nextId('vt'), index: idx, name: 'V${idx + 1}');
        vTracks.add(created);
        resolvedTargetTrackId = created.id;
      } else {
        final idx = aTracks.length;
        final created = Track(id: _nextId('at'), index: idx, name: 'A${idx + 1}');
        aTracks.add(created);
        resolvedTargetTrackId = created.id;
      }
    }

    List<Track> shiftTracks(List<Track> tracks) {
      return tracks.map((t) {
        if (t.locked) return t;
        final kept = <Clip>[];
        for (final c in t.clips) {
          if (clusterIds.contains(c.id)) {
            final destTrackId = (c.id == clipId && changingTrack) ? resolvedTargetTrackId! : t.id;
            if (duplicate) {
              kept.add(c);
              final newLinked = c.linkedClipId != null ? newIdByOldId[c.linkedClipId!] : null;
              final newGroup = c.linkGroupId != null ? newGroupByOldGroup[c.linkGroupId!] : null;
              shiftedByTrack.putIfAbsent(destTrackId, () => []).add(
                    c.copyWith(
                      id: newIdByOldId[c.id]!,
                      startFrame: c.startFrame + delta,
                      endFrame: c.endFrame + delta,
                      linkedClipId: newLinked,
                      linkGroupId: newGroup,
                      clearLinkedClip: newLinked == null,
                      clearLinkGroup: newGroup == null,
                    ),
                  );
            } else {
              final shifted = c.copyWith(
                startFrame: c.startFrame + delta,
                endFrame: c.endFrame + delta,
              );
              shiftedByTrack.putIfAbsent(destTrackId, () => []).add(shifted);
            }
          } else {
            kept.add(c);
          }
        }
        return _copyTrack(t, clips: kept);
      }).toList();
    }

    vTracks = shiftTracks(vTracks);
    aTracks = shiftTracks(aTracks);

    vTracks = vTracks.map((t) {
      if (t.locked) return t;
      var updated = t;
      for (final moved in shiftedByTrack[t.id] ?? const <Clip>[]) {
        updated = _withAddedClip(updated, moved);
      }
      return updated;
    }).toList();

    aTracks = aTracks.map((t) {
      if (t.locked) return t;
      var updated = t;
      for (final moved in shiftedByTrack[t.id] ?? const <Clip>[]) {
        updated = _withAddedClip(updated, moved);
      }
      return updated;
    }).toList();

    if (duplicate) {
      _selectedClipIds
        ..clear()
        ..addAll(newIdByOldId.values);
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Vincula múltiplos clipes selecionados em um grupo compartilhado.
  void linkSelectedClips() {
    final unlockedIds = <String>{
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
        if (!t.locked)
          for (final c in t.clips)
            if (_selectedClipIds.contains(c.id)) c.id,
    };
    if (unlockedIds.length < 2) return;
    _pushUndo();
    final groupId = _nextId('lg');
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => unlockedIds.contains(c.id)
                        ? c.copyWith(linkGroupId: groupId)
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  /// Remove vínculos dos clipes selecionados.
  void unlinkSelectedClips() {
    final unlockedIds = <String>{
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
        if (!t.locked)
          for (final c in t.clips)
            if (_selectedClipIds.contains(c.id)) c.id,
    };
    if (unlockedIds.isEmpty) return;
    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips.map((c) {
                  if (unlockedIds.contains(c.id)) {
                    return c.copyWith(clearLinkedClip: true, clearLinkGroup: true);
                  }
                  if (c.linkedClipId != null && unlockedIds.contains(c.linkedClipId)) {
                    return c.copyWith(clearLinkedClip: true);
                  }
                  return c;
                }).toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  void toggleLinkSelectedClips() {
    if (_selectedClipIds.isEmpty) return;
    final hasAnyLink = _selectedClipIds.any((id) {
      final c = _findClip(id);
      return c != null &&
          !isClipOnLockedTrack(id) &&
          (c.linkedClipId != null || c.linkGroupId != null);
    });
    final unlockedCount = _selectedClipIds.where((id) => !isClipOnLockedTrack(id)).length;
    if (unlockedCount >= 2 && !hasAnyLink) {
      linkSelectedClips();
    } else if (hasAnyLink) {
      unlinkSelectedClips();
    }
  }

  void deleteSelectedClips() {
    if (_selectedGap != null && _selectedClipIds.isEmpty) {
      removeSelectedGap();
      return;
    }
    if (_selectedClipIds.isEmpty) return;
    final toRemove = <String>{
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks])
        if (!t.locked)
          for (final c in t.clips)
            if (_selectedClipIds.contains(c.id)) c.id,
    };
    if (toRemove.isEmpty) return;

    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? _copyTrack(
                t,
                clips: t.clips
                    .map((c) => c.linkedClipId != null && toRemove.contains(c.linkedClipId)
                        ? c.copyWith(clearLinkedClip: true)
                        : c)
                    .toList(),
              )
            : _copyTrack(
                t,
                clips: t.clips
                    .where((c) => !toRemove.contains(c.id))
                    .map((c) => c.linkedClipId != null && toRemove.contains(c.linkedClipId)
                        ? c.copyWith(clearLinkedClip: true)
                        : c)
                    .toList(),
              ))
        .toList();

    _selectedClipIds.removeAll(toRemove);
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  /// Remove os clipes selecionados e já fecha a lacuna resultante (Ripple Delete).
  void rippleDeleteSelectedClips() {
    if (_selectedGap != null && _selectedClipIds.isEmpty) {
      removeSelectedGap();
      return;
    }
    if (_selectedClipIds.isEmpty) return;

    final toRemove = <String>{};
    int? minStart;
    int? maxEnd;
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (_selectedClipIds.contains(c.id)) {
          toRemove.add(c.id);
          minStart = minStart == null ? c.startFrame : math.min(minStart, c.startFrame);
          maxEnd = maxEnd == null ? c.endFrame : math.max(maxEnd, c.endFrame);
        }
      }
    }
    if (toRemove.isEmpty || minStart == null || maxEnd == null) return;
    final shift = maxEnd - minStart;

    _pushUndo();
    List<Track> rippleTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? _copyTrack(
                t,
                clips: t.clips
                    .map((c) => c.linkedClipId != null && toRemove.contains(c.linkedClipId)
                        ? c.copyWith(clearLinkedClip: true)
                        : c)
                    .toList(),
              )
            : _copyTrack(
                t,
                clips: t.clips
                    .where((c) => !toRemove.contains(c.id))
                    .map((c) {
                      var updated = c.linkedClipId != null && toRemove.contains(c.linkedClipId)
                          ? c.copyWith(clearLinkedClip: true)
                          : c;
                      if (updated.startFrame >= maxEnd!) {
                        updated = updated.copyWith(
                          startFrame: updated.startFrame - shift,
                          endFrame: updated.endFrame - shift,
                        );
                      }
                      return updated;
                    })
                    .toList(),
              ))
        .toList();

    _selectedClipIds.removeAll(toRemove);
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: rippleTracks(sequence.videoTracks),
      audioTracks: rippleTracks(sequence.audioTracks),
    ));
  }

  /// Corta todos os clipes de todas as faixas desbloqueadas que cruzam a agulha (playhead) atual.
  void splitAllAtPlayhead() {
    final frame = _playheadFrame;
    final targets = <Clip>[];
    for (final track in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (track.locked) continue;
      for (final clip in track.clips) {
        if (clip.startFrame < frame && frame < clip.endFrame) {
          targets.add(clip);
        }
      }
    }
    if (targets.isEmpty) return;

    _pushUndo();
    final rightIdByOldId = <String, String>{
      for (final c in targets) c.id: _nextId('c'),
    };
    final groupCounts = <String, int>{};
    for (final c in targets) {
      if (c.linkGroupId != null) {
        groupCounts[c.linkGroupId!] = (groupCounts[c.linkGroupId!] ?? 0) + 1;
      }
    }
    final rightGroupByOldGroup = <String, String>{
      for (final entry in groupCounts.entries)
        if (entry.value >= 2) entry.key: _nextId('lg'),
    };

    List<Track> splitTracks(List<Track> tracks) {
      return tracks.map((track) {
        if (track.locked) return track;
        final newClips = <Clip>[];
        for (final orig in track.clips) {
          final rightId = rightIdByOldId[orig.id];
          if (rightId == null) {
            newClips.add(orig);
            continue;
          }
          final offset = frame - orig.startFrame;
          final splitSrc = orig.inFrame + offset;
          final left = orig.copyWith(
            endFrame: frame,
            outFrame: splitSrc,
            markers: orig.markers.where((m) => m.sourceFrame < splitSrc).toList(),
          );
          final rightLinked = orig.linkedClipId != null ? rightIdByOldId[orig.linkedClipId!] : null;
          final rightGroup = orig.linkGroupId != null ? rightGroupByOldGroup[orig.linkGroupId!] : null;
          final right = Clip(
            id: rightId,
            assetId: orig.assetId,
            startFrame: frame,
            endFrame: orig.endFrame,
            inFrame: splitSrc,
            outFrame: orig.outFrame,
            volumeDb: orig.volumeDb,
            audioStreamIndex: orig.audioStreamIndex,
            linkedClipId: rightLinked,
            linkGroupId: rightGroup,
            isMulticam: orig.isMulticam,
            activeCameraTrackIndex: orig.activeCameraTrackIndex,
            labelColor: orig.labelColor,
            scale: orig.scale,
            posX: orig.posX,
            posY: orig.posY,
            rotationDeg: orig.rotationDeg,
            disabled: orig.disabled,
            markers: orig.markers.where((m) => m.sourceFrame >= splitSrc).toList(),
          );
          newClips.add(left);
          newClips.add(right);
        }
        return _copyTrack(track, clips: newClips);
      }).toList();
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: splitTracks(sequence.videoTracks),
      audioTracks: splitTracks(sequence.audioTracks),
    ));
  }

  /// Tecla Q: apara o início de todos os clipes sob a agulha até o frame da agulha.
  void trimStartToPlayhead() {
    final frame = _playheadFrame;
    var changed = false;
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (c.startFrame < frame && frame < c.endFrame) {
          changed = true;
          break;
        }
      }
      if (changed) break;
    }
    if (!changed) return;

    _pushUndo();
    List<Track> trimTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips.map((c) {
                  if (c.startFrame < frame && frame < c.endFrame) {
                    final delta = frame - c.startFrame;
                    return c.copyWith(startFrame: frame, inFrame: c.inFrame + delta);
                  }
                  return c;
                }).toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: trimTracks(sequence.videoTracks),
      audioTracks: trimTracks(sequence.audioTracks),
    ));
  }

  /// Tecla Shift+Q: apara o início dos clipes sob a agulha e puxa para a esquerda sem colisões.
  void rippleTrimStartToPlayhead() {
    final frame = _playheadFrame;
    int? earliestStart;
    int? maxSafeShift;

    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      final straddling = <Clip>[];
      var lastStaticEnd = 0;
      int? firstDownstreamStart;

      for (final c in t.clips) {
        if (c.startFrame < frame && frame < c.endFrame) {
          straddling.add(c);
          earliestStart = earliestStart == null ? c.startFrame : math.min(earliestStart, c.startFrame);
        } else if (c.endFrame <= frame) {
          if (c.endFrame > lastStaticEnd) lastStaticEnd = c.endFrame;
        } else {
          // c.startFrame >= frame
          firstDownstreamStart = firstDownstreamStart == null
              ? c.startFrame
              : math.min(firstDownstreamStart, c.startFrame);
        }
      }

      if (straddling.isNotEmpty || firstDownstreamStart != null) {
        final firstMovingStart = straddling.isNotEmpty ? frame : firstDownstreamStart!;
        final safeGap = firstMovingStart - lastStaticEnd;
        maxSafeShift = maxSafeShift == null ? safeGap : math.min(maxSafeShift, safeGap);
      }
    }

    if (earliestStart == null) return;
    final desiredShift = frame - earliestStart;
    final effectiveShift = math.min(desiredShift, maxSafeShift ?? desiredShift);

    _pushUndo();
    List<Track> rippleTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips.map((c) {
                  if (c.startFrame < frame && frame < c.endFrame) {
                    final delta = frame - c.startFrame;
                    final newIn = c.inFrame + delta;
                    return c.copyWith(
                      startFrame: frame - effectiveShift,
                      endFrame: c.endFrame - effectiveShift,
                      inFrame: newIn,
                      markers: c.markers.where((m) => m.sourceFrame >= newIn).toList(),
                    );
                  }
                  if (c.startFrame >= frame && effectiveShift > 0) {
                    return c.copyWith(
                      startFrame: c.startFrame - effectiveShift,
                      endFrame: c.endFrame - effectiveShift,
                    );
                  }
                  return c;
                }).toList(),
              ))
        .toList();

    final vTracks = rippleTracks(sequence.videoTracks);
    final aTracks = rippleTracks(sequence.audioTracks);
    _playheadFrame = frame - effectiveShift;
    playheadNotifier.value = _playheadFrame;

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Tecla Shift+W: apara o fim dos clipes sob a agulha e puxa clipes posteriores para a esquerda sem colisões.
  void rippleTrimEndToPlayhead() {
    final frame = _playheadFrame;
    int? latestEnd;
    int? maxSafeShift;

    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      var lastStaticEnd = 0;
      int? firstMovingStart;

      for (final c in t.clips) {
        if (c.startFrame < frame && frame < c.endFrame) {
          latestEnd = latestEnd == null ? c.endFrame : math.max(latestEnd, c.endFrame);
          if (frame > lastStaticEnd) lastStaticEnd = frame;
        } else if (c.endFrame <= frame) {
          if (c.endFrame > lastStaticEnd) lastStaticEnd = c.endFrame;
        } else {
          // c.startFrame >= frame
          firstMovingStart =
              firstMovingStart == null ? c.startFrame : math.min(firstMovingStart, c.startFrame);
        }
      }

      if (firstMovingStart != null) {
        final safeGap = firstMovingStart - lastStaticEnd;
        maxSafeShift = maxSafeShift == null ? safeGap : math.min(maxSafeShift, safeGap);
      }
    }

    if (latestEnd == null) return;
    final desiredShift = latestEnd - frame;
    final effectiveShift = maxSafeShift == null ? 0 : math.min(desiredShift, maxSafeShift);

    _pushUndo();
    List<Track> rippleTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips.map((c) {
                  if (c.startFrame < frame && frame < c.endFrame) {
                    final newDur = frame - c.startFrame;
                    final newOut = c.inFrame + newDur;
                    return c.copyWith(
                      endFrame: frame,
                      outFrame: newOut,
                      markers: c.markers.where((m) => m.sourceFrame < newOut).toList(),
                    );
                  }
                  if (c.startFrame >= frame && effectiveShift > 0) {
                    return c.copyWith(
                      startFrame: c.startFrame - effectiveShift,
                      endFrame: c.endFrame - effectiveShift,
                    );
                  }
                  return c;
                }).toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: rippleTracks(sequence.videoTracks),
      audioTracks: rippleTracks(sequence.audioTracks),
    ));
  }

  /// Tecla W: apara o fim de todos os clipes sob a agulha até o frame da agulha.
  void trimEndToPlayhead() {
    final frame = _playheadFrame;
    var changed = false;
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (c.startFrame < frame && frame < c.endFrame) {
          changed = true;
          break;
        }
      }
      if (changed) break;
    }
    if (!changed) return;

    _pushUndo();
    List<Track> trimTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips.map((c) {
                  if (c.startFrame < frame && frame < c.endFrame) {
                    final newDur = frame - c.startFrame;
                    return c.copyWith(endFrame: frame, outFrame: c.inFrame + newDur);
                  }
                  return c;
                }).toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: trimTracks(sequence.videoTracks),
      audioTracks: trimTracks(sequence.audioTracks),
    ));
  }

  /// Ferramenta Navalha (Razor): corta o clipe (e seu vínculo A/V, se existir) no frame exato.
  void splitAtFrame(String clipId, int splitFrame) {
    final loc = _findClipLocation(clipId);
    if (loc == null || loc.track.locked) return;
    final target = loc.clip;
    if (splitFrame <= target.startFrame || splitFrame >= target.endFrame) return;

    _pushUndo();
    final offset = splitFrame - target.startFrame;
    final linkedId = target.linkedClipId;
    final linkedLoc = linkedId != null ? _findClipLocation(linkedId) : null;
    final canSplitLinked = linkedLoc != null &&
        !linkedLoc.track.locked &&
        splitFrame > linkedLoc.clip.startFrame &&
        splitFrame < linkedLoc.clip.endFrame;
    final newRightId = _nextId('c');
    final newLinkedRightId = canSplitLinked ? _nextId('c') : null;

    var vTracks = _splitInTracks(
      sequence.videoTracks,
      clipId,
      splitFrame,
      offset,
      newRightId,
      newLinkedRightId,
    );
    var aTracks = _splitInTracks(
      sequence.audioTracks,
      clipId,
      splitFrame,
      offset,
      newRightId,
      newLinkedRightId,
    );

    if (canSplitLinked && linkedId != null && newLinkedRightId != null) {
      vTracks = _splitInTracks(
        vTracks,
        linkedId,
        splitFrame,
        offset,
        newLinkedRightId,
        newRightId,
      );
      aTracks = _splitInTracks(
        aTracks,
        linkedId,
        splitFrame,
        offset,
        newLinkedRightId,
        newRightId,
      );
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Trim frontal: ajusta início do clipe (e selecionados/vinculados) e inFrame na mídia original.
  void trimClipStart(String clipId, int newStartFrame) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;

    final candidates = _selectedClipIds.contains(clipId)
        ? Set<String>.from(_selectedClipIds)
        : _linkedClusterIds(clipId);
    final targets = candidates.where((id) => !isClipOnLockedTrack(id)).toSet();
    if (targets.isEmpty) return;

    final snappedStart = snapFrame(
      newStartFrame,
      excludeClipIds: targets,
      updateGuide: true,
    );
    var delta = snappedStart - target.startFrame;
    for (final id in targets) {
      final c = _findClip(id);
      if (c == null) continue;
      final minDelta = math.max(-c.startFrame, -c.inFrame);
      final maxDelta = c.durationFrames - 1;
      delta = delta.clamp(minDelta, maxDelta);
    }
    if (delta == 0) return;

    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => targets.contains(c.id)
                        ? c.copyWith(startFrame: c.startFrame + delta, inFrame: c.inFrame + delta)
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  /// Trim traseiro: ajusta fim do clipe (e selecionados/vinculados) e outFrame na mídia original.
  void trimClipEnd(String clipId, int newEndFrame) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;

    final candidates = _selectedClipIds.contains(clipId)
        ? Set<String>.from(_selectedClipIds)
        : _linkedClusterIds(clipId);
    final targets = candidates.where((id) => !isClipOnLockedTrack(id)).toSet();
    if (targets.isEmpty) return;

    final snappedEnd = snapFrame(
      newEndFrame,
      excludeClipIds: targets,
      updateGuide: true,
    );
    var delta = snappedEnd - target.endFrame;
    for (final id in targets) {
      final c = _findClip(id);
      if (c == null) continue;
      final asset = _project.assets.where((a) => a.id == c.assetId).firstOrNull;
      final maxOut = asset?.durationFrames ?? 10000000;
      final minDelta = -(c.durationFrames - 1);
      final maxDelta = maxOut - c.outFrame;
      delta = delta.clamp(minDelta, maxDelta);
    }
    if (delta == 0) return;

    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => targets.contains(c.id)
                        ? c.copyWith(endFrame: c.endFrame + delta, outFrame: c.outFrame + delta)
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  void setClipVolumeDb(String clipId, double volumeDb) {
    final target = _findClip(clipId);
    if (target == null || isClipOnLockedTrack(clipId)) return;
    _pushUndo();
    _updateClipInTracks(target.copyWith(volumeDb: volumeDb.clamp(-60.0, 12.0)));
  }

  void setTrackVolumeDb(String trackId, double volumeDb, {required bool isVideo}) {
    _pushUndo();
    final clamped = volumeDb.clamp(-60.0, 12.0);
    final vTracks = isVideo
        ? sequence.videoTracks
            .map((t) => t.id == trackId ? _copyTrack(t, volumeDb: clamped) : t)
            .toList()
        : sequence.videoTracks;
    final aTracks = !isVideo
        ? sequence.audioTracks
            .map((t) => t.id == trackId ? _copyTrack(t, volumeDb: clamped) : t)
            .toList()
        : sequence.audioTracks;
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void toggleTrackSolo(String trackId, {required bool isVideo}) {
    _pushUndo();
    final vTracks = isVideo
        ? sequence.videoTracks
            .map((t) => t.id == trackId ? _copyTrack(t, solo: !t.solo) : t)
            .toList()
        : sequence.videoTracks;
    final aTracks = !isVideo
        ? sequence.audioTracks
            .map((t) => t.id == trackId ? _copyTrack(t, solo: !t.solo) : t)
            .toList()
        : sequence.audioTracks;
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void toggleTrackLock(String trackId, {required bool isVideo}) {
    final tracks = isVideo ? sequence.videoTracks : sequence.audioTracks;
    if (!tracks.any((t) => t.id == trackId)) return;
    _pushUndo();
    final vTracks = isVideo
        ? sequence.videoTracks
            .map((t) => t.id == trackId ? _copyTrack(t, locked: !t.locked) : t)
            .toList()
        : sequence.videoTracks;
    final aTracks = !isVideo
        ? sequence.audioTracks
            .map((t) => t.id == trackId ? _copyTrack(t, locked: !t.locked) : t)
            .toList()
        : sequence.audioTracks;
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void toggleDisableSelectedClips() {
    if (_selectedClipIds.isEmpty) return;
    final unlockedSelected = <Clip>[];
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (_selectedClipIds.contains(c.id)) {
          unlockedSelected.add(c);
        }
      }
    }
    if (unlockedSelected.isEmpty) return;

    final shouldDisable = unlockedSelected.any((c) => !c.disabled);
    final targetIds = {for (final c in unlockedSelected) c.id};

    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => targetIds.contains(c.id)
                        ? c.copyWith(disabled: shouldDisable)
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  List<_ClipboardClip> _collectSelectionSnapshots() {
    if (_selectedClipIds.isEmpty) return const [];
    final raw = <({Clip clip, int trackIndex, bool isVideo})>[];
    for (var i = 0; i < sequence.videoTracks.length; i++) {
      for (final c in sequence.videoTracks[i].clips) {
        if (_selectedClipIds.contains(c.id)) {
          raw.add((clip: c, trackIndex: i, isVideo: true));
        }
      }
    }
    for (var i = 0; i < sequence.audioTracks.length; i++) {
      for (final c in sequence.audioTracks[i].clips) {
        if (_selectedClipIds.contains(c.id)) {
          raw.add((clip: c, trackIndex: i, isVideo: false));
        }
      }
    }
    if (raw.isEmpty) return const [];
    var minStart = raw.first.clip.startFrame;
    for (final item in raw.skip(1)) {
      if (item.clip.startFrame < minStart) minStart = item.clip.startFrame;
    }
    return [
      for (final item in raw)
        _ClipboardClip(
          clip: item.clip,
          trackIndex: item.trackIndex,
          isVideo: item.isVideo,
          startOffset: item.clip.startFrame - minStart,
        ),
    ];
  }

  void copySelectedClips() {
    final snapshots = _collectSelectionSnapshots();
    if (snapshots.isEmpty) return;
    _clipboardClips
      ..clear()
      ..addAll(snapshots);
    notifyListeners();
  }

  void pasteClipsAtPlayhead() {
    if (_clipboardClips.isEmpty) return;
    _insertClipSnapshots(_clipboardClips, _playheadFrame);
  }

  void duplicateSelectedClips() {
    final snapshots = _collectSelectionSnapshots();
    if (snapshots.isEmpty) return;
    var minStart = snapshots.first.clip.startFrame;
    for (final s in snapshots.skip(1)) {
      if (s.clip.startFrame < minStart) minStart = s.clip.startFrame;
    }
    _insertClipSnapshots(snapshots, minStart, trackIndexOffset: 1, createMissingTracks: true);
  }

  void _insertClipSnapshots(
    List<_ClipboardClip> snapshots,
    int anchorStartFrame, {
    int trackIndexOffset = 0,
    bool createMissingTracks = false,
  }) {
    var vTracks = List<Track>.from(sequence.videoTracks);
    var aTracks = List<Track>.from(sequence.audioTracks);

    final eligible = <({_ClipboardClip snap, int targetTrackIndex})>[];
    for (final s in snapshots) {
      final tracks = s.isVideo ? vTracks : aTracks;
      if (tracks.isEmpty && !createMissingTracks) continue;
      var targetIdx = s.trackIndex + trackIndexOffset;
      if (createMissingTracks) {
        while (targetIdx >= tracks.length) {
          final prefix = s.isVideo ? 'v' : 'a';
          final newTrack = Track(
            id: _nextId('${prefix}t'),
            index: tracks.length,
            name: '${prefix.toUpperCase()}${tracks.length + 1}',
          );
          tracks.add(newTrack);
        }
      }
      final idx = targetIdx.clamp(0, tracks.length - 1);
      if (tracks[idx].locked) continue;
      eligible.add((snap: s, targetTrackIndex: idx));
    }
    if (eligible.isEmpty) return;

    _pushUndo();
    final newIdByOldId = <String, String>{
      for (final e in eligible) e.snap.clip.id: _nextId('c'),
    };
    final groupCounts = <String, int>{};
    for (final e in eligible) {
      final g = e.snap.clip.linkGroupId;
      if (g != null) {
        groupCounts[g] = (groupCounts[g] ?? 0) + 1;
      }
    }
    final newGroupByOldGroup = <String, String>{
      for (final entry in groupCounts.entries)
        if (entry.value >= 2) entry.key: _nextId('lg'),
    };

    final insertedIds = <String>[];
    for (final e in eligible) {
      final orig = e.snap.clip;
      final newId = newIdByOldId[orig.id]!;
      final remappedLinked =
          orig.linkedClipId != null ? newIdByOldId[orig.linkedClipId!] : null;
      final remappedGroup =
          orig.linkGroupId != null ? newGroupByOldGroup[orig.linkGroupId!] : null;
      final startF = math.max(0, anchorStartFrame + e.snap.startOffset);
      final endF = startF + orig.durationFrames;

      final inserted = Clip(
        id: newId,
        assetId: orig.assetId,
        startFrame: startF,
        endFrame: endF,
        inFrame: orig.inFrame,
        outFrame: orig.outFrame,
        volumeDb: orig.volumeDb,
        audioStreamIndex: orig.audioStreamIndex,
        linkedClipId: remappedLinked,
        linkGroupId: remappedGroup,
        isMulticam: orig.isMulticam,
        activeCameraTrackIndex: orig.activeCameraTrackIndex,
        labelColor: orig.labelColor,
        scale: orig.scale,
        posX: orig.posX,
        posY: orig.posY,
        rotationDeg: orig.rotationDeg,
        disabled: orig.disabled,
        markers: [
          for (final m in orig.markers) m.copyWith(id: _nextId('mk')),
        ],
      );

      if (e.snap.isVideo) {
        vTracks[e.targetTrackIndex] = _withAddedClip(vTracks[e.targetTrackIndex], inserted);
      } else {
        aTracks[e.targetTrackIndex] = _withAddedClip(aTracks[e.targetTrackIndex], inserted);
      }
      insertedIds.add(newId);
    }

    _selectedGap = null;
    _selectedClipIds
      ..clear()
      ..addAll(insertedIds);

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void liftInOutRange() => _applyInOutRangeEdit(ripple: false);

  void extractInOutRange() => _applyInOutRangeEdit(ripple: true);

  void _applyInOutRangeEdit({required bool ripple}) {
    final rIn = _rangeInFrame;
    final rOut = _rangeOutFrame;
    if (rIn == null || rOut == null || rOut <= rIn) return;

    final shift = rOut - rIn;
    var anyChanged = false;
    final straddling = <Clip>[];
    final removedClipIds = <String>{};

    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      if (t.locked) continue;
      for (final c in t.clips) {
        if (c.endFrame > rIn && c.startFrame < rOut) {
          anyChanged = true;
          if (c.startFrame < rIn && c.endFrame > rOut) {
            straddling.add(c);
          } else if (c.startFrame >= rIn && c.endFrame <= rOut) {
            removedClipIds.add(c.id);
          }
        } else if (ripple && c.startFrame >= rOut) {
          anyChanged = true;
        }
      }
    }
    if (!anyChanged) return;

    _pushUndo();
    final rightIdByOldId = <String, String>{
      for (final c in straddling) c.id: _nextId('c'),
    };
    final groupCounts = <String, int>{};
    for (final c in straddling) {
      if (c.linkGroupId != null) {
        groupCounts[c.linkGroupId!] = (groupCounts[c.linkGroupId!] ?? 0) + 1;
      }
    }
    final rightGroupByOldGroup = <String, String>{
      for (final entry in groupCounts.entries)
        if (entry.value >= 2) entry.key: _nextId('lg'),
    };

    List<Track> processTracks(List<Track> tracks) => tracks.map((t) {
          if (t.locked) return t;
          final nextClips = <Clip>[];
          for (final c in t.clips) {
            if (c.endFrame <= rIn) {
              nextClips.add(c);
            } else if (c.startFrame >= rOut) {
              nextClips.add(ripple
                  ? c.copyWith(
                      startFrame: c.startFrame - shift,
                      endFrame: c.endFrame - shift,
                    )
                  : c);
            } else if (c.startFrame >= rIn && c.endFrame <= rOut) {
              // Removido por estar totalmente dentro de [rIn, rOut]
            } else if (c.startFrame < rIn && c.endFrame > rOut) {
              final leftDur = rIn - c.startFrame;
              final splitLeftSrc = c.inFrame + leftDur;
              final trimLeft = rOut - c.startFrame;
              final splitRightSrc = c.inFrame + trimLeft;

              nextClips.add(c.copyWith(
                endFrame: rIn,
                outFrame: splitLeftSrc,
                markers: c.markers.where((m) => m.sourceFrame < splitLeftSrc).toList(),
              ));

              final rightId = rightIdByOldId[c.id]!;
              final rightLinked =
                  c.linkedClipId != null ? rightIdByOldId[c.linkedClipId!] : null;
              final rightGroup =
                  c.linkGroupId != null ? rightGroupByOldGroup[c.linkGroupId!] : null;
              nextClips.add(Clip(
                id: rightId,
                assetId: c.assetId,
                startFrame: ripple ? rIn : rOut,
                endFrame: ripple ? (c.endFrame - shift) : c.endFrame,
                inFrame: splitRightSrc,
                outFrame: c.outFrame,
                volumeDb: c.volumeDb,
                audioStreamIndex: c.audioStreamIndex,
                linkedClipId: rightLinked,
                linkGroupId: rightGroup,
                isMulticam: c.isMulticam,
                activeCameraTrackIndex: c.activeCameraTrackIndex,
                labelColor: c.labelColor,
                scale: c.scale,
                posX: c.posX,
                posY: c.posY,
                rotationDeg: c.rotationDeg,
                disabled: c.disabled,
                markers: c.markers.where((m) => m.sourceFrame >= splitRightSrc).toList(),
              ));
            } else if (c.startFrame < rIn) {
              final leftDur = rIn - c.startFrame;
              final splitLeftSrc = c.inFrame + leftDur;
              nextClips.add(c.copyWith(
                endFrame: rIn,
                outFrame: splitLeftSrc,
                markers: c.markers.where((m) => m.sourceFrame < splitLeftSrc).toList(),
              ));
            } else {
              final trimLeft = rOut - c.startFrame;
              final splitRightSrc = c.inFrame + trimLeft;
              nextClips.add(c.copyWith(
                startFrame: ripple ? rIn : rOut,
                endFrame: ripple ? (c.endFrame - shift) : c.endFrame,
                inFrame: splitRightSrc,
                markers: c.markers.where((m) => m.sourceFrame >= splitRightSrc).toList(),
              ));
            }
          }
          return _copyTrack(t, clips: nextClips);
        }).toList();

    List<Track> cleanDanglingLinks(List<Track> tracks) => tracks
        .map((t) => _copyTrack(
              t,
              clips: t.clips
                  .map((c) => c.linkedClipId != null && removedClipIds.contains(c.linkedClipId)
                      ? c.copyWith(clearLinkedClip: true)
                      : c)
                  .toList(),
            ))
        .toList();

    var vTracks = processTracks(sequence.videoTracks);
    var aTracks = processTracks(sequence.audioTracks);
    if (removedClipIds.isNotEmpty) {
      vTracks = cleanDanglingLinks(vTracks);
      aTracks = cleanDanglingLinks(aTracks);
    }

    _selectedClipIds.removeAll(removedClipIds);
    _selectedGap = null;
    if (ripple) {
      _playheadFrame = rIn;
      playheadNotifier.value = rIn;
      _rangeInFrame = null;
      _rangeOutFrame = null;
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  void nudgeSelectedClips(int deltaFrames) {
    if (deltaFrames == 0 || _selectedClipIds.isEmpty) return;

    final movedIds = <String>{};
    for (final id in _selectedClipIds) {
      if (isClipOnLockedTrack(id)) continue;
      final cluster = _linkedClusterIds(id);
      if (cluster.any(isClipOnLockedTrack)) continue;
      movedIds.addAll(cluster);
    }
    if (movedIds.isEmpty) return;

    var effectiveDelta = deltaFrames;
    for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
      final moving = t.clips.where((c) => movedIds.contains(c.id)).toList();
      if (moving.isEmpty) continue;
      final staticClips = t.clips.where((c) => !movedIds.contains(c.id)).toList();

      for (final c in moving) {
        if (effectiveDelta < 0) {
          if (c.startFrame + effectiveDelta < 0) {
            effectiveDelta = -c.startFrame;
          }
          for (final s in staticClips) {
            if (s.endFrame <= c.startFrame) {
              final maxLeft = c.startFrame - s.endFrame;
              if (effectiveDelta < -maxLeft) {
                effectiveDelta = -maxLeft;
              }
            } else if (s.startFrame < c.startFrame && s.endFrame > c.startFrame) {
              effectiveDelta = 0;
            }
          }
        } else if (effectiveDelta > 0) {
          for (final s in staticClips) {
            if (s.startFrame >= c.endFrame) {
              final maxRight = s.startFrame - c.endFrame;
              if (effectiveDelta > maxRight) {
                effectiveDelta = maxRight;
              }
            } else if (s.startFrame < c.endFrame && s.endFrame > c.endFrame) {
              effectiveDelta = 0;
            }
          }
        }
      }
    }
    if (effectiveDelta == 0) return;

    _pushUndo();
    List<Track> shiftTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => movedIds.contains(c.id)
                        ? c.copyWith(
                            startFrame: c.startFrame + effectiveDelta,
                            endFrame: c.endFrame + effectiveDelta,
                          )
                        : c)
                    .toList()
                  ..sort((a, b) => a.startFrame.compareTo(b.startFrame)),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: shiftTracks(sequence.videoTracks),
      audioTracks: shiftTracks(sequence.audioTracks),
    ));
  }

  void copyClipAttributes(String clipId) {
    final target = _findClip(clipId);
    if (target == null) return;
    _copiedAttributes = (
      scale: target.scale,
      posX: target.posX,
      posY: target.posY,
      rotationDeg: target.rotationDeg,
      volumeDb: target.volumeDb,
      labelColor: target.labelColor,
    );
    notifyListeners();
  }

  void pasteAttributesToSelected({
    bool transform = true,
    bool volume = true,
    bool label = true,
  }) {
    final attrs = _copiedAttributes;
    if (attrs == null || _selectedClipIds.isEmpty || (!transform && !volume && !label)) {
      return;
    }
    final hasUnlocked = [...sequence.videoTracks, ...sequence.audioTracks].any(
      (t) => !t.locked && t.clips.any((c) => _selectedClipIds.contains(c.id)),
    );
    if (!hasUnlocked) return;

    _pushUndo();
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => t.locked
            ? t
            : _copyTrack(
                t,
                clips: t.clips
                    .map((c) => _selectedClipIds.contains(c.id)
                        ? c.copyWith(
                            scale: transform ? attrs.scale : c.scale,
                            posX: transform ? attrs.posX : c.posX,
                            posY: transform ? attrs.posY : c.posY,
                            rotationDeg: transform ? attrs.rotationDeg : c.rotationDeg,
                            volumeDb: volume ? attrs.volumeDb : c.volumeDb,
                            labelColor: label ? attrs.labelColor : c.labelColor,
                            clearLabelColor: label && attrs.labelColor == null,
                          )
                        : c)
                    .toList(),
              ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  void toggleTrackMute(String trackId, {required bool isVideo}) {
    _pushUndo();
    final vTracks = isVideo
        ? sequence.videoTracks
            .map((t) => t.id == trackId ? _copyTrack(t, muted: !t.muted) : t)
            .toList()
        : sequence.videoTracks;
    final aTracks = !isVideo
        ? sequence.audioTracks
            .map((t) => t.id == trackId ? _copyTrack(t, muted: !t.muted) : t)
            .toList()
        : sequence.audioTracks;
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Aplica clipes resultantes do Corte Automático de Silêncio apenas no clipe selecionado (e seu vínculo).
  void applySilenceCutToClip(String targetClipId, List<Clip> segments) {
    final loc = _findClipLocation(targetClipId);
    if (loc == null || loc.track.locked) return;

    final rawCluster = _linkedClusterIds(targetClipId);
    final clusterIds = rawCluster.where((id) => !isClipOnLockedTrack(id)).toSet();
    if (clusterIds.isEmpty) return;

    _pushUndo();
    final baseStart = loc.clip.startFrame;

    // Identifica faixas de vídeo e áudio desbloqueadas envolvidas
    final vClips = <Clip>[];
    final aClips = <Clip>[];
    final hasVideo = sequence.videoTracks
        .any((t) => !t.locked && t.clips.any((c) => clusterIds.contains(c.id)));
    final hasAudio = sequence.audioTracks
        .any((t) => !t.locked && t.clips.any((c) => clusterIds.contains(c.id)));

    for (final seg in segments) {
      final shiftedStart = baseStart + seg.startFrame;
      final shiftedEnd = baseStart + seg.endFrame;
      final vId = hasVideo ? _nextId('vc') : null;
      final aId = hasAudio ? _nextId('ac') : null;

      if (vId != null) {
        vClips.add(seg.copyWith(
          id: vId,
          startFrame: shiftedStart,
          endFrame: shiftedEnd,
          linkedClipId: aId,
        ));
      }
      if (aId != null) {
        aClips.add(seg.copyWith(
          id: aId,
          startFrame: shiftedStart,
          endFrame: shiftedEnd,
          linkedClipId: vId,
        ));
      }
    }

    var insertedV = false;
    var insertedA = false;
    final vTracks = sequence.videoTracks.map((t) {
      if (t.locked) return t;
      final hadTarget = t.clips.any((c) => clusterIds.contains(c.id));
      final kept = t.clips.where((c) => !clusterIds.contains(c.id)).toList();
      if (hadTarget && !insertedV) {
        insertedV = true;
        return _copyTrack(t, clips: [...kept, ...vClips]);
      }
      return _copyTrack(t, clips: kept);
    }).toList();

    final aTracks = sequence.audioTracks.map((t) {
      if (t.locked) return t;
      final hadTarget = t.clips.any((c) => clusterIds.contains(c.id));
      final kept = t.clips.where((c) => !clusterIds.contains(c.id)).toList();
      if (hadTarget && !insertedA) {
        insertedA = true;
        return _copyTrack(t, clips: [...kept, ...aClips]);
      }
      return _copyTrack(t, clips: kept);
    }).toList();

    _selectedClipIds.clear();
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Aplica clipes resultantes do Corte Automático de Silêncio apenas no trecho [rangeIn, rangeOut] da timeline.
  void applySilenceCutToRange(
    int rangeIn,
    int rangeOut,
    String assetId,
    List<Clip> speechSegments, {
    bool rippleDelete = true,
  }) {
    if (rangeOut <= rangeIn) return;

    final asset = _project.assets.where((a) => a.id == assetId).firstOrNull;
    final isVideo = asset?.type == MediaType.video;

    final hasUnlockedVideoRange = isVideo &&
        sequence.videoTracks.any(
            (t) => !t.locked && t.clips.any((c) => c.endFrame > rangeIn && c.startFrame < rangeOut));
    final hasUnlockedAudioRange = sequence.audioTracks.any(
        (t) => !t.locked && t.clips.any((c) => c.endFrame > rangeIn && c.startFrame < rangeOut));
    final hasUnlockedAfter = rippleDelete &&
        ((isVideo && sequence.videoTracks.any((t) => !t.locked && t.clips.any((c) => c.startFrame >= rangeOut))) ||
            sequence.audioTracks.any((t) => !t.locked && t.clips.any((c) => c.startFrame >= rangeOut)));
    if (!hasUnlockedVideoRange && !hasUnlockedAudioRange && !hasUnlockedAfter) return;

    _pushUndo();

    final newSpan = rippleDelete
        ? speechSegments.fold<int>(0, (sum, c) => sum + c.durationFrames)
        : (rangeOut - rangeIn);
    final deltaShift = rippleDelete ? (newSpan - (rangeOut - rangeIn)) : 0;

    final newVideoClips = <Clip>[];
    final newAudioClips = <Clip>[];
    var cursor = rangeIn;

    for (final seg in speechSegments) {
      final startF = rippleDelete ? cursor : (rangeIn + seg.startFrame);
      final endF = startF + seg.durationFrames;
      cursor = endF;

      final aId = hasUnlockedAudioRange ? _nextId('ac') : null;
      final vId = hasUnlockedVideoRange ? _nextId('vc') : null;
      if (aId != null) {
        newAudioClips.add(seg.copyWith(
          id: aId,
          startFrame: startF,
          endFrame: endF,
          linkedClipId: vId,
          clearLinkedClip: vId == null,
        ));
      }
      if (vId != null) {
        newVideoClips.add(seg.copyWith(
          id: vId,
          startFrame: startF,
          endFrame: endF,
          linkedClipId: aId,
          clearLinkedClip: aId == null,
        ));
      }
    }

    List<Track> sliceTracks(List<Track> tracks, List<Clip> replacements) {
      var inserted = false;
      return tracks.map((t) {
        if (t.locked) return t;
        final nextClips = <Clip>[];
        var touched = false;

        for (final c in t.clips) {
          if (c.endFrame <= rangeIn) {
            nextClips.add(c);
          } else if (c.startFrame >= rangeOut) {
            nextClips.add(deltaShift == 0
                ? c
                : c.copyWith(
                    startFrame: c.startFrame + deltaShift,
                    endFrame: c.endFrame + deltaShift,
                  ));
          } else {
            touched = true;
            if (c.startFrame < rangeIn) {
              final leftDur = rangeIn - c.startFrame;
              final splitLeftSrc = c.inFrame + leftDur;
              nextClips.add(c.copyWith(
                endFrame: rangeIn,
                outFrame: splitLeftSrc,
                markers: c.markers.where((m) => m.sourceFrame < splitLeftSrc).toList(),
              ));
            }
            if (c.endFrame > rangeOut) {
              final trimLeft = rangeOut - c.startFrame;
              final splitRightSrc = c.inFrame + trimLeft;
              nextClips.add(c.copyWith(
                id: c.startFrame < rangeIn ? _nextId('c') : c.id,
                startFrame: rangeOut + deltaShift,
                endFrame: c.endFrame + deltaShift,
                inFrame: splitRightSrc,
                clearLinkedClip: c.startFrame < rangeIn,
                clearLinkGroup: c.startFrame < rangeIn,
                markers: c.markers.where((m) => m.sourceFrame >= splitRightSrc).toList(),
              ));
            }
          }
        }

        if (touched && !inserted && replacements.isNotEmpty) {
          inserted = true;
          nextClips.addAll(replacements);
        }
        nextClips.sort((a, b) => a.startFrame.compareTo(b.startFrame));
        return _copyTrack(t, clips: nextClips);
      }).toList();
    }

    final vTracks = isVideo ? sliceTracks(sequence.videoTracks, newVideoClips) : sequence.videoTracks;
    final aTracks = sliceTracks(sequence.audioTracks, newAudioClips);

    _selectedClipIds.clear();
    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  /// Aplica clipes resultantes do Corte Automático de Silêncio para um asset inteiro.
  void applySilenceCutClips(String assetId, List<Clip> audioSegments) {
    final asset = _project.assets.where((a) => a.id == assetId).firstOrNull;
    final isVideo = asset?.type == MediaType.video;

    final vTracks = List<Track>.from(sequence.videoTracks);
    final aTracks = List<Track>.from(sequence.audioTracks);
    final canWriteVideo = isVideo && vTracks.isNotEmpty && !vTracks[0].locked;
    final canWriteAudio = aTracks.isNotEmpty && !aTracks[0].locked;
    if (!canWriteVideo && !canWriteAudio) return;

    _pushUndo();
    final newAudioClips = <Clip>[];
    final newVideoClips = <Clip>[];

    for (final seg in audioSegments) {
      final aId = canWriteAudio ? _nextId('ac') : null;
      final vId = canWriteVideo ? _nextId('vc') : null;
      if (aId != null) {
        newAudioClips.add(seg.copyWith(
          id: aId,
          linkedClipId: vId,
          clearLinkedClip: vId == null,
        ));
      }
      if (vId != null) {
        newVideoClips.add(seg.copyWith(
          id: vId,
          linkedClipId: aId,
          clearLinkedClip: aId == null,
        ));
      }
    }

    if (canWriteVideo) {
      final kept = vTracks[0].clips.where((c) => c.assetId != assetId).toList();
      vTracks[0] = _copyTrack(vTracks[0], clips: [...kept, ...newVideoClips]);
    }
    if (canWriteAudio) {
      final kept = aTracks[0].clips.where((c) => c.assetId != assetId).toList();
      aTracks[0] = _copyTrack(aTracks[0], clips: [...kept, ...newAudioClips]);
    }

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: vTracks,
      audioTracks: aTracks,
    ));
  }

  ({Track track, Clip clip, bool isVideo})? _findClipLocation(String clipId) {
    for (final track in sequence.videoTracks) {
      for (final clip in track.clips) {
        if (clip.id == clipId) return (track: track, clip: clip, isVideo: true);
      }
    }
    for (final track in sequence.audioTracks) {
      for (final clip in track.clips) {
        if (clip.id == clipId) return (track: track, clip: clip, isVideo: false);
      }
    }
    return null;
  }

  Set<String> _linkedClusterIds(String clipId) {
    final target = _findClip(clipId);
    if (target == null) return {clipId};
    final result = <String>{clipId};
    if (target.linkedClipId != null) {
      result.add(target.linkedClipId!);
    }
    if (target.linkGroupId != null) {
      for (final t in [...sequence.videoTracks, ...sequence.audioTracks]) {
        for (final c in t.clips) {
          if (c.linkGroupId == target.linkGroupId) {
            result.add(c.id);
          }
        }
      }
    }
    return result;
  }

  Clip? _findClip(String clipId) {
    for (final track in [...sequence.videoTracks, ...sequence.audioTracks]) {
      for (final clip in track.clips) {
        if (clip.id == clipId) return clip;
      }
    }
    return null;
  }

  List<Track> _splitInTracks(
    List<Track> tracks,
    String targetClipId,
    int splitFrame,
    int offset,
    String rightId,
    String? rightLinkedId,
  ) {
    return tracks.map((track) {
      if (track.locked) return track;
      final idx = track.clips.indexWhere((c) => c.id == targetClipId);
      if (idx == -1) return track;

      final orig = track.clips[idx];
      final splitSrc = orig.inFrame + offset;
      final left = orig.copyWith(
        endFrame: splitFrame,
        outFrame: splitSrc,
        markers: orig.markers.where((m) => m.sourceFrame < splitSrc).toList(),
      );
      final right = Clip(
        id: rightId,
        assetId: orig.assetId,
        startFrame: splitFrame,
        endFrame: orig.endFrame,
        inFrame: splitSrc,
        outFrame: orig.outFrame,
        volumeDb: orig.volumeDb,
        audioStreamIndex: orig.audioStreamIndex,
        linkedClipId: rightLinkedId,
        isMulticam: orig.isMulticam,
        activeCameraTrackIndex: orig.activeCameraTrackIndex,
        labelColor: orig.labelColor,
        scale: orig.scale,
        posX: orig.posX,
        posY: orig.posY,
        rotationDeg: orig.rotationDeg,
        disabled: orig.disabled,
        markers: orig.markers.where((m) => m.sourceFrame >= splitSrc).toList(),
      );
      final updatedClips = [...track.clips];
      updatedClips.replaceRange(idx, idx + 1, [left, right]);
      return _copyTrack(track, clips: updatedClips);
    }).toList();
  }

  void _updateClipInTracks(Clip updatedClip) {
    List<Track> mapTracks(List<Track> tracks) => tracks
        .map((t) => _copyTrack(
              t,
              clips: t.clips.map((c) => c.id == updatedClip.id ? updatedClip : c).toList(),
            ))
        .toList();

    _replaceSequence(Sequence(
      name: sequence.name,
      timebase: sequence.timebase,
      ntsc: sequence.ntsc,
      width: sequence.width,
      height: sequence.height,
      videoTracks: mapTracks(sequence.videoTracks),
      audioTracks: mapTracks(sequence.audioTracks),
    ));
  }

  /// Insere um clipe na faixa fazendo overwrite em qualquer trecho sobreposto (estilo NLE).
  Track _withAddedClip(Track track, Clip newClip) {
    final result = <Clip>[];
    final ns = newClip.startFrame;
    final ne = newClip.endFrame;

    for (final c in track.clips) {
      if (c.endFrame <= ns || c.startFrame >= ne) {
        result.add(c);
        continue;
      }
      // Parte esquerda remanescente
      if (c.startFrame < ns) {
        final leftDur = ns - c.startFrame;
        result.add(c.copyWith(
          endFrame: ns,
          outFrame: c.inFrame + leftDur,
        ));
      }
      // Parte direita remanescente
      if (c.endFrame > ne) {
        final trimLeft = ne - c.startFrame;
        result.add(c.copyWith(
          id: c.startFrame < ns ? _nextId('c') : c.id,
          startFrame: ne,
          inFrame: c.inFrame + trimLeft,
          clearLinkedClip: c.startFrame < ns,
          clearLinkGroup: c.startFrame < ns,
        ));
      }
    }

    result.add(newClip);
    result.sort((a, b) => a.startFrame.compareTo(b.startFrame));
    return _copyTrack(track, clips: result);
  }

  Track _copyTrack(
    Track track, {
    int? index,
    String? name,
    double? volumeDb,
    bool? muted,
    bool? solo,
    bool? locked,
    double? height,
    List<Clip>? clips,
  }) {
    return Track(
      id: track.id,
      index: index ?? track.index,
      name: name ?? track.name,
      volumeDb: volumeDb ?? track.volumeDb,
      muted: muted ?? track.muted,
      solo: solo ?? track.solo,
      locked: locked ?? track.locked,
      height: height ?? track.height,
      clips: clips ?? track.clips,
    );
  }

  void _replaceSequence(Sequence next) {
    final nextWithId = Sequence(
      id: sequence.id,
      name: next.name,
      timebase: next.timebase,
      ntsc: next.ntsc,
      width: next.width,
      height: next.height,
      videoTracks: next.videoTracks,
      audioTracks: next.audioTracks,
    );
    if (_activeSequenceId == _project.sequence.id) {
      _project = Project(
        version: _project.version,
        name: _project.name,
        assets: _project.assets,
        sequence: nextWithId,
        compositions: _project.compositions,
      );
    } else {
      final newDur = math.max(1, nextWithId.durationFrames);
      _project = Project(
        version: _project.version,
        name: _project.name,
        assets: _project.assets
            .map((a) => a.compositionId == nextWithId.id
                ? MediaAsset(
                    id: a.id,
                    type: a.type,
                    filePath: a.filePath,
                    proxyPath: a.proxyPath,
                    compositionId: a.compositionId,
                    width: a.width,
                    height: a.height,
                    fpsNum: a.fpsNum,
                    fpsDen: a.fpsDen,
                    sampleRate: a.sampleRate,
                    channels: a.channels,
                    durationFrames: math.max(a.durationFrames, newDur),
                  )
                : a)
            .toList(),
        sequence: _project.sequence,
        compositions: _project.compositions
            .map((c) => c.id == nextWithId.id ? nextWithId : c)
            .toList(),
      );
    }
    notifyListeners();
  }
}
