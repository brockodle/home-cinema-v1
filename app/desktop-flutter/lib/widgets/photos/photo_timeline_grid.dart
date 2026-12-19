import 'package:flutter/material.dart';

import '../../api/immich_api_client.dart';
import '../../input/browse_grid.dart';
import '../../input/browse_grid_controller.dart';
import '../../photos/photos_models.dart';
import '../../theme/section_accent.dart';
import '../library/library_browse_grid_metrics.dart';
import '../library/library_home_style_poster_tile.dart';
import 'immich_remote_image.dart';

class PhotoTimelineGrid extends StatelessWidget {
  const PhotoTimelineGrid({
    super.key,
    required this.client,
    required this.assets,
    required this.onAssetTap,
    this.gridController,
    this.sectionAccent,
    this.empty = const SizedBox.shrink(),
  });

  final ImmichApiClient client;
  final List<ImmichAsset> assets;
  final void Function(BuildContext context, ImmichAsset asset, int index)
      onAssetTap;
  final BrowseGridController? gridController;
  final Color? sectionAccent;
  final Widget empty;

  static Widget photoPlaceholder() {
    return const ColoredBox(
      color: Color(0xFF1A1D28),
      child: Icon(
        Icons.photo_outlined,
        size: 48,
        color: Color(0xFF8B92A8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (assets.isEmpty) return empty;
    return LayoutBuilder(
      builder: (context, constraints) {
        final cross = LibraryBrowseGridMetrics.responsiveCrossExtent(
          constraints.maxWidth,
        );
        final scale = cross / LibraryBrowseGridMetrics.posterCrossExtent;
        final gutter = LibraryBrowseGridMetrics.gutter(scale);
        final gridPad = LibraryBrowseGridMetrics.gridPad(scale);
        final mainExtent =
            LibraryBrowseGridMetrics.mainAxisForCrossExtent(cross);
        final cols = browseGridColumnCount(
          maxWidth: constraints.maxWidth,
          maxCrossAxisExtent: cross,
          crossAxisSpacing: gutter,
          horizontalPadding: gridPad,
        );
        gridController?.updateLayout(itemCount: assets.length, columnCount: cols);

        return GridView.builder(
          cacheExtent: 900,
          padding: EdgeInsets.all(gridPad),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: cross,
            mainAxisExtent: mainExtent,
            crossAxisSpacing: gutter,
            mainAxisSpacing: gutter,
          ),
          itemCount: assets.length,
          itemBuilder: (context, i) {
            final asset = assets[i];
            Widget tile = InkWell(
              onTap: () => onAssetTap(context, asset, i),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ImmichRemoteImage(
                      client: client,
                      assetId: asset.id,
                      fit: BoxFit.cover,
                      placeholder: photoPlaceholder(),
                      error: photoPlaceholder(),
                    ),
                  ),
                ],
              ),
            );
            tile = LibraryHomeStylePosterTile(
              accentColor: sectionAccent ?? LibrarySection.photos.accent,
              child: tile,
            );
            tile = RepaintBoundary(child: tile);
            if (gridController != null) {
              return BrowseGridCell(
                controller: gridController!,
                index: i,
                autofocus: i == 0,
                onActivate: () => onAssetTap(context, asset, i),
                child: tile,
              );
            }
            return tile;
          },
        );
      },
    );
  }
}
