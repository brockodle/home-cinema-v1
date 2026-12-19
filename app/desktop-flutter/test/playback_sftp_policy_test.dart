import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/config.dart';
import 'package:homecinema_desktop/playback/playback_preferences.dart';
import 'package:homecinema_desktop/playback/vlc_open_target.dart';

void main() {
  test('track remux is off by default', () {
    expect(homecinemaAllowTrackRemux(), isFalse);
    expect(homecinemaPlaybackRemuxAllowed(), isFalse);
  });

  test('playbackPrefsNeedHttpRemux is false — embedded uses SRT overlay', () {
    expect(
      playbackPrefsNeedHttpRemux(
        subtitlesOff: true,
        subtitleStreamIndex: 2,
        audioStreamIndex: 1,
      ),
      isFalse,
    );
    expect(
      playbackPrefsNeedHttpRemux(
        subtitlesOff: false,
        subtitleStreamIndex: 2,
        audioStreamIndex: 1,
      ),
      isFalse,
    );
  });

  test('libraryPlaybackUrlWithPreferences never adds remux when remux false', () {
    const prefs = PlaybackPreferences(
      audioStreamIndex: 2,
      subtitleStreamIndex: 5,
      subtitleDelivery: SubtitleDelivery.embedded,
    );
    final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
    final url = libraryPlaybackUrlWithPreferences(
      client,
      root: 1,
      catalogRelativePath: 'Movies/Star Trek (2009).mkv',
      prefs: prefs,
      remux: false,
      startSec: 120,
    );
    expect(url.contains('remux=1'), isFalse);
    expect(url.contains('remux=true'), isFalse);
    expect(url.contains('audioIndex='), isFalse);
    expect(url.contains('subtitleIndex='), isFalse);
  });

  test('libraryPlaybackUrlWithPreferences remux omits softsubs (subtitleIndex=-1)', () {
    const prefs = PlaybackPreferences(
      audioStreamIndex: 2,
      subtitleStreamIndex: 5,
      subtitleDelivery: SubtitleDelivery.embedded,
    );
    final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');
    final url = libraryPlaybackUrlWithPreferences(
      client,
      root: 1,
      catalogRelativePath: 'Movies/Star Trek (2009).mkv',
      prefs: prefs,
      remux: true,
    );
    expect(url.contains('remux=1'), isTrue);
    expect(url.contains('audioIndex=2'), isTrue);
    expect(url.contains('subtitleIndex=-1'), isTrue);
  });

  test('buildVlcOpenTarget keeps SFTP clean with subtitle pref', () {
    const sftp =
        'sftp://USER@nas.example/mnt/media/movies2/Movies/Star Trek (2009).mkv';
    final t = buildVlcOpenTarget(
      url: sftp,
      audioStreamIndex: 2,
      subtitleStreamIndex: 5,
    );
    expect(t.mrl, sftp);
    expect(t.mrl.contains(':sub-track='), isFalse);
    expect(t.audioTrackAfterOpen, 2);
  });
}
