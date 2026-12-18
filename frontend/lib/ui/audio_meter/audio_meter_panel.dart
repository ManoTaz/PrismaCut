import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/timecode.dart';
import '../../state/timeline_controller.dart';
import '../widgets/panel_header.dart';

/// Painel de medidor de áudio em tempo real (VU Meter em dBFS) estilo Premiere/DaVinci.
class AudioMeterPanel extends StatefulWidget {
  const AudioMeterPanel({
    super.key,
    required this.controller,
    this.headerWrapper,
    this.onMoveLeft,
    this.onMoveRight,
    this.onClose,
  });

  final TimelineController controller;
  final Widget Function(Widget header)? headerWrapper;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onClose;

  @override
  State<AudioMeterPanel> createState() => _AudioMeterPanelState();
}

class _AudioMeterPanelState extends State<AudioMeterPanel> {
  static const double _minDb = -54.0;
  static const double _floorDb = -60.0;

  double _leftDb = _floorDb;
  double _rightDb = _floorDb;
  double _peakHoldLeftDb = _floorDb;
  double _peakHoldRightDb = _floorDb;
  DateTime _peakHoldLeftTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _peakHoldRightTime = DateTime.fromMillisecondsSinceEpoch(0);
  bool _clippedLeft = false;
  bool _clippedRight = false;
  int _lastObservedFrame = -1;
  int _lastObservedSeekSerial = -1;
  Timer? _ballisticsTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _lastObservedFrame = widget.controller.playheadFrame;
    _lastObservedSeekSerial = widget.controller.manualSeekSerial;
    _sampleCurrentFrame();
    _ballisticsTimer = Timer.periodic(
      const Duration(milliseconds: 33),
      (_) => _tickBallistics(),
    );
  }

  @override
  void didUpdateWidget(covariant AudioMeterPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _sampleCurrentFrame();
    }
  }

  @override
  void dispose() {
    _ballisticsTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    final ctrl = widget.controller;
    if (ctrl.playheadFrame != _lastObservedFrame ||
        ctrl.manualSeekSerial != _lastObservedSeekSerial ||
        ctrl.isPlaying) {
      _lastObservedFrame = ctrl.playheadFrame;
      _lastObservedSeekSerial = ctrl.manualSeekSerial;
      _sampleCurrentFrame();
    } else if (mounted) {
      setState(() {});
    }
  }

  void _tickBallistics() {
    if (!mounted) return;
    final ctrl = widget.controller;
    if (ctrl.isPlaying) {
      _sampleCurrentFrame();
      return;
    }

    final now = DateTime.now();
    var changed = false;

    // Decaimento suave (~27 dB/s -> ~0.9 dB por tick de 33ms) quando parado
    if (_leftDb > _floorDb) {
      _leftDb = math.max(_floorDb, _leftDb - 1.2);
      changed = true;
    }
    if (_rightDb > _floorDb) {
      _rightDb = math.max(_floorDb, _rightDb - 1.2);
      changed = true;
    }
    if (_peakHoldLeftDb > _floorDb &&
        now.difference(_peakHoldLeftTime).inMilliseconds > 1100) {
      _peakHoldLeftDb = math.max(_floorDb, _peakHoldLeftDb - 1.4);
      changed = true;
    }
    if (_peakHoldRightDb > _floorDb &&
        now.difference(_peakHoldRightTime).inMilliseconds > 1100) {
      _peakHoldRightDb = math.max(_floorDb, _peakHoldRightDb - 1.4);
      changed = true;
    }

    if (changed) {
      setState(() {});
    }
  }

  void _sampleCurrentFrame() {
    final sample = _computeInstantaneousDb();
    final now = DateTime.now();

    double nextLevel(double current, double target) {
      if (target >= current) return target;
      return math.max(target, current - 2.2);
    }

    final newLeft = nextLevel(_leftDb, sample.leftDb);
    final newRight = nextLevel(_rightDb, sample.rightDb);

    if (newLeft >= _peakHoldLeftDb ||
        now.difference(_peakHoldLeftTime).inMilliseconds > 1200) {
      _peakHoldLeftDb = newLeft;
      _peakHoldLeftTime = now;
    }
    if (newRight >= _peakHoldRightDb ||
        now.difference(_peakHoldRightTime).inMilliseconds > 1200) {
      _peakHoldRightDb = newRight;
      _peakHoldRightTime = now;
    }

    if (sample.leftDb > 0.0) _clippedLeft = true;
    if (sample.rightDb > 0.0) _clippedRight = true;

    _leftDb = newLeft;
    _rightDb = newRight;

    if (mounted) {
      setState(() {});
    }
  }

  ({double leftDb, double rightDb}) _computeInstantaneousDb() {
    final ctrl = widget.controller;
    final seq = ctrl.sequence;
    final assetsById = {for (final a in ctrl.project.assets) a.id: a};

    final frame = ctrl.playheadFrame;
    final fps = TimecodeMath.effectiveFps(seq.timebase, ntsc: seq.ntsc);
    final audioTracks = seq.audioTracks;
    final hasSolo = audioTracks.any((t) => t.solo);

    double totalLinear = 0.0;

    for (final track in audioTracks) {
      if (track.muted) continue;
      if (hasSolo && !track.solo) continue;

      final trackGain = math.pow(10.0, track.volumeDb / 20.0).toDouble();
      if (trackGain <= 0.0001) continue;

      for (final clip in track.clips) {
        if (clip.disabled) continue;
        if (frame < clip.startFrame || frame >= clip.endFrame) continue;
        if (!assetsById.containsKey(clip.assetId)) continue;

        final peaks = ctrl.waveforms[clip.assetId];
        if (peaks == null || peaks.mins.isEmpty || peaks.maxs.isEmpty) continue;

        final clipGain = math.pow(10.0, clip.volumeDb / 20.0).toDouble();
        if (clipGain <= 0.0001) continue;

        final srcFrame = clip.inFrame + (frame - clip.startFrame);
        final binsPerSec = peaks.sampleRate / peaks.samplesPerBin;
        final b0 = ((srcFrame / fps) * binsPerSec)
            .floor()
            .clamp(0, peaks.mins.length - 1);
        final b1 = (((srcFrame + 1) / fps) * binsPerSec)
            .ceil()
            .clamp(b0 + 1, peaks.mins.length);

        double peakAmp = 0.0;
        for (var b = b0; b < b1; b++) {
          final absMin = peaks.mins[b].abs();
          final absMax = peaks.maxs[b].abs();
          if (absMin > peakAmp) peakAmp = absMin;
          if (absMax > peakAmp) peakAmp = absMax;
        }

        totalLinear += peakAmp * trackGain * clipGain;
      }
    }

    if (totalLinear <= 0.0005) {
      return (leftDb: _floorDb, rightDb: _floorDb);
    }

    final db = (20.0 * (math.log(totalLinear) / math.ln10))
        .clamp(_floorDb, 6.0)
        .toDouble();
    return (leftDb: db, rightDb: db);
  }

  void _resetClip() {
    setState(() {
      _clippedLeft = false;
      _clippedRight = false;
      _peakHoldLeftDb = _leftDb;
      _peakHoldRightDb = _rightDb;
    });
  }

  @override
  Widget build(BuildContext context) {
    final header = PanelHeader(
      title: 'Áudio',
      icon: Icons.graphic_eq,
      accentColor: (_clippedLeft || _clippedRight)
          ? EditorTheme.playhead
          : EditorTheme.audioClip,
      onMoveLeft: widget.onMoveLeft,
      onMoveRight: widget.onMoveRight,
      onClose: widget.onClose,
    );

    final maxPeak = math.max(_peakHoldLeftDb, _peakHoldRightDb);
    final readout = maxPeak <= _floorDb + 0.5
        ? '-∞ dB'
        : '${maxPeak >= 0 ? '+' : ''}${maxPeak.toStringAsFixed(1)} dB';

    return Container(
      decoration: const BoxDecoration(
        color: EditorTheme.bgPanel,
        border: Border(
          left: BorderSide(color: EditorTheme.border),
          right: BorderSide(color: EditorTheme.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          widget.headerWrapper != null ? widget.headerWrapper!(header) : header,
          Expanded(
            child: GestureDetector(
              onTap: _resetClip,
              behavior: HitTestBehavior.opaque,
              child: LayoutBuilder(
                builder: (context, outerConstraints) {
                  final compactW = outerConstraints.maxWidth < 72;
                  return Padding(
                    padding: EdgeInsets.fromLTRB(
                      compactW ? 4 : 8,
                      8,
                      compactW ? 4 : 8,
                      6,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                    final isHorizontal =
                        constraints.maxWidth > constraints.maxHeight * 1.15;
                    final meterCanvas = CustomPaint(
                      painter: _AudioMeterPainter(
                        leftDb: _leftDb,
                        rightDb: _rightDb,
                        peakLeftDb: _peakHoldLeftDb,
                        peakRightDb: _peakHoldRightDb,
                        clippedLeft: _clippedLeft,
                        clippedRight: _clippedRight,
                        minDb: _minDb,
                      ),
                      child: const SizedBox.expand(),
                    );
                    final readoutBadge = Tooltip(
                      message: (_clippedLeft || _clippedRight)
                          ? 'Áudio estourado! Clique para limpar indicador'
                          : 'Pico atual (clique para resetar)',
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: (_clippedLeft || _clippedRight)
                              ? EditorTheme.playhead.withValues(alpha: 0.2)
                              : EditorTheme.bgDark,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: (_clippedLeft || _clippedRight)
                                ? EditorTheme.playhead
                                : EditorTheme.border,
                          ),
                        ),
                        child: Text(
                          readout,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontFamily: 'Consolas',
                            fontWeight: FontWeight.w600,
                            color: (_clippedLeft || _clippedRight)
                                ? EditorTheme.playhead
                                : EditorTheme.textSecondary,
                          ),
                        ),
                      ),
                    );
                    if (isHorizontal) {
                      return Row(
                        children: [
                          Expanded(child: meterCanvas),
                          const SizedBox(width: 8),
                          SizedBox(width: 58, child: readoutBadge),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Expanded(child: meterCanvas),
                        const SizedBox(height: 6),
                        FittedBox(fit: BoxFit.scaleDown, child: readoutBadge),
                      ],
                    );
                  },
                ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioMeterPainter extends CustomPainter {
  const _AudioMeterPainter({
    required this.leftDb,
    required this.rightDb,
    required this.peakLeftDb,
    required this.peakRightDb,
    required this.clippedLeft,
    required this.clippedRight,
    required this.minDb,
  });

  final double leftDb;
  final double rightDb;
  final double peakLeftDb;
  final double peakRightDb;
  final bool clippedLeft;
  final bool clippedRight;
  final double minDb;

  double _dbToNorm(double db) {
    if (db <= minDb) return 0.0;
    if (db >= 0.0) return 1.0;
    return (db - minDb) / (0.0 - minDb);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 24 || size.height < 24) return;
    if (size.width > size.height * 1.15) {
      _paintHorizontal(canvas, size);
      return;
    }

    const clipHeight = 9.0;
    const clipGap = 3.0;
    const footerHeight = 14.0;
    const scaleWidth = 24.0;

    final meterTop = clipHeight + clipGap;
    final meterBottom = size.height - footerHeight;
    final meterHeight = math.max(10.0, meterBottom - meterTop);

    final barsTotalWidth = math.max(12.0, size.width - scaleWidth - 4.0);
    final barGap = 2.0;
    final barWidth = math.max(4.0, (barsTotalWidth - barGap) / 2.0);
    final leftX = 0.0;
    final rightX = barWidth + barGap;

    // 1. Caixas de clipping acima de 0 dB
    final clipBgPaint = Paint()..color = const Color(0xFF141414);
    final clipOnPaint = Paint()..color = const Color(0xFFEF4444);
    final borderPaint = Paint()
      ..color = const Color(0xFF2B2E36)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final leftClipRect = Rect.fromLTWH(leftX, 0, barWidth, clipHeight);
    final rightClipRect = Rect.fromLTWH(rightX, 0, barWidth, clipHeight);
    canvas.drawRect(leftClipRect, clippedLeft ? clipOnPaint : clipBgPaint);
    canvas.drawRect(rightClipRect, clippedRight ? clipOnPaint : clipBgPaint);
    canvas.drawRect(leftClipRect, borderPaint);
    canvas.drawRect(rightClipRect, borderPaint);

    // 2. Fundo das barras
    final leftBarRect = Rect.fromLTWH(leftX, meterTop, barWidth, meterHeight);
    final rightBarRect = Rect.fromLTWH(rightX, meterTop, barWidth, meterHeight);
    canvas.drawRect(leftBarRect, Paint()..color = const Color(0xFF0A0A0C));
    canvas.drawRect(rightBarRect, Paint()..color = const Color(0xFF0A0A0C));

    // Gradiente vertical Premiere/DaVinci: verde (-54..-18), amarelo (-12..-6), vermelho (0)
    final gradientShader = const LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [
        Color(0xFF16A34A),
        Color(0xFF22C55E),
        Color(0xFF84CC16),
        Color(0xFFEAB308),
        Color(0xFFF97316),
        Color(0xFFEF4444),
      ],
      stops: [0.0, 0.55, 0.72, 0.85, 0.94, 1.0],
    ).createShader(Rect.fromLTWH(0, meterTop, barsTotalWidth, meterHeight));

    final fillPaint = Paint()..shader = gradientShader;

    void drawChannel(Rect barRect, double db, double peakDb) {
      final norm = _dbToNorm(db);
      if (norm > 0.001) {
        final h = meterHeight * norm;
        final activeRect = Rect.fromLTWH(
          barRect.left,
          meterBottom - h,
          barRect.width,
          h,
        );
        canvas.drawRect(activeRect, fillPaint);
      }

      final peakNorm = _dbToNorm(peakDb);
      if (peakNorm > 0.001) {
        final peakY = (meterBottom - meterHeight * peakNorm).clamp(
          meterTop + 1.0,
          meterBottom - 1.0,
        );
        final peakColor = peakDb > -3.0
            ? const Color(0xFFEF4444)
            : const Color(0xFFFDE047);
        canvas.drawLine(
          Offset(barRect.left, peakY),
          Offset(barRect.right, peakY),
          Paint()
            ..color = peakColor
            ..strokeWidth = 1.6,
        );
      }
      canvas.drawRect(barRect, borderPaint);
    }

    drawChannel(leftBarRect, leftDb, peakLeftDb);
    drawChannel(rightBarRect, rightDb, peakRightDb);

    // 3. Escala de dB à direita (0 até -54)
    final scaleX = rightX + barWidth + 3.0;
    final tickPaint = Paint()
      ..color = const Color(0xFF6B7280)
      ..strokeWidth = 1.0;

    for (var db = 0; db >= -54; db -= 2) {
      final y = meterBottom - meterHeight * _dbToNorm(db.toDouble());
      final isMajor = db % 6 == 0;
      canvas.drawLine(
        Offset(scaleX, y),
        Offset(scaleX + (isMajor ? 4.0 : 2.0), y),
        tickPaint,
      );
      if (isMajor) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$db',
            style: const TextStyle(
              fontSize: 8.5,
              color: Color(0xFF9CA3AF),
              fontFamily: 'Consolas',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(scaleX + 6.0, y - tp.height / 2));
      }
    }

    // Rótulo "dB" no rodapé da escala (com folga após o -54)
    final dbLabel = TextPainter(
      text: const TextSpan(
        text: 'dB',
        style: TextStyle(
          fontSize: 8.5,
          color: Color(0xFF9CA3AF),
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    dbLabel.paint(canvas, Offset(scaleX + 6.0, meterBottom + 4));

    // Rótulos L / R abaixo das barras
    for (final entry in [('L', leftX), ('R', rightX)]) {
      final tp = TextPainter(
        text: TextSpan(
          text: entry.$1,
          style: const TextStyle(
            fontSize: 9,
            color: Color(0xFF9CA3AF),
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(entry.$2 + (barWidth - tp.width) / 2, meterBottom + 2),
      );
    }
  }

  void _paintHorizontal(Canvas canvas, Size size) {
    if (size.width < 80 || size.height < 36) return;

    const labelLeftWidth = 14.0;
    const clipWidth = 10.0;
    const clipGap = 3.0;
    const scaleHeight = 15.0;

    final meterLeft = labelLeftWidth;
    final meterRight = size.width - clipWidth - clipGap;
    final meterWidth = math.max(20.0, meterRight - meterLeft);
    final barsTotalHeight = math.max(12.0, size.height - scaleHeight - 4.0);
    const barGap = 2.0;
    final barHeight = math.max(4.0, (barsTotalHeight - barGap) / 2.0);
    final topY = 0.0;
    final bottomY = barHeight + barGap;

    final clipBgPaint = Paint()..color = const Color(0xFF141414);
    final clipOnPaint = Paint()..color = const Color(0xFFEF4444);
    final borderPaint = Paint()
      ..color = const Color(0xFF2B2E36)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final clipX = meterRight + clipGap;
    final leftClipRect = Rect.fromLTWH(clipX, topY, clipWidth, barHeight);
    final rightClipRect = Rect.fromLTWH(clipX, bottomY, clipWidth, barHeight);
    canvas.drawRect(leftClipRect, clippedLeft ? clipOnPaint : clipBgPaint);
    canvas.drawRect(rightClipRect, clippedRight ? clipOnPaint : clipBgPaint);
    canvas.drawRect(leftClipRect, borderPaint);
    canvas.drawRect(rightClipRect, borderPaint);

    final leftBarRect = Rect.fromLTWH(meterLeft, topY, meterWidth, barHeight);
    final rightBarRect = Rect.fromLTWH(meterLeft, bottomY, meterWidth, barHeight);
    canvas.drawRect(leftBarRect, Paint()..color = const Color(0xFF0A0A0C));
    canvas.drawRect(rightBarRect, Paint()..color = const Color(0xFF0A0A0C));

    final gradientShader = const LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: [
        Color(0xFF16A34A),
        Color(0xFF22C55E),
        Color(0xFF84CC16),
        Color(0xFFEAB308),
        Color(0xFFF97316),
        Color(0xFFEF4444),
      ],
      stops: [0.0, 0.55, 0.72, 0.85, 0.94, 1.0],
    ).createShader(Rect.fromLTWH(meterLeft, 0, meterWidth, barsTotalHeight));

    final fillPaint = Paint()..shader = gradientShader;

    void drawChannel(Rect barRect, double db, double peakDb) {
      final norm = _dbToNorm(db);
      if (norm > 0.001) {
        final w = meterWidth * norm;
        canvas.drawRect(
          Rect.fromLTWH(barRect.left, barRect.top, w, barRect.height),
          fillPaint,
        );
      }
      final peakNorm = _dbToNorm(peakDb);
      if (peakNorm > 0.001) {
        final peakX = (meterLeft + meterWidth * peakNorm).clamp(
          meterLeft + 1.0,
          meterRight - 1.0,
        );
        final peakColor = peakDb > -3.0
            ? const Color(0xFFEF4444)
            : const Color(0xFFFDE047);
        canvas.drawLine(
          Offset(peakX, barRect.top),
          Offset(peakX, barRect.bottom),
          Paint()
            ..color = peakColor
            ..strokeWidth = 1.6,
        );
      }
      canvas.drawRect(barRect, borderPaint);
    }

    drawChannel(leftBarRect, leftDb, peakLeftDb);
    drawChannel(rightBarRect, rightDb, peakRightDb);

    // Rótulos L / R à esquerda
    for (final entry in [('L', topY), ('R', bottomY)]) {
      final tp = TextPainter(
        text: TextSpan(
          text: entry.$1,
          style: const TextStyle(
            fontSize: 9,
            color: Color(0xFF9CA3AF),
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((labelLeftWidth - tp.width) / 2, entry.$2 + (barHeight - tp.height) / 2),
      );
    }

    // Escala horizontal (-54 .. 0 dB) abaixo das barras
    final scaleY = bottomY + barHeight + 2.0;
    final tickPaint = Paint()
      ..color = const Color(0xFF6B7280)
      ..strokeWidth = 1.0;

    for (var db = -54; db <= 0; db += 2) {
      final x = meterLeft + meterWidth * _dbToNorm(db.toDouble());
      final isMajor = db % 6 == 0;
      canvas.drawLine(
        Offset(x, scaleY),
        Offset(x, scaleY + (isMajor ? 4.0 : 2.0)),
        tickPaint,
      );
      if (isMajor && (meterWidth >= 220 || db % 12 == 0)) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$db',
            style: const TextStyle(
              fontSize: 8.5,
              color: Color(0xFF9CA3AF),
              fontFamily: 'Consolas',
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final labelX = (x - tp.width / 2).clamp(meterLeft, meterRight - tp.width);
        tp.paint(canvas, Offset(labelX, scaleY + 4.5));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AudioMeterPainter oldDelegate) {
    return oldDelegate.leftDb != leftDb ||
        oldDelegate.rightDb != rightDb ||
        oldDelegate.peakLeftDb != peakLeftDb ||
        oldDelegate.peakRightDb != peakRightDb ||
        oldDelegate.clippedLeft != clippedLeft ||
        oldDelegate.clippedRight != clippedRight;
  }
}
