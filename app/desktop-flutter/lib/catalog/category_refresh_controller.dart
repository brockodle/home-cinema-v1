/// Per-collection refresh session state (Movies, TV, Music, Music videos).
///
/// Each tab owns one controller so buttons and progress banners do not share
/// a global mutex across collections.
class CategoryRefreshController {
  CategoryRefreshController(this.kind);

  final String kind;

  bool isActive = false;
  bool kickoffInFlight = false;
  bool sawServerJob = false;
  bool abortedByUser = false;
  DateTime? kickoffAt;
  String? operationMessage;
  DateTime? queuedSince;
  String? lastObservedDetail;
  DateTime? lastObservedDetailAt;
  bool weSetBackgroundPause = false;

  static const Duration kickoffGrace = Duration(seconds: 20);
  static const Duration queuedOrphanTimeout = Duration(seconds: 30);
  static const Duration stuckDwellTimeout = Duration(seconds: 90);
  static const Duration sessionMaxDuration = Duration(hours: 2);

  void start({required String message}) {
    isActive = true;
    kickoffInFlight = true;
    sawServerJob = false;
    abortedByUser = false;
    kickoffAt = DateTime.now();
    operationMessage = message;
    queuedSince = null;
    lastObservedDetail = null;
    lastObservedDetailAt = null;
  }

  void finishKickoff() {
    kickoffInFlight = false;
  }

  void clear() {
    isActive = false;
    kickoffInFlight = false;
    sawServerJob = false;
    abortedByUser = false;
    kickoffAt = null;
    operationMessage = null;
    queuedSince = null;
    lastObservedDetail = null;
    lastObservedDetailAt = null;
    weSetBackgroundPause = false;
  }

  void abort() {
    abortedByUser = true;
    clear();
  }

  bool get buttonDisabled => kickoffInFlight;

  bool kickoffGraceActive() {
    final t = kickoffAt;
    if (t == null) return false;
    return DateTime.now().difference(t) < kickoffGrace;
  }

  bool timedOut() {
    final t = kickoffAt;
    if (t == null) return false;
    return DateTime.now().difference(t) > sessionMaxDuration;
  }

  bool serverMatches(Map<String, dynamic> s) {
    final cat = '${s['refreshCategory'] ?? s['categoryRefresh'] ?? ''}'.trim();
    if (cat == kind) return true;
    if (!isActive) return false;
    return sawServerJob && cat.isEmpty;
  }

  void noteServerActivity(Map<String, dynamic> s) {
    if (!isActive) return;
    final refreshCat =
        '${s['refreshCategory'] ?? s['categoryRefresh'] ?? ''}'.trim();
    if (refreshCat != kind) return;
    syncBannerFromStatus(s);
    final phase = _phase(s);
    const activePhases = {
      'queued',
      'starting',
      'artist',
      'portraits',
      'music_local',
      'music_remote',
      'write',
      'prefetch',
      'discover',
      'enrich',
      'resolveroots',
      'resolution',
    };
    if (activePhases.contains(phase)) {
      sawServerJob = true;
    }
  }

  /// Keep banner title aligned with server phase/detail while refresh runs.
  bool _isStaleTerminalStatus(Map<String, dynamic> s) {
    final phase = _phase(s);
    if (phase == 'cancelled' || phase == 'idle' || phase == 'done') {
      return true;
    }
    if (s['running'] != true) {
      final detail =
          '${s['refreshStepDetail'] ?? s['statusDetail'] ?? ''}'.trim();
      if (detail.toLowerCase() == 'cancelled') return true;
    }
    return false;
  }

