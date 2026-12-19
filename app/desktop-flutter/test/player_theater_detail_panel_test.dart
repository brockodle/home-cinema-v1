import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/playback/playback_chapter.dart';
import 'package:homecinema_desktop/widgets/cast_headshot_row.dart';
import 'package:homecinema_desktop/widgets/metadata_chip_row.dart';
import 'package:homecinema_desktop/widgets/player_chapters_strip.dart';
import 'package:homecinema_desktop/widgets/player_theater_detail_panel.dart';

void main() {
  final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');

  testWidgets('TV panel shows cast row and fact chips', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlayerTheaterDetailPanel(
              client: client,
              fallbackPathLabel: 'show/S06E08.mkv',
              meta: {
                'kind': 'tv',
                'title': 'Futurama',
                'episodeTitle': 'That Darn Katz!',
                'seasonNumber': 6,
                'episodeNumber': 8,
                'episodeOverview': 'Earth is invaded by cats.',
                'genreNames': ['Animation', 'Comedy'],
                'voteAverage': 7.8,
                'voteCount': 1200,
                'episodeAirDate': '2010-08-05',
                'topCast': [
                  {'name': 'Billy West', 'role': 'Fry'},
                  {'name': 'Katey Sagal', 'role': 'Leela'},
                ],
              },
            ),
          ),
        ),
      ),
    );

    expect(find.text('That Darn Katz!'), findsOneWidget);
    expect(find.text('Futurama'), findsOneWidget);
    expect(find.text('Earth is invaded by cats.'), findsOneWidget);
    expect(find.byType(MetadataChipRow), findsWidgets);
    expect(find.byType(CastHeadshotRow), findsOneWidget);
    expect(find.text('Billy West'), findsOneWidget);
  });

  testWidgets('movie panel shows title year and cast', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerTheaterDetailPanel(
            client: client,
            fallbackPathLabel: 'Movies/Film.mkv',
            stackBreakpoint: 400,
            meta: {
              'kind': 'movie',
              'title': 'Example Film',
              'year': 1999,
              'overview': 'A test movie.',
              'releaseDate': '1999-03-26',
              'topCast': [
                {'name': 'Actor One', 'role': 'Hero'},
              ],
            },
          ),
        ),
      ),
    );

    expect(find.text('Example Film'), findsOneWidget);
    expect(find.text('1999'), findsOneWidget);
    expect(find.text('Actor One'), findsOneWidget);
  });

  testWidgets('bounded height fills pane and shows chapters strip', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 480,
            width: 1100,
            child: PlayerTheaterDetailPanel(
              client: client,
              fallbackPathLabel: 'show/S01E01.mkv',
              libraryRootId: 6,
              relativePath: 'show/S01E01.mkv',
              chapters: const [
                PlaybackChapter(startSec: 0, endSec: 60, title: 'Teaser'),
                PlaybackChapter(startSec: 60, endSec: 120, title: 'Act 1'),
              ],
              onChapterSelected: (_) {},
              meta: {
                'kind': 'tv',
                'title': 'Show',
                'episodeTitle': 'Pilot',
                'seasonNumber': 1,
                'episodeNumber': 1,
                'episodeOverview': 'An episode.',
              },
            ),
          ),
        ),
      ),
    );

    expect(find.byType(PlayerChaptersStrip), findsOneWidget);
    expect(find.text('Teaser'), findsOneWidget);
    final box = tester.renderObject<RenderBox>(
      find.byType(PlayerTheaterDetailPanel),
    );
    expect(box.size.height, closeTo(480, 0.5));
  });
}
