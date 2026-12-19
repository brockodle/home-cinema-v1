import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/input/home_cinema_intents.dart';
import 'package:homecinema_desktop/input/home_cinema_shortcuts.dart';

void main() {
  test('section jump intents map to indices 0-4', () {
    for (var i = 0; i < 5; i++) {
      expect(sectionIndexFromIntent(SectionJumpIntent(i)), i);
    }
    expect(sectionIndexFromIntent(const TabNextIntent()), isNull);
  });

  test('browse shortcuts include tab and grid intents', () {
    final map = homeCinemaBrowseShortcuts();
    expect(
      map[const SingleActivator(LogicalKeyboardKey.arrowUp)],
      isA<GridMoveIntent>(),
    );
    expect(
      map[const SingleActivator(LogicalKeyboardKey.tab, control: true)],
      isA<TabNextIntent>(),
    );
    expect(
      map[const SingleActivator(LogicalKeyboardKey.digit3)],
      const SectionJumpIntent(2),
    );
  });

  test('player shortcuts map space to play pause', () {
    final map = homeCinemaPlayerShortcuts();
    expect(
      map[const SingleActivator(LogicalKeyboardKey.space)],
      isA<PlayerPlayPauseIntent>(),
    );
    expect(
      map[const SingleActivator(LogicalKeyboardKey.arrowLeft)],
      const PlayerSeekIntent(-10),
    );
  });
}
