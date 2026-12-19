import 'package:flutter/material.dart';

import '../theme/section_accent.dart';
import 'category_refresh_controller.dart';
import 'library_activity_progress.dart';

class LibraryActivityItem {
  const LibraryActivityItem({
    required this.id,
    required this.label,
    required this.accent,
    required this.active,
    this.detail,
    this.progress,
    this.onStop,
  });

  final String id;
  final String label;
  final String? detail;
  final double? progress;
  final Color accent;
  final bool active;
  final VoidCallback? onStop;
}

class LibraryActivityInputs {
  const LibraryActivityInputs({
    required this.coordinator,
    this.catalogStatus,
    this.catalogProgressVisible = false,
    this.catalogProgress,
    this.catalogProgressLabel,
    this.catalogIndexLabel,
    this.metadataQueueDepth = 0,
    this.metadataPendingPaths = 0,
    this.gamesRefreshBusy = false,
    this.gamesRefreshProgress,
    this.gamesRefreshLabel,
    this.onCancelCatalog,
  });

  final CategoryRefreshCoordinator coordinator;
  final Map<String, dynamic>? catalogStatus;
  final bool catalogProgressVisible;
  final double? catalogProgress;
  final String? catalogProgressLabel;
  final String? catalogIndexLabel;
  final int metadataQueueDepth;
  final int metadataPendingPaths;
  final bool gamesRefreshBusy;
  final double? gamesRefreshProgress;
  final String? gamesRefreshLabel;
  final VoidCallback? onCancelCatalog;
}

Color _accentForKind(String kind) {
  switch (kind) {
    case 'movie':
      return LibrarySection.movies.accent;
    case 'tv':
      return LibrarySection.tv.accent;
    case 'music_video':
      return LibrarySection.musicVideo.accent;
    case 'music':
    case 'music_artist_profiles':
      return LibrarySection.music.accent;
    case 'games':
      return LibrarySection.games.accent;
    default:
      return LibrarySection.home.accent;
  }
}

bool _statusMatchesKind(Map<String, dynamic>? s, String kind) {
  if (s == null) return false;
  final cat = '${s['refreshCategory'] ?? s['categoryRefresh'] ?? ''}'.trim();
  return cat == kind && s['running'] == true;
}

bool _isStaleCancelledStatus(Map<String, dynamic>? s) {
  if (s == null) return false;
  final phase = '${s['phase'] ?? s['refreshPhase'] ?? ''}'.toLowerCase();
  if (phase == 'cancelled') return true;
  if (s['running'] == true) return false;
  final detail =
      '${s['refreshStepDetail'] ?? s['statusDetail'] ?? ''}'.trim();
  return detail.toLowerCase() == 'cancelled';
}

Map<String, dynamic>? _refreshStatusForController(
  CategoryRefreshController ctrl,
  Map<String, dynamic>? catalogStatus,
) {
  if (catalogStatus == null) return null;
  if (_statusMatchesKind(catalogStatus, ctrl.kind)) return catalogStatus;
  if (!ctrl.isActive) return null;
  if (_isStaleCancelledStatus(catalogStatus) &&
      (ctrl.kickoffGraceActive() || ctrl.kickoffInFlight || !ctrl.sawServerJob)) {
    return null;
  }
  return catalogStatus;
}

bool _statusRunning(Map<String, dynamic>? s) => s != null && s['running'] == true;

List<LibraryActivityItem> buildLibraryActivityItems(LibraryActivityInputs in_) {
  final out = <LibraryActivityItem>[];
  final seen = <String>{};

  void add(LibraryActivityItem item) {
    if (seen.add(item.id)) out.add(item);
  }

  if (in_.catalogProgressVisible && !in_.coordinator.anyActive && !in_.gamesRefreshBusy) {
    final catalogDetail = catalogStatusProgressDetail(in_.catalogStatus);
    final catalogLabel = in_.catalogProgressLabel ?? 'Library scan';
    final staleCancelled = _isStaleCancelledStatus(in_.catalogStatus);
    add(
      LibraryActivityItem(
        id: 'catalog',
        label: catalogLabel,
        detail: catalogDetail == catalogLabel ? null : catalogDetail,
        progress: in_.catalogProgress,
        accent: LibrarySection.home.accent,
        active: true,
        onStop: staleCancelled || !_statusRunning(in_.catalogStatus)
            ? null
            : in_.onCancelCatalog,
      ),
    );
  }

  for (final ctrl in in_.coordinator.activeControllers) {
    final kind = ctrl.kind;
    if (kind == 'games') continue;
    final status = _refreshStatusForController(ctrl, in_.catalogStatus);
    final refreshLabel = ctrl.operationMessage ??
        'Refreshing ${CategoryRefreshController.collectionLabel(kind)}…';
    final refreshDetail = catalogStatusProgressDetail(status);
    final staleCancelled = _isStaleCancelledStatus(status);
    add(
      LibraryActivityItem(
        id: 'refresh_$kind',
        label: refreshLabel,
        detail: refreshDetail == refreshLabel ? null : refreshDetail,
        progress: catalogStatusProgressValue(status),
        accent: _accentForKind(kind),
        active: true,
        onStop: staleCancelled || !_statusRunning(status)
            ? null
            : in_.onCancelCatalog,
      ),
    );
  }

  if (in_.gamesRefreshBusy) {
    add(
      LibraryActivityItem(
        id: 'games_refresh',
        label: in_.gamesRefreshLabel ?? 'Refreshing games metadata…',
        progress: in_.gamesRefreshProgress,
        accent: LibrarySection.games.accent,
        active: true,
      ),
    );
  }

  final metaBusy =
      in_.metadataQueueDepth > 0 || in_.metadataPendingPaths > 0;
  if (metaBusy) {
    add(
      LibraryActivityItem(
        id: 'metadata_apply',
        label: in_.metadataQueueDepth > 1
            ? '${in_.metadataQueueDepth} metadata updates'
            : 'Applying metadata…',
        accent: LibrarySection.movies.accent,
        active: true,
      ),
    );
  }

  if (out.isEmpty &&
      in_.catalogIndexLabel != null &&
      in_.catalogIndexLabel!.isNotEmpty) {
    add(
      LibraryActivityItem(
        id: 'catalog_index',
        label: in_.catalogIndexLabel!,
        accent: LibrarySection.home.accent,
        active: false,
      ),
    );
  }

  return out;
}
