import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Indeterminate ring or radial 0–100% progress with center label.
class RadialActivityIndicator extends StatelessWidget {
  const RadialActivityIndicator({
    super.key,
    this.progress,
    required this.color,
    this.size = 44,
    this.strokeWidth = 3,
  });

  final double? progress;
  final Color color;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (progress == null)
            CircularProgressIndicator(
              strokeWidth: strokeWidth,
              color: color,
            )
          else
            CustomPaint(
              size: Size.square(size),
              painter: _RadialProgressPainter(
                progress: progress!.clamp(0.0, 1.0),
                color: color,
                strokeWidth: strokeWidth,
              ),
            ),
          if (progress != null)
            Text(
              '${(progress!.clamp(0.0, 1.0) * 100).round()}',
              style: TextStyle(
                fontSize: size * 0.26,
                fontWeight: FontWeight.w700,
                color: color,
                height: 1,
              ),
            ),
        ],
      ),
    );
  }
}

class _RadialProgressPainter extends CustomPainter {
  _RadialProgressPainter({
    required this.progress,
    required this.color,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - strokeWidth) / 2;
    final bg = Paint()
      ..color = color.withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final fg = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, bg);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      fg,
    );
  }

  @override
  bool shouldRepaint(covariant _RadialProgressPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
