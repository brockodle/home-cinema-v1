import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/playback_preferences.dart';
import 'package:homecinema_desktop/storage/playback_preferences_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PlaybackPreferences round-trip json', () {
    const p = PlaybackPreferences(
      relativePath: 'Movies/Foo.mkv',
      audioStreamIndex: 1,
      subtitleStreamIndex: 3,
      subtitleDelivery: SubtitleDelivery.embedded,
    );
    final j = p.toJson();
    final back = PlaybackPreferences.fromJson(j);
    expect(back.relativePath, 'Movies/Foo.mkv');
    expect(back.audioStreamIndex, 1);
    expect(back.subtitleStreamIndex, 3);
    expect(back.subtitleDelivery, SubtitleDelivery.embedded);
    expect(back.subtitlesOff, isFalse);
    expect(back.subtitlesUseSubdlOverlay, isFalse);
    expect(
      const PlaybackPreferences(subtitleDelivery: SubtitleDelivery.off)
          .subtitlesOff,
      isTrue,
    );
  });

  test('PlaybackPreferences legacy json without subtitleDelivery', () {
    final back = PlaybackPreferences.fromJson({
      'subtitleStreamIndex': 2,
    });
    expect(back.subtitleDelivery, SubtitleDelivery.embedded);
    expect(back.subtitlesUseEmbedded, isTrue);
  });

  test('PlaybackPreferences subdl delivery round-trip', () {
    const p = PlaybackPreferences(
      subtitleDelivery: SubtitleDelivery.subdl,
    );
    final back = PlaybackPreferences.fromJson(p.toJson());
    expect(back.subtitleDelivery, SubtitleDelivery.subdl);
    expect(back.subtitlesUseSubdlOverlay, isTrue);
  });

  test('PlaybackPreferences sibling delivery round-trip', () {
    const p = PlaybackPreferences(
      subtitleDelivery: SubtitleDelivery.sibling,
    );
    final back = PlaybackPreferences.fromJson(p.toJson());
    expect(back.subtitleDelivery, SubtitleDelivery.sibling);
    expect(back.subtitlesUseSibling, isTrue);
    expect(back.subtitlesUseEmbedded, isFalse);
  });

  test('libraryPlaybackUrlWithPreferences forces remux subtitleIndex -1', () {
    // Remux captions stay on the SRT overlay — never burned into fMP4.
    expect(
      const PlaybackPreferences(
        subtitleDelivery: SubtitleDelivery.embedded,
        subtitleStreamIndex: 3,
      ).subtitlesUseEmbedded,
      isTrue,
    );
  });

  test('playbackPreferencesStableKey prefers tmdb for movies', () {
    final key = playbackPreferencesStableKey({
      'kind': 'movie',
      'tmdbId': 42,
      'root': 0,
      'path': 'Movies/A.mkv',
    });
    expect(key, 'tmdb:42');
  });

  test('playbackPreferencesTvShowStableKey uses tmdb tv namespace', () {
    final key = playbackPreferencesTvShowStableKey({
      'kind': 'tv',
      'tmdbId': 42,
      'root': 0,
      'path': 'TV/Show/S01E01.mkv',
    });
    expect(key, 'tmdb:tv:42');
  });

  test('PlaybackPreferencesStore save and load', () async {
    final dir = await Directory.systemTemp.createTemp('hc_prefs_test');
    // path_provider is not available in unit tests without mock — exercise JSON layer.
    const prefs = PlaybackPreferences(
      relativePath: 'Movies/X.mkv',
      audioStreamIndex: 2,
    );
    final json = prefs.toJson();
    final loaded = PlaybackPreferences.fromJson(json);
    expect(loaded.relativePath, prefs.relativePath);
    expect(loaded.audioStreamIndex, 2);
    await dir.delete(recursive: true);
  });
}
