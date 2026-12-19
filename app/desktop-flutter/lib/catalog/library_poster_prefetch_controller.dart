import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/homecinema_client.dart';
import '../storage/poster_disk_cache.dart';
import 'interaction_pause_controller.dart';
import 'library_user_priority_gate.dart';
import 'library_ui_scheduler.dart';

/// Viewport-scoped poster prefetch — runs after scroll settles, not during drawer anim.
class LibraryPosterPrefetchController {
  LibraryPosterPrefetchController({required this.client});

  final HomeCinemaClient client;

  int _token = 0;
  int scrollRow = 0;
  bool scrollPending = false;
  bool paused = false;

  int? _cachedTabIndex;
  int? _cachedRevision;
  List<Map<String, dynamic>>? _cachedBatch;

  void invalidateCache() {
    _cachedTabIndex = null;
    _cachedRevision = null;
    _cachedBatch = null;
  }

  void cancel() {
    _token++;
    invalidateCache();
  }

  void onScrollStart() {
    scrollPending = true;
  }

  void onScrollRowChanged(int row) {
    scrollRow = row;
    scrollPending = true;
  }

  void onScrollEnd(void Function() onSettled) {
    if (!scrollPending) return;
    scrollPending = false;
    deferLibraryAction(onSettled);
  }

  void schedule(
    List<Map<String, dynamic>> Function() resolveBatch, {
    Duration delay = const Duration(milliseconds: 400),
  }) {
    if (paused ||
        InteractionPauseController.instance.isPaused ||
        !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      return;
    }
    final batch = resolveBatch();
    if (batch.isEmpty) return;
    _token++;
    final tok = _token;
    unawaited(
      Future<void>.delayed(delay, () async {
        if (paused ||
            tok != _token ||
            InteractionPauseController.instance.isPaused ||
            !LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
          return;
        }
        await PosterDiskCache.instance.prefetchForCatalog(
          client,
          batch,
          concurrency: client.posterPrefetchConcurrencyDefault(),
          shouldContinue: () =>
              !paused &&
              tok == _token &&
              !InteractionPauseController.instance.isPaused &&
              LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork,
        );
      }),
    );
  }

  /// Cache [resolveBatch] per tab + catalog revision to avoid recomputing filters.
  List<Map<String, dynamic>> batchForTab({
    required int tabIndex,
    required int? catalogRevision,
    required List<Map<String, dynamic>> Function() resolveBatch,
  }) {
    if (_cachedTabIndex == tabIndex &&
        _cachedRevision == catalogRevision &&
        _cachedBatch != null) {
      return _cachedBatch!;
    }
    final batch = resolveBatch();
    _cachedTabIndex = tabIndex;
    _cachedRevision = catalogRevision;
    _cachedBatch = batch;
    return batch;
  }
}
