import 'dart:async';

import 'package:flutter/material.dart';

import 'browse_focus_tile.dart';
import 'browse_grid_controller.dart';

/// Computes column count for [SliverGridDelegateWithMaxCrossAxisExtent].
int browseGridColumnCount({
  required double maxWidth,
  required double maxCrossAxisExtent,
  required double crossAxisSpacing,
  required double horizontalPadding,
}) {
  final inner = maxWidth - horizontalPadding * 2;
  if (inner <= 0 || maxCrossAxisExtent <= 0) return 1;
  final cell = maxCrossAxisExtent + crossAxisSpacing;
  final cols = ((inner + crossAxisSpacing) / cell).floor();
  return cols < 1 ? 1 : cols;
}

/// Wraps one grid cell with focus + activate wiring.
class BrowseGridCell extends StatefulWidget {
  const BrowseGridCell({
    super.key,
    required this.controller,
    required this.index,
    required this.onActivate,
    required this.child,
    this.autofocus = false,
  });

  final BrowseGridController controller;
  final int index;
  final VoidCallback onActivate;
  final Widget child;
  final bool autofocus;

  @override
  State<BrowseGridCell> createState() => _BrowseGridCellState();
}

class _BrowseGridCellState extends State<BrowseGridCell> {
  @override
  Widget build(BuildContext context) {
    return BrowseFocusTile(
      focusNode: widget.controller.focusNodeFor(widget.index),
      autofocus: widget.autofocus,
      onActivate: widget.onActivate,
      onFocus: (focused) {
        if (focused) {
          widget.controller.onCellFocused(widget.index);
          unawaited(
            widget.controller.ensureVisible(context, widget.index),
          );
        }
      },
      child: widget.child,
    );
  }
}
