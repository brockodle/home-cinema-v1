import 'dart:async';

import 'package:flutter/material.dart';

import 'api/homecinema_client.dart';
import 'api/immich_api_client.dart';
import 'app_navigator.dart';
import 'auth/auth_controller.dart';
import 'cast/cast_player_route.dart';
import 'cast/cast_playback_controller.dart';
import 'playback/client_status_reporter.dart';
import 'playback/music_now_playing_route.dart';
import 'playback/music_playback_controller.dart';
import 'playback/playback_dock.dart';
import 'playback/playback_route_tracker.dart';
import 'playback/player_chrome_overlay.dart';
import 'games/steam_game_session_watcher.dart';
import 'route_observer.dart';
import 'photos/photos_library_service.dart';
import 'screens/library_home_screen.dart';
import 'screens/login_screen.dart';
import 'theme/app_spacing.dart';
import 'theme/app_theme.dart';
import 'bootstrap/app_splash_screen.dart';
import 'bootstrap/library_bootstrap.dart';
import 'input/controller_nav_mode.dart';
import 'system/idle_inhibit.dart';
import 'widgets/library/library_sync_panel_overlay.dart';

class HomeCinemaDesktopApp extends StatefulWidget {
  const HomeCinemaDesktopApp({super.key});

  @override
  State<HomeCinemaDesktopApp> createState() => _HomeCinemaDesktopAppState();
}

class _HomeCinemaDesktopAppState extends State<HomeCinemaDesktopApp>
    with WidgetsBindingObserver {
  late final AuthController _auth = AuthController();
  late final HomeCinemaClient _client = HomeCinemaClient(
    base: _auth.effectiveBaseUrl(),
    tokenProvider: () => _auth.token,
    onUnauthorized: _auth.handleUnauthorized,
  );
  late final ImmichApiClient _immich = ImmichApiClient();
  late final PhotosLibraryService _photos = PhotosLibraryService(_immich);
  late final ClientStatusReporter _statusReporter =
      ClientStatusReporter(_client);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _auth.attachClient(_client);
    // Apply stored base before bootstrap /auth/me.
    unawaited(() async {
      await _auth.store.ensureLoaded();
      _client.setBase(_auth.effectiveBaseUrl());
      await _auth.bootstrap();
    }());
    _statusReporter.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Keep screen awake during video even if the window is merely unfocused
    // (inactive). Only hidden/detached drop the inhibit hold.
    IdleInhibit.instance.setFromAppLifecycle(state);
    // prepareQuit (native delete-event) owns teardown; only mark leaving here
    // as a fallback if the window is hidden without that path.
    if (state == AppLifecycleState.hidden &&
        playbackRouteTracker.playerRouteOnTop.value) {
      playbackRouteTracker.playerLeaving.value = true;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SteamGameSessionWatcher.instance.detach();
    // ignore: discarded_futures
    _statusReporter.stop();
    // ignore: discarded_futures
    IdleInhibit.instance.shutdown();
    // Best-effort: stop/dispose background audio session.
    // ignore: discarded_futures
    musicPlaybackController.dispose();
    _auth.dispose();
    _client.close();
    _immich.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Home Cinema',
      theme: homeCinemaTheme(),
      navigatorKey: homeCinemaRootNavigatorKey,
      navigatorObservers: [
        homeCinemaRouteObserver,
        playbackRouteTracker,
        musicNowPlayingRouteTracker,
        castPlayerRouteTracker,
      ],
      builder: (context, child) {
        return ControllerNavModeScope(
          mode: controllerNavMode,
          child: ControllerNavPointerListener(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (child != null) child,
                PlaybackDockOverlayHost(
                  client: _client,
                  playerCovered: playbackRouteTracker.playerCoveredByOverlay,
                ),
                const LibrarySyncPanelOverlayHost(),
                const PlayerChromeOverlayHost(),
              ],
            ),
          ),
        );
      },
      home: ListenableBuilder(
        listenable: _auth,
        builder: (context, _) {
          if (!_auth.ready) {
            return const AppSplashScreen(
              progress: 0.05,
              statusLabel: 'Starting…',
            );
          }
          if (!_auth.isAuthenticated) {
            return LoginScreen(auth: _auth, client: _client);
          }
          return _LibraryGate(
            key: ValueKey('lib-${_auth.token}'),
            client: _client,
            immich: _immich,
            photos: _photos,
            auth: _auth,
          );
        },
      ),
      debugShowCheckedModeBanner: false,
    );
  }
}

class _LibraryGate extends StatefulWidget {
  const _LibraryGate({
    super.key,
    required this.client,
    required this.immich,
    required this.photos,
    required this.auth,
  });

