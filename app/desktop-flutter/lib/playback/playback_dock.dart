import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../app_navigator.dart';
import '../cast/cast_playback_controller.dart';
import '../cast/cast_playback_state.dart';
import '../cast/cast_player_route.dart';
import '../cast/open_cast_player.dart';
import '../catalog/catalog_poster_uri.dart';
import '../playback/music_now_playing_route.dart';
import '../playback/music_playback_controller.dart';
import '../screens/music_now_playing_screen.dart';
import '../playback/music_queue.dart';
import '../widgets/catalog_poster_image.dart';
import '../widgets/music_album_title_block.dart';
import '../widgets/music_player_controls.dart';

class PlaybackDockSnapshot {
  PlaybackDockSnapshot({
    required this.title,
    this.subtitle,
    required this.rootId,
    required this.relativePath,
    required this.posterItem,
    required this.position,
    required this.duration,
    required this.playing,
    required this.isVideo,
  });

  final String title;
  final String? subtitle;
  final int rootId;
  final String relativePath;
  final Map<String, dynamic> posterItem;
  final Duration position;
  final Duration duration;
  final bool playing;
  final bool isVideo;

  double get progressFraction {
    final d = duration.inMilliseconds;
    if (d <= 0) return 0;
    return (position.inMilliseconds / d).clamp(0.0, 1.0);
  }

  String get timelineLabel {
    String fmt(Duration x) {
      if (x.isNegative) x = Duration.zero;
      final total = x.inSeconds;
      final m = total ~/ 60;
      final s = total % 60;
      return '$m:${s.toString().padLeft(2, '0')}';
    }

    return '${fmt(position)} / ${fmt(duration)}';
  }
}

/// Latest SMB player session for the footer mini-player (set from [LibraryPlayerScreen]).
final ValueNotifier<PlaybackDockSnapshot?> playbackDock =
    ValueNotifier<PlaybackDockSnapshot?>(null);

void playbackDockClear() {
  playbackDock.value = null;
}

/// Mounts [PlaybackDockHost] on the root navigator [Overlay].
///
/// The dock must not be a direct child of [MaterialApp.builder]'s [Stack]
/// (sibling of [Navigator]) — [IconButton] tooltips and other overlay
/// dependents require an [Overlay] ancestor.
class PlaybackDockOverlayHost extends StatefulWidget {
  const PlaybackDockOverlayHost({
    super.key,
    required this.client,
    required this.playerCovered,
  });

  final HomeCinemaClient client;
  final ValueNotifier<bool> playerCovered;

  @override
  State<PlaybackDockOverlayHost> createState() =>
      _PlaybackDockOverlayHostState();
}

class _PlaybackDockOverlayHostState extends State<PlaybackDockOverlayHost> {
  OverlayEntry? _entry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMounted());
  }

  void _ensureMounted() {
    if (!mounted) return;
    final overlay = homeCinemaRootNavigatorKey.currentState?.overlay;
    if (overlay == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureMounted());
      return;
    }
    if (_entry != null) return;
    _entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: PlaybackDockHost(
          client: widget.client,
          playerCovered: widget.playerCovered,
        ),
      ),
    );
    overlay.insert(_entry!);
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// Estimated height of [_MusicMiniPlayer] for bottom overlay clearance.
const double kMusicMiniPlayerDockHeight = 148;

/// Estimated height of [_CastMiniPlayer] for bottom overlay clearance.
const double kCastMiniPlayerDockHeight = 120;

/// Max bottom inset when any playback dock mini player is visible.
double playbackDockBottomInset({
  bool musicNowPlayingOpen = false,
  bool castPlayerOpen = false,
}) {
  var inset = 0.0;
  if (!musicNowPlayingOpen &&
      musicPlaybackController.snapshot.value != null) {
    inset = kMusicMiniPlayerDockHeight;
  } else if (!castPlayerOpen &&
      castPlaybackController.snapshot.value?.isActive == true) {
    inset = kCastMiniPlayerDockHeight;
  }
  return inset;
}

