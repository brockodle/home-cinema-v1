import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/playback/srt_cues.dart';

void main() {
  test('parseSrt handles CRLF and cue order', () {
    const raw =
        '1\r\n00:00:01,000 --> 00:00:02,000\r\nA\r\n\r\n'
        '2\r\n00:00:03,000 --> 00:00:04,000\r\nB\r\n';
    final cues = parseSrt(raw);
    expect(cues.length, 2);
    expect(cues[0].text, 'A');
    expect(cues[1].start, const Duration(seconds: 3));
    expect(cues[1].text, 'B');
  });

  test('cueTextAt binary search', () {
    final cues = parseSrt(
      '1\n00:00:01,000 --> 00:00:03,000\nHello\n\n'
      '2\n00:00:05,000 --> 00:00:06,000\nBye\n',
    );
    expect(cueTextAt(cues, const Duration(milliseconds: 500)), isNull);
    expect(cueTextAt(cues, const Duration(seconds: 2)), 'Hello');
    expect(cueTextAt(cues, const Duration(seconds: 3)), isNull);
    expect(
      cueTextAt(cues, const Duration(seconds: 5, milliseconds: 500)),
      'Bye',
    );
  });
}
