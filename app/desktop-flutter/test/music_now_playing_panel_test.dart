import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/music_playback_controller.dart';
import 'package:homecinema_desktop/playback/music_queue.dart';
import 'package:homecinema_desktop/widgets/music_player_controls.dart';

MusicPlaybackSnapshot _sampleSnapshot({
  MusicRepeatMode repeat = MusicRepeatMode.off,
  bool shuffle = false,
  int queueIndex = 2,
  int queueLength = 8,
}) {
  return MusicPlaybackSnapshot(
    title: 'Amish Paradise',
    artist: 'Weird Al Yankovic',
    album: 'Running With Scissors',
    artItem: const {},
    rootId: 10,
    relativePath: 'music/track.flac',
    position: const Duration(minutes: 1, seconds: 14),
    duration: const Duration(minutes: 3, seconds: 24),
    playing: true,
    contextLabel: 'Running With Scissors',
    contextSource: MusicQueueSource.album,
    queueIndex: queueIndex,
    queueLength: queueLength,
    repeatMode: repeat,
    shuffleEnabled: shuffle,
    hasNext: true,
    hasPrevious: true,
  );
}

void main() {
  test('musicQueuePositionLabel formats track position', () {
    final snap = _sampleSnapshot();
    expect(musicQueuePositionLabel(snap), '3 of 8');
  });

  testWidgets('transport bar shows repeat-one icon when repeat mode is one',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MusicPlayerTransportBar(
            snapshot: _sampleSnapshot(repeat: MusicRepeatMode.one),
            onToggleShuffle: () {},
            onPrevious: () {},
            onTogglePlayPause: () {},
            onNext: () {},
            onCycleRepeat: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.repeat_one_on), findsOneWidget);
  });

  testWidgets('transport bar shows shuffle-on icon when shuffle enabled',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MusicPlayerTransportBar(
            snapshot: _sampleSnapshot(shuffle: true),
            onToggleShuffle: () {},
            onPrevious: () {},
            onTogglePlayPause: () {},
            onNext: () {},
            onCycleRepeat: () {},
          ),
        ),
      ),
    );

    expect(find.byIcon(Icons.shuffle_on), findsOneWidget);
  });

  testWidgets('seek bar renders elapsed and remaining labels', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MusicPlayerSeekBar(
            snapshot: _sampleSnapshot(),
            onSeekFraction: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('1:14'), findsOneWidget);
    expect(find.text('-2:10'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
  });
}
