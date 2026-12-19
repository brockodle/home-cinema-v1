import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/playback_chapter.dart';

void main() {
  test('PlaybackChapter.parseList sorts and skips invalid rows', () {
    final chapters = PlaybackChapter.parseList([
      {'startSec': 120, 'endSec': 180, 'title': 'B'},
      {'startSec': 10, 'endSec': 60, 'title': 'A'},
      {'startSec': 5, 'endSec': 1, 'title': 'bad'},
      'noise',
    ]);
    expect(chapters.length, 2);
    expect(chapters[0].title, 'A');
    expect(chapters[0].startSec, 10);
    expect(chapters[1].title, 'B');
  });

  test('PlaybackChapter.fromBundle reads top-level and meta chapters', () {
    final top = PlaybackChapter.fromBundle({
      'chapters': [
        {'startSec': 0, 'endSec': 30, 'title': 'Intro'},
      ],
    });
    expect(top.single.title, 'Intro');

    final meta = PlaybackChapter.fromBundle({
      'meta': {
        'chapters': [
          {'startSec': 100, 'endSec': 200, 'title': 'Act 1'},
        ],
      },
    });
    expect(meta.single.title, 'Act 1');
  });

  test('displayTitle falls back to Chapter N', () {
    const ch = PlaybackChapter(startSec: 0, endSec: 10);
    expect(ch.displayTitle(index1Based: 3), 'Chapter 3');
  });
}
