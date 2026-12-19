import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/cast/cast_playback.dart';
import 'package:homecinema_desktop/playback/tv_next_episode.dart';

void main() {
  test('castPlayOnTvUserMessage with device name', () {
    final msg = castPlayOnTvUserMessage(
      {'enabled': true, 'castSenderAvailable': true},
      playResult: {
        'device': {'name': 'Nest Hub'},
      },
    );
    expect(msg, 'Playing on Nest Hub');
  });

  test('castPlayOnTvUserMessage fallback browser', () {
    final msg = castPlayOnTvUserMessage(
      {
        'enabled': true,
        'receiverPageUrl': 'https://homecinema.example/cast-receiver/',
      },
      playResult: {'fallback': true},
    );
    expect(msg, contains('TV browser'));
  });

  test('castBingeQueueFromPath increments episodes', () {
    expect(
      relativePathLooksLikeTvEpisode('TV Shows/X/Season 1/S01E01.mkv'),
      isTrue,
    );
    final q = castBingeQueueFromPath(
      root: 0,
      relativePath: 'TV Shows/X/Season 1/S01E01.mkv',
      title: 'Show',
    );
    expect(q.length, 3);
    expect(q.first.path, contains('S01E02'));
  });
}
