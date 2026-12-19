import 'package:flutter/material.dart';

import '../../../api/homecinema_client.dart';
import '../../../catalog/playback_watch_status.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/section_accent.dart';
import '../../../ui/loading/masked_content_host.dart';
import '../../../widgets/alphabet_index_bar.dart';
import '../../../input/browse_grid_controller.dart';
import '../../../input/browse_grid.dart';
import '../../../widgets/movie_catalog_grid.dart';
import '../browse/library_browse_common.dart';
import '../browse/library_grid_cascade_controller.dart';
import '../browse/library_movies_browse_controller.dart';
import '../widgets/browse_error_panel.dart';
import '../widgets/browse_fallback_banner.dart';
import '../widgets/browse_letter_empty_hint.dart';
import '../widgets/browse_pager_footer.dart';

typedef MovieGridItemTap = void Function(
  BuildContext context,
  Map<String, dynamic> item,
);

typedef MovieGridSecondaryTap = void Function(
  BuildContext context,
  TapUpDetails details,
  Map<String, dynamic> item,
);

/// Flat movie browse grid — owns [LibraryMoviesBrowseController] rebuild scope.
class LibraryMoviesFlatTab extends StatefulWidget {
  const LibraryMoviesFlatTab({
    super.key,
    required this.client,
    required this.controller,
    required this.searchQuery,
    required this.catalogRevision,
    required this.pendingMetaNormPaths,
    this.enrichBusyForItem,
    required this.watchProgressIndex,
    required this.gridController,
    required this.categoryRefreshButton,
    required this.onItemTap,
    required this.onItemSecondaryTap,
    this.cascadeController,
    this.categoryRefreshActive = false,
  });

  final HomeCinemaClient client;
  final LibraryMoviesBrowseController controller;
  final String searchQuery;
  final int? catalogRevision;
  final Set<String> pendingMetaNormPaths;
  final bool Function(Map<String, dynamic> item)? enrichBusyForItem;
  final PlaybackProgressIndex watchProgressIndex;
  final BrowseGridController gridController;
  final Widget categoryRefreshButton;
  final MovieGridItemTap onItemTap;
  final MovieGridSecondaryTap onItemSecondaryTap;
  final LibraryGridCascadeController? cascadeController;
  final bool categoryRefreshActive;

  @override
  State<LibraryMoviesFlatTab> createState() => _LibraryMoviesFlatTabState();
}

class _LibraryMoviesFlatTabState extends State<LibraryMoviesFlatTab> {
  Object? _cascadeGeneration;

  void _maybeRestartCascade(
    BuildContext context,
    List<Map<String, dynamic>> rows,
    bool loading,
  ) {
    final cascade = widget.cascadeController;
    if (cascade == null || loading || rows.isEmpty) return;
    final gen = (
      widget.controller.offset,
      widget.controller.letter,
      rows.length,
      widget.searchQuery,
    );
    if (gen == _cascadeGeneration) return;
    _cascadeGeneration = gen;
    final width = MediaQuery.sizeOf(context).width;
    final cross = LibraryBrowseGridMetrics.responsiveCrossExtent(width);
    final scale = cross / LibraryBrowseGridMetrics.posterCrossExtent;
    final cols = browseGridColumnCount(
      maxWidth: width,
      maxCrossAxisExtent: cross,
      crossAxisSpacing: LibraryBrowseGridMetrics.gutter(scale),
      horizontalPadding: LibraryBrowseGridMetrics.gridPad(scale),
    );
    cascade.restart(rows.length, columnCount: cols);
  }

  @override
  Widget build(BuildContext context) {
    final accent = LibrarySection.movies.accent;
    final cascade = widget.cascadeController;
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final rows =
            filterBrowseRowsBySearch(widget.controller.rows, widget.searchQuery);
        _maybeRestartCascade(context, rows, widget.controller.loading);
        return ListenableBuilder(
          listenable: cascade ?? widget.controller,
          builder: (context, _) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.chromeH,
                    0,
                    AppSpacing.chromeH,
                    8,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: widget.categoryRefreshButton,
                  ),
                ),
                if (widget.controller.usingFallback &&
                    widget.controller.error != null)
                  BrowseFallbackBanner(error: widget.controller.error!),
                AlphabetIndexBar(
                  selectedLetter: widget.controller.letter,
                  accentColor: accent,
                  onSelected: widget.controller.setLetter,
                ),
                Expanded(
                  child: widget.controller.loading &&
                          !widget.controller.fetchedOnce
                      ? const Center(child: CircularProgressIndicator())
                      : MaskedContentHost(
                          maskVisible: widget.controller.loading &&
                              widget.controller.fetchedOnce &&
                              !(widget.categoryRefreshActive),
                          child: widget.controller.error != null &&
                                  rows.isEmpty
                              ? BrowseErrorPanel(
                                  error: widget.controller.error!,
                                  onRetry: () =>
                                      widget.controller.load(resetOffset: true),
                                )
                              : rows.isEmpty
                                  ? BrowseLetterEmptyHint(
                                      letter: widget.controller.letter,
                                      category: 'movie',
                                    )
                                  : MovieCatalogGrid(
                                      client: widget.client,
                                      rows: rows,
                                      sectionAccent: accent,
                                      pendingRelPaths:
                                          widget.pendingMetaNormPaths,
                                      enrichBusyForItem:
                                          widget.enrichBusyForItem,
                                      catalogRevision: widget.catalogRevision,
                                      watchIndex: widget.watchProgressIndex,
                                      gridController: widget.gridController,
                                      cascadeVisibleCount:
                                          cascade?.visibleCount,
                                      onItemTap: widget.onItemTap,
                                      onItemSecondaryTap:
                                          widget.onItemSecondaryTap,
                                    ),
                        ),
                ),
                BrowsePagerFooter(
                  offset: widget.controller.offset,
                  pageCount: rows.length,
                  total: widget.controller.total,
                  hasMore: widget.controller.hasMore,
                  loading: widget.controller.loading,
                  pageStep: widget.controller.pagerStep(),
                  showPagerControls: !widget.controller.pageSize.showsAll,
                  accentColor: accent,
                  onPrev: widget.controller.pagePrev,
                  onNext: widget.controller.pageNext,
                ),
              ],
            );
          },
        );
      },
    );
  }
}
