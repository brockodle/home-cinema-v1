import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../input/browse_grid.dart';
import '../input/browse_grid_controller.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/playback_watch_status.dart';
import '../catalog/video_resolution_badge.dart';
import '../theme/app_spacing.dart';
import '../ui/loading/cascade_reveal.dart';
import '../ui/loading/progressive_fade.dart';
import 'catalog_poster_image.dart';
import 'library/library_browse_grid_metrics.dart';
import 'library/library_home_style_poster_tile.dart';
import 'watch_status_overlay.dart';

export 'library/library_browse_grid_metrics.dart'
    show
        kLibraryPosterGridCaptionScale,
        kLibraryPosterGridCaptionScaleLegacy,
        kLibraryPosterGridTileCrossExtent,
        kLibraryPosterGridTileCrossExtentLegacy,
        LibraryBrowseGridMetrics;

/// Poster grid for deduped movie rows (same layout as the library Movies tab).
bool _movieRowPathsPending(
  Set<String> pending,
  Map<String, dynamic> item,
) {
  final v = item['_movieVariants'];
  if (v is List && v.isNotEmpty) {
    for (final e in v) {
      if (e is Map) {
        final p = normalizeCatalogRelPath('${e['path'] ?? ''}');
        if (p.isNotEmpty && pending.contains(p)) return true;
      }
    }
    return false;
  }
  final p = normalizeCatalogRelPath('${item['path'] ?? ''}');
  return p.isNotEmpty && pending.contains(p);
}

class MovieCatalogGrid extends StatelessWidget {
  const MovieCatalogGrid({
    super.key,
    required this.client,
    required this.rows,
    required this.onItemTap,
    required this.onItemSecondaryTap,
    this.pendingRelPaths,
    this.enrichBusyForItem,
    this.catalogRevision,
    this.sectionAccent,
    this.watchIndex,
    this.empty = const SizedBox.shrink(),
    this.gridController,
    this.cascadeVisibleCount,
  });

  final HomeCinemaClient client;
  final List<Map<String, dynamic>> rows;
  final void Function(BuildContext context, Map<String, dynamic> item) onItemTap;
  final void Function(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) onItemSecondaryTap;
  final Set<String>? pendingRelPaths;
  final bool Function(Map<String, dynamic> item)? enrichBusyForItem;
  final int? catalogRevision;
  final Color? sectionAccent;
  final PlaybackProgressIndex? watchIndex;
  final Widget empty;
  final BrowseGridController? gridController;
  final int? cascadeVisibleCount;

  static Widget moviePlaceholder() {
    final iconSize = 72.0 * LibraryBrowseGridMetrics.captionScale;
    return ColoredBox(
      color: const Color(0xFF1A1D28),
      child: Icon(
        Icons.movie_outlined,
        size: iconSize,
        color: const Color(0xFF8B92A8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return empty;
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
        gridController?.updateLayout(itemCount: rows.length, columnCount: cols);
        return GridView.builder(
          cacheExtent: 900,
          padding: EdgeInsets.all(gridPad),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: cross,
            mainAxisExtent: mainExtent,
            crossAxisSpacing: gutter,
            mainAxisSpacing: gutter,
          ),
          itemCount: rows.length,
          itemBuilder: (context, i) {
            final item = rows[i];
            final title = '${item['title'] ?? item['fileName'] ?? '?'}';
            final gridSub = item['gridSubtitle'];
            final subtitle = gridSub is String && gridSub.trim().isNotEmpty
                ? gridSub.trim()
                : null;
            final showPending = pendingRelPaths != null &&
                pendingRelPaths!.isNotEmpty &&
                _movieRowPathsPending(pendingRelPaths!, item);
            final showEnrichBusy =
                enrichBusyForItem?.call(item) ?? false;
            final watch = watchIndex?.displayForMovie(item) ??
                WatchDisplayState.none;
            Widget tile = InkWell(
              onTap: () => onItemTap(context, item),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ClipRect(
                      child: Stack(
                        fit: StackFit.expand,
                        clipBehavior: Clip.hardEdge,
                        children: [
                        Positioned.fill(
                          child: resolveCatalogPosterUri(client, item) != null
                              ? CatalogPosterImage(
                                  key: ValueKey<String>(
                                    catalogPosterStableWidgetKey(item),
                                  ),
                                  client: client,
                                  item: item,
                                  fit: BoxFit.cover,
                                  width: LibraryBrowseGridMetrics.posterCrossExtent,
                                  height: LibraryBrowseGridMetrics.posterCrossExtent *
                                      1.35,
                                  placeholder: moviePlaceholder(),
                                  errorPlaceholder: moviePlaceholder(),
                                )
                              : moviePlaceholder(),
                        ),
                        WatchStatusThumbnailOverlay(
                          state: watch,
                          accentColor: sectionAccent,
                        ),
                        VideoResolutionThumbnailOverlay(
                          label: resolutionLabelForMovieRow(item),
                        ),
                        if (showPending || showEnrichBusy)
                          const Positioned.fill(
                            child: ColoredBox(
                              color: Color(0x66000000),
                              child: Center(
                                child: SizedBox(
                                  width: 36,
                                  height: 36,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 3),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                  Padding(
                    padding: EdgeInsets.all(captionPad),
                    child: Column(
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: titleSize,
                            fontWeight: FontWeight.w600,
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
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
            tile = GestureDetector(
              onSecondaryTapUp: (details) {
                onItemSecondaryTap(context, details, item);
              },
              behavior: HitTestBehavior.deferToChild,
              child: tile,
            );
            final wrapped = LibraryHomeStylePosterTile(
              accentColor: sectionAccent,
              child: tile,
            );
            if (gridController != null) {
              return RepaintBoundary(
                child: BrowseGridCell(
                  controller: gridController!,
                  index: i,
                  autofocus: i == 0,
                  onActivate: () => onItemTap(context, item),
                  child: _wrapCascade(wrapped, i),
                ),
              );
            }
            return RepaintBoundary(
              child: _wrapCascade(wrapped, i),
            );
          },
        );
      },
    );
  }

  Widget _wrapCascade(Widget child, int index) {
    final count = cascadeVisibleCount;
    if (count == null) return child;
    final opacity = progressiveCascadeOpacity(
      index: index,
      visibleCount: count,
    );
    if (opacity <= 0) {
      return Opacity(opacity: 0, child: IgnorePointer(child: child));
    }
    return CascadeRevealTile(
      opacity: 1,
      animate: false,
      child: child,
    );
  }
}
