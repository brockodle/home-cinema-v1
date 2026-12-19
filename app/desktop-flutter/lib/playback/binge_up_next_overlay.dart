import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Bottom-corner “up next” chip with a radial countdown until autoplay.
class BingeUpNextOverlay extends StatelessWidget {
  const BingeUpNextOverlay({
    super.key,
    required this.nextTitle,
    required this.startedAt,
    required this.deadline,
    required this.onDismiss,
    required this.onPlayNow,
    this.onCancelAutoplay,
    this.heading,
  });

  final String nextTitle;
  final DateTime startedAt;
  final DateTime deadline;
  /// Hide overlay; EOF autoplay remains scheduled.
  final VoidCallback onDismiss;
  final VoidCallback onPlayNow;
  /// Optional full cancel for this episode (no autoplay at EOF).
  final VoidCallback? onCancelAutoplay;
  final String? heading;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final totalMs = math.max(1, deadline.difference(startedAt).inMilliseconds);
    final leftMs = math.max(0, deadline.difference(now).inMilliseconds);
    final remainingFraction = (leftMs / totalMs).clamp(0.0, 1.0);
    final secLeft = (leftMs / 1000).ceil().clamp(0, 9999);

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.78),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            boxShadow: const [
              BoxShadow(
                blurRadius: 18,
                offset: Offset(0, 6),
                color: Color(0x66000000),
              ),
            ],
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 52,
                      height: 52,
                      child: CustomPaint(
                        painter: _RadialCountdownRingPainter(
                          remainingFraction: remainingFraction,
                          trackColor: Colors.white.withValues(alpha: 0.14),
                          progressColor: scheme.primary,
                        ),
                        child: Center(
                          child: Text(
                            '$secLeft',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            heading ?? 'Next episode',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.72),
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            nextTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              height: 1.25,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    TextButton(
                      onPressed: onPlayNow,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.primary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Play now'),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: IconButton(
                  tooltip: 'Dismiss',
                  onPressed: onDismiss,
                  iconSize: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  icon: Icon(
                    Icons.close,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadialCountdownRingPainter extends CustomPainter {
  _RadialCountdownRingPainter({
    required this.remainingFraction,
    required this.trackColor,
    required this.progressColor,
  });

  final double remainingFraction;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final ctr = Offset(size.width / 2, size.height / 2);
    final stroke = 4.0;
    final r = math.min(size.width, size.height) / 2 - stroke / 2;

    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..isAntiAlias = true;

    final arc = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;

    canvas.drawCircle(ctr, r, track);

    const start = -math.pi / 2;
    final sweep = 2 * math.pi * remainingFraction.clamp(0.0, 1.0);
    if (sweep <= 0.02) return;
    canvas.drawArc(
      Rect.fromCircle(center: ctr, radius: r),
      start,
      sweep,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _RadialCountdownRingPainter oldDelegate) {
    return oldDelegate.remainingFraction != remainingFraction ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.progressColor != progressColor;
  }
}
