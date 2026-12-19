import 'dart:io';

import 'package:flutter/foundation.dart';

/// Open [url] in the platform default browser (best-effort).
Future<void> openExternalUrl(String url) async {
  final u = url.trim();
  if (u.isEmpty || kIsWeb) return;
  try {
    if (Platform.isLinux) {
      await Process.start(
        'xdg-open',
        [u],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isWindows) {
      await Process.start(
        'cmd',
        ['/c', 'start', '', u],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isMacOS) {
      await Process.start(
        'open',
        [u],
        mode: ProcessStartMode.detached,
      );
    }
  } catch (_) {}
}
