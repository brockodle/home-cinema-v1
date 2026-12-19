import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/playback_watch_status.dart';
import '../catalog/video_resolution_badge.dart';
import '../theme/section_accent.dart';
import '../widgets/catalog_poster_image.dart';
import '../widgets/library/library_home_style_poster_tile.dart';
import '../widgets/poster_quick_play_button.dart';
import '../widgets/watch_status_overlay.dart';

import '../ui/loading/progressive_fade.dart';

/// TV hub season transition phases (shared with progressive fade host).
typedef SeasonTransitionPhase = ProgressiveFadePhase;

const Duration kTvSeasonFadeOutDuration = kProgressiveFadeOutDuration;
const Duration kTvEpisodeCascadeStagger = kProgressiveCascadeStagger;
const int kTvEpisodeCascadeMaxStaggerMs = kProgressiveCascadeMaxStaggerMs;

/// Season picker — tabs shrink to fit each row and wrap to the next line.
abstract final class TvHubSeasonRowMetrics {
  static const minTabWidth = 76.0;
  static const maxTabWidth = 124.0;
  static const tabGap = 12.0;
  static const labelBlockHeight = 40.0;
  static const labelFontSizeBase = 11.0;

  /// How many season tabs fit on one row at [minTabWidth].
  static int tabsPerRow(double viewportWidth) {
    final inner = math.max(0.0, viewportWidth);
    return math.max(1, ((inner + tabGap) / (minTabWidth + tabGap)).floor());
  }

  /// Tab width for a wrapping row — sized to fill one row without overflow.
  static double tabWidth(double viewportWidth, int seasonCount) {
    final inner = math.max(0.0, viewportWidth);
    if (seasonCount <= 0) return maxTabWidth;
    final perRow = math.min(seasonCount, tabsPerRow(inner));
    final fitted = (inner - (perRow - 1) * tabGap) / perRow;
    return fitted.clamp(minTabWidth, maxTabWidth);
  }

  static int wrapRowCount(double viewportWidth, int seasonCount) {
    if (seasonCount <= 0) return 0;
    final perRow = tabsPerRow(viewportWidth);
    return (seasonCount + perRow - 1) ~/ perRow;
  }

  static double rowHeight(double tabWidth) {
    return tabWidth * 3 / 2 + labelBlockHeight;
  }

  static double labelFontSize(double tabWidth) {
    final t =
        ((tabWidth - minTabWidth) / (maxTabWidth - minTabWidth)).clamp(0.0, 1.0);
    return (labelFontSizeBase * (0.88 + 0.12 * t)).clamp(9.0, 12.0);
  }
}

/// Season picker — tabs shrink to fit each row and wrap to the next line.
class TvHubSeasonRow extends StatelessWidget {
  const TvHubSeasonRow({
    super.key,
    required this.client,
    required this.seasonKeys,
    required this.seasons,
    required this.allEpisodes,
    required this.selectedTabIndex,
    required this.fallbackPosterItem,
    required this.accentColor,
    required this.interactionsEnabled,
    required this.seasonLabel,
    required this.onSeasonSelected,
    this.watchIndex,
    this.hubRoot,
    this.onSeasonSecondaryTap,
    this.onSeasonPlay,
  });

  final HomeCinemaClient client;
  final List<int> seasonKeys;
  final Map<int, List<Map<String, dynamic>>> seasons;
  final List<Map<String, dynamic>> allEpisodes;
  final int selectedTabIndex;
  final Map<String, dynamic>? fallbackPosterItem;
  final Color accentColor;
  final bool interactionsEnabled;
  final String Function(int seasonKey) seasonLabel;
  final void Function(
    int tabIndex,
    List<Map<String, dynamic>> seasonEpisodes,
  ) onSeasonSelected;
  final PlaybackProgressIndex? watchIndex;
  final int? hubRoot;
  final void Function(
    TapUpDetails details,
    int seasonKey,
    List<Map<String, dynamic>> episodes,
  )? onSeasonSecondaryTap;
  final void Function(List<Map<String, dynamic>> seasonEpisodes)? onSeasonPlay;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final tabW =
            TvHubSeasonRowMetrics.tabWidth(constraints.maxWidth, seasonKeys.length);
        final gap = TvHubSeasonRowMetrics.tabGap;

