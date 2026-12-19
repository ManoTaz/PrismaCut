import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/theme.dart';
import '../../core/timecode.dart';
import '../../models/project_models.dart';

class SourcePreviewDialog extends StatefulWidget {
  const SourcePreviewDialog({
    super.key,
    required this.asset,
    required this.timebase,
    required this.onInsertToTimeline,
    this.onInsertRangeToTimeline,
    this.onInsertWithMode,
  });

  final MediaAsset asset;
  final int timebase;
  final VoidCallback onInsertToTimeline;
  final void Function(int inFrame, int outFrame)? onInsertRangeToTimeline;
  final void Function(int inFrame, int outFrame, MediaDragMode mode)? onInsertWithMode;

  @override
  State<SourcePreviewDialog> createState() => _SourcePreviewDialogState();
}

class _SourcePreviewDialogState extends State<SourcePreviewDialog> {
  Player? _player;
  VideoController? _videoController;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  StreamSubscription<bool>? _playSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  int _inFrame = 0;
  int? _outFrame;

  int _totalFrames(int totalMs) {
    final fromAsset = widget.asset.durationFrames;
    final fromPlayer = (totalMs / 1000.0 * widget.timebase).round();
    return mathMax(mathMax(fromAsset, fromPlayer), 1);
  }

  int _currentFrame(int totalFrames) {
    return (_position.inMilliseconds / 1000.0 * widget.timebase)
        .round()
        .clamp(0, totalFrames);
  }

