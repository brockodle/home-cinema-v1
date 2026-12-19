import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/catalog/tv_episode_display.dart';

void main() {
  test('tvEpisodeHeadlineLooksLikeFilenameJunk catches S01E01 and show+code stems', () {
    expect(tvEpisodeHeadlineLooksLikeFilenameJunk('S01E01 x264'), isTrue);
    expect(tvEpisodeHeadlineLooksLikeFilenameJunk('S01E01.x264'), isTrue);
    expect(tvEpisodeHeadlineLooksLikeFilenameJunk('The IT Crowd S01E01 x264'), isTrue);
    expect(tvEpisodeHeadlineLooksLikeFilenameJunk(''), isTrue);
    expect(tvEpisodeHeadlineLooksLikeFilenameJunk("Yesterday's Jam"), isFalse);
  });

  test('tvEpisodePrimaryTitleForMap prefers real episode title', () {
    final ep = <String, dynamic>{
      'tvShowTitle': 'The IT Crowd',
      'title': 'The IT Crowd',
      'episodeTitle': "Yesterday's Jam",
      'fileName': 'The.IT.Crowd.S01E01.x264.mkv',
      'episodeNumber': 1,
    };
    expect(tvEpisodePrimaryTitleForMap(ep), "Yesterday's Jam");
  });

  test('tvEpisodePrimaryTitleForMap rejects junk episodeTitle and row title', () {
    final ep = <String, dynamic>{
      'tvShowTitle': 'The IT Crowd',
      'title': 'S01E01 x264',
      'episodeTitle': 'S01E01 x264',
      'fileName': 'The.IT.Crowd.S01E01.x264.mkv',
      'episodeNumber': 1,
    };
    expect(tvEpisodePrimaryTitleForMap(ep), 'Episode 1');
  });

  test('tvEpisodePrimaryTitleForMap uses TMDB title when episodeTitle empty', () {
    final ep = <String, dynamic>{
      'tvShowTitle': 'Futurama',
      'title': 'Space Pilot 3000',
      'fileName': 'Futurama.S01E01.mkv',
      'episodeNumber': 1,
    };
    expect(tvEpisodePrimaryTitleForMap(ep), 'Space Pilot 3000');
  });

  test('tvEpisodePrimaryTitleForMap uses path episode when slim stub lacks fields', () {
    final ep = <String, dynamic>{
      'path': 'Star Trek The Next Generation/Season 1/S01E03.mkv',
      'posterUrl': 'https://example.com/show-poster.jpg',
    };
    expect(tvEpisodePrimaryTitleForMap(ep), 'Episode 3');
  });

  test('tvEpisodePlayerOverlayLine formats season episode and title', () {
    expect(
      tvEpisodePlayerOverlayLine({
        'seasonNumber': 1,
        'episodeNumber': 23,
        'episodeTitle': 'Skin of Evil',
        'tvShowTitle': 'Star Trek: The Next Generation',
      }),
      'S01E23 · Skin of Evil',
    );
    expect(
      tvEpisodePlayerOverlayLine({
        'seasonNumber': 2,
        'episodeNumber': 5,
        'episodeTitle': 'S02E05',
        'tvShowTitle': 'Show',
      }),
      'S02E05',
    );
  });
}