        Widget tabAt(int tabI) {
          final sk = seasonKeys[tabI];
          final epsTab = List<Map<String, dynamic>>.from(seasons[sk] ?? []);
          return TvHubSeasonTab(
            width: tabW,
            label: seasonLabel(sk),
            selected: tabI == selectedTabIndex,
            client: client,
            seasonKey: sk,
            episodes: epsTab,
            allEpisodes: allEpisodes,
            fallbackPosterItem: fallbackPosterItem,
            accentColor: accentColor,
            interactionsEnabled: interactionsEnabled,
            onTap: () => onSeasonSelected(tabI, epsTab),
            watchIndex: watchIndex,
            hubRoot: hubRoot,
            onSecondaryTap: onSeasonSecondaryTap == null
                ? null
                : (d) => onSeasonSecondaryTap!(d, sk, epsTab),
            onPlay: onSeasonPlay == null
                ? null
                : () => onSeasonPlay!(epsTab),
          );
        }

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < seasonKeys.length; i++) tabAt(i),
          ],
        );
      },
    );
  }
}

/// One season tab (poster + label).
class TvHubSeasonTab extends StatelessWidget {
  const TvHubSeasonTab({
    super.key,
    required this.width,
    required this.label,
    required this.selected,
    required this.client,
    required this.seasonKey,
    required this.episodes,
    required this.allEpisodes,
    required this.fallbackPosterItem,
    required this.accentColor,
    required this.interactionsEnabled,
    required this.onTap,
    this.watchIndex,
    this.hubRoot,
    this.onSecondaryTap,
    this.onPlay,
  });

  final double width;
  final String label;
  final bool selected;
  final HomeCinemaClient client;
  final int seasonKey;
  final List<Map<String, dynamic>> episodes;
  final List<Map<String, dynamic>> allEpisodes;
  final Map<String, dynamic>? fallbackPosterItem;
  final Color accentColor;
  final bool interactionsEnabled;
  final VoidCallback onTap;
  final PlaybackProgressIndex? watchIndex;
  final int? hubRoot;
  final void Function(TapUpDetails details)? onSecondaryTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final labelSize = TvHubSeasonRowMetrics.labelFontSize(width);
    final seasonWatch = watchIndex?.displayForSeason(
          episodes,
          fallbackRoot: hubRoot,
        ) ??
        WatchDisplayState.none;

