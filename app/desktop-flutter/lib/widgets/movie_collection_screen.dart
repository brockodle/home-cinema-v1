import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/metadata_rematch_dialog.dart';
import '../catalog/movie_collection_order.dart';
import '../storage/movie_collection_order_store.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'catalog_poster_image.dart';
import '../catalog/video_resolution_badge.dart';
import 'movie_catalog_grid.dart';
import 'watch_status_overlay.dart';
import '../ui/loading/fade_shell_scaffold.dart';

/// Poster / row chrome scale (original ListTile thumb was ~48×72).
const _kPosterScale = 1.25;

/// Title and subtitle scale (original ~16 / ~13).
const _kTextScale = 1.25;

/// Max width for the collection list panel (not full window).
const _kListMaxWidth = 560.0;

const _kPosterWidth = 48.0 * _kPosterScale;
const _kPosterHeight = 72.0 * _kPosterScale;
const _kTitleSize = 16.0 * _kTextScale;
const _kSubtitleSize = 13.0 * _kTextScale;
const _kDragIconSize = 24.0 * _kPosterScale;
const _kRowRadius = 12.0 * _kPosterScale;
const _kRowPadH = 10.0 * _kPosterScale;
const _kRowPadV = 8.0 * _kPosterScale;
const _kRowGap = 10.0 * _kPosterScale;

/// Full-screen vertical list of titles in one TMDB collection (manual reorder).
class MovieCollectionScreen extends StatefulWidget {
  const MovieCollectionScreen({
    super.key,
    required this.client,
    required this.title,
    required this.collectionKey,
    required this.orderStore,
    required this.rows,
    required this.onItemTap,
    required this.onItemSecondaryTap,
    this.pendingRelPaths,
    this.enrichBusyForItem,
    this.catalogActivityListenable,
    this.catalogRevision,
    this.onOrderChanged,
  });

  final HomeCinemaClient client;
  final String title;
  final String collectionKey;
  final MovieCollectionOrderStore orderStore;
  final List<Map<String, dynamic>> rows;
  final void Function(BuildContext context, Map<String, dynamic> item) onItemTap;
  final void Function(
    BuildContext context,
    TapUpDetails details,
    Map<String, dynamic> item,
  ) onItemSecondaryTap;
  final Set<String>? pendingRelPaths;
  final bool Function(Map<String, dynamic> item)? enrichBusyForItem;
  final Listenable? catalogActivityListenable;
  final int? catalogRevision;
  final VoidCallback? onOrderChanged;

  @override
  State<MovieCollectionScreen> createState() => _MovieCollectionScreenState();
}

class _MovieCollectionScreenState extends State<MovieCollectionScreen> {
  late List<Map<String, dynamic>> _rows;

  @override
  void initState() {
    super.initState();
    _rows = List<Map<String, dynamic>>.from(widget.rows);
  }

