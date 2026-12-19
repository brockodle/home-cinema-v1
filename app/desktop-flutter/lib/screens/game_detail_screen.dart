import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../games/games_library_service.dart';
import '../games/games_models.dart';
import '../games/game_metadata_fix_dialog.dart';
import '../navigation/library_route.dart';
import '../theme/app_spacing.dart';
import '../theme/section_accent.dart';
import '../widgets/detail/detail_hero_widgets.dart';
import '../widgets/game_catalog_grid.dart';

class GameDetailScreen extends StatefulWidget {
  const GameDetailScreen({
    super.key,
    required this.client,
    required this.game,
  });

  final HomeCinemaClient client;
  final GameLibraryItem game;

  @override
  State<GameDetailScreen> createState() => _GameDetailScreenState();
}

class _GameDetailScreenState extends State<GameDetailScreen> {
  late GameLibraryItem _game;
  bool _busy = false;
  late final GameLaunchService _launch = GameLaunchService(widget.client);

  @override
  void initState() {
    super.initState();
    _game = widget.game;
    unawaited(_refreshDetail());
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _refreshDetail() async {
    try {
      final j = await widget.client.gamesDetail(_game.steamAppId);
      if (!mounted) return;
      setState(() => _game = GameLibraryItem.fromJson(j));
    } catch (_) {
      /* keep passed-in row */
    }
  }

  Future<void> _play() async {
    setState(() => _busy = true);
    final ok = await _launch.launch(_game.steamAppId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start Steam')),
      );
      return;
    }
    unawaited(_refreshDetail());
  }

