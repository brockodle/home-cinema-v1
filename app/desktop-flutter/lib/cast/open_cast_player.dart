import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../app_navigator.dart';
import '../navigation/library_route.dart';
import '../screens/library_player_screen.dart';
import 'cast_playback_controller.dart';
import 'cast_player_route.dart';

/// Opens the full-screen cast overlay player for the active global cast session.
Future<void> openCastPlayerScreen(
  BuildContext context,
  HomeCinemaClient client,
) async {
  final snap = castPlaybackController.snapshot.value;
  if (snap == null || !snap.isActive) return;
  if (castPlayerRouteTracker.isOpen.value) return;

  final nav = homeCinemaRootNavigatorKey.currentState ?? Navigator.of(context);
  await nav.push<void>(
    homeCinemaLibraryFadeRoute<void>(
      settings: const RouteSettings(name: kCastPlayerRouteName),
      builder: (c) => LibraryPlayerScreen(
        client: client,
        libraryRootId: snap.root,
        relativePath: snap.relativePath,
        castOverlayOnly: true,
        onClose: () => Navigator.of(c, rootNavigator: true).pop(),
      ),
    ),
  );
}
