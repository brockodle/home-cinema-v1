import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';
import 'package:homecinema_desktop/catalog/metadata_translate_actions.dart';
import 'package:homecinema_desktop/catalog/translate_scope_menu.dart';
import 'package:homecinema_desktop/widgets/player_theater_detail_panel.dart';

void main() {
  final client = HomeCinemaClient(base: 'http://127.0.0.1:8787');

  test('catalogItemSupportsEnglishTranslation excludes music', () {
    expect(
      catalogItemSupportsEnglishTranslation({'kind': 'music'}),
      isFalse,
    );
    expect(
      catalogItemSupportsEnglishTranslation({'kind': 'music_video'}),
      isFalse,
    );
    expect(
      catalogItemSupportsEnglishTranslation({'kind': 'movie'}),
      isFalse,
    );
    expect(
      catalogItemSupportsEnglishTranslation({
        'kind': 'movie',
        'overview': '日本語の概要',
      }),
      isTrue,
    );
    expect(
      catalogItemSupportsEnglishTranslation({'category': 'tv'}),
      isFalse,
    );
    expect(
      catalogItemSupportsEnglishTranslation({
        'source': 'tvdb',
        'tvShowTitle': 'Show',
        'seasonNumber': 1,
        'episodeNumber': 2,
        'episodeOverview': '日本語のあらすじ',
      }),
      isTrue,
    );
    expect(
      catalogItemSupportsEnglishTranslation({
        'kind': 'movie',
        'title': 'ドラゴンボール',
        'overview': 'English summary.',
      }),
      isTrue,
    );
    expect(
      catalogItemSupportsEnglishTranslation({
        'kind': 'movie',
        'title': 'Dragon Ball',
        'overview': '日本語の概要',
      }),
      isTrue,
    );
    expect(
      catalogItemSupportsEnglishTranslation({
        'source': 'tvdb',
        'tvShowTitle': 'Star Trek: The Next Generation',
        'title': 'Star Trek: The Next Generation',
        'seasonNumber': 1,
        'episodeNumber': 1,
        'episodeTitle': 'Encounter at Farpoint',
        'original_language': 'ja',
      }),
      isFalse,
    );
    expect(
      catalogItemSupportsEnglishTranslation({
        'source': 'tvdb',
        'tvShowTitle': 'Star Trek: The Next Generation',
        'seasonNumber': 1,
        'episodeNumber': 1,
        'episodeTitle': 'Encounter at Farpoint',
        'overview': '日本語のシリーズ概要',
      }),
      isTrue,
    );
    expect(
      catalogTvShowSupportsEnglishTranslation(
        {
          'tvShowTitle': 'Star Trek',
          'overview': '日本語のシリーズ概要',
        },
        const [],
      ),
      isTrue,
    );
    expect(
      catalogTvShowSupportsEnglishTranslation(
        {
          'tvShowTitle': 'Star Trek',
        },
        [
          {
            'episodeOverview': '日本語のあらすじ',
            'seasonNumber': 1,
            'episodeNumber': 1,
          },
        ],
      ),
      isTrue,
    );
  });

  testWidgets('translate button hidden for music metadata in player panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerTheaterDetailPanel(
            client: client,
            fallbackPathLabel: 'Music/track.flac',
            meta: {'kind': 'music', 'title': 'Track'},
            availableTranslateScopes: {MetadataTranslateScope.episode},
            onTranslateScopeSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Translate to English'), findsNothing);
  });

  testWidgets('translate button shown for movie metadata in player panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerTheaterDetailPanel(
            client: client,
            fallbackPathLabel: 'Movies/Film.mkv',
            meta: {
              'kind': 'movie',
              'title': 'Film',
              'overview': '日本語の概要',
            },
            availableTranslateScopes: {MetadataTranslateScope.episode},
            onTranslateScopeSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Translate to English'), findsOneWidget);
  });

  testWidgets('translate button shown for tv episode metadata in player panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerTheaterDetailPanel(
            client: client,
            fallbackPathLabel: 'TV/Show/S01E01.mkv',
            meta: {
              'source': 'tvdb',
              'tvShowTitle': 'Show',
              'seasonNumber': 1,
              'episodeNumber': 1,
              'episodeTitle': 'Pilot',
              'episodeOverview': '日本語のあらすじ',
            },
            availableTranslateScopes: {MetadataTranslateScope.episode},
            onTranslateScopeSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Translate to English'), findsOneWidget);
  });

  testWidgets('translate button shown when scopes unavailable but text is foreign', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerTheaterDetailPanel(
            client: client,
            fallbackPathLabel: 'TV/Show/S01E01.mkv',
            meta: {
              'source': 'tvdb',
              'tvShowTitle': 'Show',
              'seasonNumber': 1,
              'episodeNumber': 1,
              'episodeOverview': '日本語のあらすじ',
            },
            availableTranslateScopes: const {},
            onTranslateScopeSelected: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Translate to English'), findsOneWidget);
  });
}