/// Bottom bar shown when the library player route is covered by another screen.
class PlaybackDockHost extends StatelessWidget {
  const PlaybackDockHost({
    super.key,
    required this.client,
    required this.playerCovered,
  });

  final HomeCinemaClient client;
  final ValueNotifier<bool> playerCovered;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<MusicPlaybackSnapshot?>(
      valueListenable: musicPlaybackController.snapshot,
      builder: (context, musicSnap, _) {
        if (musicSnap != null) {
          return ValueListenableBuilder<bool>(
            valueListenable: musicNowPlayingRouteTracker.isOpen,
            builder: (context, nowPlayingOpen, _) {
              if (nowPlayingOpen) return const SizedBox.shrink();
              return _MusicMiniPlayer(client: client, snap: musicSnap);
            },
          );
        }
        return ValueListenableBuilder<CastPlaybackState?>(
          valueListenable: castPlaybackController.snapshot,
          builder: (context, castSnap, _) {
            if (castSnap != null && castSnap.isActive) {
              return ValueListenableBuilder<bool>(
                valueListenable: castPlayerRouteTracker.isOpen,
                builder: (context, castPlayerOpen, _) {
                  if (castPlayerOpen) return const SizedBox.shrink();
                  return ListenableBuilder(
                    listenable: castPlaybackController.positionTick,
                    builder: (context, _) {
                      return _CastMiniPlayer(client: client, state: castSnap);
                    },
                  );
                },
              );
            }
            return ValueListenableBuilder<bool>(
              valueListenable: playerCovered,
              builder: (context, covered, _) {
                if (!covered) return const SizedBox.shrink();
                return ValueListenableBuilder<PlaybackDockSnapshot?>(
                  valueListenable: playbackDock,
                  builder: (context, snap, _) {
                    if (snap == null) return const SizedBox.shrink();
                    return _VideoReturnDock(client: client, snap: snap);
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

class _VideoReturnDock extends StatelessWidget {
  const _VideoReturnDock({required this.client, required this.snap});

  final HomeCinemaClient client;
  final PlaybackDockSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final thumbItem = snap.posterItem;
    final thumb = SizedBox(
      width: 48,
      height: 48,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: resolveCatalogPosterUri(client, thumbItem) != null
            ? CatalogPosterImage(
                client: client,
                item: thumbItem,
                fit: BoxFit.cover,
                placeholder: ColoredBox(color: cs.surfaceContainerHighest),
                errorPlaceholder: ColoredBox(color: cs.surfaceContainerHighest),
              )
            : ColoredBox(color: cs.surfaceContainerHighest),
      ),
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: Material(
          elevation: 10,
          shadowColor: Colors.black54,
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              homeCinemaRootNavigatorKey.currentState?.pop();
            },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        thumb,
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                snap.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (snap.subtitle != null &&
                                  snap.subtitle!.trim().isNotEmpty)
                                Text(
                                  snap.subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Icon(
                          snap.isVideo ? Icons.play_circle_outline : Icons.music_note,
                          color: cs.primary,
                          size: 26,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: snap.progressFraction,
                              minHeight: 3,
                              backgroundColor: cs.onSurface.withValues(alpha: 0.12),
                              color: cs.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          snap.timelineLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
  }
}

class _MusicMiniPlayer extends StatelessWidget {
  const _MusicMiniPlayer({required this.client, required this.snap});

  final HomeCinemaClient client;
  final MusicPlaybackSnapshot snap;

  void _openNowPlaying(BuildContext context) {
    if (musicNowPlayingRouteTracker.isOpen.value) return;
    unawaited(MusicNowPlayingScreen.open(context, client));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final thumbItem = snap.artItem;
    const artSize = 76.0;
    final thumb = SizedBox(
      width: artSize,
      height: artSize,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: resolveCatalogPosterUri(client, thumbItem) != null
            ? CatalogPosterImage(
                client: client,
                item: thumbItem,
                fit: BoxFit.cover,
                placeholder: ColoredBox(color: cs.surfaceContainerHighest),
                errorPlaceholder: ColoredBox(color: cs.surfaceContainerHighest),
              )
            : ColoredBox(color: cs.surfaceContainerHighest),
      ),
    );

    final positionLabel =
        snap.queueLength > 0 ? musicQueuePositionLabel(snap) : '';
    final artistName = (snap.artist ?? '').trim();
    final albumName = () {
      if (snap.contextSource == MusicQueueSource.album &&
          snap.contextLabel != null &&
          snap.contextLabel!.trim().isNotEmpty) {
        return snap.contextLabel!.trim();
      }
      final a = (snap.album ?? '').trim();
      return a.isEmpty ? null : a;
    }();

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
        child: Material(
          elevation: 14,
          shadowColor: Colors.black54,
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: () => _openNowPlaying(context),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      thumb,
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              snap.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                height: 1.15,
                                fontSize: 17,
                              ),
                            ),
                            if (artistName.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                artistName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                  height: 1.15,
                                ),
                              ),
                            ],
                            if (albumName != null) ...[
                              const SizedBox(height: 2),
                              MusicAlbumTitleBlock(
                                albumName: albumName,
                                year: snap.contextYear,
                                titleStyle: theme.textTheme.bodySmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  height: 1.1,
                                ),
                                yearStyle: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                            if (positionLabel.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(
                                  positionLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: cs.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          unawaited(musicPlaybackController.stop());
                        },
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 10, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: MusicPlayerTransportBar(
                        snapshot: snap,
                        dense: true,
                        iconSize: 20,
                        playIconSize: 34,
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
                      ),
                    ),
                    MusicPlayerVolumeSlider(
                      volume: snap.volume,
                      onChanged: musicPlaybackController.setVolume,
                      sliderWidth: 72,
                      iconSize: 15,
                      trackHeight: 2,
                      thumbRadius: 4,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                child: MusicPlayerSeekBar(
                  snapshot: snap,
                  showRemaining: false,
                  onSeekFraction: (v) {
                    unawaited(musicPlaybackController.seekToFraction(v));
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CastMiniPlayer extends StatelessWidget {
  const _CastMiniPlayer({required this.client, required this.state});

  final HomeCinemaClient client;
  final CastPlaybackState state;

  String _timelineLabel() {
    final pos = castPlaybackController.effectivePositionSec(state);
    final dur = state.durationSec;
    String fmt(double? sec) {
      if (sec == null || !sec.isFinite || sec < 0) return '--:--';
      final total = sec.round();
      final m = total ~/ 60;
      final s = total % 60;
      return '$m:${s.toString().padLeft(2, '0')}';
    }

    if (dur != null && dur > 0) {
      return '${fmt(pos)} / ${fmt(dur)}';
    }
    return fmt(pos);
  }

  double? _progressFraction() {
    final pos = castPlaybackController.effectivePositionSec(state);
    final dur = state.durationSec;
    if (dur == null || dur <= 0 || pos == null) return null;
    return (pos / dur).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final thumbItem = castPlaybackController.posterItemFor(state);
    final progress = _progressFraction();

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
        child: Material(
          elevation: 12,
          shadowColor: Colors.black54,
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(openCastPlayerScreen(context, client)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: resolveCatalogPosterUri(client, thumbItem) !=
                                  null
                              ? CatalogPosterImage(
                                  client: client,
                                  item: thumbItem,
                                  fit: BoxFit.cover,
                                  placeholder: ColoredBox(
                                    color: cs.surfaceContainerHighest,
                                  ),
                                  errorPlaceholder: ColoredBox(
                                    color: cs.surfaceContainerHighest,
                                  ),
                                )
                              : ColoredBox(color: cs.surfaceContainerHighest),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              state.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Casting to ${state.deviceLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            if (!state.isPreparing && !state.isError)
                              Text(
                                state.statusLine(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.cast_connected,
                        color: state.isError ? cs.error : cs.primary,
                        size: 26,
                      ),
                      IconButton(
                        tooltip: 'Stop casting',
                        onPressed: () {
                          unawaited(castPlaybackController.stop());
                        },
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                  if (state.isPreparing)
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Center(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  else if (progress != null) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor:
                                  cs.onSurface.withValues(alpha: 0.12),
                              color: cs.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _timelineLabel(),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
