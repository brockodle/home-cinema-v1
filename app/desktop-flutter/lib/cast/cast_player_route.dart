import 'package:flutter/material.dart';

/// Route name for full-screen cast overlay player pushes on the root navigator.
const String kCastPlayerRouteName = 'castPlayer';

/// Tracks whether the full-screen cast player route is on the stack.
class CastPlayerRouteTracker extends NavigatorObserver {
  final ValueNotifier<bool> isOpen = ValueNotifier(false);

  void _setOpen(Route<dynamic>? route, bool open) {
    if (route?.settings.name == kCastPlayerRouteName) {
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

final castPlayerRouteTracker = CastPlayerRouteTracker();
