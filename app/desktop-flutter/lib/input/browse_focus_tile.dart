import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'controller_nav_mode.dart';

/// Focusable tile: keyboard Enter activates; focus shows the same chrome as hover.
class BrowseFocusTile extends StatefulWidget {
  const BrowseFocusTile({
    super.key,
    required this.child,
    required this.onActivate,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.onFocus,
  });

  final Widget child;
  final VoidCallback onActivate;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final ValueChanged<bool>? onFocus;

  @override
  State<BrowseFocusTile> createState() => _BrowseFocusTileState();
}

class _BrowseFocusTileState extends State<BrowseFocusTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final controllerMode = ControllerNavModeScope.enabledOf(context);
    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onShowFocusHighlight: (v) {
        if (_focused != v) {
          setState(() => _focused = v);
          widget.onFocus?.call(v);
        }
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      },
      child: _BrowseFocusHighlight(
        highlighted: _focused,
        emphasize: controllerMode,
        child: widget.child,
      ),
    );
  }
}

/// Applies focus ring when [highlighted]; pairs with hover in poster tiles.
class _BrowseFocusHighlight extends StatelessWidget {
  const _BrowseFocusHighlight({
    required this.highlighted,
    required this.child,
    this.emphasize = false,
  });

  final bool highlighted;
  final bool emphasize;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!highlighted) return child;
    final accent = Theme.of(context).colorScheme.primary;
    final width = emphasize ? 3.0 : 2.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: accent.withValues(alpha: emphasize ? 0.95 : 0.85),
          width: width,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: emphasize ? 0.35 : 0.22),
            blurRadius: emphasize ? 18 : 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }
}
