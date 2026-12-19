import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/binge_credit_window.dart';
import 'package:homecinema_desktop/playback/tv_next_episode.dart';

void main() {
  test('creditStartSecFromBundle reads top-level field', () {
    expect(
      creditStartSecFromBundle({'creditStartSec': 2400}),
      2400,
    );
  });

  test('creditStartSecForEpisode uses server value first', () {
    expect(
      creditStartSecForEpisode(
        bundle: {'creditStartSec': 1800},
        durationSec: 3600,
        meta: {'kind': 'tv'},
      ),
      1800,
    );
  });

  test('creditStartSecForEpisode falls back for long TV episodes', () {
    final start = creditStartSecForEpisode(
      bundle: const {},
      durationSec: 3600,
      meta: {'kind': 'tv'},
    );
    expect(start, closeTo(3555, 0.1));
  });

  test('bingeAutoplayTail prefers shorter engine remaining', () {
    final tail = bingeAutoplayTail(
      timelineRemaining: const Duration(seconds: 120),
      engineRemaining: const Duration(seconds: 8),
      atEof: false,
      engineDurationKnown: true,
    );
    expect(tail, const Duration(seconds: 8));
  });

  test('bingeAutoplayTail at EOF is zero', () {
    final tail = bingeAutoplayTail(
      timelineRemaining: const Duration(seconds: 120),
      engineRemaining: Duration.zero,
      atEof: true,
      engineDurationKnown: true,
    );
    expect(tail, Duration.zero);
  });

  test('shouldArmEofPostRoll is one-shot', () {
    expect(
      shouldArmEofPostRoll(
        alreadyArmed: false,
        atEof: true,
        promptShown: true,
      ),
      isTrue,
    );
    expect(
      shouldArmEofPostRoll(
        alreadyArmed: true,
        atEof: true,
        promptShown: true,
      ),
      isFalse,
    );
    expect(
      shouldArmEofPostRoll(
        alreadyArmed: false,
        atEof: false,
        promptShown: true,
      ),
      isFalse,
    );
  });

  test('vlcCollapsedTimelineIsEof after play with near-complete last-good', () {
    expect(
      vlcCollapsedTimelineIsEof(
        everPlayed: true,
        isPlaying: false,
        tickDuration: Duration.zero,
        lastGoodPos: const Duration(seconds: 2700),
        lastGoodDur: const Duration(seconds: 2705),
      ),
      isTrue,
    );
  });

  test('vlcCollapsedTimelineIsEof false when still mid-episode', () {
    expect(
      vlcCollapsedTimelineIsEof(
        everPlayed: true,
        isPlaying: false,
        tickDuration: Duration.zero,
        lastGoodPos: const Duration(seconds: 600),
        lastGoodDur: const Duration(seconds: 2700),
      ),
      isFalse,
    );
  });

  test('vlcInflatedTailIsEof for stalled phantom ~2 min remaining', () {
    expect(
      vlcInflatedTailIsEof(
        everPlayed: true,
        isPlaying: false,
        tickPos: const Duration(seconds: 2580),
        tickDur: const Duration(seconds: 2700),
        stalledFor: const Duration(seconds: 2),
      ),
      isTrue,
    );
  });

  test('vlcShowOpeningStreamOverlay hides finished zeroed stream', () {
    expect(
      vlcShowOpeningStreamOverlay(
        isPlaying: false,
        duration: Duration.zero,
        bufferingProgress: 1.0,
        everPlayed: true,
        awaitingNewOpen: false,
      ),
      isFalse,
    );
  });

  test('vlcShowOpeningStreamOverlay shows genuine new open', () {
    expect(
      vlcShowOpeningStreamOverlay(
        isPlaying: false,
        duration: Duration.zero,
        bufferingProgress: 0.5,
        everPlayed: false,
        awaitingNewOpen: true,
      ),
      isTrue,
    );
  });

  test('bingeEffectiveTimeline prefers last-good when collapsed', () {
    final t = bingeEffectiveTimeline(
      tickPos: Duration.zero,
      tickDur: Duration.zero,
      lastGoodPos: const Duration(seconds: 100),
      lastGoodDur: const Duration(seconds: 110),
      useLastGood: true,
    );
    expect(t.position, const Duration(seconds: 100));
    expect(t.duration, const Duration(seconds: 110));
  });

  test('playbackDisplayDuration prefers shorter catalog when engine inflated', () {
    final d = playbackDisplayDuration(
      engineDuration: const Duration(seconds: 2988),
      catalogDurationSec: 2867.776,
    );
    expect(d.inMilliseconds / 1000.0, closeTo(2867.776, 0.01));
  });

  test('playbackDisplayDuration keeps engine when close to catalog', () {
    final d = playbackDisplayDuration(
      engineDuration: const Duration(seconds: 2870),
      catalogDurationSec: 2867.776,
    );
    expect(d, const Duration(seconds: 2870));
  });

  test('resolveNextTvEpisodeFromCatalog rolls season', () {
    final items = [
      {
        'kind': 'tv',
        'category': 'tv',
        'root': 0,
        'path': 'TV/Show/S01E10.mkv',
        'tmdbId': 42,
        'tvShowTitle': 'Show',
        'seasonNumber': 1,
        'episodeNumber': 10,
      },
      {
        'kind': 'tv',
        'category': 'tv',
        'root': 0,
        'path': 'TV/Show/S02E01.mkv',
        'tmdbId': 42,
        'tvShowTitle': 'Show',
        'seasonNumber': 2,
        'episodeNumber': 1,
      },
    ];
    final next = resolveNextTvEpisodeFromCatalog(
      currentPath: 'TV/Show/S01E10.mkv',
      root: 0,
      meta: {'kind': 'tv', 'tmdbId': 42, 'tvShowTitle': 'Show'},
      catalogItems: items,
    );
    expect(next?.relativePath, 'TV/Show/S02E01.mkv');
    expect(next?.displayTitle, 'S02E01');
  });

  test('detects TV-style path and bumps episode', () {
    const p = 'TV Shows/Over the Garden Wall/Season 1/S01E01.mkv';
    expect(relativePathLooksLikeTvEpisode(p), isTrue);
    expect(
      guessNextEpisodeRelativePath(p),
      'TV Shows/Over the Garden Wall/Season 1/S01E02.mkv',
    );
  });
}
