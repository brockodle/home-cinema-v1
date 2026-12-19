import 'dart:async';

import 'package:flutter/material.dart';

import '../../catalog/interaction_pause_controller.dart';
import '../../navigation/library_motion.dart';
import 'library_nav_drawer.dart';

/// Slide-over navigation drawer — body stays fixed (no scaffold translate).
///
/// Owns open/close state locally so the parent library screen does not rebuild
/// during slide animations. The overlay covers [child] only — keep the app bar
/// outside this host so the menu button stays tappable.
class LibraryOverlayDrawerHost extends StatefulWidget {
  const LibraryOverlayDrawerHost({
    super.key,
    required this.tabController,
    required this.showPhotosLink,
    required this.onSectionSelected,
    required this.onDrawerOpenChanged,
    required this.child,
    this.onAccountSettings,
  });

  final TabController tabController;
  final bool showPhotosLink;
  final ValueChanged<int> onSectionSelected;

  /// Fires when the drawer is fully open/closed (after slide animation).
  final ValueChanged<bool> onDrawerOpenChanged;
  final Widget child;
  final VoidCallback? onAccountSettings;

  static const drawerWidth = 280.0;

  @override
  State<LibraryOverlayDrawerHost> createState() =>
      LibraryOverlayDrawerHostState();
}

class LibraryOverlayDrawerHostState extends State<LibraryOverlayDrawerHost>
    with SingleTickerProviderStateMixin {
  static const double _overlayEpsilon = 0.01;

  bool _drawerOpen = false;
  bool _interactionPausedForDrawer = false;
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: LibraryMotion.forward,
    reverseDuration: LibraryMotion.reverse,
  );
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(-1, 0),
    end: Offset.zero,
  ).animate(
    CurvedAnimation(
      parent: _controller,
      curve: LibraryMotion.forwardCurve,
      reverseCurve: LibraryMotion.reverseCurve,
    ),
  );

  Completer<void>? _closeCompleter;

  bool get isDrawerOpen => _drawerOpen;

  bool get _overlayVisible => _controller.value > _overlayEpsilon;

  void _recoverStuckClosedState() {
    if (_controller.value > _overlayEpsilon) return;
    _controller.value = 0;
    _resumeFromDrawerAnimation();
    if (!_drawerOpen) return;
    _drawerOpen = false;
    widget.onDrawerOpenChanged(false);
    final c = _closeCompleter;
    _closeCompleter = null;
    c?.complete();
  }

  void openDrawer() {
    _recoverStuckClosedState();
    if (_drawerOpen && _controller.status == AnimationStatus.completed) {
      return;
    }
    _drawerOpen = true;
    _pauseForDrawerAnimation();
    unawaited(_controller.forward(from: _controller.value));
    if (mounted) setState(() {});
    widget.onDrawerOpenChanged(true);
  }

  /// Closes the drawer and completes when the slide animation finishes.
  Future<void> closeDrawer() {
    if (!_drawerOpen && !_overlayVisible) {
      _recoverStuckClosedState();
      return Future<void>.value();
    }
    // Capture before reverse — status listener may complete/null the completer
    // synchronously when the controller is already near 0.
    final completer = _closeCompleter ??= Completer<void>();
    unawaited(_controller.reverse(from: _controller.value));
    if (mounted) setState(() {});
    return completer.future;
  }

  void toggleDrawer() {
    if (_drawerOpen || _overlayVisible) {
      unawaited(closeDrawer());
    } else {
      openDrawer();
    }
  }

  void _pauseForDrawerAnimation() {
    if (_interactionPausedForDrawer) return;
    InteractionPauseController.instance.pause(InteractionKind.drawer);
    _interactionPausedForDrawer = true;
  }

  void _resumeFromDrawerAnimation() {
    if (!_interactionPausedForDrawer) return;
    InteractionPauseController.instance.resume();
    _interactionPausedForDrawer = false;
  }

  void _finishClose() {
    _resumeFromDrawerAnimation();
    if (_drawerOpen) {
      _drawerOpen = false;
      widget.onDrawerOpenChanged(false);
    }
    final c = _closeCompleter;
    _closeCompleter = null;
    c?.complete();
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onAnimationTick);
    _controller.addStatusListener(_onAnimationStatus);
  }

  void _onAnimationTick() {
    if (mounted) setState(() {});
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) {
      _finishClose();
      if (mounted) setState(() {});
      return;
    }
    if (status == AnimationStatus.completed) {
      _drawerOpen = true;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _resumeFromDrawerAnimation();
    _controller.removeListener(_onAnimationTick);
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showOverlay = _overlayVisible;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (showOverlay)
          Positioned.fill(
            child: RepaintBoundary(
              child: GestureDetector(
                onTap: () => unawaited(closeDrawer()),
                behavior: HitTestBehavior.opaque,
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: 0.45 * _controller.value.clamp(0.0, 1.0),
                  ),
                ),
              ),
            ),
          ),
        if (showOverlay)
          RepaintBoundary(
            child: SlideTransition(
              position: _slide,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: LibraryOverlayDrawerHost.drawerWidth,
                  child: Material(
                    color: const Color(0xFF141820),
                    elevation: 8,
                    child: LibraryNavDrawer(
                      controller: widget.tabController,
                      showPhotosLink: widget.showPhotosLink,
                      embedInDrawer: false,
                      onClose: () => unawaited(closeDrawer()),
                      onCloseAsync: closeDrawer,
                      onSectionSelected: widget.onSectionSelected,
                      onAccountSettings: widget.onAccountSettings,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
