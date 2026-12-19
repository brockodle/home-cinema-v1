import 'package:flutter/material.dart';

/// Route name for [MusicNowPlayingScreen] pushes on the root navigator.
const String kMusicNowPlayingRouteName = 'musicNowPlaying';

/// Tracks whether the full-screen music Now Playing route is on the stack.
class MusicNowPlayingRouteTracker extends NavigatorObserver {
  final ValueNotifier<bool> isOpen = ValueNotifier(false);

  void _setOpen(Route<dynamic>? route, bool open) {
    if (route?.settings.name == kMusicNowPlayingRouteName) {
      isOpen.value = open;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setOpen(route, true);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setOpen(route, false);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _setOpen(route, false);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _setOpen(oldRoute, false);
    _setOpen(newRoute, true);
  }
}

final musicNowPlayingRouteTracker = MusicNowPlayingRouteTracker();
