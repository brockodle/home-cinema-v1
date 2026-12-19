import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_item_actions.dart';
import '../storage/catalog_local_store.dart';

int coerceMusicTrackRootId(dynamic root) {
  if (root is int) return root;
  if (root is num) return root.toInt();
  return int.tryParse('$root') ?? 0;
}

String musicTrackDisplayLabel(Map<String, dynamic> track) {
  return catalogItemDisplayLabel(track);
}

/// Confirm and remove a track via server delete (file on NAS when present).
Future<bool> confirmAndRemoveMusicTrack({
  required BuildContext context,
  required HomeCinemaClient client,
  required Map<String, dynamic> track,
  required bool isErrored,
  required CatalogLocalStore catalogStore,
  required void Function(Map<String, dynamic> raw) onCatalogApplied,
}) {
  return confirmAndRemoveCatalogItem(
    context: context,
    client: client,
    row: track,
    isErrored: isErrored,
    catalogStore: catalogStore,
    onCatalogApplied: onCatalogApplied,
  );
}

Future<String?> showMusicTrackContextMenu({
  required BuildContext context,
  required RelativeRect position,
  required bool isErrored,
}) async {
  return showMenu<String>(
    context: context,
    position: position,
    items: [
      const PopupMenuItem<String>(
        value: 'fix',
        child: Text('Fix metadata'),
      ),
      const PopupMenuItem<String>(
        value: 'rename',
        child: Text('Rename file…'),
      ),
      const PopupMenuDivider(),
      PopupMenuItem<String>(
        value: 'remove',
        child: Text(
          isErrored ? 'Remove from library…' : 'Delete from NAS…',
        ),
      ),
    ],
  );
}