  Future<void> _seekToFrame(int frame, int totalFrames) async {
    final clamped = frame.clamp(0, totalFrames);
    final ms = (clamped / widget.timebase * 1000).round();
    await _player?.seek(Duration(milliseconds: ms));
    if (mounted) {
      setState(() => _position = Duration(milliseconds: ms));
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.asset.type != MediaType.image) {
      final player = Player();
      _player = player;
      if (widget.asset.type == MediaType.video) {
        _videoController = VideoController(player);
      }
      final path = widget.asset.proxyPath ?? widget.asset.filePath;
      player.open(Media(path), play: false);
      _posSub = player.stream.position.listen((d) {
        if (mounted) setState(() => _position = d);
      });
      _durSub = player.stream.duration.listen((d) {
        if (mounted) setState(() => _duration = d);
      });
      _playSub = player.stream.playing.listen((p) {
        if (mounted) setState(() => _isPlaying = p);
      });
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _playSub?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fileName = widget.asset.filePath.split(RegExp(r'[\\/]')).last;
    final fallbackMs = (widget.asset.durationFrames / widget.timebase * 1000).round();
    final totalMs = mathMax(_duration.inMilliseconds, mathMax(fallbackMs, 1));
    final totalFrames = _totalFrames(totalMs);
    final posMs = _position.inMilliseconds.clamp(0, totalMs);
    final curFrame = _currentFrame(totalFrames);
    final effectiveIn = _inFrame.clamp(0, totalFrames - 1);
    final effectiveOut = (_outFrame ?? totalFrames).clamp(effectiveIn + 1, totalFrames);
    final hasCustomRange = effectiveIn > 0 || effectiveOut < totalFrames;

    final currentTc = TimecodeMath.framesToTimecode(curFrame, widget.timebase);
    final totalTc = TimecodeMath.framesToTimecode(totalFrames, widget.timebase);
    final inTc = TimecodeMath.framesToTimecode(effectiveIn, widget.timebase);
    final outTc = TimecodeMath.framesToTimecode(effectiveOut, widget.timebase);
    final rangeDurTc = TimecodeMath.framesToTimecode(
      effectiveOut - effectiveIn,
      widget.timebase,
    );

    return CallbackShortcuts(
      bindings: widget.asset.type == MediaType.image
          ? const {}
          : {
              const SingleActivator(LogicalKeyboardKey.space): () =>
                  _player?.playOrPause(),
              const SingleActivator(LogicalKeyboardKey.keyI): () {
                setState(() {
                  _inFrame = curFrame.clamp(0, effectiveOut - 1);
                });
              },
              const SingleActivator(LogicalKeyboardKey.keyO): () {
                setState(() {
                  _outFrame = curFrame.clamp(effectiveIn + 1, totalFrames);
                });
              },
              const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                  _seekToFrame(curFrame - 1, totalFrames),
              const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                  _seekToFrame(curFrame + 1, totalFrames),
            },
      child: Focus(
        autofocus: true,
        child: AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.preview, size: 18, color: EditorTheme.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Preview de Origem — $fileName',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: EditorTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 680,
            height: hasCustomRange || widget.asset.type != MediaType.image ? 485 : 420,
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: EditorTheme.bgVoid,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: EditorTheme.border),
                    ),
                    child: _buildPreviewContent(),
                  ),
                ),
                if (widget.asset.type != MediaType.image) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Reproduzir / Pausar (Espaço)',
                        icon: Icon(
                          _isPlaying ? Icons.pause : Icons.play_arrow,
                          size: 20,
                          color: EditorTheme.textPrimary,
                        ),
                        onPressed: () => _player?.playOrPause(),
                      ),
                      _stepButton(
                        label: '-1f',
                        tooltip: 'Voltar 1 frame (←)',
                        onPressed: () => _seekToFrame(curFrame - 1, totalFrames),
                      ),
                      const SizedBox(width: 4),
                      _stepButton(
                        label: '+1f',
                        tooltip: 'Avançar 1 frame (→)',
                        onPressed: () => _seekToFrame(curFrame + 1, totalFrames),
                      ),
                      Expanded(
                        child: Slider(
                          value: posMs.toDouble(),
                          min: 0,
                          max: totalMs.toDouble(),
                          onChanged: (v) =>
                              _player?.seek(Duration(milliseconds: v.round())),
                        ),
                      ),
                      Text(
                        '$currentTc / $totalTc',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: EditorTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: EditorTheme.bgDark,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: EditorTheme.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const Text(
                              'Seletor de Trecho',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: EditorTheme.textPrimary,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              'Duração: $rangeDurTc',
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: EditorTheme.accentBlue,
                              ),
                            ),
                            if (hasCustomRange) ...[
                              const SizedBox(width: 8),
                              TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                onPressed: () => setState(() {
                                  _inFrame = 0;
                                  _outFrame = totalFrames;
                                }),
                                child: const Text('Limpar', style: TextStyle(fontSize: 11)),
                              ),
                            ],
                          ],
                        ),
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 4,
                            activeTrackColor: EditorTheme.accentBlue,
                            inactiveTrackColor: EditorTheme.border,
                            thumbColor: EditorTheme.accentBlue,
                            rangeThumbShape: const RoundRangeSliderThumbShape(
                              enabledThumbRadius: 6.5,
                            ),
                          ),
                          child: RangeSlider(
                            values: RangeValues(
                              effectiveIn.toDouble(),
                              effectiveOut.toDouble(),
                            ),
                            min: 0,
                            max: totalFrames.toDouble(),
                            onChanged: (values) {
                              final nextIn = values.start
                                  .round()
                                  .clamp(0, totalFrames - 1);
                              final nextOut = values.end
                                  .round()
                                  .clamp(nextIn + 1, totalFrames);
                              setState(() {
                                _inFrame = nextIn;
                                _outFrame = nextOut;
                              });
                            },
                            onChangeEnd: (values) {
                              // Move preview para o ponto recém-ajustado para inspeção visual
                              if (values.start.round() != effectiveIn) {
                                _seekToFrame(values.start.round(), totalFrames);
                              } else {
                                _seekToFrame(values.end.round(), totalFrames);
                              }
                            },
                          ),
                        ),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () => setState(() {
                                _inFrame = curFrame.clamp(0, effectiveOut - 1);
                              }),
                              icon: const Icon(Icons.first_page, size: 14),
                              label: const Text('In (I)', style: TextStyle(fontSize: 11)),
                            ),
                            const SizedBox(width: 4),
                            _stepButton(
                              label: '-1f',
                              tooltip: 'Recuar In 1 frame',
                              onPressed: () {
                                final next = (effectiveIn - 1).clamp(0, effectiveOut - 1);
                                setState(() => _inFrame = next);
                                _seekToFrame(next, totalFrames);
                              },
                            ),
                            const SizedBox(width: 2),
                            _stepButton(
                              label: '+1f',
                              tooltip: 'Avançar In 1 frame',
                              onPressed: () {
                                final next = (effectiveIn + 1).clamp(0, effectiveOut - 1);
                                setState(() => _inFrame = next);
                                _seekToFrame(next, totalFrames);
                              },
                            ),
                            const SizedBox(width: 6),
                            Text(
                              inTc,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: EditorTheme.textSecondary,
                              ),
                            ),
                            const Spacer(),
                            Text(
                              outTc,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                color: EditorTheme.textSecondary,
                              ),
                            ),
                            const SizedBox(width: 6),
                            _stepButton(
                              label: '-1f',
                              tooltip: 'Recuar Out 1 frame',
                              onPressed: () {
                                final next = (effectiveOut - 1).clamp(effectiveIn + 1, totalFrames);
                                setState(() => _outFrame = next);
                                _seekToFrame(next, totalFrames);
                              },
                            ),
                            const SizedBox(width: 2),
                            _stepButton(
                              label: '+1f',
                              tooltip: 'Avançar Out 1 frame',
                              onPressed: () {
                                final next = (effectiveOut + 1).clamp(effectiveIn + 1, totalFrames);
                                setState(() => _outFrame = next);
                                _seekToFrame(next, totalFrames);
                              },
                            ),
                            const SizedBox(width: 4),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () => setState(() {
                                _outFrame = curFrame.clamp(effectiveIn + 1, totalFrames);
                              }),
                              icon: const Icon(Icons.last_page, size: 14),
                              label: const Text('Out (O)', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Fechar'),
            ),
            if (widget.onInsertWithMode != null &&
                widget.asset.type == MediaType.video &&
                widget.asset.effectiveAudioStreams > 0) ...[
              OutlinedButton.icon(
                onPressed: () {
                  widget.onInsertWithMode!(effectiveIn, effectiveOut, MediaDragMode.videoOnly);
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.videocam_outlined, size: 15),
                label: const Text('Só Vídeo'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  widget.onInsertWithMode!(effectiveIn, effectiveOut, MediaDragMode.audioOnly);
                  Navigator.of(context).pop();
                },
                icon: const Icon(Icons.audiotrack_outlined, size: 15),
                label: const Text('Só Áudio'),
              ),
            ],
            FilledButton.icon(
              onPressed: () {
                if (widget.onInsertRangeToTimeline != null && hasCustomRange) {
                  widget.onInsertRangeToTimeline!(effectiveIn, effectiveOut);
                } else {
                  widget.onInsertToTimeline();
                }
                Navigator.of(context).pop();
              },
              icon: const Icon(Icons.playlist_add, size: 16),
              label: Text(
                hasCustomRange ? 'Inserir Trecho na Agulha' : 'Inserir na Agulha',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepButton({
    required String label,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(3),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
          decoration: BoxDecoration(
            color: EditorTheme.bgElevated,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: EditorTheme.border),
          ),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              fontFamily: 'monospace',
              color: EditorTheme.textPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPreviewContent() {
    if (widget.asset.type == MediaType.image) {
      return Image.file(File(widget.asset.filePath), fit: BoxFit.contain);
    }
    if (widget.asset.type == MediaType.video && _videoController != null) {
      return Video(controller: _videoController!, fit: BoxFit.contain, controls: NoVideoControls);
    }
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.audiotrack, size: 48, color: EditorTheme.accentGreen),
          SizedBox(height: 8),
          Text(
            'Pré-visualização de Áudio',
            style: TextStyle(fontSize: 12, color: EditorTheme.textSecondary),
          ),
        ],
      ),
    );
  }

  int mathMax(int a, int b) => a > b ? a : b;
}
