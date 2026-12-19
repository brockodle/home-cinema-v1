import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/library_player_handoff.dart';

void main() {
  test('metaFromCatalogRow copies catalog fields', () {
    final meta = metaFromCatalogRow(
      {
        'title': 'TNG',
        'episodeTitle': 'Encounter at Farpoint',
        'seasonNumber': 1,
        'episodeNumber': 1,
        'posterUrl': 'http://example/p.jpg',
      },
      'Star Trek/Season 1/S01E01.mkv',
      2,
    );
    expect(meta['title'], 'TNG');
    expect(meta['episodeTitle'], 'Encounter at Farpoint');
    expect(meta['root'], 2);
    expect(meta['path'], 'Star Trek/Season 1/S01E01.mkv');
  });

  test('metaFromCatalogRow fallback for missing row', () {
    final meta = metaFromCatalogRow(
      null,
      'Show/Season 1/S01E02.mkv',
      0,
    );
    expect(meta['kind'], 'tv');
    expect(meta['fileName'], 'S01E02.mkv');
  });

  test('episodeIdentityKey prefers path', () {
    expect(
      episodeIdentityKey({'path': 'a/b/S01E01.mkv'}, 'ignored'),
      'a/b/S01E01.mkv',
    );
  });
}
