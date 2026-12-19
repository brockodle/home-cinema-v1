import 'dart:io';

import '../api/homecinema_client.dart';
import '../config.dart';
import 'open_external_vlc.dart';

Future<File> writeHomeCinemaTempPlaylist(String m3uBody) async {
  final name = 'homecinema_${DateTime.now().millisecondsSinceEpoch}.m3u';
  final f = File('${Directory.systemTemp.path}/$name');
  await f.writeAsString(m3uBody, flush: true);
  return f;
}

Future<bool> tryOpenM3uInVlc(File file) async {
  final argv = <String>[];
  if (homecinemaVlcNoOneInstance()) {
    argv.add('--no-one-instance');
  }
  /* Season M3U lines are smb:// — same cred argv as standalone SMB opens. */
  argv.addAll(homecinemaVlcCredentialArgv());
  argv.add(file.path);
  try {
    await Process.start('vlc', argv, mode: ProcessStartMode.detached);
    return true;
  } on ProcessException {
    return false;
  }
}

Future<bool> tryOpenM3uInMpv(File file) async {
  try {
    await Process.start('mpv', [file.path], mode: ProcessStartMode.detached);
    return true;
  } on ProcessException {
    return false;
  }
}

Future<bool> launchTvSeasonPlaylistInVlc(
  HomeCinemaClient client, {
  required int tmdbId,
  required int season,
  int? root,
}) async {
  final body = await client.tvSeasonPlaylistM3u(
    tmdbId: tmdbId,
    season: season,
    root: root,
  );
  final f = await writeHomeCinemaTempPlaylist(body);
  return tryOpenM3uInVlc(f);
}

Future<bool> launchTvSeasonPlaylistInMpv(
  HomeCinemaClient client, {
  required int tmdbId,
  required int season,
  int? root,
}) async {
  final body = await client.tvSeasonPlaylistM3u(
    tmdbId: tmdbId,
    season: season,
    root: root,
  );
  final f = await writeHomeCinemaTempPlaylist(body);
  return tryOpenM3uInMpv(f);
}
