import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_tv/catalog/playback_remux.dart';

void main() {
  test('playback remux helper', () {
    expect(playbackPrefersRemux('a.mkv'), isTrue);
  });
}
