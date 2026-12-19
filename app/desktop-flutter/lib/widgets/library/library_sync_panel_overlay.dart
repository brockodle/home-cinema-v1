import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../app_navigator.dart';
import '../../cast/cast_playback_controller.dart';
import '../../cast/cast_player_route.dart';
import '../../playback/music_now_playing_route.dart';
import '../../playback/music_playback_controller.dart';
import '../../playback/playback_dock.dart';
import '../../playback/playback_route_tracker.dart';
import 'library_sync_panel.dart';
import 'library_sync_panel_bridge.dart';

/// Keeps [LibrarySyncPanel] visible on library routes (hidden during video playback).
class LibrarySyncPanelOverlayHost extends StatefulWidget {
  const LibrarySyncPanelOverlayHost({super.key});

  @override
  State<LibrarySyncPanelOverlayHost> createState() =>
      _LibrarySyncPanelOverlayHostState();
}

class _LibrarySyncPanelOverlayHostState extends State<LibrarySyncPanelOverlayHost> {
  OverlayEntry? _entry;

  @override
  void initState() {
    super.initState();
    LibrarySyncPanelBridge.instance.addListener(_onBridgeChanged);
    playbackRouteTracker.playerRouteOnTop.addListener(_onBridgeChanged);
    musicPlaybackController.snapshot.addListener(_onBridgeChanged);
    musicNowPlayingRouteTracker.isOpen.addListener(_onBridgeChanged);
    castPlaybackController.snapshot.addListener(_onBridgeChanged);
    castPlayerRouteTracker.isOpen.addListener(_onBridgeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMounted());
  }

  void _onBridgeChanged() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _entry?.markNeedsBuild();
    });
  }

  void _ensureMounted() {
    if (!mounted) return;
    final overlay = homeCinemaRootNavigatorKey.currentState?.overlay;
    if (overlay == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMounted());
      return;
    }
    if (_entry != null) return;
    _entry = OverlayEntry(
      builder: (context) => _LibrarySyncPanelOverlayLayer(
        bridge: LibrarySyncPanelBridge.instance,
      ),
    );
    overlay.insert(_entry!);
  }

  @override
  void dispose() {
    LibrarySyncPanelBridge.instance.removeListener(_onBridgeChanged);
    playbackRouteTracker.playerRouteOnTop.removeListener(_onBridgeChanged);
    musicPlaybackController.snapshot.removeListener(_onBridgeChanged);
    musicNowPlayingRouteTracker.isOpen.removeListener(_onBridgeChanged);
    castPlaybackController.snapshot.removeListener(_onBridgeChanged);
    castPlayerRouteTracker.isOpen.removeListener(_onBridgeChanged);
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _LibrarySyncPanelOverlayLayer extends StatelessWidget {
  const _LibrarySyncPanelOverlayLayer({required this.bridge});

  final LibrarySyncPanelBridge bridge;

  double _dockInset() {
    return playbackDockBottomInset(
      musicNowPlayingOpen: musicNowPlayingRouteTracker.isOpen.value,
      castPlayerOpen: castPlayerRouteTracker.isOpen.value,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        bridge,
        playbackRouteTracker.playerRouteOnTop,
        musicPlaybackController.snapshot,
        musicNowPlayingRouteTracker.isOpen,
        castPlaybackController.snapshot,
        castPlayerRouteTracker.isOpen,
      ]),
      builder: (context, _) {
        if (playbackRouteTracker.playerRouteOnTop.value) {
          return const SizedBox.shrink();
        }
        final itemsBuilder = bridge.itemsBuilder;
        final controls = bridge.controls;
        if (itemsBuilder == null || controls == null) {
          return const SizedBox.shrink();
        }
        final dockInset = _dockInset();
        return Positioned(
          right: 16,
          bottom: bridge.bottomInset +
              dockInset +
              MediaQuery.paddingOf(context).bottom,
          child: IgnorePointer(
            ignoring: false,
            child: Material(
              type: MaterialType.transparency,
              child: LibrarySyncPanel(
                rebuildListenable: bridge,
                itemsBuilder: itemsBuilder,
                controls: controls,
              ),
            ),
          ),
        );
      },
    );
  }
}