  @override
  void didUpdateWidget(covariant MovieCollectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rows != widget.rows) {
      _rows = List<Map<String, dynamic>>.from(widget.rows);
    }
  }

  bool _rowPathsPending(Map<String, dynamic> item) {
    final pending = widget.pendingRelPaths;
    if (pending == null || pending.isEmpty) return false;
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

  int? _rowYear(Map<String, dynamic> row) {
    final y = row['year'];
    if (y is num) return y.toInt();
    return null;
  }

  Future<void> _persistOrder() async {
    final keys = _rows.map(movieCollectionRowSortKey).toList();
    await widget.orderStore.writeOrder(widget.collectionKey, keys);
    widget.onOrderChanged?.call();
  }

  Future<void> _resetOrder() async {
    await widget.orderStore.clearOrder(widget.collectionKey);
    if (!mounted) return;
    setState(() {
      _rows = defaultMovieCollectionReleaseOrder(_rows);
    });
    widget.onOrderChanged?.call();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Collection order reset to release date.')),
    );
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final item = _rows.removeAt(oldIndex);
      _rows.insert(newIndex, item);
    });
    unawaited(_persistOrder());
  }

  Widget _posterThumb(
    Map<String, dynamic> item, {
    required bool showPending,
    required bool showEnrichBusy,
  }) {
    return SizedBox(
      width: _kPosterWidth,
      height: _kPosterHeight,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            resolveCatalogPosterUri(widget.client, item) != null
                ? CatalogPosterImage(
                    client: widget.client,
                    item: item,
                    fit: BoxFit.cover,
                    placeholder: MovieCatalogGrid.moviePlaceholder(),
                    errorPlaceholder: MovieCatalogGrid.moviePlaceholder(),
                  )
                : MovieCatalogGrid.moviePlaceholder(),
            VideoResolutionThumbnailOverlay(
              label: resolutionLabelForMovieRow(item),
            ),
            if (showPending || showEnrichBusy)
              const ColoredBox(
                color: Color(0x66000000),
                child: Center(
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _collectionRow({
    required int index,
    required Map<String, dynamic> item,
    required String title,
    required String? subtitle,
    required bool showPending,
    required bool showEnrichBusy,
    required ColorScheme cs,
  }) {
    Widget row = Material(
      color: cs.surfaceContainerHigh.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(_kRowRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => widget.onItemTap(context, item),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: _kRowPadH,
            vertical: _kRowPadV,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _posterThumb(
                item,
                showPending: showPending,
                showEnrichBusy: showEnrichBusy,
              ),
              SizedBox(width: _kRowGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: homeCinemaBodyStyle(
                        fontSize: _kTitleSize,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      SizedBox(height: _kRowGap * 0.35),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: homeCinemaBodyStyle(
                          fontSize: _kSubtitleSize,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: _kRowGap * 0.5),
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: EdgeInsets.all(_kRowGap * 0.4),
                  child: Icon(
                    Icons.drag_handle,
                    size: _kDragIconSize,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    row = GestureDetector(
      onSecondaryTapUp: (details) {
        widget.onItemSecondaryTap(context, details, item);
      },
      behavior: HitTestBehavior.deferToChild,
      child: row,
    );
    return row;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return FadeShellScaffold(
      extendBodyBehindAppBar: false,
      appBar: AppBar(
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: homeCinemaDisplayStyle(fontSize: 20),
        ),
        actions: [
          TextButton(
            onPressed: _rows.isEmpty ? null : _resetOrder,
            style: TextButton.styleFrom(
              textStyle: homeCinemaBodyStyle(fontSize: 16),
            ),
            child: const Text('Reset order'),
          ),
        ],
      ),
      body: _rows.isEmpty
          ? Center(
              child: Text(
                'No titles in this view.',
                style: homeCinemaBodyStyle(
                  fontSize: 18,
                  color: cs.onSurfaceVariant,
                ),
              ),
            )
          : _buildCollectionList(cs),
    );
  }

  Widget _buildCollectionList(ColorScheme cs) {
    final list = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _kListMaxWidth),
        child: ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.chromeH,
                    AppSpacing.pageV,
                    AppSpacing.chromeH,
                    AppSpacing.pageBottom,
                  ),
                  itemCount: _rows.length,
                  onReorder: _onReorder,
                  proxyDecorator: (child, index, animation) {
                    return AnimatedBuilder(
                      animation: animation,
                      builder: (context, proxyChild) {
                        final t = Curves.easeInOut.transform(animation.value);
                        return Material(
                          elevation: 6 * t,
                          color: cs.surfaceContainerHigh,
                          shadowColor: Colors.black54,
                          borderRadius: BorderRadius.circular(_kRowRadius),
                          child: proxyChild,
                        );
                      },
                      child: child,
                    );
                  },
                  itemBuilder: (context, index) {
                    final item = _rows[index];
                    final title = '${item['title'] ?? item['fileName'] ?? '?'}';
                    final gridSub = item['gridSubtitle'];
                    final subtitleParts = <String>[];
                    final year = _rowYear(item);
                    if (year != null) subtitleParts.add('$year');
                    if (gridSub is String && gridSub.trim().isNotEmpty) {
                      subtitleParts.add(gridSub.trim());
                    }
                    final subtitle =
                        subtitleParts.isEmpty ? null : subtitleParts.join(' · ');
                    final showPending = _rowPathsPending(item);
                    final showEnrichBusy =
                        widget.enrichBusyForItem?.call(item) ?? false;

                    return Padding(
                      key: ObjectKey(item),
                      padding: EdgeInsets.only(bottom: _kRowGap * 0.75),
                      child: _collectionRow(
                        index: index,
                        item: item,
                        title: title,
                        subtitle: subtitle,
                        showPending: showPending,
                        showEnrichBusy: showEnrichBusy,
                        cs: cs,
                      ),
                    );
                  },
                ),
      ),
    );
    final lk = widget.catalogActivityListenable;
    if (lk == null) return list;
    return ListenableBuilder(
      listenable: lk,
      builder: (context, _) => list,
    );
  }
}
