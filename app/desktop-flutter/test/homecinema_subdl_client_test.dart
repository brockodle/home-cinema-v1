import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/api/homecinema_client.dart';

void main() {
  test('SubdlSubtitleDownloadResult holds body and episodesCached', () {
    const result = SubdlSubtitleDownloadResult(
      body: '1\n00:00:01,000 --> 00:00:02,000\nhello',
      episodesCached: 12,
    );
    expect(result.body, contains('hello'));
    expect(result.episodesCached, 12);
  });
}
