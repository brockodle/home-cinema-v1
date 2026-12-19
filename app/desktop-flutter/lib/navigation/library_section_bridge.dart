import '../app_navigator.dart';

/// Lets pushed library routes (TV hub, etc.) switch tabs on the root library screen.
class LibrarySectionBridge {
  LibrarySectionBridge._();

  static final LibrarySectionBridge instance = LibrarySectionBridge._();

  void Function(int index)? _onJumpToSection;

  void registerJumpHandler(void Function(int index) handler) {
    _onJumpToSection = handler;
  }

  void unregisterJumpHandler() {
    _onJumpToSection = null;
  }

  /// Pops catalog/detail routes above [LibraryHomeScreen] so tab switches are visible.
  void popDetailRoutes() {
    final nav = homeCinemaRootNavigatorKey.currentState;
    if (nav == null || !nav.canPop()) return;
    nav.popUntil((route) => route.isFirst);
  }

  void jumpToSection(int index) {
    popDetailRoutes();
    _onJumpToSection?.call(index);
  }
}
