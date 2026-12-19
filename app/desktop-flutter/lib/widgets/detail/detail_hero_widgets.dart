import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../api/homecinema_client.dart';
import '../../catalog/catalog_poster_uri.dart';
import '../../theme/app_spacing.dart';
import '../catalog_poster_image.dart';
import '../homecinema_remote_image.dart';

/// TMDB title logo with ghost title + spinner until the first frame loads.
class CatalogHeroLogo extends StatefulWidget {
  const CatalogHeroLogo({
    super.key,
    required this.client,
    required this.url,
    required this.title,
    required this.maxHeight,
    required this.maxWidth,
    required this.titleColor,
    required this.dimmerTitleColor,
  });

  final HomeCinemaClient client;
  final String url;
  final String title;
  final double maxHeight;
  final double maxWidth;
  final Color titleColor;
  final Color dimmerTitleColor;

  @override
  State<CatalogHeroLogo> createState() => _CatalogHeroLogoState();
}

class _CatalogHeroLogoState extends State<CatalogHeroLogo> {
  bool _decoded = false;

  @override
  void didUpdateWidget(covariant CatalogHeroLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _decoded = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final headline = Theme.of(context).textTheme.headlineSmall;
    final ghost = widget.title.trim().isNotEmpty
        ? Text(
            widget.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: headline?.copyWith(
              color: widget.dimmerTitleColor,
              fontWeight: FontWeight.w800,
              height: 1.15,
            ),
          )
        : null;
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: widget.maxHeight,
          maxWidth: widget.maxWidth,
        ),
        child: Stack(
          alignment: Alignment.centerLeft,
          clipBehavior: Clip.none,
          children: [
            HomeCinemaRemoteImage(
              client: widget.client,
              url: widget.url,
              fit: BoxFit.contain,
              alignment: Alignment.centerLeft,
              filterQuality: FilterQuality.medium,
              fetchTimeout: const Duration(seconds: 45),
              placeholder: const SizedBox.shrink(),
              onLoaded: () {
                if (mounted) setState(() => _decoded = true);
              },
              error: Text(
                widget.title.isEmpty ? 'Details' : widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: headline?.copyWith(
                  color: widget.titleColor,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                ),
              ),
            ),
            if (!_decoded && ghost != null) ghost,
            if (!_decoded)
              Positioned(
                right: 0,
                top: 0,
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: widget.titleColor.withValues(alpha: 0.85),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Logo or title anchored at the top-left of a hero banner.
class HeroLogoOverlay extends StatelessWidget {
  const HeroLogoOverlay({
    super.key,
    required this.client,
    this.logoUrl,
    required this.title,
    this.maxLogoHeight = 72,
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 0),
  });

  final HomeCinemaClient client;
  final String? logoUrl;
  final String title;
  final double maxLogoHeight;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    return Positioned(
      top: padding.top,
      left: padding.left,
      right: padding.right,
      child: logoUrl != null
          ? CatalogHeroLogo(
              client: client,
              url: logoUrl!,
              title: title,
              maxHeight: maxLogoHeight,
              maxWidth: math.min(420, screenW * 0.75),
              titleColor: Colors.white,
              dimmerTitleColor: Colors.white.withValues(alpha: 0.45),
            )
          : Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                    shadows: const [
                      Shadow(
                        color: Colors.black54,
                        blurRadius: 12,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
            ),
    );
  }
}

/// Bottom fade on hero imagery for readable content below.
class HeroBottomVignette extends StatelessWidget {
  const HeroBottomVignette({
    super.key,
    required this.heroHeight,
    this.heightFactor = 0.65,
    this.endColor = Colors.black,
  });

  final double heroHeight;
  final double heightFactor;
  /// Terminal gradient color — must match the page underlay beneath the hero.
  final Color endColor;

  @override
  Widget build(BuildContext context) {
    final mid = Color.lerp(endColor, Colors.black, 0.15) ?? endColor;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: heroHeight * heightFactor,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.transparent,
              mid.withValues(alpha: 0.35),
              mid.withValues(alpha: 0.82),
              endColor,
            ],
            stops: const [0.0, 0.35, 0.72, 1.0],
          ),
        ),
      ),
    );
  }
}

/// Near-black page fill derived from a sampled show accent (vignette-safe).
Color heroUnderlayFromAccent(Color? accent, {double accentMix = 0.12}) {
  if (accent == null) return Colors.black;
  return Color.lerp(Colors.black, accent, accentMix.clamp(0.0, 1.0)) ??
      Colors.black;
}