  void syncBannerFromStatus(Map<String, dynamic> s) {
    if (!isActive) return;
    final refreshCat =
        '${s['refreshCategory'] ?? s['categoryRefresh'] ?? ''}'.trim();
    if (refreshCat != kind && !kickoffGraceActive()) return;

    if (_isStaleTerminalStatus(s) &&
        (kickoffGraceActive() || kickoffInFlight || !sawServerJob)) {
      return;
    }

    final phase = _phase(s);
    final detail = '${s['refreshStepDetail'] ?? s['statusDetail'] ?? ''}'.trim();
    if (detail.isNotEmpty) {
      operationMessage = detail;
      return;
    }
    if (phase == 'resolution') {
      operationMessage = 'Probing video resolution…';
    } else if (phase == 'enrich') {
      operationMessage = 'Enriching metadata…';
    } else if (phase == 'queued') {
      operationMessage = 'Waiting in queue…';
    } else if (phase == 'discover') {
      operationMessage = 'Scanning library…';
    }
  }

  String _phase(Map<String, dynamic> s) =>
      '${s['refreshPhase'] ?? s['phase'] ?? ''}'.toLowerCase();

  /// Returns [CategoryRefreshFinishAction] for the parent to handle side effects.
  CategoryRefreshFinishAction? evaluateFinish(Map<String, dynamic> s) {
    if (!isActive) return null;

    final phase = _phase(s);
    final refreshCat =
        '${s['refreshCategory'] ?? s['categoryRefresh'] ?? ''}'.trim();
    final grace = kickoffGraceActive();
    final running = s['running'] == true;

    if (abortedByUser) {
      return CategoryRefreshFinishAction.clearSession;
    }

    if (phase == 'cancelled') {
      if (kickoffGraceActive() || kickoffInFlight || !sawServerJob) {
        return null;
      }
      if (refreshCat == kind && running) {
        return null;
      }
      return CategoryRefreshFinishAction.clearSession;
    }

    if (phase == 'error' && !running) {
      return CategoryRefreshFinishAction.finalizeAndClear;
    }

    if (running &&
        phase == 'queued' &&
        !sawServerJob &&
        !grace &&
        kickoffAt != null &&
        DateTime.now().difference(kickoffAt!) > queuedOrphanTimeout) {
      return CategoryRefreshFinishAction.finalizeAndClear;
    }

    noteServerActivity(s);

    if (_isStuck(s)) {
      return CategoryRefreshFinishAction.stuckAndClear;
    }

    if (kind != 'music' && running && phase == 'queued' && refreshCat == kind) {
      queuedSince ??= DateTime.now();
      if (DateTime.now().difference(queuedSince!) > stuckDwellTimeout) {
        return CategoryRefreshFinishAction.finalizeAndClear;
      }
    } else if (phase != 'queued') {
      queuedSince = null;
    }

    if (kickoffInFlight) return null;

    if (!running && (phase == 'idle' || phase == 'done' || phase == 'error')) {
      if (kind != 'music' && (refreshCat == kind || sawServerJob)) {
        return CategoryRefreshFinishAction.finalizeAndClear;
      }
    }

    if (running) return null;

    if (kind == 'music' && _musicCountsComplete(s)) {
      return CategoryRefreshFinishAction.finalizeMusicAndClear;
    }

    final refreshFinished = refreshCat == kind ||
        (kind == 'music' && phase == 'done') ||
        (sawServerJob && phase == 'done');
    if (refreshFinished) {
      if (phase == 'done' || phase == 'error') {
        return kind == 'music'
            ? CategoryRefreshFinishAction.finalizeMusicAndClear
            : CategoryRefreshFinishAction.finalizeAndClear;
      }
      if (timedOut()) return CategoryRefreshFinishAction.clearSession;
      return null;
    }

    if (grace && phase != 'done' && phase != 'error') return null;

    if (sawServerJob || timedOut()) {
      return kind == 'music'
          ? CategoryRefreshFinishAction.finalizeMusicAndClear
          : CategoryRefreshFinishAction.finalizeAndClear;
    }

    if (!running) {
      return CategoryRefreshFinishAction.finalizeAndClear;
    }

    return null;
  }

  bool _musicCountsComplete(Map<String, dynamic> s) {
    final total = s['totalToEnrich'];
    final doneRaw = s['musicArtistsCompleted'] ?? s['enrichedCount'];
    if (total is! num || doneRaw is! num) return false;
    if (total <= 0) return false;
    return doneRaw >= total;
  }