    return SizedBox(
      width: width,
      child: GestureDetector(
        onSecondaryTapUp: interactionsEnabled ? onSecondaryTap : null,
        behavior: HitTestBehavior.deferToChild,
        child: LibraryHomeStylePosterTile(
        accentColor: accentColor,
        interactionsEnabled: interactionsEnabled,
        child: InkWell(
          onTap: interactionsEnabled ? onTap : null,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(
                color: selected
                    ? accentColor
                    : cs.outlineVariant.withValues(alpha: 0.35),
                width: selected ? 2.5 : 1,
              ),
              color: cs.surfaceContainerHigh,
            ),
            child: Column(
              children: [
                AspectRatio(
                  aspectRatio: 2 / 3,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TvHubSeasonPoster(
                        client: client,
                        seasonKey: seasonKey,
                        episodes: episodes,
                        allEpisodes: allEpisodes,
                        fallbackPosterItem: fallbackPosterItem,
                      ),
                      WatchStatusThumbnailOverlay(
                        state: seasonWatch,
                        accentColor: accentColor,
                      ),
                      VideoResolutionThumbnailOverlay(
                        label: uniformSeasonResolutionLabel(episodes),
                      ),
                      PosterQuickPlayButton(
                        enabled: interactionsEnabled,
                        onPressed: onPlay,
                        iconSize: width * 0.38,
                        visibleOnHighlightOnly: false,
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: labelSize,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// Hub episode grid tile
class TvHubEpisodeTile extends StatelessWidget {
  const TvHubEpisodeTile({
    super.key,
    required this.title,
    required this.subhead,
    required this.snippet,
    required this.thumbUri,
    required this.accent,
    required this.scale,
    required this.titleSize,
    required this.subSize,
    required this.interactionsEnabled,
    required this.opacity,
    required this.onTap,
    this.watchState = WatchDisplayState.none,
    this.watchAccent,
    this.onSecondaryTap,
    this.onPlay,
  });

  final String title;
  final String subhead;
  final String? snippet;
  final String? thumbUri;
  final Color accent;
  final double scale;
  final double titleSize;
  final double subSize;
  final bool interactionsEnabled;
  final double opacity;
  final VoidCallback? onTap;
  final WatchDisplayState watchState;
  final Color? watchAccent;
  final void Function(TapUpDetails details)? onSecondaryTap;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final still = thumbUri != null
        ? Stack(
            fit: StackFit.expand,
            children: [
              Image.network(
                thumbUri!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => episodeStillPlaceholder(cs),
              ),
              WatchStatusThumbnailOverlay(
                state: watchState,
                accentColor: watchAccent ?? accent,
              ),
              PosterQuickPlayButton(
                enabled: interactionsEnabled,
                onPressed: onPlay,
                iconSize: 44 * scale,
                visibleOnHighlightOnly: false,
              ),
            ],
          )
        : episodeStillPlaceholder(cs);

    Widget tile = InkWell(
      onTap: interactionsEnabled ? onTap : null,
      child: Padding(
        padding: EdgeInsets.all(12 * scale),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ClipRect(child: still)),
            SizedBox(height: 8 * scale),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: titleSize,
                height: 1.2,
              ),
            ),
            if (subhead.isNotEmpty) ...[
              SizedBox(height: 4 * scale),
              Text(
                subhead,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: subSize,
                ),
              ),
            ],
            if (snippet != null) ...[
              SizedBox(height: 4 * scale),
              Text(
                snippet!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.85),
                  fontSize: subSize,
                  height: 1.25,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    tile = LibraryHomeStylePosterTile(
      accentColor: accent,
      interactionsEnabled: interactionsEnabled,
      child: tile,
    );

    tile = GestureDetector(
      onSecondaryTapUp: interactionsEnabled ? onSecondaryTap : null,
      behavior: HitTestBehavior.deferToChild,
      child: tile,
    );

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      opacity: opacity,
      child: tile,
    );
  }
}

Widget episodeStillPlaceholder(ColorScheme cs) {
  return ColoredBox(
    color: cs.surfaceContainerLow,
    child: Icon(
      Icons.movie_outlined,
      size: 40,
      color: cs.onSurfaceVariant.withValues(alpha: 0.45),
    ),
  );
}

/// Season tab poster from catalog seasonPosters or episode fallback.
class TvHubSeasonPoster extends StatelessWidget {
  const TvHubSeasonPoster({
    super.key,
    required this.client,
    required this.seasonKey,
    required this.episodes,
    this.allEpisodes,
    this.fallbackPosterItem,
  });

  final HomeCinemaClient client;
  final int seasonKey;
  /// Episodes in the selected season (fallback poster row).
  final List<Map<String, dynamic>> episodes;
  /// All show episodes — `seasonPosters[]` is shared on every row; search here first.
  final List<Map<String, dynamic>>? allEpisodes;
  final Map<String, dynamic>? fallbackPosterItem;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lookup = allEpisodes ?? episodes;
    Map<String, dynamic>? posterItem =
        seasonPosterItemForSeason(client, seasonKey, lookup);
    posterItem ??=
        firstPosterEpisode(client, episodes) ?? fallbackPosterItem;
    if (posterItem != null &&
        resolveCatalogPosterUri(client, posterItem) != null) {
      return CatalogPosterImage(
        client: client,
        item: posterItem,
        fit: BoxFit.cover,
        width: double.infinity,
        placeholder: TvBrowsePlaceholder(cs: cs),
        errorPlaceholder: TvBrowsePlaceholder(cs: cs),
      );
    }
    return TvBrowsePlaceholder(cs: cs);
  }
}

class TvBrowsePlaceholder extends StatelessWidget {
  const TvBrowsePlaceholder({super.key, required this.cs});

  final ColorScheme cs;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: Icon(
        Icons.tv_outlined,
        size: 48,
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
    );
  }
}

Color tvHubAccent(Color? screenAccent) {
  return screenAccent ?? LibrarySection.tv.accent;
}

Map<String, dynamic>? firstPosterEpisode(
  HomeCinemaClient client,
  Iterable<Map<String, dynamic>> items,
) {
  for (final e in items) {
    if (resolveCatalogPosterUri(client, e) != null) return e;
  }
  return null;
}

String? episodeOverviewSnippet(Map<String, dynamic> ep) {
  final o = ep['episodeOverview'];
  if (o is! String) return null;
  final t = o.trim();
  if (t.length < 8) return null;
  const maxLen = 160;
  if (t.length <= maxLen) return t;
  return '${t.substring(0, maxLen).trim()}…';
}
