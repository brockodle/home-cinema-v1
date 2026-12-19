import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import 'metadata_rematch_dialog.dart';

/// One catalog file to mark fully watched in local progress (+ Jellyfin when linked).
class MarkPlayedTarget {
  const MarkPlayedTarget({
    required this.root,
    required this.path,
    this.durationSec,
  });

  final int root;
  final String path;
  final double? durationSec;

  Map<String, dynamic> toJson() => {
        'root': root,
        'path': normalizeCatalogRelPath(path),
        if (durationSec != null && durationSec! > 0)
          'durationSec': durationSec,
      };
}

int markPlayedRootFromItem(Map<String, dynamic> item) {
  final v = item['root'];
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}

double? markPlayedDurationFromItem(Map<String, dynamic> item) {
  final d = item['durationSec'];
  if (d is num && d > 0) return d.toDouble();
  return null;
}

MarkPlayedTarget markPlayedTargetFromCatalogItem(Map<String, dynamic> item) {
  return MarkPlayedTarget(
    root: markPlayedRootFromItem(item),
    path: '${item['path'] ?? ''}',
    durationSec: markPlayedDurationFromItem(item),
  );
}

List<MarkPlayedTarget> markPlayedTargetsFromEpisodes(
  Iterable<Map<String, dynamic>> episodes,
) {
  final out = <MarkPlayedTarget>[];
  final seen = <String>{};
  for (final ep in episodes) {
    final path = normalizeCatalogRelPath('${ep['path'] ?? ''}');
    if (path.isEmpty) continue;
    final root = markPlayedRootFromItem(ep);
    final key = '$root:$path';
    if (seen.contains(key)) continue;
    seen.add(key);
    out.add(markPlayedTargetFromCatalogItem(ep));
  }
  return out;
}

List<MarkPlayedTarget> markPlayedTargetsFromMovieRow(
  Map<String, dynamic> item,
) {
  final out = <MarkPlayedTarget>[];
  final seen = <String>{};
  void addItem(Map<String, dynamic> row) {
    final t = markPlayedTargetFromCatalogItem(row);
    final path = normalizeCatalogRelPath(t.path);
    if (path.isEmpty) return;
    final key = '${t.root}:$path';
    if (seen.contains(key)) return;
    seen.add(key);
    out.add(t);
  }

  addItem(item);
  final variants = item['_movieVariants'];
  if (variants is List) {
    for (final v in variants) {
      if (v is Map<String, dynamic>) {
        addItem(v);
      } else if (v is Map) {
        addItem(Map<String, dynamic>.from(v));
      }
    }
  }
  return out;
}

class MarkPlayedResult {
  MarkPlayedResult({
    required this.marked,
    required this.jellyfinSynced,
  });

  final int marked;
  final int jellyfinSynced;
}

Future<MarkPlayedResult> markCatalogItemsAsPlayed(
  HomeCinemaClient client,
  List<MarkPlayedTarget> targets,
) async {
  if (targets.isEmpty) {
    return MarkPlayedResult(marked: 0, jellyfinSynced: 0);
  }
  final body = await client.libraryPlaybackProgressMarkPlayed(
    targets.map((t) => t.toJson()).toList(),
  );
  final marked = (body['marked'] as num?)?.toInt() ?? targets.length;
  final jellyfinSynced = (body['jellyfinSynced'] as num?)?.toInt() ??
      (body['plexSynced'] as num?)?.toInt() ??
      0;
  return MarkPlayedResult(marked: marked, jellyfinSynced: jellyfinSynced);
}

Future<bool> confirmMarkAsPlayed(
  BuildContext context, {
  required String label,
  required int itemCount,
}) async {
  final noun = itemCount == 1 ? 'title' : '$itemCount titles';
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Mark as played?'),
      content: Text(
        'Mark $noun as fully watched for $label? '
        'This updates Home Cinema progress and syncs to Jellyfin when a match exists.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Mark played'),
        ),
      ],
    ),
  );
  return result == true;
}

Future<void> runMarkAsPlayedAction(
  BuildContext context, {
  required HomeCinemaClient client,
  required String layerLabel,
  required List<MarkPlayedTarget> targets,
  VoidCallback? onProgressChanged,
}) async {
  if (targets.isEmpty) return;
  final ok = await confirmMarkAsPlayed(
    context,
    label: layerLabel,
    itemCount: targets.length,
  );
  if (!ok || !context.mounted) return;

  try {
    final result = await markCatalogItemsAsPlayed(client, targets);
    if (!context.mounted) return;
    final jellyfinNote = result.jellyfinSynced > 0
        ? ' Jellyfin synced for ${result.jellyfinSynced}.'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Marked ${result.marked} as played.$jellyfinNote',
        ),
      ),
    );
    onProgressChanged?.call();
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Could not mark as played.\n$e')),
    );
  }
}

const PopupMenuItem<String> kMarkAsPlayedMenuItem = PopupMenuItem<String>(
  value: 'mark_played',
  child: Text('Mark as played'),
);

const PopupMenuItem<String> kMarkAsUnplayedMenuItem = PopupMenuItem<String>(
  value: 'mark_unplayed',
  child: Text('Mark as unplayed'),
);

const List<PopupMenuItem<String>> kWatchStatusMenuItems = [
  kMarkAsPlayedMenuItem,
  kMarkAsUnplayedMenuItem,
];

class MarkUnplayedResult {
  MarkUnplayedResult({
    required this.cleared,
    required this.jellyfinSynced,
  });

  final int cleared;
  final int jellyfinSynced;
}

Future<MarkUnplayedResult> markCatalogItemsAsUnplayed(
  HomeCinemaClient client,
  List<MarkPlayedTarget> targets,
) async {
  if (targets.isEmpty) {
    return MarkUnplayedResult(cleared: 0, jellyfinSynced: 0);
  }
  final body = await client.libraryPlaybackProgressMarkUnplayed(
    targets.map((t) => t.toJson()).toList(),
  );
  final cleared = (body['cleared'] as num?)?.toInt() ?? targets.length;
  final jellyfinSynced = (body['jellyfinSynced'] as num?)?.toInt() ??
      (body['plexSynced'] as num?)?.toInt() ??
      0;
  return MarkUnplayedResult(cleared: cleared, jellyfinSynced: jellyfinSynced);
}

Future<bool> confirmMarkAsUnplayed(
  BuildContext context, {
  required String label,
  required int itemCount,
}) async {
  final noun = itemCount == 1 ? 'title' : '$itemCount titles';
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Mark as unplayed?'),
      content: Text(
        'Clear watch progress for $noun in $label? '
        'This updates Home Cinema and syncs to Jellyfin when a match exists.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Mark unplayed'),
        ),
      ],
    ),
  );
  return result == true;
}

Future<void> runMarkAsUnplayedAction(
  BuildContext context, {
  required HomeCinemaClient client,
  required String layerLabel,
  required List<MarkPlayedTarget> targets,
  VoidCallback? onProgressChanged,
}) async {
  if (targets.isEmpty) return;
  final ok = await confirmMarkAsUnplayed(
    context,
    label: layerLabel,
    itemCount: targets.length,
  );
  if (!ok || !context.mounted) return;

  try {
    final result = await markCatalogItemsAsUnplayed(client, targets);
    if (!context.mounted) return;
    final jellyfinNote = result.jellyfinSynced > 0
        ? ' Jellyfin synced for ${result.jellyfinSynced}.'
        : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Cleared watch state for ${result.cleared} title(s).$jellyfinNote',
        ),
      ),
    );
    onProgressChanged?.call();
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Could not mark as unplayed.\n$e')),
    );
  }
}
