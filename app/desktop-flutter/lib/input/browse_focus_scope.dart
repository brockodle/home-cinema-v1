import 'package:flutter/material.dart';

import 'browse_grid_controller.dart';

/// Route-level input callbacks and active browse grid.
class BrowseFocusScope extends InheritedWidget {
  const BrowseFocusScope({
    super.key,
    required super.child,
    this.gridController,
    this.onTabNext,
    this.onTabPrev,
    this.onBack,
    this.onActivate,
    this.playerMode = false,
  });

  final BrowseGridController? gridController;
  final VoidCallback? onTabNext;
  final VoidCallback? onTabPrev;
  final VoidCallback? onBack;
  final VoidCallback? onActivate;
  final bool playerMode;

  static BrowseFocusScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<BrowseFocusScope>();
  }

  static BrowseFocusScope of(BuildContext context) {
    final scope = maybeOf(context);
    assert(scope != null, 'BrowseFocusScope not found');
    return scope!;
  }

  @override
  bool updateShouldNotify(BrowseFocusScope oldWidget) {
    return gridController != oldWidget.gridController ||
        onTabNext != oldWidget.onTabNext ||
        onTabPrev != oldWidget.onTabPrev ||
        onBack != oldWidget.onBack ||
        onActivate != oldWidget.onActivate ||
        playerMode != oldWidget.playerMode;
  }
}
