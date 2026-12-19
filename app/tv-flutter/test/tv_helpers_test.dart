import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_tv/catalog/playback_remux.dart';
import 'package:homecinema_tv/playback/tv_episode.dart';

void main() {
  test('playbackPrefersRemux detects mkv', () {
    expect(playbackPrefersRemux('Show/S01E01.mkv'), isTrue);
    expect(playbackPrefersRemux('Movie.mp4'), isFalse);
  });

  test('guessNextEpisodeRelativePath increments episode', () {
    final next = guessNextEpisodeRelativePath('TV/Season 1/S01E01.mkv');
    expect(next, contains('S01E02'));
  });
}
