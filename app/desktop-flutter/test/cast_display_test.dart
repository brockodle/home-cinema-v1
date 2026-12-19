import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/cast_display.dart';

void main() {
  test('parseTopCast includes profile fields and character alias', () {
    final cast = parseTopCast([
      {
        'name': 'Billy West',
        'character': 'Fry',
        'profileUrl': 'https://example.com/p.jpg',
        'profileLocalKey': 'cast/abc',
      },
    ]);
    expect(cast.length, 1);
    expect(cast[0]!['name'], 'Billy West');
    expect(cast[0]!['role'], 'Fry');
    expect(cast[0]!['profileUrl'], 'https://example.com/p.jpg');
    expect(cast[0]!['profileLocalKey'], 'cast/abc');
  });

  test('genreNamesList reads genreNames and comma genres', () {
    expect(
      genreNamesList({'genreNames': ['Animation', 'Comedy']}),
      ['Animation', 'Comedy'],
    );
    expect(
      genreNamesList({'genres': 'Animation, Comedy'}),
      ['Animation', 'Comedy'],
    );
  });

  test('tvSeasonEpisodeNumbers falls back to path', () {
    final (s, e) = tvSeasonEpisodeNumbers(
      {'kind': 'tv'},
      relativePath: 'Futurama/Season 6/S06E08.mkv',
    );
    expect(s, 6);
    expect(e, 8);
  });

  test('formatRuntimeLabel prefers durationSec', () {
    expect(formatRuntimeLabel({'durationSec': 3720}), '1h 2m');
    expect(formatRuntimeLabel({'runtime': 22}), '22m');
  });
}