  bool _isStuck(Map<String, dynamic> s) {
    final phase = _phase(s);
    final detail = '${s['refreshStepDetail'] ?? s['statusDetail'] ?? ''}'.trim();
    final pumpBusy = s['mutationPumpRunning'] == true;
    final queueLen = (s['mutationQueueLength'] as num?)?.toInt() ?? 0;

    if (running(s) && !pumpBusy && queueLen == 0 && phase == 'queued') {
      if (graceActiveWithMinDwell()) return false;
    }

    if (phase != 'queued' || detail.isEmpty) return false;
    if (lastObservedDetail != detail) {
      lastObservedDetail = detail;
      lastObservedDetailAt = DateTime.now();
      return false;
    }
    final since = lastObservedDetailAt;
    if (since == null) return false;
    if (pumpBusy || queueLen > 0) return false;
    return DateTime.now().difference(since) > stuckDwellTimeout;
  }

  bool running(Map<String, dynamic> s) => s['running'] == true;

  bool graceActiveWithMinDwell() {
    if (!kickoffGraceActive()) return false;
    final t = kickoffAt;
    if (t == null) return true;
    return DateTime.now().difference(t) < const Duration(seconds: 30);
  }

  bool shouldShowBanner(int currentTabIndex) {
    if (!isActive) return false;
    return _tabIndexForKind(kind) == currentTabIndex;
  }

  static int? tabIndexForKind(String k) => _tabIndexForKind(k);

  static int? _tabIndexForKind(String k) {
    switch (k) {
      case 'movie':
        return 1;
      case 'tv':
        return 2;
      case 'music_video':
        return 3;
      case 'music':
        return 4;
      case 'games':
        return 5;
      case 'music_artist_profiles':
        return 4;
      default:
        return null;
    }
  }

  static String collectionLabel(String k) {
    switch (k) {
      case 'movie':
        return 'Movies';
      case 'tv':
        return 'TV';
      case 'music_video':
        return 'Music videos';
      case 'music':
        return 'Music';
      case 'games':
        return 'Games';
      default:
        return k;
    }
  }

  static String refreshButtonLabel(String k) {
    switch (k) {
      case 'movie':
        return 'Refresh Movies collection';
      case 'tv':
        return 'Refresh TV collection';
      case 'music_video':
        return 'Refresh Music videos collection';
      case 'music':
        return 'Refresh Music collection';
      case 'games':
        return 'Refresh Games metadata';
      default:
        return 'Refresh collection';
    }
  }
}

enum CategoryRefreshFinishAction {
  clearSession,
  finalizeAndClear,
  finalizeMusicAndClear,
  stuckAndClear,
}

/// Holds one [CategoryRefreshController] per collection kind.
class CategoryRefreshCoordinator {
  CategoryRefreshCoordinator()
      : controllers = {
          'movie': CategoryRefreshController('movie'),
          'tv': CategoryRefreshController('tv'),
          'music_video': CategoryRefreshController('music_video'),
          'music': CategoryRefreshController('music'),
          'games': CategoryRefreshController('games'),
        };

  final Map<String, CategoryRefreshController> controllers;

  /// Separate session for "Refresh Artist Profiles" on Music tab.
  final CategoryRefreshController musicArtistProfiles =
      CategoryRefreshController('music_artist_profiles');

  CategoryRefreshController forKind(String kind) =>
      controllers[kind] ?? CategoryRefreshController(kind);

  bool get anyActive =>
      controllers.values.any((c) => c.isActive) ||
      musicArtistProfiles.isActive;

  bool get anyKickoffInFlight =>
      controllers.values.any((c) => c.kickoffInFlight) ||
      musicArtistProfiles.kickoffInFlight;

  Iterable<CategoryRefreshController> get activeControllers sync* {
    for (final c in controllers.values) {
      if (c.isActive) yield c;
    }
    if (musicArtistProfiles.isActive) yield musicArtistProfiles;
  }

  void clearAll() {
    for (final c in controllers.values) {
      c.clear();
    }
    musicArtistProfiles.clear();
  }
}
