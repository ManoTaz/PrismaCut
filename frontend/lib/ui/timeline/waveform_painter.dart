import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../state/timeline_controller.dart';

/// Desenha picos de audiowave (min/max) estilo Adobe Premiere dentro de um clipe.
class WaveformPainter extends CustomPainter {
  WaveformPainter({
    required this.peaks,
    required this.inFrame,
    required this.outFrame,
    required this.timebase,
    required this.ntsc,
    this.color = EditorTheme.waveform,
  });

  final WaveformPeaks peaks;
  final int inFrame;
  final int outFrame;
  final int timebase;
  final bool ntsc;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.mins.isEmpty || size.width <= 0 || size.height <= 0) return;

    final fps = ntsc && (timebase == 24 || timebase == 30 || timebase == 60)
        ? timebase * 1000.0 / 1001.0
        : timebase.toDouble();
    final binsPerSec = peaks.sampleRate / peaks.samplesPerBin;

    final startBin = ((inFrame / fps) * binsPerSec).floor().clamp(0, peaks.mins.length - 1);
    final endBin = ((outFrame / fps) * binsPerSec).ceil().clamp(startBin + 1, peaks.mins.length);
    final totalBins = endBin - startBin;
    if (totalBins <= 0) return;

    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.0;

    final midY = size.height / 2.0;
    final pixelCount = size.width.floor().clamp(1, 4096);

    for (var px = 0; px < pixelCount; px++) {
      final b0 = startBin + ((px * totalBins) ~/ pixelCount);
      final b1 = math.max(b0 + 1, startBin + (((px + 1) * totalBins) ~/ pixelCount));

      var minVal = 0.0;
      var maxVal = 0.0;
      for (var b = b0; b < b1 && b < peaks.mins.length; b++) {
        if (peaks.mins[b] < minVal) minVal = peaks.mins[b];
        if (peaks.maxs[b] > maxVal) maxVal = peaks.maxs[b];
      }

      final topY = midY - (maxVal.clamp(0.0, 1.0) * midY * 0.9);
      final botY = midY - (minVal.clamp(-1.0, 0.0) * midY * 0.9);
      canvas.drawLine(Offset(px.toDouble(), topY), Offset(px.toDouble(), botY), paint);
    }
  }

  @override
  bool shouldRepaint(covariant WaveformPainter oldDelegate) {
    return oldDelegate.peaks != peaks ||
        oldDelegate.inFrame != inFrame ||
        oldDelegate.outFrame != outFrame ||
        oldDelegate.color != color;
  }
}

/// Desenha a régua de tempo superior da timeline.
class TimeRulerPainter extends CustomPainter {
  TimeRulerPainter({
    required this.pixelsPerFrame,
    required this.timebase,
  });

  final double pixelsPerFrame;
  final int timebase;

  @override
  void paint(Canvas canvas, Size size) {
    final tickPaint = Paint()
      ..color = EditorTheme.borderStrong
      ..strokeWidth = 1.0;
    final textPainter = TextPainter(textDirection: TextDirection.ltr);

    final secWidth = pixelsPerFrame * timebase;
    final stepSeconds = secWidth < 40 ? 5 : 1;
    final totalSeconds = (size.width / secWidth).ceil();

    for (var s = 0; s <= totalSeconds; s += stepSeconds) {
      final x = s * secWidth;
      canvas.drawLine(Offset(x, size.height - 10), Offset(x, size.height), tickPaint);

      final mm = (s ~/ 60).toString().padLeft(2, '0');
      final ss = (s % 60).toString().padLeft(2, '0');
      textPainter.text = TextSpan(
        text: '$mm:$ss',
        style: const TextStyle(
          color: EditorTheme.textMuted,
          fontSize: 9.5,
          fontFamily: 'monospace',
        ),
      );
      textPainter.layout();
      textPainter.paint(canvas, Offset(x + 3, 4));
    }
  }

  @override
  bool shouldRepaint(covariant TimeRulerPainter oldDelegate) =>
      oldDelegate.pixelsPerFrame != pixelsPerFrame || oldDelegate.timebase != timebase;
}
