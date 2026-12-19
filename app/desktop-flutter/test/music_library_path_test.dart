import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/music_library_path.dart';

void main() {
  group('musicArtistKeyFromItem', () {
    test('uses folder artist from Music/Artist/Album layout', () {
      final key = musicArtistKeyFromItem({
        'category': 'music',
        'path': 'Music/Adam Skorupa/Witcher 3 OST/01 - Song.flac',
        'fileName': '01 - Song.flac',
        'pathArtist': 'Adam Skorupa (lyrics by Andrzej Sapkowski)',
        'artist': 'Adam Skorupa (lyrics by Andrzej Sapkowski)',
      });
      expect(key, 'Adam Skorupa');
    });

    test('uses first folder under Music for deep paths (not inner feat folders)', () {
      final key = musicArtistKeyFromItem({
        'category': 'music',
        'path':
            'Music/Bong-Ra/Compilations/Bong-Ra feat Crispin/01 - Track.mp3',
        'fileName': '01 - Track.mp3',
        'pathArtist': 'Bong-Ra feat Crispin',
        'artist': 'Bong-Ra feat Crispin',
      });
      expect(key, 'Bong-Ra');
    });

    test('ignores stored pathArtist when folder layout is missing', () {
      final key = musicArtistKeyFromItem({
        'category': 'music',
        'path': 'orphan-track.flac',
        'fileName': 'orphan-track.flac',
        'pathArtist': 'Tag Artist',
      });
      expect(key, 'Unknown artist');
    });

    test('honors thin artist index stub path', () {
      final key = musicArtistKeyFromItem({
        'category': 'music',
        'path': '__artist__/Radiohead',
        'pathArtist': 'Radiohead',
        'artist': 'Radiohead',
      });
      expect(key, 'Radiohead');
      expect(
        musicIsThinArtistIndexStub({
          'path': '__artist__/Radiohead',
        }),
        isTrue,
      );
    });

    test('merges top-level feat folders into primary artist', () {
      final flyingLotus = musicArtistKeyFromItem({
        'category': 'music',
        'path': 'Music/Flying Lotus/Cosmogramma/01.flac',
        'fileName': '01.flac',
      });
      final flyingLotusFeat = musicArtistKeyFromItem({
        'category': 'music',
        'path':
            'Music/Flying Lotus feat Captain Murphy/Until the Quiet Comes/01.flac',
        'fileName': '01.flac',
      });
      expect(flyingLotus, 'Flying Lotus');
      expect(flyingLotusFeat, 'Flying Lotus');
    });
  });

  group('musicArtistGroupingKey', () {
    test('strips feat suffix from folder artist name', () {
      expect(
        musicArtistGroupingKey('Flying Lotus feat Captain Murphy'),
        'Flying Lotus',
      );
      expect(musicArtistGroupingKey('Artist ft. Guest'), 'Artist');
      expect(musicArtistGroupingKey('Artist featuring Guest'), 'Artist');
    });
  });

  group('musicArtistPortraitLocalKeyForTrackGroup', () {
    test('returns first non-empty artistPortraitLocalKey', () {
      final key = musicArtistPortraitLocalKeyForTrackGroup([
        {'artistPortraitLocalKey': ''},
        {'artistPortraitLocalKey': 'abc123.jpg'},
        {'artistPortraitLocalKey': 'other.jpg'},
      ]);
      expect(key, 'abc123.jpg');
    });

    test('returns empty when no portrait stamped', () {
      expect(
        musicArtistPortraitLocalKeyForTrackGroup([
          {'posterLocalKey': 'album.jpg'},
        ]),
        '',
      );
    });
  });

  group('repairMusicCatalogItem', () {
    test('repairs tag-derived pathArtist to folder artist', () {
      final repaired = repairMusicCatalogItem({
        'category': 'music',
        'path': 'Music/Adam Skorupa/Witcher 3 OST/track.flac',
        'fileName': 'track.flac',
        'pathArtist': 'Adam Skorupa (lyrics by Andrzej Sapkowski)',
        'artist': 'Adam Skorupa (lyrics by Andrzej Sapkowski)',
      });
      expect(repaired['pathArtist'], 'Adam Skorupa');
      expect(repaired['artist'], 'Adam Skorupa');
      expect(repaired['pathAlbum'], 'Witcher 3 OST');
    });
  });

  group('musicArtistPortraitKeyFromArtistMeta', () {
    test('reads posterLocalKey from artist-meta JSON', () {
      final key = musicArtistPortraitKeyFromArtistMeta({
        'ok': true,
        'meta': {'posterLocalKey': 'fanart.jpg'},
      });
      expect(key, 'fanart.jpg');
    });
  });

  group('musicArtistFolderScopeFromTracks', () {
    test('derives artist folder prefix from track path', () {
      final scope = musicArtistFolderScopeFromTracks([
        {
          'root': 10,
          'path': 'Music(FLAC)/Beatles/Abbey Road/01.flac',
        },
      ]);
      expect(scope?.root, 10);
      expect(scope?.prefix, 'Music(FLAC)/Beatles');
    });

    test('uses deepest music silo for nested Music/Music(FLAC) layout', () {
      final scope = musicArtistFolderScopeFromTracks([
        {
          'root': 10,
          'path':
              'Music/Music(FLAC)/Flying Lotus/Cosmogramma/01.flac',
        },
      ]);
      expect(scope?.prefix, 'Music/Music(FLAC)/Flying Lotus');
    });

    test('artist-only prefix when root is the music silo folder', () {
      final scope = musicArtistFolderScopeFromTracks([
        {
          'root': 10,
          'path': 'Aaron Spectre/Jungle Boots/track.flac',
        },
      ]);
      expect(scope?.prefix, 'Aaron Spectre');
    });
  });
}