  Future<void> _toggleFavorite() async {
    try {
      final j = await widget.client.gamesSetFavorite(
        _game.steamAppId,
        favorite: !_game.favorite,
      );
      if (!mounted) return;
      setState(() => _game = GameLibraryItem.fromJson(j));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  Future<void> _openFixMetadata() async {
    await openGameMetadataFixFlow(
      context,
      client: widget.client,
      game: _game,
      onGameUpdated: (updated) {
        if (!mounted) return;
        setState(() => _game = updated);
      },
    );
  }

  Future<void> _refreshMetadata() async {
    setState(() => _busy = true);
    try {
      await widget.client.gamesRefreshOne(_game.steamAppId);
      await _refreshDetail();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _flushMetadataCache() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset metadata cache?'),
        content: const Text(
          'Clears cached IGDB metadata for this game. '
          'Use Refresh metadata to fetch again from IGDB.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final raw = await widget.client.gamesFlushMetadataCache(_game.steamAppId);
      final row = raw['game'];
      if (row is Map<String, dynamic> && mounted) {
        setState(() => _game = GameLibraryItem.fromJson(row));
      } else {
        await _refreshDetail();
      }
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Metadata cache reset.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Reset metadata cache failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<String> _statsParts() {
    final parts = <String>[];
    if (_game.releaseDate != null && _game.releaseDate!.trim().isNotEmpty) {
      parts.add(_game.releaseDate!.trim());
    }
    if (_game.genres.isNotEmpty) {
      parts.add(_game.genres.take(3).join(', '));
    }
    if (_game.playCount > 0) {
      parts.add(
        '${_game.playCount} launch${_game.playCount == 1 ? '' : 'es'}',
      );
    }
    if (_game.metadataSource != null && _game.metadataSource!.isNotEmpty) {
      parts.add(_game.metadataSource!);
    }
    return parts;
  }

  @override
  Widget build(BuildContext context) {
    final accent = LibrarySection.games.accent;
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final heroUri = resolveGameHeroUri(widget.client, _game);
    final posterItem = _game.toJsonMap();
    final statsParts = _statsParts();
    final summary = _game.summary?.trim() ?? '';
    final companies = _game.companies.where((c) => c.trim().isNotEmpty).toList();
    final platforms =
        _game.platforms.where((p) => p.trim().isNotEmpty).toList();

    return Theme(
      data: themeForLibrarySection(theme, LibrarySection.games),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          title: Text(
            _game.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          backgroundColor: Colors.black,
          actions: [
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(20),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (v) {
                  if (v == 'fix') unawaited(_openFixMetadata());
                  if (v == 'refresh_meta') unawaited(_refreshMetadata());
                  if (v == 'flush_cache') unawaited(_flushMetadataCache());
                },
                itemBuilder: (ctx) => const [
                  PopupMenuItem<String>(
                    value: 'fix',
                    child: Text('Fix metadata'),
                  ),
                  PopupMenuItem<String>(
                    value: 'refresh_meta',
                    child: Text('Refresh metadata'),
                  ),
                  PopupMenuItem<String>(
                    value: 'flush_cache',
                    child: Text('Reset metadata cache'),
                  ),
                ],
              ),
          ],
        ),
        body: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Colors.black),
            CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TvShowHeroBanner(
                        client: widget.client,
                        imageUrl: heroUri,
                        title: _game.title,
                        showTitleOverlay: false,
                      ),
                      Transform.translate(
                        offset: const Offset(0, -72),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DetailMetaStrip(
                              client: widget.client,
                              posterItem: posterItem,
                              posterPlaceholder: _GamePosterPlaceholder(cs: cs),
                              children: [
                                Text(
                                  _game.title,
                                  style: theme.textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: cs.onSurface,
                                  ),
                                ),
                                if (statsParts.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    statsParts.join(' · '),
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                                if (summary.isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    summary,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      height: 1.45,
                                      color: cs.onSurface,
                                    ),
                                    maxLines: 12,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                                const SizedBox(height: 16),
                                Text(
                                  'Metadata',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: _busy
                                          ? null
                                          : () => unawaited(_openFixMetadata()),
                                      icon: const Icon(Icons.edit_outlined, size: 18),
                                      label: const Text('Fix metadata'),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed:
                                          _busy ? null : _refreshMetadata,
                                      icon: const Icon(Icons.refresh, size: 18),
                                      label: const Text('Refresh metadata'),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed:
                                          _busy ? null : _flushMetadataCache,
                                      icon: const Icon(
                                        Icons.cached_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('Reset metadata cache'),
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 10,
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                DetailPlaybackStrip(
                                  embedded: true,
                                  children: [
                                    DetailPlaybackActionButtons(
                                      children: [
                                        FilledButton.icon(
                                          onPressed: _busy ? null : _play,
                                          icon: const Icon(
                                            Icons.play_arrow,
                                            size: 20,
                                          ),
                                          label: const Text('Play in Steam'),
                                          style: FilledButton.styleFrom(
                                            backgroundColor: accent,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 18,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              _busy ? null : _toggleFavorite,
                                          icon: Icon(
                                            _game.favorite
                                                ? Icons.star
                                                : Icons.star_border,
                                            size: 18,
                                          ),
                                          label: Text(
                                            _game.favorite
                                                ? 'Favorited'
                                                : 'Favorite',
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              _busy ? null : _refreshMetadata,
                                          icon: const Icon(
                                            Icons.refresh,
                                            size: 18,
                                          ),
                                          label: const Text('Refresh metadata'),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 10,
                                            ),
                                            visualDensity: VisualDensity.compact,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            if (platforms.isNotEmpty || companies.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  AppSpacing.pageH,
                                  8,
                                  AppSpacing.pageH,
                                  0,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (platforms.isNotEmpty) ...[
                                      Text(
                                        'Platforms',
                                        style: theme.textTheme.titleSmall,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        platforms.join(', '),
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                    if (companies.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      Text(
                                        'Companies',
                                        style: theme.textTheme.titleSmall,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        companies.join(', '),
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                AppSpacing.pageH,
                                16,
                                AppSpacing.pageH,
                                32,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Install',
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  const SizedBox(height: 4),
                                  SelectableText(
                                    _game.installPath.isNotEmpty
                                        ? _game.installPath
                                        : '(unknown)',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    'Steam App ID',
                                    style: theme.textTheme.titleSmall,
                                  ),
                                  const SizedBox(height: 4),
                                  SelectableText(
                                    _game.steamAppId,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _GamePosterPlaceholder extends StatelessWidget {
  const _GamePosterPlaceholder({required this.cs});

  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: Icon(
        Icons.sports_esports_outlined,
        size: 48,
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
    );
  }
}

void openGameDetail(
  BuildContext context, {
  required HomeCinemaClient client,
  required GameLibraryItem game,
}) {
  Navigator.of(context).push(
    homeCinemaLibraryGateRoute(
      prepare: (ctx) async {
        final uri = resolveGamePosterUri(client, game);
        if (uri != null) {
          try {
            await precacheImage(NetworkImage(uri), ctx);
          } catch (_) {}
        }
      },
      destinationBuilder: (ctx) => GameDetailScreen(client: client, game: game),
      settings: RouteSettings(name: '/games/${game.steamAppId}'),
    ),
  );
}
