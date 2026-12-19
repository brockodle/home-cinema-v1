import 'dart:async';

import '../api/catalog_sse_client.dart';
import '../api/homecinema_client.dart';

/// Owns catalog SSE (+ optional revision fallback) and **user-job** status polls.
///
/// Continuous idle status polling is intentionally absent: status HTTP runs only
/// via [ensureFastStatusPolling] while a user-initiated refresh/scan is active.
/// SSE is listen-only; the shell refreshes visible pages on revision bumps.
class LibraryCatalogSyncService {
  LibraryCatalogSyncService({
    required this.client,
    required this.onCatalogMeta,
    required this.onRevisionPoll,
    required this.onStatusPoll,
    required this.isActive,
    this.revisionPeriod = const Duration(seconds: 120),
    this.fastStatusPeriod = const Duration(milliseconds: 900),
  });

  final HomeCinemaClient client;
  final void Function(Map<String, dynamic> meta) onCatalogMeta;
  final Future<void> Function() onRevisionPoll;
  final Future<void> Function({required bool respectIdleThrottle}) onStatusPoll;
  final bool Function() isActive;

  final Duration revisionPeriod;
  final Duration fastStatusPeriod;

  CatalogSseClient? _sse;
  Timer? _revisionTimer;
  Timer? _fastStatusTimer;

  void start() {
    _sse ??= CatalogSseClient(
      eventsUri: () => client.libraryCatalogEventsUri(),
      onCatalogMeta: onCatalogMeta,
      tokenProvider: client.tokenProvider,
    );
    _sse!.connect();
    _revisionTimer?.cancel();
    // Rare meta poll only as SSE reconnect fallback — never kicks server scans.
    _revisionTimer = Timer.periodic(revisionPeriod, (_) {
      if (!isActive()) return;
      unawaited(onRevisionPoll());
    });
  }

  void pause() {
    _sse?.disconnect();
    _revisionTimer?.cancel();
    _revisionTimer = null;
    stopFastStatusPolling();
  }

  void ensureFastStatusPolling() {
    if (_fastStatusTimer != null) return;
    unawaited(onStatusPoll(respectIdleThrottle: false));
    _fastStatusTimer = Timer.periodic(fastStatusPeriod, (_) {
      if (!isActive()) return;
      unawaited(onStatusPoll(respectIdleThrottle: false));
    });
  }

  void stopFastStatusPolling() {
    _fastStatusTimer?.cancel();
    _fastStatusTimer = null;
  }

  void dispose() {
    pause();
    _sse = null;
  }
}
