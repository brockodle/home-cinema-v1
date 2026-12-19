import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_tv/playback/playback_progress.dart';

void main() {
  test('does not mark completed at start', () {
    expect(
      playbackShouldMarkCompleted(positionSec: 0, durationSec: 3600),
      isFalse,
    );
    expect(
      playbackShouldMarkCompleted(positionSec: 30, durationSec: 3600),
      isFalse,
    );
  });

  test('marks completed past 92 percent', () {
    expect(
      playbackShouldMarkCompleted(positionSec: 3315, durationSec: 3600),
      isTrue,
    );
  });

  test('resume skips completed and near-end rows', () {
    expect(
      playbackResumeSecFromEntry({
        'positionSec': 100,
        'durationSec': 3600,
        'completed': false,
      }),
      100,
    );
    expect(
      playbackResumeSecFromEntry({
        'positionSec': 3500,
        'durationSec': 3600,
        'completed': false,
      }),
      isNull,
    );
    expect(
      playbackResumeSecFromEntry({
        'positionSec': 100,
        'completed': true,
      }),
      isNull,
    );
  });
}
