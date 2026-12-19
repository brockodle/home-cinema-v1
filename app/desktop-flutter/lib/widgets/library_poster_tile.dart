import 'package:flutter/material.dart';

/// Shared poster tile chrome for library grids (radius, hover, focus ring).
class LibraryPosterTile extends StatefulWidget {
  const LibraryPosterTile({
    super.key,
    required this.child,
    this.accentColor,
  });

  final Widget child;
  final Color? accentColor;

  @override
  State<LibraryPosterTile> createState() => _LibraryPosterTileState();
}

class _LibraryPosterTileState extends State<LibraryPosterTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final accent = widget.accentColor ?? Theme.of(context).colorScheme.primary;
    return Focus(
      onFocusChange: (v) => setState(() => _focused = v),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: _focused
                  ? accent.withValues(alpha: 0.85)
                  : _hovered
                      ? accent.withValues(alpha: 0.35)
                      : const Color(0xFF2A3140),
              width: _focused ? 2 : 1,
            ),
            boxShadow: _hovered
                ? [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.18),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: const Color(0xFF141820),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
