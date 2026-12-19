import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Write UTF-8 SRT bytes to a temp file for libVLC / external VLC `--sub-file`.
Future<String> writeSubtitleSideloadTempFile(
  String srtUtf8, {
  String prefix = 'hc-sub',
}) async {
  final dir = await getTemporaryDirectory();
  final file = File(
    p.join(
      dir.path,
      '$prefix-${DateTime.now().millisecondsSinceEpoch}.srt',
    ),
  );
  await file.writeAsString(srtUtf8, flush: true);
  return file.path;
}

/// libVLC input-slave option for a local SRT path (HTTP/file MRLs only).
String? vlcInputSlaveOptionForSubFile(String absoluteSrtPath) {
  final trimmed = absoluteSrtPath.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.file(trimmed).toString();
  return 'input-slave=$uri';
}

/// Whether [mrl] can take `:input-slave=` without breaking the path.
bool vlcMrlSupportsInputSlave(String mrl) {
  final l = mrl.trim().toLowerCase();
  return l.startsWith('file://') ||
      l.startsWith('http://') ||
      l.startsWith('https://');
}
