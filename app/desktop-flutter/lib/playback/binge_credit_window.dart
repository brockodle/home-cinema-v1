/// Credit-start timing for binge up-next (embedded chapters preferred).
library;

/// Prefer ffprobe/catalog duration when the player reports a modestly longer
/// container length (common libVLC/MKV ~1–2 min inflation).
Duration playbackDisplayDuration({
  required Duration engineDuration,
  double? catalogDurationSec,
}) {
  if (engineDuration <= Duration.zero) {
    if (catalogDurationSec != null && catalogDurationSec > 1) {
      return Duration(milliseconds: (catalogDurationSec * 1000).round());
    }
    return Duration.zero;
  }
  if (catalogDurationSec == null || catalogDurationSec <= 1) {
    return engineDuration;
  }
  final catalog =
      Duration(milliseconds: (catalogDurationSec * 1000).round());
  final delta = engineDuration - catalog;
  if (delta >= const Duration(seconds: 25) &&
      delta <= const Duration(seconds: 180) &&
      catalog < engineDuration) {
    return catalog;
  }
  return engineDuration;
}

/// Bundle or meta map may include server-probed [creditStartSec].
double? creditStartSecFromBundle(Map<String, dynamic>? bundle) {
  if (bundle == null) return null;
  final direct = bundle['creditStartSec'];
  if (direct is num && direct >= 0) return direct.toDouble();
  final meta = bundle['meta'];
  if (meta is Map) {
    final m = meta['creditStartSec'];
    if (m is num && m >= 0) return m.toDouble();
  }
  return null;
}

bool metaLooksLikeTvEpisode(Map<String, dynamic>? meta) {
  if (meta == null) return false;
  final kind = '${meta['kind'] ?? meta['category'] ?? ''}'.toLowerCase();
  return kind == 'tv';
}

/// Server [creditStartSec] when present; else weak TV heuristic for long episodes.
/// Uses a ~45s tail (not 120s) so a missing chapter marker does not open the
/// up-next chip two full minutes before real EOF.
double? creditStartSecForEpisode({
  required Map<String, dynamic>? bundle,
  required double? durationSec,
  required Map<String, dynamic>? meta,
}) {
  final fromServer = creditStartSecFromBundle(bundle);
  if (fromServer != null && fromServer > 0) return fromServer;

  if (!metaLooksLikeTvEpisode(meta)) return null;
  final dur = durationSec;
  if (dur == null || dur < 20 * 60) return null;
  final tail = dur < 90 ? dur * 0.05 : 45.0;
  final start = dur - tail;
  return start > 0 ? start : null;
}

Duration? creditPrefetchLeadBefore({
  required double? creditStartSec,
  required Duration defaultLead,
}) {
  if (creditStartSec == null || creditStartSec <= 0) return null;
  return defaultLead;
}

bool positionReachedCreditStart({
  required Duration position,
  required double creditStartSec,
}) {
  return position.inMilliseconds / 1000.0 >= creditStartSec;
}

/// Autoplay wait after the up-next chip appears.
///
/// Prefers the shorter engine remaining time when the remux/catalog timeline is
/// inflated past real EOF. At EOF, only the post-roll hold applies (tail zero).
Duration bingeAutoplayTail({
  required Duration timelineRemaining,
  required Duration engineRemaining,
  required bool atEof,
  required bool engineDurationKnown,
}) {
  if (atEof) return Duration.zero;
  final rawTail =
      timelineRemaining.isNegative ? Duration.zero : timelineRemaining;
  final engineTail =
      engineRemaining.isNegative ? Duration.zero : engineRemaining;
  if (engineDurationKnown && engineTail < rawTail) return engineTail;
  return rawTail;
}

/// Whether to schedule the one-shot EOF post-roll (must not re-arm every tick).
bool shouldArmEofPostRoll({
  required bool alreadyArmed,
  required bool atEof,
  required bool promptShown,
}) {
  return atEof && promptShown && !alreadyArmed;
}

/// libVLC often collapses position/duration to zero after stop; that is still EOF
/// when we previously had a near-complete last-good timeline.
bool vlcCollapsedTimelineIsEof({
  required bool everPlayed,
  required bool isPlaying,
  required Duration tickDuration,
  required Duration lastGoodPos,
  required Duration lastGoodDur,
}) {
  if (isPlaying || !everPlayed) return false;
  if (tickDuration > Duration.zero) return false;
  if (lastGoodDur <= Duration.zero) return false;
  final rem = lastGoodDur - lastGoodPos;
  if (rem <= const Duration(seconds: 2)) return true;
  final ratio = lastGoodPos.inMilliseconds / lastGoodDur.inMilliseconds;
  return ratio >= 0.90;
}

/// Inflated container duration: playback stopped with a phantom ~2 min tail.
bool vlcInflatedTailIsEof({
  required bool everPlayed,
  required bool isPlaying,
  required Duration tickPos,
  required Duration tickDur,
  required Duration? stalledFor,
}) {
  if (isPlaying || !everPlayed) return false;
  if (tickDur <= Duration.zero) return false;
  final rem = tickDur - tickPos;
  if (rem <= Duration.zero) return true;
  if (rem > const Duration(seconds: 150)) return false;
  final stalled = stalledFor ?? Duration.zero;
  if (stalled < const Duration(milliseconds: 1500)) return false;
  final ratio = tickPos.inMilliseconds / tickDur.inMilliseconds;
  // Near end of real content while container still claims a long tail.
  return ratio >= 0.88 || rem <= const Duration(seconds: 130);
}

/// Classic near-end remaining check.
bool vlcNearEndRemaining(Duration remaining) =>
    remaining <= const Duration(milliseconds: 550);

/// Effective pos/dur for binge when the live tick collapsed after EOF.
({Duration position, Duration duration}) bingeEffectiveTimeline({
  required Duration tickPos,
  required Duration tickDur,
  required Duration lastGoodPos,
  required Duration lastGoodDur,
  required bool useLastGood,
}) {
  if (!useLastGood) {
    return (position: tickPos, duration: tickDur);
  }
  if (lastGoodDur > Duration.zero) {
    return (position: lastGoodPos, duration: lastGoodDur);
  }
  return (position: tickPos, duration: tickDur);
}

/// Opening-stream overlay must not show for a finished stream that zeroed out.
bool vlcShowOpeningStreamOverlay({
  required bool isPlaying,
  required Duration duration,
  required double bufferingProgress,
  required bool everPlayed,
  required bool awaitingNewOpen,
}) {
  if (isPlaying) return false;
  final mid = bufferingProgress > 0.001 && bufferingProgress < 0.999;
  final stalled = mid;
  if (duration == Duration.zero) {
    if (everPlayed && !awaitingNewOpen) return false;
    return true; // genuine first open / handoff open
  }
  return stalled;
}
