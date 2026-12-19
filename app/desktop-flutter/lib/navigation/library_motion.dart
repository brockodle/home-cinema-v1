import 'package:flutter/animation.dart';

/// Shared motion timing for drawer, routes, and tab transitions.
abstract final class LibraryMotion {
  static const Duration forward = Duration(milliseconds: 220);
  static const Duration reverse = Duration(milliseconds: 180);

  /// Drawer close + one frame buffer for deferred tab work.
  static const Duration drawerSettle = Duration(milliseconds: 236);

  static const Curve forwardCurve = Curves.easeOutCubic;
  static const Curve reverseCurve = Curves.easeInCubic;
}
