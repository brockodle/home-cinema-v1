import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../catalog/library_activity_controller.dart';
import 'library_sync_panel.dart';

/// Root overlay reads published sync-panel state from [LibraryHomeScreen].
class LibrarySyncPanelBridge extends ChangeNotifier {
  LibrarySyncPanelBridge._();

  static final LibrarySyncPanelBridge instance = LibrarySyncPanelBridge._();

  List<LibraryActivityItem> Function()? _itemsBuilder;
  LibrarySyncPanelControls? _controls;
  double _bottomInset = 16;
  final List<Listenable> _rebuildListenables = [];
  final Map<Listenable, VoidCallback> _listenerByListenable = {};
  bool _notifyScheduled = false;

  List<LibraryActivityItem> Function()? get itemsBuilder => _itemsBuilder;
  LibrarySyncPanelControls? get controls => _controls;
  double get bottomInset => _bottomInset;
  List<Listenable> get rebuildListenables =>
      List<Listenable>.unmodifiable(_rebuildListenables);

  void publish({
    required List<LibraryActivityItem> Function() itemsBuilder,
    required LibrarySyncPanelControls controls,
    required double bottomInset,
    required List<Listenable> rebuildListenables,
  }) {
    _itemsBuilder = itemsBuilder;
    _controls = controls;
    _bottomInset = bottomInset;
    _syncRebuildListenables(rebuildListenables);
    _notifyLater();
  }

  void clear() {
    _itemsBuilder = null;
    _controls = null;
    _bottomInset = 16;
    _syncRebuildListenables(const []);
    _notifyLater();
  }

  void _notifyLater() {
    if (_notifyScheduled) return;
    _notifyScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _notifyScheduled = false;
      notifyListeners();
    });
  }

  void _syncRebuildListenables(List<Listenable> next) {
    final want = next.toSet();
    for (final old in _listenerByListenable.keys.toList()) {
      if (want.contains(old)) continue;
      old.removeListener(_listenerByListenable.remove(old)!);
    }
    for (final l in want) {
      if (_listenerByListenable.containsKey(l)) continue;
      void onChange() => _notifyLater();
      _listenerByListenable[l] = onChange;
      l.addListener(onChange);
    }
    _rebuildListenables
      ..clear()
      ..addAll(next);
  }
}
