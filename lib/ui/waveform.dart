import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Min/max peak waveform painter with A/B color split.
class WaveformPainter extends CustomPainter {
  WaveformPainter({
    required this.samples,
    required this.color,
    required this.playhead,
    this.secondSamples,
    this.secondColor,
  });

  final Float32List? samples;
  final Float32List? secondSamples;
  final Color color;
  final Color? secondColor;
  final double playhead; // 0..1

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final w = size.width;
    if (samples == null || samples!.isEmpty) {
      final p = Paint()
        ..color = color.withValues(alpha: 0.3)
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(0, mid), Offset(w, mid), p);
      return;
    }
    final buckets = w.floor().clamp(1, 1 << 20);
    final n = samples!.length;
    final step = n / buckets;

    void draw(Float32List data, Color c) {
      final p = Paint()
        ..color = c
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      for (var b = 0; b < buckets; b++) {
        final s = (b * step).floor();
        final e = math.min(n, math.max(s + 1, ((b + 1) * step).floor()));
        var mn = 1.0, mx = -1.0;
        for (var i = s; i < e; i++) {
          final v = data[i];
          if (v < mn) mn = v;
          if (v > mx) mx = v;
        }
        final x = b.toDouble();
        canvas.drawLine(Offset(x, mid - mx * mid * 0.92),
            Offset(x, mid - mn * mid * 0.92), p);
      }
    }

    draw(samples!, color);
    if (secondSamples != null && secondColor != null) {
      // draw second waveform dimmed below
      draw(secondSamples!, secondColor!.withValues(alpha: 0.45));
    }

    if (playhead > 0 && playhead < 1) {
      final px = playhead * w;
      final p = Paint()
        ..color = color
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(px, 0), Offset(px, size.height), p);
    }
  }

  @override
  bool shouldRepaint(WaveformPainter old) =>
      old.samples != samples ||
      old.secondSamples != secondSamples ||
      old.playhead != playhead ||
      old.color != color;
}
