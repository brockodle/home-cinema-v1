import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/music_queue.dart';

Map<String, dynamic> _track(String path, {int root = 10, int? n}) {
  return {
    'path': path,
    'root': root,
    if (n != null) 'trackNumber': n,
    'title': 'Track $n',
  };
}

void main() {
  group('buildAlbumQueue', () {
    test('preserves order and start index', () {
      final q = buildAlbumQueue(
        tracks: [
          _track('A/1.flac', n: 1),
          _track('A/2.flac', n: 2),
          _track('A/3.flac', n: 3),
        ],
        startIndex: 2,
        albumName: 'Album A',
        artistName: 'Artist',
        fallbackRootId: 10,
      );
      expect(q.length, 3);
      expect(q.currentIndex, 2);
      expect(q.contextLabel, 'Album A');
      expect(q.source, MusicQueueSource.album);
      expect(q.current?.normalizedPath, 'A/3.flac');
    });
  });

  group('nextQueueIndex', () {
    test('off stops at end', () {
      expect(
        nextQueueIndex(currentIndex: 2, length: 3, repeat: MusicRepeatMode.off),
        isNull,
      );
    });

    test('all wraps to start', () {
      expect(
        nextQueueIndex(currentIndex: 2, length: 3, repeat: MusicRepeatMode.all),
        0,
      );
    });

    test('one stays on same index', () {
      expect(
        nextQueueIndex(currentIndex: 2, length: 3, repeat: MusicRepeatMode.one),
        2,
      );
    });
  });

  group('previousQueueIndex', () {
    test('off stops at start', () {
      expect(
        previousQueueIndex(
          currentIndex: 0,
          length: 3,
          repeat: MusicRepeatMode.off,
        ),
        isNull,
      );
    });

    test('all wraps to end', () {
      expect(
        previousQueueIndex(
          currentIndex: 0,
          length: 3,
          repeat: MusicRepeatMode.all,
        ),
        2,
      );
    });
  });

  group('shuffle', () {
    test('restore original order when shuffle disabled', () {
      final q = buildAlbumQueue(
        tracks: [
          _track('A/1.flac', n: 1),
          _track('A/2.flac', n: 2),
          _track('A/3.flac', n: 3),
        ],
        startIndex: 1,
        albumName: 'Alb',
        artistName: 'Art',
        fallbackRootId: 10,
      );
      final shuffled = applyShuffleToQueue(q, shuffleEnabled: true, seed: 42);
      expect(shuffled.entries[0].normalizedPath, isNotEmpty);
      final restored = applyShuffleToQueue(
        shuffled,
        shuffleEnabled: false,
      );
      expect(restored.entries[1].normalizedPath, 'A/2.flac');
      expect(restored.currentIndex, 1);
    });
  });
}
