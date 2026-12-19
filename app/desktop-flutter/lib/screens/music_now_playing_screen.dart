import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../app_navigator.dart';
import '../catalog/catalog_poster_uri.dart';
import '../navigation/library_route.dart';
import '../playback/music_now_playing_route.dart';
import '../playback/music_playback_controller.dart';
import '../playback/music_queue.dart';
import '../widgets/catalog_poster_image.dart';
import '../widgets/music_album_title_block.dart';
import '../widgets/music_player_controls.dart';
import '../widgets/music_track_table.dart';
import '../ui/loading/fade_shell_scaffold.dart';

/// Full-screen Now Playing (YouTube Music–style).
class MusicNowPlayingScreen extends StatelessWidget {
  const MusicNowPlayingScreen({super.key, required this.client});

  final HomeCinemaClient client;

  static Future<void> open(BuildContext context, HomeCinemaClient client) {
    if (musicNowPlayingRouteTracker.isOpen.value) {
      return Future<void>.value();
    }
    final nav = homeCinemaRootNavigatorKey.currentState ?? Navigator.of(context);
    return pushHomeCinemaLibraryRoute<void>(
      context: nav.context,
      prepare: (_) => waitForFirstLayoutFrame(),
      settings: const RouteSettings(name: kMusicNowPlayingRouteName),
      destinationBuilder: (_) => MusicNowPlayingScreen(client: client),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FadeShellScaffold(
      extendBodyBehindAppBar: false,
      body: ValueListenableBuilder<MusicPlaybackSnapshot?>(
        valueListenable: musicPlaybackController.snapshot,
        builder: (context, snap, _) {
          if (snap == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted) Navigator.of(context).pop();
            });
            return const SizedBox.shrink();
          }
          return _NowPlayingBody(client: client, snap: snap);
        },
      ),
    );
  }
}

class _NowPlayingBody extends StatelessWidget {
  const _NowPlayingBody({required this.client, required this.snap});

  final HomeCinemaClient client;
  final MusicPlaybackSnapshot snap;

  String get _sourceLine {
    switch (snap.contextSource) {
      case MusicQueueSource.album:
        return 'Playing from album · ${snap.contextLabel ?? snap.album ?? ''}';
      case MusicQueueSource.artist:
        return 'Playing from artist · ${snap.contextLabel ?? snap.artist ?? ''}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final artItem = snap.artItem;
    final size = MediaQuery.sizeOf(context);
    // Prefer a larger cover, but keep vertical chrome compact on tall windows.
    final artSize = (size.shortestSide * 0.42).clamp(240.0, 420.0);

    return Stack(
      fit: StackFit.expand,
      children: [
        if (resolveCatalogPosterUri(client, artItem) != null)
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
              child: Opacity(
                opacity: 0.35,
                child: CatalogPosterImage(
                  client: client,
                  item: artItem,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                cs.surface.withValues(alpha: 0.55),
                cs.surface.withValues(alpha: 0.92),
                cs.surface,
              ],
            ),
          ),
        ),
        SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Minimize',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.keyboard_arrow_down),
                    ),
                    const Spacer(),
                    Text(
                      musicQueuePositionLabel(snap),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: SizedBox(
                          width: artSize,
                          height: artSize,
                          child: resolveCatalogPosterUri(client, artItem) != null
                              ? CatalogPosterImage(
                                  client: client,
                                  item: artItem,
                                  fit: BoxFit.cover,
                                )
                              : ColoredBox(color: cs.surfaceContainerHighest),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        snap.title,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 28,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (snap.artist != null && snap.artist!.isNotEmpty)
                        Text(
                          snap.artist!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                            fontSize: 20,
                            height: 1.15,
                          ),
                        ),
                      if (snap.contextSource == MusicQueueSource.album &&
                          snap.album != null &&
                          snap.album!.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        MusicAlbumTitleBlock(
                          albumName: snap.album!,
                          year: snap.contextYear,
                          textAlign: TextAlign.center,
                          titleStyle: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontSize: 17,
                          ),
                        ),
                      ] else if (snap.album != null &&
                          snap.album!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          snap.album!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontSize: 17,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        _sourceLine,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                        ),
                      ),
                      const SizedBox(height: 16),
                      MusicPlayerSeekBar(
                        snapshot: snap,
                        onSeekFraction: (v) {
                          unawaited(musicPlaybackController.seekToFraction(v));
                        },
                      ),
                      const SizedBox(height: 4),
                      Center(
                        child: MusicPlayerVolumeSlider(
                          volume: snap.volume,
                          onChanged: musicPlaybackController.setVolume,
                          sliderWidth: 96,
                          iconSize: 16,
                          trackHeight: 2.5,
                          thumbRadius: 4.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      MusicPlayerTransportBar(
                        snapshot: snap,
                        dense: true,
                        onToggleShuffle: () {
                          unawaited(musicPlaybackController.toggleShuffle());
                        },
                        onPrevious: () {
                          unawaited(musicPlaybackController.skipPrevious());
                        },
                        onTogglePlayPause: () {
                          unawaited(musicPlaybackController.togglePlayPause());
                        },
                        onNext: () {
                          unawaited(musicPlaybackController.skipNext());
                        },
                        onCycleRepeat: musicPlaybackController.cycleRepeatMode,
                        playIconSize: 52,
                        iconSize: 24,
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Up next',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      _UpNextList(client: client, current: snap),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _UpNextList extends StatelessWidget {
  const _UpNextList({required this.client, required this.current});

  final HomeCinemaClient client;
  final MusicPlaybackSnapshot current;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MusicPlaybackQueue?>(
      valueListenable: musicPlaybackController.queue,
      builder: (context, q, _) {
        if (q == null || q.isEmpty) {
          return const SizedBox.shrink();
        }
        final cs = Theme.of(context).colorScheme;
        return Column(
          children: [
            for (var i = 0; i < q.entries.length; i++)
              Builder(
                builder: (context) {
                  final entry = q.entries[i];
                  final isCurrent = i == q.currentIndex;
                  final title = catalogTrackTitle(entry.track);
                  final len = formatCatalogDurationMmSs(entry.track);
                  return Material(
                    color: isCurrent
                        ? cs.primary.withValues(alpha: 0.12)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    child: ListTile(
                      dense: true,
                      leading: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: isCurrent ? cs.primary : cs.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      title: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.w600 : FontWeight.normal,
                          color: isCurrent ? cs.primary : null,
                        ),
                      ),
                      trailing: Text(
                        len,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                      onTap: isCurrent
                          ? null
                          : () {
                              unawaited(
                                musicPlaybackController.playQueue(
                                  client,
                                  q,
                                  startIndex: i,
                                ),
                              );
                            },
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }
}
