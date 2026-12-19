import 'package:flutter_test/flutter_test.dart';

import 'package:homecinema_desktop/library/direct_play_url.dart';
import 'package:homecinema_desktop/library/library_root.dart';
import 'package:homecinema_desktop/library/ssh_direct_play_url.dart';

void main() {
  test('parseLegacySmbLibraryUrl splits share and base path', () {
    final r = parseLegacySmbLibraryUrl('smb://nas.example/usbshare2/Movies');
    expect(r.host, 'nas.example');
    expect(r.share, 'usbshare2');
    expect(r.basePath, '/Movies');
  });

  test('targetToDirectPlayUrl encodes spaces in segments', () {
    final url = targetToDirectPlayUrl(const DirectPlayTarget(
      host: 'nas.local',
      share: 'Video',
      path: '/Movies/My Film (2020).mkv',
    ));
    expect(url, 'smb://nas.local/Video/Movies/My Film (2020).mkv');
  });

  test('directPlayUrlFromRoots builds MRL from cached root + catalog path', () {
    final roots = [
      LibraryRootEntry(
        id: 0,
        label: 'Movies',
        url: 'smb://nas.example/usbshare2/Movies',
      ),
    ];
    final mrl = directPlayUrlFromRoots(
      roots,
      0,
      'Action/Title (2024)/Title (2024).mkv',
    );
    expect(
      mrl,
      'smb://nas.example/usbshare2/Movies/Action/Title (2024)/Title (2024).mkv',
    );
  });

  test('sshDirectPlayUrlFromRootEntry builds ssh MRL from localBasePath', () {
    final roots = [
      LibraryRootEntry(
        id: 6,
        label: 'TV',
        url: 'file:///mnt/media/tv/vol2/TV Shows',
        backend: 'local',
        localBasePath: '/mnt/media/tv/vol2/TV Shows',
      ),
    ];
    final mrl = sshDirectPlayUrlFromRootEntry(
      roots.first,
      'Futurama/Season 6/S06E06.mkv',
      sshHost: 'nas.example',
    );
    expect(
      mrl,
      'ssh://nas.example/mnt/media/tv/vol2/TV Shows/Futurama/Season 6/S06E06.mkv',
    );
  });

  test('directPlayUrlToVlcMrl converts ssh to sftp with user', () {
    expect(
      directPlayUrlToVlcMrl(
        'ssh://nas.example/mnt/Movies/Film.mkv',
        sshUser: 'operator',
      ),
      'sftp://USER@nas.example/mnt/Movies/Film.mkv',
    );
  });

  test('directPlayUrlToVlcMrl keeps literal spaces in TV show paths', () {
    expect(
      directPlayUrlToVlcMrl(
        'ssh://nas.example/mnt/media/tv/vol2/TV Shows/Futurama/Season 6/S06E06.mkv',
        sshUser: 'operator',
        sshPassword: 'Ultralisk2490@',
      ),
      'sftp://operator:Ultralisk2490%40@nas.example/mnt/media/tv/vol2/TV Shows/Futurama/Season 6/S06E06.mkv',
    );
    expect(
      directPlayUrlToVlcMrl('sftp://USER@nas.example/mnt/TV%20Shows/x.mkv'),
      'sftp://USER@nas.example/mnt/TV Shows/x.mkv',
    );
    expect(
      directPlayUrlToVlcMrl(
        'sftp://USER@nas.example/mnt/media/tv/vol2/TV Shows/Futurama/Season 6/S06E06.mkv',
        sshPassword: 'Ultralisk2490@',
      ),
      'sftp://operator:Ultralisk2490%40@nas.example/mnt/media/tv/vol2/TV Shows/Futurama/Season 6/S06E06.mkv',
    );
  });

  test('clientUsableDirectPlayUrl rejects file URL when API host is remote', () {
    expect(
      clientUsableDirectPlayUrl('file:///mnt/nas/Movies/Film.mkv'),
      isNull,
    );
  });

  test('effectiveBasePath overrides configured url folder names', () {
    final roots = [
      LibraryRootEntry(
        id: 1,
        label: 'TV',
        url: 'smb://nas.example/share/tv',
        effectiveBasePath: '/TV Shows',
      ),
    ];
    final mrl = directPlayUrlFromRoots(roots, 1, 'Show/Season 01/E01.mkv');
    expect(
      mrl,
      'smb://nas.example/share/TV Shows/Show/Season 01/E01.mkv',
    );
  });
}
