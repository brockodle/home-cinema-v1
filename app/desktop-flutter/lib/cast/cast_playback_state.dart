import 'cast_playback.dart';

/// Local cast-in-progress UI state (Chromecast sender + session poll/SSE).
class CastPlaybackState {
  const CastPlaybackState({
    this.deviceName,
    this.fallback = false,
    required this.title,
    this.subtitle,
    this.posterUrl,
    this.transcodeState,
    this.sessionState,
    this.positionSec,
    this.errorMessage,
    required this.root,
    required this.relativePath,
    this.sessionId,
    this.fileDurationSec,
    this.queue = const [],
    this.positionUpdatedAt,
  });

  final String? deviceName;
  final bool fallback;
  final String title;
  final String? subtitle;
  final String? posterUrl;
  final String? transcodeState;
  final String? sessionState;
  final double? positionSec;
  final String? errorMessage;
  final int root;
  final String relativePath;
  final String? sessionId;
  final double? fileDurationSec;
  final List<CastQueueEntry> queue;
  final DateTime? positionUpdatedAt;

  bool get isActive =>
      fallback || (deviceName != null && deviceName!.trim().isNotEmpty);

  bool get isPreparing => transcodeState == 'preparing';

  bool get isReady => transcodeState == 'ready' || transcodeState == null;

  bool get isError =>
      transcodeState == 'error' ||
      sessionState == 'error' ||
      (errorMessage != null && errorMessage!.trim().isNotEmpty);

  bool get hasQueue => queue.isNotEmpty;

  double? get durationSec =>
      fileDurationSec != null && fileDurationSec! > 0
          ? fileDurationSec
          : null;

  double? get remainingSec {
    final dur = durationSec;
    final pos = positionSec;
    if (dur == null || pos == null) return null;
    return (dur - pos).clamp(0, dur);
  }

  double? get progressFraction {
    final dur = durationSec;
    final pos = positionSec;
    if (dur == null || dur <= 0 || pos == null) return null;
    return (pos / dur).clamp(0.0, 1.0);
  }

  String get deviceLabel {
    if (fallback) return 'TV browser';
    final n = deviceName?.trim();
    if (n != null && n.isNotEmpty) return n;
    return 'TV';
  }

  String formatClock(double? sec) {
    if (sec == null || !sec.isFinite || sec < 0) return '--:--';
    final total = sec.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '${h.toString()}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString()}:${s.toString().padLeft(2, '0')}';
  }

  String get formattedPosition => formatClock(positionSec);

  String get formattedDuration => formatClock(durationSec);

  String statusLine() {
    if (isError) {
      final msg = errorMessage?.trim();
      if (msg == 'cast_receiver_not_registered') {
        return 'Custom receiver not registered on this TV — register in Google Cast Console';
      }
      if (msg != null && msg.isNotEmpty) return msg;
      return 'Cast playback failed';
    }
    if (isPreparing) return 'Preparing stream on TV…';
    if (sessionState == 'binge_countdown') return 'Up next on TV…';
    if (sessionState == 'ended') return 'Playback finished on TV';
    if (sessionState == 'playing') return 'Playing on TV';
    if (sessionState == 'paused') return 'Paused on TV';
    if (sessionState == 'loading') return 'Starting on TV…';
    return 'Casting to ${deviceLabel}';
  }

  static List<CastQueueEntry> parseQueue(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(
          (q) => CastQueueEntry(
            root: (q['root'] as num?)?.toInt() ?? 0,
            path: '${q['path'] ?? ''}',
            title: q['title'] as String?,
            subtitle: q['subtitle'] as String?,
            posterUrl: q['posterUrl'] as String?,
          ),
        )
        .where((e) => e.path.trim().isNotEmpty)
        .toList();
  }

  factory CastPlaybackState.fromPlayResult(
    CastPlayResult result, {
    required int root,
    required String relativePath,
    required String title,
    String? subtitle,
    String? posterUrl,
  }) {
    return CastPlaybackState(
      deviceName: result.deviceName,
      fallback: result.fallback,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      transcodeState: result.fallback ? 'ready' : 'preparing',
      sessionState: 'loading',
      root: root,
      relativePath: relativePath,
      sessionId: result.sessionId,
    );
  }

