import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../app_navigator.dart';
import '../config.dart';
import '../navigation/library_route.dart';
import '../screens/library_player_screen.dart';
import 'open_external_vlc.dart';
import 'playback_preferences.dart';
import 'playback_route_tracker.dart';
import 'playback_transport.dart';
import 'player_navigation.dart';
import '../cast/cast_playback_state.dart';

void _evictExistingLibraryPlayerRoutes(BuildContext context) {
  final nav = Navigator.of(context, rootNavigator: true);
  nav.popUntil((route) => route.settings.name != kLibraryPlayerRouteName);
}

/// Opens library playback in-window (HTTP / embedded engine) unless
/// [homecinemaPlaybackPreferExternalVlc] forces standalone VLC.
///
/// Optional TV navigation callbacks avoid importing catalog screens from
/// [LibraryPlayerScreen] (prevents circular imports).
Future<PlayerBreadcrumbNav?> openHomeCinemaPlayback(
  BuildContext context, {
  required HomeCinemaClient client,
  required int root,
  required String relativePath,
  Map<String, dynamic>? catalogSnapshot,
  PlaybackPreferences? playbackPreferences,
  PlaybackTransportHint? playbackTransportHint,
  double? resumePositionSec,
  VoidCallback? onPlayerClosed,
  bool castOverlayOnly = false,
  CastPlaybackState? initialCastState,
  Future<void> Function(
    BuildContext context,
    Map<String, dynamic> meta, {
    int? initialSeasonSortKey,
  })? onOpenTvShowHub,
  Future<void> Function(BuildContext context, Map<String, dynamic> meta)?
      onOpenTvEpisodeDetail,
}) async {
  if (relativePath.isEmpty) return null;
  if (!context.mounted) return null;

  _evictExistingLibraryPlayerRoutes(context);

  if (homecinemaPlaybackPreferExternalVlc()) {
    final ok = await tryOpenLibraryFileInStandaloneVlc(
      client,
      root: root,
      relativePath: relativePath,
      resumePositionSec: resumePositionSec,
    );
    if (!context.mounted) return null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Opened in VLC.'
              : 'Could not open VLC or get play URL. Check server, PATH, and '
                  'LIBRARY_SSH_* / .env credentials.',
        ),
      ),
    );
    return null;
  }

  Future<void> Function(
    BuildContext context,
    Map<String, dynamic> meta, {
    int? initialSeasonSortKey,
  })? hub = onOpenTvShowHub;
  if (hub != null) {
    final raw = hub;
    hub = (ctx, meta, {initialSeasonSortKey}) async {
      Navigator.of(ctx, rootNavigator: true).pop();
      await Future<void>.delayed(Duration.zero);
      final r = homeCinemaRootNavigatorKey.currentContext;
      if (r != null && r.mounted) {
        await raw(r, meta, initialSeasonSortKey: initialSeasonSortKey);
      }
    };
  }
  Future<void> Function(BuildContext context, Map<String, dynamic> meta)?
      ep = onOpenTvEpisodeDetail;
  if (ep != null) {
    final raw = ep;
    ep = (ctx, meta) async {
      Navigator.of(ctx, rootNavigator: true).pop();
      await Future<void>.delayed(Duration.zero);
      final r = homeCinemaRootNavigatorKey.currentContext;
      if (r != null && r.mounted) {
        await raw(r, meta);
      }
    };
  }

  final nav = await Navigator.of(context, rootNavigator: true)
      .push<PlayerBreadcrumbNav?>(
    homeCinemaLibraryFadeRoute<PlayerBreadcrumbNav?>(
      settings: const RouteSettings(name: kLibraryPlayerRouteName),
      builder: (c) => LibraryPlayerScreen(
        client: client,
        libraryRootId: root,
        relativePath: relativePath,
        catalogSnapshot: catalogSnapshot,
        playbackPreferences: playbackPreferences,
        playbackTransportHint: playbackTransportHint,
        resumePositionSec: resumePositionSec,
        castOverlayOnly: castOverlayOnly,
        initialCastState: initialCastState,
        onClose: () => Navigator.of(c, rootNavigator: true).pop(),
        onOpenTvShowHub: hub,
        onOpenTvEpisodeDetail: ep,
      ),
    ),
  );
  if (context.mounted) {
    onPlayerClosed?.call();
  }
  return nav;
}
