import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/homecinema_client.dart';

/// Strict FIFO queue for user-initiated metadata apply HTTP calls.
/// One apply runs at a time; no retries — the server also serializes applies.
class MetadataApplyCoordinator {
  MetadataApplyCoordinator._();
  static final MetadataApplyCoordinator instance = MetadataApplyCoordinator._();

  Future<void> _chain = Future<void>.value();
  int _pendingCount = 0;
  int _activeCount = 0;

  /// Notifies when [queuedCount] changes (for status-bar UI).
  final ValueNotifier<int> queueDepth = ValueNotifier<int>(0);

  /// Jobs waiting plus the one currently running.
  int get queuedCount => _pendingCount + _activeCount;

  void _syncDepth() {
    queueDepth.value = queuedCount;
  }

  /// Enqueue [action]; returns when this job completes (FIFO order).
  Future<T> enqueue<T>(Future<T> Function() action) {
    _pendingCount++;
    _syncDepth();
    final completer = Completer<T>();
    _chain = _chain.then((_) async {
      _pendingCount = (_pendingCount - 1).clamp(0, 1 << 30);
      _activeCount = 1;
      _syncDepth();
      try {
        if (!completer.isCompleted) {
          completer.complete(await action());
        }
      } catch (e, st) {
        if (!completer.isCompleted) {
          completer.completeError(e, st);
        }
      } finally {
        _activeCount = 0;
        _syncDepth();
      }
    });
    return completer.future;
  }

  Future<Map<String, dynamic>> applySync({
    required HomeCinemaClient client,
    required int root,
    required List<String> paths,
    required Map<String, dynamic> pick,
    List<Map<String, dynamic>>? localEpisodeHints,
    Duration? requestTimeout,
  }) {
    return enqueue(
      () => client.libraryMetadataApply(
        root: root,
        paths: paths,
        pick: pick,
        localEpisodeHints: localEpisodeHints,
        requestTimeout:
            requestTimeout ?? const Duration(minutes: 20),
      ),
    );
  }

  Future<Map<String, dynamic>> applyAsyncStart({
    required HomeCinemaClient client,
    required int root,
    required List<String> paths,
    required Map<String, dynamic> pick,
    List<Map<String, dynamic>>? localEpisodeHints,
  }) {
    return enqueue(
      () => client.libraryMetadataApplyAsync(
        root: root,
        paths: paths,
        pick: pick,
        localEpisodeHints: localEpisodeHints,
      ),
    );
  }
}
