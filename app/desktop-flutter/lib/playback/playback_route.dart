import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import 'open_external_vlc.dart';

export 'open_inapp_playback.dart';

/// Always launches **standalone VLC** (bypasses in-window default). Used from
/// player chrome and detail overflow actions.
Future<void> openLibraryFileInExternalVlcFromContext(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  required String relativePath,
  double? resumePositionSec,
}) async {
  if (relativePath.isEmpty) return;
  final ok = await tryOpenLibraryFileInStandaloneVlc(
    client,
    root: root,
    relativePath: relativePath,
    resumePositionSec: resumePositionSec,
  );
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        ok
            ? 'Opened in VLC.'
            : 'Could not open VLC or get play URL. Check server, PATH, and library credentials.',
      ),
    ),
  );
}
