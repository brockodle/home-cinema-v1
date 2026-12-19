import 'package:flutter/material.dart';

/// Route name for fade routes that host [LibraryPlayerScreen].
const String kLibraryPlayerRouteName = 'libraryPlayer';

/// Tracks when another screen is pushed **above** the SMB player so we can
/// show a floating “Return to player” affordance and pause background playback.
class PlaybackRouteTracker extends NavigatorObserver {
  final ValueNotifier<bool> playerCoveredByOverlay = ValueNotifier(false);

  /// True when the library video player route is the navigator’s top route.
  final ValueNotifier<bool> playerRouteOnTop = ValueNotifier(false);

  /// True from the moment a library player route is popped/removed until the
  /// next player push — release the X11 sink immediately (before fade dispose).
  final ValueNotifier<bool> playerLeaving = ValueNotifier(false);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == kLibraryPlayerRouteName) {
      playerLeaving.value = false;
    }
    _syncPlayerOnTop(route);
    _syncAfterPush(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) {
      if (newRoute.settings.name == kLibraryPlayerRouteName) {
        playerLeaving.value = false;
      }
      _syncPlayerOnTop(newRoute);
      _syncAfterPush(newRoute, oldRoute);
    }
  }

  void _syncPlayerOnTop(Route<dynamic>? topRoute) {
    playerRouteOnTop.value =
        topRoute?.settings.name == kLibraryPlayerRouteName;
  }

  void _syncAfterPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final prevName = previousRoute?.settings.name;
    final nextName = route.settings.name;
    if (prevName == kLibraryPlayerRouteName && nextName != kLibraryPlayerRouteName) {
      playerCoveredByOverlay.value = true;
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final poppedName = route.settings.name;
    if (poppedName == kLibraryPlayerRouteName) {
      playerLeaving.value = true;
      playerCoveredByOverlay.value = false;
      _syncPlayerOnTop(previousRoute);
      return;
    }
    _syncPlayerOnTop(previousRoute);
    final nowName = previousRoute?.settings.name;
    if (nowName == kLibraryPlayerRouteName) {
      playerCoveredByOverlay.value = false;
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings.name == kLibraryPlayerRouteName) {
      playerLeaving.value = true;
      _syncPlayerOnTop(previousRoute);
      playerCoveredByOverlay.value = false;
    }
  }
}

/// Shared [NavigatorObserver] for [MaterialApp.navigatorObservers].
final playbackRouteTracker = PlaybackRouteTracker();
