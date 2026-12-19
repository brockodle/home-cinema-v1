import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/music_album_display.dart';

void main() {
  group('musicAlbumDisplayYear', () {
    test('reads integer year', () {
      expect(
        musicAlbumDisplayYear([
          {'year': 2016},
        ]),
        '2016',
      );
    });

    test('reads year from musicReleaseDate', () {
      expect(
        musicAlbumDisplayYear([
          {'musicReleaseDate': '1999-03-26'},
        ]),
        '1999',
      );
    });

    test('returns null when no year', () {
      expect(musicAlbumDisplayYear([{}]), isNull);
    });

    test('reads year from pathAlbum folder name', () {
      expect(
        musicAlbumDisplayYear([
          {
            'pathAlbum': '2016 - Blonde',
            'path': 'Music/Artist/2016 - Blonde/track.mp3',
          },
        ]),
        '2016',
      );
    });

    test('reads year from album path segment', () {
      expect(
        musicAlbumDisplayYear([
          {
            'path': r'Music\Artist\(1999) OK Computer\01.mp3',
          },
        ]),
        '1999',
      );
    });
  });

  group('musicAlbumOverview', () {
    test('picks longest overview', () {
      expect(
        musicAlbumOverview([
          {'overview': 'Short'},
          {
            'overview':
                'A longer album annotation that should be selected for display.',
          },
        ]),
        'A longer album annotation that should be selected for display.',
      );
    });

    test('returns null when no qualifying overview', () {
      expect(
        musicAlbumOverview([
          {'overview': 'too short'},
        ]),
        isNull,
      );
    });
  });
}
