import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/cast/cast_playback_state.dart';

void main() {
  test('mergeSession tracks sessionId queue and duration', () {
    const initial = CastPlaybackState(
      deviceName: 'Power Crystal',
      title: 'Ep 1',
      root: 3,
      relativePath: 'TV/S01E01.mkv',
      sessionId: 'cast_a',
      fileDurationSec: 1200,
      positionSec: 100,
    );
    final merged = initial.mergeSession({
      'sessionId': 'cast_b',
      'path': 'TV/S01E02.mkv',
      'title': 'Ep 2',
      'state': 'playing',
      'positionSec': 12.5,
      'fileDurationSec': 1100,
      'queue': [
        {'root': 3, 'path': 'TV/S01E03.mkv', 'title': 'Show'},
      ],
    });
    expect(merged.sessionId, 'cast_b');
    expect(merged.relativePath, 'TV/S01E02.mkv');
    expect(merged.title, 'Ep 2');
    expect(merged.positionSec, 12.5);
    expect(merged.fileDurationSec, 1100);
    expect(merged.queue.length, 1);
    expect(merged.queue.first.path, 'TV/S01E03.mkv');
    expect(merged.progressFraction, closeTo(12.5 / 1100, 0.001));
  });

  test('formattedPosition renders mm:ss', () {
    const state = CastPlaybackState(
      title: 'Test',
      root: 0,
      relativePath: 'x.mkv',
      positionSec: 754,
      fileDurationSec: 3600,
    );
    expect(state.formattedPosition, '12:34');
    expect(state.formattedDuration, '1:00:00');
  });
}
