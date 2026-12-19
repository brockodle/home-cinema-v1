import 'package:flutter/material.dart';

import 'home_tile_hover_scale.dart';

/// Exposes hover/focus highlight from [LibraryHomeStylePosterTile] to overlays.
class LibraryHomeStylePosterTileHighlight extends InheritedWidget {
  const LibraryHomeStylePosterTileHighlight({
    super.key,
    required this.highlighted,
    required super.child,
  });

  final bool highlighted;

  static bool highlightedOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<
                LibraryHomeStylePosterTileHighlight>()
            ?.highlighted ??
        false;
  }

  @override
  bool updateShouldNotify(LibraryHomeStylePosterTileHighlight oldWidget) {
    return oldWidget.highlighted != highlighted;
  }
}

/// Home-style browse tile: square corners, glow border fade on hover/focus.
class LibraryHomeStylePosterTile extends StatefulWidget {
  const LibraryHomeStylePosterTile({
    super.key,
    required this.child,
    this.accentColor,
    this.interactionsEnabled = true,
  });

  final Widget child;
  final Color? accentColor;
  final bool interactionsEnabled;

  @override
  State<LibraryHomeStylePosterTile> createState() =>
      _LibraryHomeStylePosterTileState();
}

class _LibraryHomeStylePosterTileState extends State<LibraryHomeStylePosterTile> {
  bool _pointerInside = false;
  bool _focused = false;

  void _setPointerInside(bool v) {
    if (_pointerInside == v) return;
    setState(() => _pointerInside = v);
  }

  void _setFocused(bool v) {
    if (_focused == v) return;
    setState(() => _focused = v);
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor ?? Theme.of(context).colorScheme.primary;
    final enabled = widget.interactionsEnabled;
    final highlighted = _focused || _pointerInside;
    final borderAlpha = _focused
        ? 0.85
        : _pointerInside
            ? 0.35
            : 0.0;
    const idleBorder = Color(0xFF2A3140);

    Widget content = Focus(
      onFocusChange: enabled ? _setFocused : null,
      child: ClipRect(
        child: HomeTileHoverScale(
          highlighted: highlighted,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            decoration: BoxDecoration(
              border: Border.all(
                color: borderAlpha > 0
                    ? accent.withValues(alpha: borderAlpha)
                    : idleBorder,
                width: highlighted ? 2 : 1,
              ),
              boxShadow: highlighted && enabled
                  ? [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.18),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ]
                  : null,
            ),
            clipBehavior: Clip.hardEdge,
            child: Material(
              color: const Color(0xFF141820),
              child: widget.child,
            ),
          ),
        ),
      ),
    );

    if (enabled) {
      content = MouseRegion(
        onEnter: (_) => _setPointerInside(true),
        onExit: (_) => _setPointerInside(false),
        child: content,
      );
    }

    return LibraryHomeStylePosterTileHighlight(
      highlighted: highlighted && enabled,
      child: content,
    );
  }
}
