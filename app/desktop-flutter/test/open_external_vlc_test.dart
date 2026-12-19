import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homecinema_desktop/playback/open_external_vlc.dart';

void main() {
  test('standaloneVlcArgvForMedia enables VAAPI on Linux', () {
    final argv = standaloneVlcArgvForMedia('ssh://host/mnt/a.mkv');
    expect(argv, contains('--no-one-instance'));
    if (Platform.isLinux) {
      expect(argv, contains('--avcodec-hw=vaapi'));
    }
    expect(argv.last, 'ssh://host/mnt/a.mkv');
  });

  test('standaloneVlcArgvForMedia includes --sub-file when sideload set', () {
    final argv = standaloneVlcArgvForMedia(
      'http://127.0.0.1/file.mkv',
      subtitleFilePath: '/tmp/captions.srt',
    );
    expect(argv, contains('--sub-file=/tmp/captions.srt'));
    expect(argv.last, 'http://127.0.0.1/file.mkv');
  });
}
