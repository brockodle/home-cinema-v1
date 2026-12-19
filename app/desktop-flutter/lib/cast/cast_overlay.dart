import 'package:flutter/material.dart';

import '../catalog/catalog_poster_uri.dart';
import '../api/homecinema_client.dart';
import 'cast_playback_controller.dart';
import 'cast_playback_state.dart';

/// Full-bleed overlay while content is casting to a TV device.
class CastOverlay extends StatelessWidget {
  const CastOverlay({
    super.key,
    required this.client,
    required this.state,
    required this.onStopCast,
  });

  final HomeCinemaClient client;
  final CastPlaybackState state;
  final VoidCallback onStopCast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final posterUri = state.posterUrl != null && state.posterUrl!.startsWith('http')
        ? Uri.tryParse(state.posterUrl!)
        : resolveCatalogPosterUri(
            client,
            {
              'posterUrl': state.posterUrl,
              'path': state.relativePath,
              'root': state.root,
            },
          );

    return Material(
      color: Colors.black.withValues(alpha: 0.88),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (posterUri != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: AspectRatio(
                        aspectRatio: 2 / 3,
                        child: Image.network(
                          posterUri.toString(),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _posterPlaceholder(),
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      width: 160,
                      height: 240,
                      child: _posterPlaceholder(),
                    ),
                  const SizedBox(height: 24),
                  Icon(
                    Icons.cast_connected,
                    size: 40,
                    color: state.isError
                        ? theme.colorScheme.error
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Casting to ${state.deviceLabel}',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    state.title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white70,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (state.subtitle != null &&
                      state.subtitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      state.subtitle!.trim(),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: Colors.white54,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (state.isPreparing)
                    const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    state.statusLine(),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: state.isError
                          ? theme.colorScheme.error
                          : Colors.white70,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (!state.isPreparing &&
                      !state.isError &&
                      state.durationSec != null &&
                      state.positionSec != null)
                    ListenableBuilder(
                      listenable: castPlaybackController.positionTick,
                      builder: (context, _) {
                        final pos =
                            castPlaybackController.effectivePositionSec(state);
                        final dur = state.durationSec;
                        final progress =
                            castPlaybackController.effectiveProgressFraction(
                              state,
                            );
                        String fmt(double? sec) {
                          if (sec == null || !sec.isFinite || sec < 0) {
                            return '--:--';
                          }
                          final total = sec.round();
                          final h = total ~/ 3600;
                          final m = (total % 3600) ~/ 60;
                          final s = total % 60;
                          if (h > 0) {
                            return '${h.toString()}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
                          }
                          return '${m.toString()}:${s.toString().padLeft(2, '0')}';
                        }

                        return Column(
                          children: [
                            const SizedBox(height: 12),
                            Text(
                              '${fmt(pos)} / ${fmt(dur)}',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: Colors.white,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 4,
                                backgroundColor: Colors.white24,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  if (state.hasQueue) ...[
                    const SizedBox(height: 10),
                    Text(
                      '${state.queue.length} episode${state.queue.length == 1 ? '' : 's'} queued on TV',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white54,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 28),
                  FilledButton.tonalIcon(
                    onPressed: onStopCast,
                    icon: const Icon(Icons.cast),
                    label: const Text('Stop casting'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _posterPlaceholder() {
    return ColoredBox(
      color: Colors.white12,
      child: Center(
        child: Icon(
          Icons.movie_outlined,
          size: 64,
          color: Colors.white.withValues(alpha: 0.35),
        ),
      ),
    );
  }
}
