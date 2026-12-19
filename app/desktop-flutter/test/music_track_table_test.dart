import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/widgets/music_track_table.dart';

void main() {
  testWidgets('errored row shows remove button and disables play', (tester) async {
    var tapped = false;
  var removed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MusicTrackTableRow(
            track: {'title': 'Bad Track', 'path': 'a/b.mp3'},
            isErrored: true,
            onTap: () => tapped = true,
            onRemoveErrored: () => removed = true,
          ),
        ),
      ),
    );

    expect(find.byTooltip('Remove from library'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove from library'));
    expect(removed, isTrue);
    expect(tapped, isFalse);
  });
}
