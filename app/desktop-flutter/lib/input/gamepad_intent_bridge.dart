import 'dart:async';

import 'package:flutter/material.dart';

import 'controller_nav_mode.dart';
import 'gamepad_service.dart';

/// Forwards [gamepadService] events into the nearest [Actions] handler.
///
/// Must sit **below** [Actions] in the widget tree (typically inside
/// [HomeCinemaInputHost]). [ActivateIntent] is invoked on the primary focus
/// context so focused tiles receive activation.
class GamepadIntentBridge extends StatefulWidget {
  const GamepadIntentBridge({
    super.key,
    required this.child,
    this.navMode,
  });

  final Widget child;
  final ControllerNavMode? navMode;

  @override
  State<GamepadIntentBridge> createState() => _GamepadIntentBridgeState();
}

class _GamepadIntentBridgeState extends State<GamepadIntentBridge> {
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    gamepadService.start();
    _sub = gamepadService.intents.listen(_onIntent);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onIntent(Intent intent) {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    (widget.navMode ?? controllerNavMode).noteGamepadActivity();

    if (intent is ActivateIntent) {
      final focusCtx = FocusManager.instance.primaryFocus?.context;
      if (focusCtx != null) {
        final handled = Actions.maybeInvoke(focusCtx, intent);
        if (handled != null) return;
      }
      Actions.maybeInvoke(context, intent);
      return;
    }

    Actions.invoke(context, intent);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
