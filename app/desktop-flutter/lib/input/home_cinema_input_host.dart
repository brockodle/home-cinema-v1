import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'browse_focus_scope.dart';
import 'browse_grid_controller.dart';
import 'controller_nav_mode.dart';
import 'gamepad_intent_bridge.dart';
import 'home_cinema_intents.dart';
import 'home_cinema_shortcuts.dart';

/// Wraps library routes with keyboard shortcuts and dispatches to [BrowseFocusScope].
class HomeCinemaInputHost extends StatefulWidget {
  const HomeCinemaInputHost({
    super.key,
    required this.child,
    required this.onSectionJump,
    this.playerMode = false,
    this.gridController,
    this.onTabNext,
    this.onTabPrev,
    this.onBack,
    this.onPlayerPlayPause,
    this.onPlayerSeek,
    this.onPlayerVolume,
    this.onPlayerMute,
    this.onPlayerSkipNext,
    this.onPlayerToggleTheater,
  });

  final Widget child;
  final void Function(int index) onSectionJump;
  final bool playerMode;
  final BrowseGridController? gridController;
  final VoidCallback? onTabNext;
  final VoidCallback? onTabPrev;
  final VoidCallback? onBack;
  final VoidCallback? onPlayerPlayPause;
  final void Function(int deltaSeconds)? onPlayerSeek;
  final void Function(double delta)? onPlayerVolume;
  final VoidCallback? onPlayerMute;
  final VoidCallback? onPlayerSkipNext;
  final VoidCallback? onPlayerToggleTheater;

  @override
  State<HomeCinemaInputHost> createState() => _HomeCinemaInputHostState();
}

class _HomeCinemaInputHostState extends State<HomeCinemaInputHost> {
  @override
  void initState() {
    super.initState();
    controllerNavMode.addListener(_onControllerNavModeChanged);
  }

  @override
  void dispose() {
    controllerNavMode.removeListener(_onControllerNavModeChanged);
    super.dispose();
  }

  void _onControllerNavModeChanged() {
    if (!mounted || !controllerNavMode.enabled) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary.context != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controllerNavMode.enabled) return;
      FocusScope.of(context).nextFocus();
    });
  }

  BrowseFocusScope? _scope() => BrowseFocusScope.maybeOf(context);

  BrowseGridController? get _gridController =>
      widget.gridController ?? _scope()?.gridController;

  VoidCallback? get _onTabNext => widget.onTabNext ?? _scope()?.onTabNext;

  VoidCallback? get _onTabPrev => widget.onTabPrev ?? _scope()?.onTabPrev;

  VoidCallback? get _onBack => widget.onBack ?? _scope()?.onBack;

  TraversalDirection _traversalFor(GridMoveDirection d) {
    switch (d) {
      case GridMoveDirection.up:
        return TraversalDirection.up;
      case GridMoveDirection.down:
        return TraversalDirection.down;
      case GridMoveDirection.left:
        return TraversalDirection.left;
      case GridMoveDirection.right:
        return TraversalDirection.right;
    }
  }

  void _moveFocusDirectionally(GridMoveDirection direction) {
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return;
    final moved = node.focusInDirection(_traversalFor(direction));
    if (moved) return;
    // No neighbor — try requesting focus on the nearest scope's first child.
    final scope = FocusScope.of(context);
    if (!scope.hasFocus) {
      scope.nextFocus();
    }
  }

  void _dispatch(Intent intent) {
    if (intent is GridMoveIntent) {
      final grid = _gridController;
      if (grid != null) {
        grid.move(intent.direction);
      } else {
        _moveFocusDirectionally(intent.direction);
      }
      return;
    }
    if (intent is TabNextIntent) {
      _onTabNext?.call();
      return;
    }
    if (intent is TabPrevIntent) {
      _onTabPrev?.call();
      return;
    }
    if (intent is BackIntent) {
      if (_onBack != null) {
        _onBack!();
      } else {
        Navigator.maybePop(context);
      }
      return;
    }
    final section = sectionIndexFromIntent(intent);
    if (section != null) {
      widget.onSectionJump(section);
      return;
    }
    if (!widget.playerMode) return;
    if (intent is PlayerPlayPauseIntent) {
      widget.onPlayerPlayPause?.call();
    } else if (intent is PlayerSeekIntent) {
      widget.onPlayerSeek?.call(intent.deltaSeconds);
    } else if (intent is PlayerVolumeIntent) {
      widget.onPlayerVolume?.call(intent.delta);
    } else if (intent is PlayerMuteIntent) {
      widget.onPlayerMute?.call();
    } else if (intent is PlayerSkipNextIntent) {
      widget.onPlayerSkipNext?.call();
    } else if (intent is PlayerToggleTheaterIntent) {
      widget.onPlayerToggleTheater?.call();
    }
  }

  Map<Type, Action<Intent>> _actions() {
    return {
      GridMoveIntent: CallbackAction<GridMoveIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      TabNextIntent: CallbackAction<TabNextIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      TabPrevIntent: CallbackAction<TabPrevIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      BackIntent: CallbackAction<BackIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      SectionJumpIntent: CallbackAction<SectionJumpIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      PlayerPlayPauseIntent: CallbackAction<PlayerPlayPauseIntent>(
        onInvoke: (i) {
          _dispatch(i);
          return null;
        },
      ),
      PlayerSeekIntent: CallbackAction<PlayerSeekIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      PlayerVolumeIntent: CallbackAction<PlayerVolumeIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      PlayerMuteIntent: CallbackAction<PlayerMuteIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      PlayerSkipNextIntent: CallbackAction<PlayerSkipNextIntent>(onInvoke: (i) {
        _dispatch(i);
        return null;
      }),
      PlayerToggleTheaterIntent: CallbackAction<PlayerToggleTheaterIntent>(
        onInvoke: (i) {
          _dispatch(i);
          return null;
        },
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final shortcuts = widget.playerMode
        ? homeCinemaPlayerShortcuts()
        : homeCinemaBrowseShortcuts();
    return Shortcuts(
      shortcuts: shortcuts,
      child: Actions(
        actions: _actions(),
        child: GamepadIntentBridge(
          child: Focus(
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is! KeyDownEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.space) {
                final focusCtx =
                    FocusManager.instance.primaryFocus?.context;
                if (focusCtx != null) {
                  final handled = Actions.maybeInvoke(
                    focusCtx,
                    const ActivateIntent(),
                  );
                  if (handled != null) return KeyEventResult.handled;
                }
              }
              return KeyEventResult.ignored;
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
