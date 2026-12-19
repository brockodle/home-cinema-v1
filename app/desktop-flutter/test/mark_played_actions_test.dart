import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/catalog/mark_played_actions.dart';

void main() {
  test('markPlayedTargetsFromEpisodes dedupes paths', () {
    final targets = markPlayedTargetsFromEpisodes([
      {'root': 1, 'path': 'TV/Show/S01E01.mkv', 'durationSec': 1800},
      {'root': 1, 'path': 'TV/Show/S01E01.mkv'},
    ]);
    expect(targets, hasLength(1));
    expect(targets.first.durationSec, 1800);
  });

  test('markPlayedTargetsFromMovieRow includes variants', () {
    final targets = markPlayedTargetsFromMovieRow({
      'root': 2,
      'path': 'Movies/Foo/Foo.mkv',
      '_movieVariants': [
        {'path': 'Movies/Foo/Foo.2160p.mkv', 'durationSec': 7200},
      ],
    });
    expect(targets, hasLength(2));
  });
}
