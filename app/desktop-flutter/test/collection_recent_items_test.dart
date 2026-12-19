import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/widgets/home/collection_recent_items.dart';

void main() {
  test('recentPosterItemsForCategory sorts by ingestedAt descending', () {
    final items = [
      {
        'category': 'movie',
        'path': 'Movies/A.mkv',
        'posterLocalKey': 'abc.jpg',
        'ingestedAt': '2026-01-01T00:00:00.000Z',
      },
      {
        'category': 'movie',
        'path': 'Movies/B.mkv',
        'posterUrl': 'https://example.com/p.jpg',
        'ingestedAt': '2026-06-01T00:00:00.000Z',
      },
      {
        'category': 'movie',
        'path': 'Movies/C.mkv',
        'posterLocalKey': 'def.jpg',
      },
      {
        'category': 'tv',
        'path': 'TV/Show/S01E01.mkv',
        'posterLocalKey': 'tv.jpg',
        'ingestedAt': '2026-03-01T00:00:00.000Z',
      },
    ];

    final recent = recentPosterItemsForCategory(items, 'movie');
    expect(recent.length, 3);
    expect(recent.first['path'], 'Movies/B.mkv');
    expect(recent[1]['path'], 'Movies/A.mkv');
    expect(recent.last['path'], 'Movies/C.mkv');
  });

  test('recentTvShowCollageItems returns one poster per show', () {
    final items = [
      {
        'category': 'tv',
        'tvShowTitle': 'Alpha',
        'path': 'TV Shows/Alpha/Season 1/S01E01.mkv',
        'posterLocalKey': 'a1.jpg',
        'ingestedAt': '2026-01-01T00:00:00.000Z',
      },
      {
        'category': 'tv',
        'tvShowTitle': 'Alpha',
        'path': 'TV Shows/Alpha/Season 1/S01E02.mkv',
        'posterLocalKey': 'a2.jpg',
        'ingestedAt': '2026-06-01T00:00:00.000Z',
      },
      {
        'category': 'tv',
        'tvShowTitle': 'Beta',
        'path': 'TV Shows/Beta/Season 1/S01E01.mkv',
        'posterLocalKey': 'b1.jpg',
        'ingestedAt': '2026-03-01T00:00:00.000Z',
      },
    ];

    final recent = recentTvShowCollageItems(items, limit: 4);
    expect(recent.length, 2);
    expect(recent.first['tvShowTitle'], 'Alpha');
    expect(recent.last['tvShowTitle'], 'Beta');
  });

  test('recentMusicAlbumCollageItems returns one cover per album', () {
    final items = [
      {
        'category': 'music',
        'path': 'Music/Artist A/Album One/01.mp3',
        'posterLocalKey': 'a1.jpg',
        'ingestedAt': '2026-01-01T00:00:00.000Z',
      },
      {
        'category': 'music',
        'path': 'Music/Artist A/Album One/02.mp3',
        'posterLocalKey': 'a1.jpg',
        'ingestedAt': '2026-02-01T00:00:00.000Z',
      },
      {
        'category': 'music',
        'path': 'Music/Artist B/Album Two/01.mp3',
        'posterLocalKey': 'b2.jpg',
        'ingestedAt': '2026-06-01T00:00:00.000Z',
      },
    ];

    final recent = recentMusicAlbumCollageItems(items, limit: 4);
    expect(recent.length, 2);
    expect(recent.first['path'], contains('Album Two'));
    expect(recent.last['path'], contains('Album One'));
  });

  test('recentMusicArtistCollageItems groups by folder artist', () {
    final items = [
      {
        'category': 'music',
        'path': 'Music/Artist A/Album/01.mp3',
        'posterLocalKey': 'track1.jpg',
        'artistPortraitLocalKey': 'artist-a.jpg',
        'ingestedAt': '2026-01-01T00:00:00.000Z',
      },
      {
        'category': 'music',
        'path': 'Music/Artist A/Album/02.mp3',
        'posterLocalKey': 'track2.jpg',
        'artistPortraitLocalKey': 'artist-a.jpg',
        'ingestedAt': '2026-02-01T00:00:00.000Z',
      },
      {
        'category': 'music',
        'path': 'Music/Artist B/Album/01.mp3',
        'musicArtistMbid': 'mbid-b',
        'ingestedAt': '2026-06-01T00:00:00.000Z',
      },
    ];

    final recent = recentMusicArtistCollageItems(items, limit: 4);
    expect(recent.length, 2);
    expect(recent.first['_collageMusicArtist'], isTrue);
    expect(recent.first['path'], contains('Artist B'));
    expect(
      (recent.last['_collageTracks'] as List).length,
      2,
    );
  });

  test('recentPosterItemsForCategory limits to four poster rows', () {
    final items = List.generate(
      6,
      (i) => {
        'category': 'music_video',
        'path': 'MV/Clip$i.mp4',
        'posterLocalKey': 'p$i.jpg',
        'ingestedAt':
            '2026-01-${(i + 1).toString().padLeft(2, '0')}T00:00:00.000Z',
      },
    );

    final recent = recentPosterItemsForCategory(items, 'music_video', limit: 4);
    expect(recent.length, 4);
    expect(recent.first['path'], 'MV/Clip5.mp4');
  });
}
