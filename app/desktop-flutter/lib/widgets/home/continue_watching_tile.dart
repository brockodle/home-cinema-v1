import 'package:flutter/material.dart';

import '../../api/homecinema_client.dart';
import '../../catalog/catalog_poster_uri.dart';
import '../../input/browse_focus_tile.dart';
import '../../theme/app_typography.dart';
import '../../theme/section_accent.dart';
import '../catalog_poster_image.dart';
import '../homecinema_remote_image.dart';
import '../library/home_tile_hover_scale.dart';
import '../watch_progress_bar.dart';
import 'home_hub_metrics.dart';

class ContinueWatchingTile extends StatefulWidget {
  const ContinueWatchingTile({
    super.key,
    required this.client,
    required this.catalogItem,
    required this.title,
    required this.subtitle,
    required this.positionSec,
    required this.durationSec,
    required this.isTv,
    required this.onTap,
    this.onCast,
    this.onRemove,
    this.tileWidth,
  });

  final HomeCinemaClient client;
  final Map<String, dynamic> catalogItem;
  final String title;
  final String subtitle;
  final double positionSec;
  final double durationSec;
  final bool isTv;
  final VoidCallback onTap;
  final VoidCallback? onCast;
  final VoidCallback? onRemove;
  final double? tileWidth;

  @override
  State<ContinueWatchingTile> createState() => _ContinueWatchingTileState();
}

class _ContinueWatchingTileState extends State<ContinueWatchingTile> {
  bool _hovered = false;
  bool _focused = false;

  bool get _highlighted => _hovered || _focused;

  @override
  Widget build(BuildContext context) {
    final accent = LibrarySection.home.accent;
    final progress = widget.durationSec > 0
        ? widget.positionSec / widget.durationSec
        : 0.0;
    final posterW = widget.tileWidth ?? HomeHubMetrics.cwThumbnailWidth;
    final posterH = HomeHubMetrics.cwThumbnailHeight;

    Widget poster = ClipRect(
      child: SizedBox(
        width: posterW,
        height: posterH,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildThumbnail(),
            WatchProgressBar(
              value: progress,
              color: accent,
              height: 4,
            ),
            if (_highlighted) ...[
              Positioned(
                top: 10,
                right: 10,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.onCast != null)
                      _overlayIcon(
                        icon: Icons.cast,
                        onPressed: widget.onCast!,
                      ),
                    if (widget.onRemove != null) ...[
                      const SizedBox(width: 8),
                      _overlayIcon(
                        icon: Icons.close,
                        onPressed: widget.onRemove!,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );

    poster = HomeTileHoverScale(highlighted: _highlighted, child: poster);

    return SizedBox(
      width: posterW,
      child: BrowseFocusTile(
        onActivate: widget.onTap,
        onFocus: (f) => setState(() => _focused = f),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                poster,
                SizedBox(height: HomeHubMetrics.cwCaptionGap),
                Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: homeCinemaBodyStyle(
                    fontSize: HomeHubMetrics.bodyTitleSize,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                if (widget.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: homeCinemaBodyStyle(
                      fontSize: HomeHubMetrics.bodySubtitleSize,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant,
                    ),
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

  String? _primaryThumbUri() {
    final item = widget.catalogItem;
    if (widget.isTv) {
      final still = resolveEpisodeStillUri(widget.client, item);
      if (still != null && still.isNotEmpty) return still;
      final backdrop = resolveCatalogBackdropUri(widget.client, item);
      if (backdrop != null && backdrop.isNotEmpty) return backdrop;
      return resolveCatalogPosterUri(widget.client, item);
    }
    final backdrop = resolveCatalogBackdropUri(widget.client, item);
    if (backdrop != null && backdrop.isNotEmpty) return backdrop;
    return resolveCatalogPosterUri(widget.client, item);
  }

  Widget _buildThumbnail() {
    final item = widget.catalogItem;
    final hasPoster = resolveCatalogPosterUri(widget.client, item) != null;
    final primary = _primaryThumbUri();
    if (primary == null && !hasPoster) return _placeholder();

    return Stack(
      fit: StackFit.expand,
      children: [
        if (hasPoster)
          CatalogPosterImage(
            client: widget.client,
            item: item,
            fit: BoxFit.cover,
            placeholder: _placeholder(),
            errorPlaceholder: _placeholder(),
          )
        else
          _placeholder(),
        if (primary != null &&
            primary != resolveCatalogPosterUri(widget.client, item))
          HomeCinemaRemoteImage(
            client: widget.client,
            url: primary,
            fit: BoxFit.cover,
            fillParent: true,
            placeholder: const SizedBox.shrink(),
            error: const SizedBox.shrink(),
          ),
      ],
    );
  }

  Widget _placeholder() {
    return const ColoredBox(
      color: Color(0xFF1A1D28),
      child: Center(
        child: Icon(Icons.movie_outlined, color: Color(0xFF8B92A8), size: 48),
      ),
    );
  }

  Widget _overlayIcon({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, size: 22, color: Colors.white),
        ),
      ),
    );
  }
}
