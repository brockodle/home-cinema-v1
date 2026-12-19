import 'dart:async';
import 'dart:io';

import '../api/homecinema_client.dart';
import '../config.dart';
import '../storage/direct_play_resolver.dart';

/// When true (default), VLC is started with `--no-one-instance` so each launch is a
/// separate process we can track for exit. Set `HOMECINEMA_VLC_ONE_INSTANCE=1` to allow
/// VLC’s default single-instance behavior (exit detection may not work).
bool homecinemaVlcNoOneInstance() {
  const fromDefine = String.fromEnvironment(
    'HOMECINEMA_VLC_ONE_INSTANCE',
    defaultValue: '',
  );
  final raw = fromDefine.isNotEmpty
      ? fromDefine.trim()
      : (Platform.environment['HOMECINEMA_VLC_ONE_INSTANCE']?.trim() ?? '');
  if (raw.isEmpty) return true;
  switch (raw.toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
    case 'on':
      return false;
    default:
      return true;
  }
}

/// argv for standalone `vlc`: optional `--no-one-instance`, `--start-time`, network
/// credentials for direct-play MRLs (`ssh://` / legacy `smb://`), then the MRL.
List<String> standaloneVlcArgvForMedia(
  String mediaUrl, {
  double? startTimeSec,
  String? subtitleFilePath,
}) {
  final argv = <String>[];
  if (homecinemaVlcNoOneInstance()) {
    argv.add('--no-one-instance');
  }
  // Real VLC window can use VAAPI; embedded dart_vlc RGBA path cannot.
  if (Platform.isLinux) {
    argv.add('--avcodec-hw=vaapi');
  }
  if (startTimeSec != null && startTimeSec >= 1) {
    argv.add('--start-time=${startTimeSec.toStringAsFixed(3)}');
  }
  final sub = subtitleFilePath?.trim() ?? '';
  if (sub.isNotEmpty) {
    argv.add('--sub-file=$sub');
  }
  final lower = mediaUrl.toLowerCase();
  if (lower.startsWith('ssh://') ||
      lower.startsWith('sftp://')) {
    argv.addAll(homecinemaVlcSftpCredentialArgv());
  } else if (lower.startsWith('smb://')) {
    argv.addAll(homecinemaVlcCredentialArgv());
  }
  argv.add(mediaUrl);
  return argv;
}

Future<bool> _startDetachedVlc(List<String> argv) async {
  if (argv.isEmpty) return false;
  try {
    await Process.start(
      'vlc',
      argv,
      mode: ProcessStartMode.detached,
    );
    return true;
  } on ProcessException {
    return false;
  }
}

/// Starts VLC as a **child** process (not detached) so [Process.exitCode] can be awaited.
/// Closes stdin so VLC does not wait on the terminal.
Future<Process?> startTrackedStandaloneVlc(List<String> argv) async {
  if (argv.isEmpty) return null;
  try {
    final p = await Process.start(
      'vlc',
      argv,
      mode: ProcessStartMode.normal,
    );
    unawaited(p.stdin.close());
    unawaited(p.stdout.drain());
    unawaited(p.stderr.drain());
    return p;
  } on ProcessException {
    return null;
  }
}

/// Opens [mediaUrl] in a standalone VLC process (detached).
///
/// Prefer [tryOpenLibraryFileInStandaloneVlc] for library files so VLC always gets
/// **smb://** (HTTP proxy URLs often fail in VLC). For `smb://`, prepends
/// [homecinemaVlcCredentialArgv].
Future<bool> tryOpenUrlInStandaloneVlc(String mediaUrl) async {
  if (mediaUrl.isEmpty) return false;
  return _startDetachedVlc(standaloneVlcArgvForMedia(mediaUrl));
}

/// Resolves direct-play URL via the Home Cinema API, then opens it in VLC.
///
/// Prefers **ssh://** / **sftp://** when configured; legacy **smb://** roots still work.
/// [resumePositionSec]: passed as VLC `--start-time` when ≥ 1 s.
Future<bool> tryOpenLibraryFileInStandaloneVlc(
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  double? resumePositionSec,
}) async {
  final mrl = await DirectPlayResolver(client.base).resolve(
    rootId: root,
    relativePath: relativePath,
    client: client,
  );
  if (mrl == null || mrl.isEmpty) return false;
  final st = resumePositionSec != null && resumePositionSec >= 1
      ? resumePositionSec
      : null;
  return _startDetachedVlc(
    standaloneVlcArgvForMedia(mrl, startTimeSec: st),
  );
}

/// Same as [tryOpenLibraryFileInStandaloneVlc] but returns a [Process] for exit tracking.
Future<Process?> tryOpenLibraryFileInTrackedVlc(
  HomeCinemaClient client, {
  required int root,
  required String relativePath,
  double? resumePositionSec,
}) async {
  final mrl = await DirectPlayResolver(client.base).resolve(
    rootId: root,
    relativePath: relativePath,
    client: client,
  );
  if (mrl == null || mrl.isEmpty) return null;
  final st = resumePositionSec != null && resumePositionSec >= 1
      ? resumePositionSec
      : null;
  return startTrackedStandaloneVlc(
    standaloneVlcArgvForMedia(mrl, startTimeSec: st),
  );
}
