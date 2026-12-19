import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/music_alphabet_filter.dart';

void main() {
  group('musicAlphabetBucket', () {
    test('letters bucket A-Z', () {
      expect(musicAlphabetBucket('Beatles'), 'B');
      expect(musicAlphabetBucket('beatles'), 'B');
    });

    test('strips leading The for organization', () {
      expect(musicAlphabetBucket('The Beatles'), 'B');
      expect(musicAlphabetBucket('the beatles'), 'B');
    });

    test('non-alpha buckets to #', () {
      expect(musicAlphabetBucket('2Pac'), '#');
      expect(musicAlphabetBucket('!Special'), '#');
    });
  });

  group('musicLetterMatchesName', () {
    test('null filter matches all', () {
      expect(musicLetterMatchesName('Anything', null), isTrue);
    });

    test('# filter matches digits and symbols', () {
      expect(musicLetterMatchesName('2Pac', '#'), isTrue);
      expect(musicLetterMatchesName('Beatles', '#'), isFalse);
    });

    test('letter filter matches first character', () {
      expect(musicLetterMatchesName('Beatles', 'B'), isTrue);
      expect(musicLetterMatchesName('The Beatles', 'B'), isTrue);
      expect(musicLetterMatchesName('The Beatles', 'T'), isFalse);
      expect(musicLetterMatchesName('Beatles', 'A'), isFalse);
    });
  });

  group('musicTrackMatchesExtensionFilter', () {
    test('matches extension when filter set', () {
      final track = {'fileExtension': 'flac'};
      expect(musicTrackMatchesExtensionFilter(track, 'flac'), isTrue);
      expect(musicTrackMatchesExtensionFilter(track, 'mp3'), isFalse);
      expect(musicTrackMatchesExtensionFilter(track, null), isTrue);
    });

    test('falls back to path suffix when fileExtension missing', () {
      final track = {'path': 'Music/Artist/Album/track.flac'};
      expect(musicTrackMatchesExtensionFilter(track, 'flac'), isTrue);
      expect(musicTrackMatchesExtensionFilter(track, 'mp3'), isFalse);
    });
  });
}
