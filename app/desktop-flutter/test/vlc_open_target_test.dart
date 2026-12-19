import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/vlc_open_target.dart';

void main() {
  test('buildVlcOpenTarget keeps SFTP MRL clean and defers audio track', () {
    const ssh =
        'ssh://nas.example/mnt/media/movies2/Movies/Star Trek (2009).mkv';
    final t = buildVlcOpenTarget(
      url: ssh,
      audioStreamIndex: 1,
      sshUser: 'operator',
      sshPassword: 'secret',
    );
    expect(t.mrl, startsWith('sftp://operator:'));
    expect(t.mrl, contains('@nas.example/mnt/media/movies2'));
    expect(t.mrl, isNot(contains(':audio-track=')));
    expect(t.audioTrackAfterOpen, 1);
  });

  test('buildVlcOpenTarget appends suffix on file URLs', () {
    final t = buildVlcOpenTarget(
      url: 'file:///tmp/movie.mkv',
      audioStreamIndex: 2,
    );
    expect(t.mrl, 'file:///tmp/movie.mkv:audio-track=2');
    expect(t.audioTrackAfterOpen, isNull);
  });

  test('buildVlcOpenTarget keeps SFTP MRL clean with subtitle pref', () {
    const sftp =
        'sftp://USER@nas.example/mnt/media/movies2/Movies/Star Trek (2009).mkv';
    final t = buildVlcOpenTarget(
      url: sftp,
      audioStreamIndex: 2,
      subtitleStreamIndex: 5,
    );
    expect(t.mrl, sftp);
    expect(t.mrl, isNot(contains(':audio-track=')));
    expect(t.mrl, isNot(contains(':sub-track=')));
    expect(t.audioTrackAfterOpen, 2);
  });

  test('playbackPrefsNeedHttpRemux always false — overlay owns captions', () {
    expect(
      playbackPrefsNeedHttpRemux(
        subtitlesOff: false,
        subtitleStreamIndex: 3,
      ),
      isFalse,
    );
    expect(
      playbackPrefsNeedHttpRemux(
        subtitlesOff: true,
        audioStreamIndex: 1,
      ),
      isFalse,
    );
  });

  test('buildVlcOpenTarget appends input-slave for HTTP MRL sideload', () {
    final t = buildVlcOpenTarget(
      url: 'http://127.0.0.1:8787/api/library/file?path=a.mkv',
      subtitleSideloadPath: '/tmp/hc_sub.srt',
    );
    expect(t.mrl, contains(':input-slave='));
    expect(t.mrl, contains('hc_sub.srt'));
  });

  test('buildVlcOpenTarget does not append input-slave on SFTP', () {
    const sftp = 'sftp://USER@nas.example/mnt/a.mkv';
    final t = buildVlcOpenTarget(
      url: sftp,
      subtitleSideloadPath: '/tmp/hc_sub.srt',
    );
    expect(t.mrl, sftp);
    expect(t.mrl, isNot(contains(':input-slave=')));
  });
}