  factory CastPlaybackState.fromSessionMap(
    Map<String, dynamic> session, {
    required int root,
    required String relativePath,
    String? title,
    String? subtitle,
    String? posterUrl,
    String? deviceName,
    bool fallback = false,
  }) {
    final pos = session['positionSec'];
    final fileDur = session['fileDurationSec'] ?? session['durationSec'];
    return CastPlaybackState(
      deviceName: deviceName,
      fallback: fallback,
      title: (session['title'] as String?)?.trim().isNotEmpty == true
          ? (session['title'] as String).trim()
          : (title ?? relativePath.split('/').last),
      subtitle: (session['subtitle'] as String?) ?? subtitle,
      posterUrl: (session['posterUrl'] as String?) ?? posterUrl,
      transcodeState: session['transcodeState'] as String?,
      sessionState: session['state'] as String?,
      positionSec: pos is num ? pos.toDouble() : null,
      errorMessage: session['errorMessage'] as String?,
      root: (session['root'] as num?)?.toInt() ?? root,
      relativePath: '${session['path'] ?? relativePath}',
      sessionId: session['sessionId'] as String?,
      fileDurationSec: fileDur is num && fileDur > 0 ? fileDur.toDouble() : null,
      queue: parseQueue(session['queue']),
      positionUpdatedAt: pos is num ? DateTime.now() : null,
    );
  }

  CastPlaybackState mergeSession(Map<String, dynamic> session) {
    final pos = session['positionSec'];
    final fileDur = session['fileDurationSec'] ?? session['durationSec'];
    final posChanged = pos is num;
    return CastPlaybackState(
      deviceName: deviceName,
      fallback: fallback,
      title: (session['title'] as String?)?.trim().isNotEmpty == true
          ? (session['title'] as String).trim()
          : title,
      subtitle: (session['subtitle'] as String?) ?? subtitle,
      posterUrl: (session['posterUrl'] as String?) ?? posterUrl,
      transcodeState: session['transcodeState'] as String? ?? transcodeState,
      sessionState: session['state'] as String? ?? sessionState,
      positionSec: pos is num ? pos.toDouble() : positionSec,
      errorMessage: session['errorMessage'] as String? ?? errorMessage,
      root: (session['root'] as num?)?.toInt() ?? root,
      relativePath: '${session['path'] ?? relativePath}',
      sessionId: session['sessionId'] as String? ?? sessionId,
      fileDurationSec: fileDur is num && fileDur > 0
          ? fileDur.toDouble()
          : fileDurationSec,
      queue: session.containsKey('queue')
          ? parseQueue(session['queue'])
          : queue,
      positionUpdatedAt: posChanged ? DateTime.now() : positionUpdatedAt,
    );
  }

  CastPlaybackState copyWith({
    String? deviceName,
    bool? fallback,
    String? title,
    String? subtitle,
    String? posterUrl,
    String? transcodeState,
    String? sessionState,
    double? positionSec,
    String? errorMessage,
    int? root,
    String? relativePath,
    String? sessionId,
    double? fileDurationSec,
    List<CastQueueEntry>? queue,
    DateTime? positionUpdatedAt,
  }) {
    return CastPlaybackState(
      deviceName: deviceName ?? this.deviceName,
      fallback: fallback ?? this.fallback,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      posterUrl: posterUrl ?? this.posterUrl,
      transcodeState: transcodeState ?? this.transcodeState,
      sessionState: sessionState ?? this.sessionState,
      positionSec: positionSec ?? this.positionSec,
      errorMessage: errorMessage ?? this.errorMessage,
      root: root ?? this.root,
      relativePath: relativePath ?? this.relativePath,
      sessionId: sessionId ?? this.sessionId,
      fileDurationSec: fileDurationSec ?? this.fileDurationSec,
      queue: queue ?? this.queue,
      positionUpdatedAt: positionUpdatedAt ?? this.positionUpdatedAt,
    );
  }
}