/// Full-bleed TV show hero (16:9, max ~850px tall) with logo and vignette.
///
/// TVDB type-3 fanart is typically 1920×1080; height is capped at [maxHeight]
/// and by viewport width × 9/16 so the crop stays 16:9.
class TvShowHeroBanner extends StatelessWidget {
  const TvShowHeroBanner({
    super.key,
    required this.client,
    this.imageUrl,
    this.logoUrl,
    required this.title,
    this.maxHeight = 850,
    this.loading = false,
    this.showTitleOverlay = true,
    this.vignetteEndColor = Colors.black,
  });

  final HomeCinemaClient client;
  final String? imageUrl;
  final String? logoUrl;
  final String title;
  final double maxHeight;
  final bool loading;
  final bool showTitleOverlay;
  final Color vignetteEndColor;

  @override
  Widget build(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    final height = math.min(maxHeight, screenW * 9 / 16);
    return ClipRect(
      child: SizedBox(
        width: double.infinity,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            if (imageUrl != null)
              HomeCinemaRemoteImage(
                client: client,
                url: imageUrl!,
                fit: BoxFit.cover,
                alignment: Alignment.center,
                filterQuality: FilterQuality.high,
                fillParent: true,
                placeholder: const ColoredBox(color: Color(0xFF12141C)),
                error: const ColoredBox(color: Color(0xFF12141C)),
              )
            else
              const ColoredBox(color: Color(0xFF12141C)),
            if (loading && imageUrl == null)
              Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                ),
              ),
            HeroBottomVignette(
              heroHeight: height,
              heightFactor: 0.55,
              endColor: vignetteEndColor,
            ),
            if (showTitleOverlay)
              HeroLogoOverlay(
                client: client,
                logoUrl: logoUrl,
                title: title,
              ),
          ],
        ),
      ),
    );
  }
}

/// Poster-left metadata row used on detail and hub screens.
class DetailMetaStrip extends StatelessWidget {
  const DetailMetaStrip({
    super.key,
    required this.client,
    this.posterItem,
    required this.children,
    this.posterWidth = 144,
    this.posterHeight = 216,
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.pageH,
      0,
      AppSpacing.pageH,
      12,
    ),
    this.posterPlaceholder,
  });

  final HomeCinemaClient client;
  final Map<String, dynamic>? posterItem;
  final List<Widget> children;
  final double posterWidth;
  final double posterHeight;
  final EdgeInsets padding;
  final Widget? posterPlaceholder;

  @override
  Widget build(BuildContext context) {
    final hasPoster =
        posterItem != null &&
        resolveCatalogPosterUri(client, posterItem!) != null;
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: posterWidth,
              height: posterHeight,
              child: hasPoster
                  ? CatalogPosterImage(
                      client: client,
                      item: posterItem!,
                      fit: BoxFit.cover,
                      placeholder: posterPlaceholder ??
                          const ColoredBox(color: Color(0xFF1A1D28)),
                      errorPlaceholder: posterPlaceholder ??
                          const ColoredBox(color: Color(0xFF1A1D28)),
                    )
                  : posterPlaceholder ??
                      const ColoredBox(color: Color(0xFF1A1D28)),
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

/// Playback options + action buttons on detail/hub screens.
///
/// When [embedded] is true, controls sit inside [DetailMetaStrip] with intrinsic
/// button widths instead of full-bleed strips below the summary.
class DetailPlaybackStrip extends StatelessWidget {
  const DetailPlaybackStrip({
    super.key,
    this.playbackOptions,
    this.libraryFileSection,
    this.children = const [],
    this.padding = const EdgeInsets.fromLTRB(
      AppSpacing.pageH,
      4,
      AppSpacing.pageH,
      16,
    ),
    this.embedded = false,
  });

  final Widget? playbackOptions;
  final Widget? libraryFileSection;
  final List<Widget> children;
  final EdgeInsets padding;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    if (playbackOptions == null &&
        libraryFileSection == null &&
        children.isEmpty) {
      return const SizedBox.shrink();
    }
    final column = Column(
      crossAxisAlignment:
          embedded ? CrossAxisAlignment.start : CrossAxisAlignment.stretch,
      children: [
        if (playbackOptions != null) playbackOptions!,
        if (libraryFileSection != null) libraryFileSection!,
        ...children,
      ],
    );
    if (embedded) return column;
    return Padding(padding: padding, child: column);
  }
}

/// Compact play / stream / cast buttons for embedded summary playback.
class DetailPlaybackActionButtons extends StatelessWidget {
  const DetailPlaybackActionButtons({
    super.key,
    required this.children,
    this.spacing = 8,
  });

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(height: spacing),
          children[i],
        ],
      ],
    );
  }
}
