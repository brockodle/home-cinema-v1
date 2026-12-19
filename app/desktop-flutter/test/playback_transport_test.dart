import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/playback_transport.dart';
import 'package:homecinema_desktop/playback/vlc_open_target.dart';

void main() {
  test('playbackTransportFromUrl detects remux and SFTP', () {
    expect(
      playbackTransportFromUrl(
        'http://127.0.0.1:8787/api/library/file?remux=1&path=a.mkv',
      ),
      PlaybackTransportMode.remux,
    );
    expect(
      playbackTransportFromUrl(
        'sftp://user@host/Movies/a.mkv',
      ),
      PlaybackTransportMode.directSftp,
    );
    expect(
      playbackTransportFromUrl('http://127.0.0.1:8787/api/library/file?path=a.mkv'),
      PlaybackTransportMode.httpRange,
    );
  });

  test('network MRL subtitle changes do not need VLC reopen', () {
    const sftp = 'sftp://USER@nas.example/Movies/a.mkv';
    expect(vlcMrlSupportsInputSuffixes(sftp), isFalse);
    expect(playbackUrlLooksLikeDirectNetwork(sftp), isTrue);
  });
}