  final HomeCinemaClient client;
  final ImmichApiClient immich;
  final PhotosLibraryService photos;
  final AuthController auth;

  @override
  State<_LibraryGate> createState() => _LibraryGateState();
}

class _LibraryGateState extends State<_LibraryGate> {
  bool _warmupDone = false;
  double _warmupFraction = 0;
  String _warmupLabel = 'Starting…';
  bool _loading = true;
  LibraryBootstrapResult? _bootstrap;
  Object? _error;
  ArtworkWarmupException? _artworkWarmupError;

  @override
  void initState() {
    super.initState();
    unawaited(_startup());
  }

  Future<void> _startup() async {
    try {
      final results = await Future.wait<Object?>([
        LibraryBootstrap.run(
          client: widget.client,
          onProgress: (p) {
            if (!mounted) return;
            setState(() {
              _warmupFraction = p.fraction;
              _warmupLabel = p.label;
            });
          },
          shouldContinue: () => mounted,
        ),
        widget.photos.refreshConfiguration(),
      ]);
      final result = results[0]! as LibraryBootstrapResult;
      if (!mounted) return;
      setState(() {
        _bootstrap = result;
        _loading = false;
        _warmupDone = true;
        _warmupFraction = 1.0;
        _warmupLabel = 'Ready';
        if (!result.hasUsableLibrary) {
          _error = Exception(
            'Cannot reach Home Cinema server. Check that it is running on your network.',
          );
        } else {
          _error = null;
        }
      });
      unawaited(castPlaybackController.restoreActiveSession(widget.client));
    } catch (e) {
      if (!mounted) return;
      if (e is ArtworkWarmupException &&
          e.partialResult != null &&
          e.partialResult!.hasUsableLibrary) {
        final label =
            'Artwork warmup failed: ${e.stats.failed} of ${e.stats.total} could not be cached.';
        setState(() {
          _bootstrap = e.partialResult;
          _artworkWarmupError = e;
          _loading = false;
          _warmupDone = true;
          _error = label;
          _warmupLabel = label;
        });
        return;
      }
      final label = e is ArtworkWarmupException
          ? 'Artwork warmup failed: ${e.stats.failed} of ${e.stats.total} could not be cached.'
          : '$e';
      setState(() {
        _loading = false;
        _warmupDone = true;
        _error = label;
        _warmupLabel = label;
        _artworkWarmupError = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_warmupDone || _loading) {
      return AppSplashScreen(
        progress: _warmupFraction,
        statusLabel: _warmupLabel,
      );
    }
    final bootstrap = _bootstrap;
    final allowLibrary = bootstrap?.hasUsableLibrary ?? false;

    if (!allowLibrary && _error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.panelInset),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _error.toString(),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _error = null;
                      _warmupDone = false;
                      _warmupFraction = 0;
                      _warmupLabel = 'Starting…';
                    });
                    unawaited(_startup());
                  },
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (_error != null) {
      final canProceed = _artworkWarmupError != null &&
          (_bootstrap?.hasUsableLibrary ?? false);
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.panelInset),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _error.toString(),
                  textAlign: TextAlign.center,
                ),
                if (canProceed) ...[
                  const SizedBox(height: 12),
                  Text(
                    'You can open the library anyway; missing posters may appear '
                    'as placeholders until the next sync.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (canProceed)
                      FilledButton(
                        onPressed: () {
                          setState(() {
                            _error = null;
                            _artworkWarmupError = null;
                          });
                        },
                        child: const Text('Continue anyway'),
                      ),
                    FilledButton.tonal(
                      onPressed: () {
                        setState(() {
                          _loading = true;
                          _error = null;
                          _artworkWarmupError = null;
                          _bootstrap = null;
                          _warmupDone = false;
                          _warmupFraction = 0;
                          _warmupLabel = 'Starting…';
                        });
                        unawaited(_startup());
                      },
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (allowLibrary && bootstrap != null) {
      final localOnly = false;
      return LibraryHomeScreen(
        client: widget.client,
        immich: widget.immich,
        photos: widget.photos,
        bootstrap: bootstrap,
        openedWithLocalFallbackOnly: localOnly,
        auth: widget.auth,
      );
    }
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.panelInset),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Media library is not enabled on the server.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                Text(
                  'Set LIBRARY_SSH_USER / LIBRARY_SSH_PASSWORD and library paths in `.env` '
                  '(MEDIA_PATH_MAP_JSON / MOVIES / TV / MUSIC, or LIBRARY_ROOTS). '
                  'Restart the server, then Retry.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () {
                    setState(() {
                      _loading = true;
                      _warmupDone = false;
                      _warmupFraction = 0;
                    });
                    unawaited(_startup());
                  },
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
