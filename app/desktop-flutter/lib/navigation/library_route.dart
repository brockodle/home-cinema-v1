import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../api/homecinema_client.dart';
import '../storage/poster_disk_cache.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/interaction_pause_controller.dart';
import '../input/browse_focus_scope.dart';
import '../ui/loading/home_cinema_loader.dart';

import '../navigation/library_motion.dart';

const Duration kHomeCinemaFadeIn = LibraryMotion.forward;
const Duration kHomeCinemaFadeOut = LibraryMotion.reverse;
const Duration kHomeCinemaGateFadeIn = LibraryMotion.forward;
const Duration kHomeCinemaGateFadeOut = LibraryMotion.reverse;

/// Short fade push — avoids sliding a heavy grid underneath during the transition.
PageRoute<T> homeCinemaLibraryFadeRoute<T>({
  required WidgetBuilder builder,
  RouteSettings? settings,
  bool fullscreenDialog = false,
}) {
  return PageRouteBuilder<T>(
    settings: settings,
    fullscreenDialog: fullscreenDialog,
    opaque: true,
    transitionDuration: kHomeCinemaFadeIn,
    reverseTransitionDuration: kHomeCinemaFadeOut,
    pageBuilder: (context, animation, secondaryAnimation) {
      return BrowseFocusScope(
        onBack: () => Navigator.maybePop(context),
        child: builder(context),
      );
    },
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: LibraryMotion.forwardCurve,
        reverseCurve: LibraryMotion.reverseCurve,
      );
      return FadeTransition(
        opacity: curved,
        child: RepaintBoundary(child: child),
      );
    },
  );
}

Future<void> precacheCatalogPosterForItem(
  BuildContext context, {
  required HomeCinemaClient client,
  required Map<String, dynamic> item,
}) async {
  final url = resolveCatalogPosterUri(client, item);
  if (url == null) return;
  try {
    await precacheImage(NetworkImage(url), context);
  } catch (_) {
    /* offline or blocked host */
  }
  final completer = Completer<void>();
  SchedulerBinding.instance.addPostFrameCallback((_) {
    if (!completer.isCompleted) completer.complete();
  });
  await completer.future;
}

Future<void> waitForFirstLayoutFrame() async {
  final completer = Completer<void>();
  SchedulerBinding.instance.addPostFrameCallback((_) {
    if (!completer.isCompleted) completer.complete();
  });
  await completer.future;
}

/// Pushes a library route; uses the gate+loader when [prepare] is provided.
Future<T?> pushHomeCinemaLibraryRoute<T>({
  required BuildContext context,
  required WidgetBuilder destinationBuilder,
  Future<void> Function(BuildContext context)? prepare,
  RouteSettings? settings,
  bool fullscreenDialog = false,
}) {
  if (prepare != null) {
    return Navigator.of(context).push<T>(
      homeCinemaLibraryGateRoute<T>(
        destinationBuilder: destinationBuilder,
        prepare: prepare,
        settings: settings,
      ),
    );
  }
  return Navigator.of(context).push<T>(
    homeCinemaLibraryFadeRoute<T>(
      settings: settings,
      fullscreenDialog: fullscreenDialog,
      builder: destinationBuilder,
    ),
  );
}

/// Detail/catalog route — interaction-first: fade into detail chrome immediately.
/// Poster precache is secondary (destination paints title/row from args/cache).
PageRoute<T> homeCinemaCatalogDetailRoute<T>({
  required HomeCinemaClient client,
  required Map<String, dynamic> item,
  required WidgetBuilder destinationBuilder,
  RouteSettings? settings,
}) {
  // Prefer fade over opaque black gate whenever we can paint chrome without waiting.
  final posterReady = PosterDiskCache.verifyArtworkOnDisk(
    localKey: item['posterLocalKey'] as String?,
    fetchUri: resolveCatalogPosterUri(client, item),
  );
  final hasChromeTitle =
      '${item['title'] ?? item['name'] ?? item['fileName'] ?? ''}'.trim().isNotEmpty;
  if (posterReady || hasChromeTitle) {
    return homeCinemaLibraryFadeRoute<T>(
      settings: settings,
      builder: destinationBuilder,
    );
  }
  return homeCinemaLibraryGateRoute<T>(
    settings: settings,
    prepare: (ctx) => precacheCatalogPosterForItem(
      ctx,
      client: client,
      item: item,
    ),
    destinationBuilder: destinationBuilder,
  );
}

/// Fade to black, preload poster/layout, then fade into [destinationBuilder].
PageRoute<T> homeCinemaLibraryGateRoute<T>({
  required WidgetBuilder destinationBuilder,
  Future<void> Function(BuildContext context)? prepare,
  RouteSettings? settings,
}) {
  return PageRouteBuilder<T>(
    settings: settings,
    opaque: true,
    transitionDuration: kHomeCinemaGateFadeIn,
    reverseTransitionDuration: kHomeCinemaGateFadeOut,
    pageBuilder: (context, animation, secondaryAnimation) {
      return _LibraryNavigationGate<T>(
        destinationBuilder: destinationBuilder,
        prepare: prepare,
        routeSettings: settings,
      );
    },
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return FadeTransition(
        opacity: animation,
        child: ColoredBox(color: Colors.black, child: child),
      );
    },
  );
}

class _LibraryNavigationGate<T> extends StatefulWidget {
  const _LibraryNavigationGate({
    required this.destinationBuilder,
    this.prepare,
    this.routeSettings,
  });

  final WidgetBuilder destinationBuilder;
  final Future<void> Function(BuildContext context)? prepare;
  final RouteSettings? routeSettings;

  @override
  State<_LibraryNavigationGate<T>> createState() =>
      _LibraryNavigationGateState<T>();
}

class _LibraryNavigationGateState<T> extends State<_LibraryNavigationGate<T>> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _advance();
    });
  }

  Future<void> _advance() async {
    if (!mounted) return;
    await InteractionPauseController.instance.runWhilePaused(
      InteractionKind.route,
      () async {
        try {
          await (widget.prepare?.call(context) ?? Future<void>.value());
        } catch (_) {
          /* preload is best-effort */
        }
        if (!mounted) return;
        await Navigator.of(context).pushReplacement<T, void>(
          homeCinemaLibraryFadeRoute<T>(
            settings: widget.routeSettings,
            builder: (ctx) => RepaintBoundary(
              child: widget.destinationBuilder(ctx),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: HomeCinemaLoader(size: HomeCinemaLoaderSize.small),
      ),
    );
  }
}
