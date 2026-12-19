import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/playback_preferences.dart';
import 'package:homecinema_desktop/widgets/playback_options_panel.dart';

void main() {
  testWidgets('PlaybackOptionsPanel shows version row when variants > 1', (
    tester,
  ) async {
    var prefs = const PlaybackPreferences();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlaybackOptionsPanel(
            catalogRelativePath: 'Movies/A.mkv',
            preferences: prefs,
            onPreferencesChanged: (p) => prefs = p,
            variants: [
              {'path': 'Movies/A.mkv', 'fileName': 'A.mkv'},
              {'path': 'Movies/B.mkv', 'fileName': 'B.mkv'},
            ],
            streams: const MediaStreamsSnapshot(
              audio: [
                MediaStreamEntry(index: 1, language: 'eng', codec: 'aac'),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('Version'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);
    expect(find.text('Subtitles'), findsOneWidget);
    expect(find.text('eng · aac'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<int>), findsNWidgets(2));
  });
}
