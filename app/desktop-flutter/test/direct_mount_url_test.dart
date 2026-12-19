import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/library/direct_mount_url.dart';
import 'package:homecinema_desktop/library/library_root.dart';

void main() {
  test('localMountPathToFileUrl builds file URI', () {
    expect(
      localMountPathToFileUrl('/mnt/movies/Film.mkv'),
      'file:///mnt/movies/Film.mkv',
    );
  });

  test('mapRemoteAbsoluteToLocalMountPath accepts existing local path', () {
    final tmp = Directory.systemTemp.createTempSync('hc_mount_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final file = File('${tmp.path}/clip.mkv')..writeAsStringSync('x');
    expect(mapRemoteAbsoluteToLocalMountPath(file.path), file.path);
    expect(mapRemoteAbsoluteToLocalMountPath('${tmp.path}/missing.mkv'), isNull);
  });

  test('directMountFileUrlFromRootEntry joins base + rel when file exists', () {
    final tmp = Directory.systemTemp.createTempSync('hc_mount_root_');
    addTearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final showDir = Directory('${tmp.path}/Show/Season 1')
      ..createSync(recursive: true);
    final ep = File('${showDir.path}/S01E01.mkv')..writeAsStringSync('x');
    final entry = LibraryRootEntry(
      id: 3,
      label: 'TV',
      url: 'file://${tmp.path}',
      backend: 'local',
      localBasePath: tmp.path,
    );
    expect(
      directMountFileUrlFromRootEntry(entry, 'Show/Season 1/S01E01.mkv'),
      Uri.file(ep.path).toString(),
    );
    expect(
      directMountFileUrlFromRootEntry(entry, 'Show/Season 1/missing.mkv'),
      isNull,
    );
  });
}
