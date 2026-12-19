import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../games/games_models.dart';
import '../input/browse_grid.dart';
import '../input/browse_grid_controller.dart';
import '../widgets/catalog_poster_image.dart';
import '../widgets/library/library_browse_grid_metrics.dart';
import '../widgets/library/library_home_style_poster_tile.dart';

class GameCatalogGrid extends StatelessWidget {
  const GameCatalogGrid({
    super.key,
    required this.client,
    required this.games,
    required this.onGameTap,
    this.onGameSecondaryTap,
    this.gridController,
    this.sectionAccent,
    this.empty = const SizedBox.shrink(),
  });

  final HomeCinemaClient client;
  final List<GameLibraryItem> games;
  final void Function(BuildContext context, GameLibraryItem game) onGameTap;
  final void Function(
    BuildContext context,
    TapUpDetails details,
    GameLibraryItem game,
  )? onGameSecondaryTap;
  final BrowseGridController? gridController;
  final Color? sectionAccent;
  final Widget empty;

  static Widget gamePlaceholder() {
    final iconSize = 72.0 * LibraryBrowseGridMetrics.captionScale;
    return ColoredBox(
      color: const Color(0xFF1A1D28),
      child: Icon(
        Icons.sports_esports_outlined,
        size: iconSize,
        color: const Color(0xFF8B92A8),
      ),
    );
  }

  Map<String, dynamic> _itemMap(GameLibraryItem g) => g.toJsonMap();

  @override
  Widget build(BuildContext context) {
    if (games.isEmpty) return empty;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cross = LibraryBrowseGridMetrics.responsiveCrossExtent(
          constraints.maxWidth,
        );
        final scale = cross / LibraryBrowseGridMetrics.posterCrossExtent;
        final gutter = LibraryBrowseGridMetrics.gutter(scale);
        final gridPad = LibraryBrowseGridMetrics.gridPad(scale);
        final captionPad = LibraryBrowseGridMetrics.captionPad(scale);
        final titleSize = LibraryBrowseGridMetrics.titleSize(scale);
        final subtitleSize = LibraryBrowseGridMetrics.subtitleSize(scale);
        final mainExtent =
            LibraryBrowseGridMetrics.mainAxisForCrossExtent(cross);
        final cols = browseGridColumnCount(
          maxWidth: constraints.maxWidth,
          maxCrossAxisExtent: cross,
          crossAxisSpacing: gutter,
          horizontalPadding: gridPad,
        );
        gridController?.updateLayout(itemCount: games.length, columnCount: cols);

        return GridView.builder(
          cacheExtent: 900,
          padding: EdgeInsets.all(gridPad),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: cross,
            mainAxisExtent: mainExtent,
            crossAxisSpacing: gutter,
            mainAxisSpacing: gutter,
          ),
          itemCount: games.length,
          itemBuilder: (context, i) {
            final game = games[i];
            final item = _itemMap(game);
            final subtitle = game.genres.isNotEmpty
                ? game.genres.take(2).join(' · ')
                : null;
            Widget tile = InkWell(
              onTap: () => onGameTap(context, game),
              onSecondaryTapUp: onGameSecondaryTap == null
                  ? null
                  : (details) => onGameSecondaryTap!(context, details, game),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Positioned.fill(
                          child: catalogPosterFetchUris(client, item).isNotEmpty
                              ? CatalogPosterImage(
                                  client: client,
                                  item: item,
                                  fit: BoxFit.cover,
                                  placeholder: gamePlaceholder(),
                                  errorPlaceholder: gamePlaceholder(),
                                )
                              : gamePlaceholder(),
                        ),
                        if (game.favorite)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Icon(
                              Icons.star,
                              size: 18,
                              color: sectionAccent ?? Colors.amber,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.all(captionPad),
                    child: Column(
                      children: [
                        Text(
                          game.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: titleSize,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                          strutStyle: StrutStyle(
                            fontSize: titleSize,
                            height: 1.2,
                            forceStrutHeight: true,
                          ),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: subtitleSize,
                              height: 1.2,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            strutStyle: StrutStyle(
                              fontSize: subtitleSize,
                              height: 1.2,
                              forceStrutHeight: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );

            tile = LibraryHomeStylePosterTile(
              accentColor: sectionAccent,
              child: tile,
            );

            if (gridController != null) {
              return RepaintBoundary(
                child: BrowseGridCell(
                  controller: gridController!,
                  index: i,
                  autofocus: i == 0,
                  onActivate: () => onGameTap(context, game),
                  child: tile,
                ),
              );
            }

            return RepaintBoundary(child: tile);
          },
        );
      },
    );
  }
}

String? resolveGamePosterUri(
  HomeCinemaClient client,
  GameLibraryItem game,
) {
  final uris = catalogPosterFetchUris(client, game.toJsonMap());
  return uris.isNotEmpty ? uris.first : null;
}

String? resolveGameHeroUri(
  HomeCinemaClient client,
  GameLibraryItem game,
) {
  final cached = resolveCatalogCachedImageUri(client, game.heroLocalKey);
  if (cached != null) return cached;
  final raw = game.heroUrl;
  if (raw != null && isAllowedRemotePosterUrl(raw)) return raw;
  return resolveGamePosterUri(client, game);
}
