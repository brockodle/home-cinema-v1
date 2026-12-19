import 'package:flutter/material.dart';

import '../../api/homecinema_client.dart';
import '../../api/immich_api_client.dart';
import '../../input/browse_focus_tile.dart';
import '../../theme/app_typography.dart';
import '../../theme/section_accent.dart';
import '../library/home_tile_hover_scale.dart';
import 'collection_poster_collage.dart';
import 'home_hub_metrics.dart';
import 'home_responsive_wrap.dart';

class CollectionTileData {
  const CollectionTileData({
    required this.section,
    required this.tabIndex,
    required this.label,
    required this.countLabel,
    this.collageItems = const [],
  });

  final LibrarySection section;
  final int tabIndex;
  final String label;
  final String countLabel;
  final List<Map<String, dynamic>> collageItems;
}

/// Jellyfin-style wide collection tiles for Home hub navigation.
class CollectionsStrip extends StatelessWidget {
  const CollectionsStrip({
    super.key,
    required this.client,
    required this.tiles,
    required this.onTileTap,
    this.immichClient,
  });

  final HomeCinemaClient client;
  final List<CollectionTileData> tiles;
  final ValueChanged<int> onTileTap;
  final ImmichApiClient? immichClient;

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            HomeHubMetrics.pagePaddingH,
            HomeHubMetrics.sectionPaddingTop,
            HomeHubMetrics.pagePaddingH,
            HomeHubMetrics.sectionHeaderGap,
          ),
          child: Text(
            'Collections',
            style: homeCinemaDisplayStyle(
              fontSize: HomeHubMetrics.sectionTitleSize,
              fontWeight: FontWeight.w500,
              color: onSurface,
              letterSpacing: 0.6,
            ),
          ),
        ),
        HomeUniformWrap(
          itemCount: tiles.length,
          idealItemWidth: HomeHubMetrics.collectionTileWidth,
          minItemWidth: HomeHubMetrics.minCollectionTileWidth,
          gap: HomeHubMetrics.collectionGap,
          padding: const EdgeInsets.fromLTRB(
            HomeHubMetrics.pagePaddingH,
            0,
            HomeHubMetrics.pagePaddingH,
            8,
          ),
          itemBuilder: (context, i, itemWidth) {
            final tile = tiles[i];
            return _CollectionTile(
              client: client,
              immichClient: immichClient,
              data: tile,
              width: itemWidth,
              onTap: () => onTileTap(tile.tabIndex),
            );
          },
        ),
      ],
    );
  }
}

class _CollectionTile extends StatefulWidget {
  const _CollectionTile({
    required this.client,
    required this.data,
    required this.width,
    required this.onTap,
    this.immichClient,
  });

  final HomeCinemaClient client;
  final ImmichApiClient? immichClient;
  final CollectionTileData data;
  final double width;
  final VoidCallback onTap;

  @override
  State<_CollectionTile> createState() => _CollectionTileState();
}

class _CollectionTileState extends State<_CollectionTile> {
  bool _hovered = false;
  bool _focused = false;

  bool get _highlighted => _hovered || _focused;

  @override
  Widget build(BuildContext context) {
    final accent = widget.data.section.accent;

    Widget content = ClipRect(
      child: SizedBox(
        width: widget.width,
        height: HomeHubMetrics.collectionTileHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CollectionPosterCollage(
              client: widget.client,
              items: widget.data.collageItems,
              accent: accent,
              immichClient: widget.immichClient,
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              color: Colors.black.withValues(alpha: _highlighted ? 0.35 : 0.5),
            ),
            Padding(
              padding: const EdgeInsets.all(HomeHubMetrics.collectionInnerPad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    widget.data.label,
                    style: homeCinemaDisplayStyle(
                      fontSize: HomeHubMetrics.collectionLabelSize,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.data.countLabel,
                    style: homeCinemaBodyStyle(
                      fontSize: HomeHubMetrics.collectionCountSize,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    content = HomeTileHoverScale(highlighted: _highlighted, child: content);
    content = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: content,
    );

    return BrowseFocusTile(
      onActivate: widget.onTap,
      onFocus: (f) => setState(() => _focused = f),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          child: content,
        ),
      ),
    );
  }
}
