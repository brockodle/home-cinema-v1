import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/cast_display.dart';
import '../catalog/catalog_poster_uri.dart';
import '../catalog/metadata_translate_actions.dart';
import '../catalog/text_language_heuristic.dart';
import '../catalog/translate_scope_menu.dart';
import '../playback/playback_chapter.dart';
import '../theme/app_spacing.dart';
import 'cast_headshot_row.dart';
import 'metadata_chip_row.dart';
import 'player_chapters_strip.dart';

/// Two-column metadata panel below the in-player video (TV episodes + movies).
class PlayerTheaterDetailPanel extends StatelessWidget {
  const PlayerTheaterDetailPanel({
    super.key,
    required this.client,
    required this.meta,
    required this.fallbackPathLabel,
    this.onOpenTvShowHub,
    this.onOpenTvEpisodeDetail,
    this.stackBreakpoint = 900,
    this.availableTranslateScopes = const {},
    this.onTranslateScopeSelected,
    this.translateBusy = false,
    this.translateScopeOrder,
    this.chapters = const [],
    this.libraryRootId = 0,
    this.relativePath = '',
    this.onChapterSelected,
  });

  final HomeCinemaClient client;
  final Map<String, dynamic> meta;
  final String fallbackPathLabel;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> meta, {
    int? initialSeasonSortKey,
  })? onOpenTvShowHub;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> meta,
  )? onOpenTvEpisodeDetail;
  final double stackBreakpoint;
  final Set<MetadataTranslateScope> availableTranslateScopes;
  final ValueChanged<MetadataTranslateScope>? onTranslateScopeSelected;
  final bool translateBusy;
  final List<MetadataTranslateScope>? translateScopeOrder;
  final List<PlaybackChapter> chapters;
  final int libraryRootId;
  final String relativePath;
  final ValueChanged<PlaybackChapter>? onChapterSelected;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tv = metaLooksLikeTv(meta);

    // Fill the episode-page remainder (Expanded parent) so Soft Stack has no
    // hard black cutoff under the description — surface color runs to the
    // window edge; content scrolls when taller than the pane.
    return ColoredBox(
      color: cs.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stack = constraints.maxWidth < stackBreakpoint;
          final body = tv
              ? _tvLayout(context, stack: stack)
              : _movieLayout(context, stack: stack);
          final column = (chapters.isEmpty || onChapterSelected == null)
              ? body
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PlayerChaptersStrip(
                      client: client,
                      rootId: libraryRootId,
                      relativePath: relativePath.isNotEmpty
                          ? relativePath
                          : fallbackPathLabel,
                      chapters: chapters,
                      onChapterSelected: onChapterSelected!,
                    ),
                    body,
                  ],
                );
          final padded = Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.detailHeroH,
              16,
              AppSpacing.detailHeroH,
              20,
            ),
            child: column,
          );
          if (!constraints.hasBoundedHeight ||
              !constraints.maxHeight.isFinite) {
            return SizedBox(width: double.infinity, child: padded);
          }
          return SizedBox(
            width: double.infinity,
            height: constraints.maxHeight,
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: padded,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _tvLayout(BuildContext context, {required bool stack}) {
    final unmatched = meta['unmatched'] == true;
    final epTitle =
        '${meta['episodeTitle'] ?? meta['episode_title'] ?? ''}'.trim();
    final showName =
        '${meta['tvShowTitle'] ?? meta['title'] ?? ''}'.trim();
    final primaryTitle = epTitle.isNotEmpty
        ? epTitle
        : (showName.isNotEmpty ? showName : fallbackPathLabel);
    final seasonEpisode =
        tvSeasonEpisodeNumbers(meta, relativePath: fallbackPathLabel);
    final seasonNum = seasonEpisode.$1;
    final episodeNum = seasonEpisode.$2;
    final epOverview =
        '${meta['episodeOverview'] ?? meta['episode_overview'] ?? ''}'.trim();
    final showOverview = '${meta['overview'] ?? ''}'.trim();
    final desc = epOverview.isNotEmpty ? epOverview : showOverview;
    final stillUri = resolveEpisodeStillUri(client, meta);
    final fallbackPoster = resolveCatalogPosterUri(client, meta);
    final thumbUri = stillUri ?? fallbackPoster;
    final cast = parseTopCast(meta['topCast']);
    final genres = genreNamesList(meta);
    final factChips = _factChips(
      airDate: episodeAirDateLabel(meta),
      runtime: formatRuntimeLabel(meta),
      contentRating: '${meta['contentRating'] ?? ''}'.trim(),
      vote: meta['voteAverage'],
      voteCount: meta['voteCount'],
    );
    final showOverviewDistinct = showOverview.isNotEmpty &&
        epOverview.isNotEmpty &&
        showOverview.replaceAll(RegExp(r'\s+'), ' ') !=
            epOverview.replaceAll(RegExp(r'\s+'), ' ');

    final left = _textColumn(
      context,
      unmatched: unmatched,
      showName: showName.isNotEmpty && epTitle.isNotEmpty ? showName : null,
      title: primaryTitle,
      seasonEpisode: _seasonEpisodeLine(
        context,
        seasonNum: seasonNum,
        episodeNum: episodeNum,
      ),
      synopsis: desc,
      factChips: factChips,
      seriesOverviewExcerpt: showOverviewDistinct ? showOverview : null,
      showTranslate:
          onTranslateScopeSelected != null &&
          (metaLooksLikeTv(meta)
              ? catalogTvShowSupportsEnglishTranslation(meta, [meta])
              : catalogItemSupportsEnglishTranslation(meta)),
    );

    final art = _artImage(context, thumbUri, width: 280, height: 158);
    final sidebar = _sidebarExtras(context, genres: genres);
    final castSection = _castSection(context, cast);

    if (stack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (art != null) ...[art, const SizedBox(height: 16)],
          left,
          if (sidebar != null) ...[const SizedBox(height: 16), sidebar],
          if (castSection != null) ...[const SizedBox(height: 16), castSection],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: left),
            const SizedBox(width: 24),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (art != null) art,
                  if (sidebar != null) ...[
                    if (art != null) const SizedBox(height: 14),
                    sidebar,
                  ],
                ],
              ),
            ),
          ],
        ),
        if (castSection != null) ...[const SizedBox(height: 18), castSection],
      ],
    );
  }

  Widget _movieLayout(BuildContext context, {required bool stack}) {
    final unmatched = meta['unmatched'] == true;
    final title = '${meta['title'] ?? ''}'.trim();
    final year = meta['year'];
    final tagline = '${meta['tagline'] ?? ''}'.trim();
    final overview = '${meta['overview'] ?? ''}'.trim();
    final posterUri = resolveCatalogPosterUri(client, meta);
    final cast = parseTopCast(meta['topCast']);
    final genres = genreNamesList(meta);
    final factChips = _factChips(
      airDate: movieReleaseDateLabel(meta),
      runtime: formatRuntimeLabel(meta),
      contentRating: '${meta['contentRating'] ?? ''}'.trim(),
      vote: meta['voteAverage'],
      voteCount: meta['voteCount'],
      dateLabel: 'Released',
    );

    final yearLine = year != null
        ? Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '$year',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          )
        : null;

    final left = _textColumn(
      context,
      unmatched: unmatched,
      title: title.isEmpty ? fallbackPathLabel : title,
      belowTitle: yearLine,
      tagline: tagline.isNotEmpty ? tagline : null,
      synopsis: overview,
      factChips: factChips,
      showTranslate:
          onTranslateScopeSelected != null &&
          catalogItemSupportsEnglishTranslation(meta),
    );

    final art = _artImage(context, posterUri, width: 160, height: 240);
    final sidebar = _sidebarExtras(context, genres: genres);
    final castSection = _castSection(context, cast);

    if (stack) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (art != null) ...[art, const SizedBox(height: 16)],
          left,
          if (sidebar != null) ...[const SizedBox(height: 16), sidebar],
          if (castSection != null) ...[const SizedBox(height: 16), castSection],
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(flex: 6, child: left),
            const SizedBox(width: 24),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (art != null) art,
                  if (sidebar != null) ...[
                    if (art != null) const SizedBox(height: 14),
                    sidebar,
                  ],
                ],
              ),
            ),
          ],
        ),
        if (castSection != null) ...[const SizedBox(height: 18), castSection],
      ],
    );
  }

  Widget _textColumn(
    BuildContext context, {
    required bool unmatched,
    String? showName,
    required String title,
    Widget? seasonEpisode,
    Widget? belowTitle,
    String? tagline,
    required String synopsis,
    required List<String> factChips,
    String? seriesOverviewExcerpt,
    bool showTranslate = false,
  }) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (unmatched) ...[
          Text(
            'No TMDB match for filename — showing raw path.',
            style: TextStyle(color: cs.error, fontSize: 12),
          ),
          const SizedBox(height: 8),
        ],
        if (showName != null) ...[
          Text(
            showName,
            style: tt.titleMedium?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          title,
          style: tt.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                height: 1.15,
              ),
        ),
        if (seasonEpisode != null) seasonEpisode,
        if (belowTitle != null) belowTitle,
        if (tagline != null && tagline.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            tagline,
            style: tt.titleSmall?.copyWith(
                  color: cs.primary,
                  fontStyle: FontStyle.italic,
                ),
          ),
        ],
        if (synopsis.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            synopsis,
            style: const TextStyle(fontSize: 15, height: 1.5),
          ),
        ],
        if (showTranslate) ...[
          const SizedBox(height: 12),
          TranslateScopeMenu(
            enabled: !translateBusy,
            busy: translateBusy,
            availableScopes: availableTranslateScopes,
            scopeOrder: translateScopeOrder ?? tvTranslateScopeDisplayOrder,
            onScopeSelected: onTranslateScopeSelected!,
          ),
        ],
        if (factChips.isNotEmpty) ...[
          const SizedBox(height: 14),
          MetadataChipRow(labels: factChips),
        ],
        if (seriesOverviewExcerpt != null) ...[
          const SizedBox(height: 14),
          Text(
            'Series overview',
            style: tt.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            seriesOverviewExcerpt,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  Widget? _artImage(
    BuildContext context,
    String? imageUri, {
    required double width,
    required double height,
  }) {
    if (imageUri == null) return null;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        imageUri,
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      ),
    );
  }

  Widget? _sidebarExtras(
    BuildContext context, {
    required List<String> genres,
  }) {
    if (genres.isEmpty) return null;
    return MetadataChipRow(labels: genres, dense: true);
  }

  Widget? _castSection(BuildContext context, List<Map<String, String>> cast) {
    if (cast.isEmpty) return null;
    return CastHeadshotRow(
      client: client,
      cast: cast,
      avatarSize: 72,
      itemWidth: 92,
      height: 168,
    );
  }

  List<String> _factChips({
    String? airDate,
    String? runtime,
    String? contentRating,
    dynamic vote,
    dynamic voteCount,
    String dateLabel = 'Aired',
  }) {
    final out = <String>[];
    if (airDate != null && airDate.isNotEmpty) {
      out.add('$dateLabel $airDate');
    }
    if (runtime != null && runtime.isNotEmpty) out.add(runtime);
    if (contentRating != null && contentRating.isNotEmpty) {
      out.add(contentRating);
    }
    if (vote is num && vote > 0) {
      final vc = formatVoteCount(voteCount);
      out.add(vc != null ? '★ ${vote.toStringAsFixed(1)} · $vc' : '★ ${vote.toStringAsFixed(1)}');
    }
    return out;
  }

  Widget _seasonEpisodeLine(
    BuildContext context, {
    required int? seasonNum,
    required int? episodeNum,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final variant = scheme.onSurfaceVariant;
    final ts = Theme.of(context).textTheme.titleSmall;
    final muted = ts?.copyWith(
          color: variant,
          fontWeight: FontWeight.w500,
          fontSize: 15,
        ) ??
        TextStyle(color: variant, fontSize: 15, fontWeight: FontWeight.w500);
    final linkStyle = ts?.copyWith(
          color: scheme.primary,
          fontWeight: FontWeight.w600,
          fontSize: 15,
          decoration: TextDecoration.underline,
          decorationColor: scheme.primary,
        ) ??
        TextStyle(
          color: scheme.primary,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.underline,
        );

    if (seasonNum == null && episodeNum == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'Season and episode numbers were not found for this file.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: variant),
        ),
      );
    }

    final hub = onOpenTvShowHub;
    final openEp = onOpenTvEpisodeDetail;
    final children = <Widget>[];

    if (seasonNum != null) {
      final label = 'Season $seasonNum';
      if (hub != null) {
        children.add(
          InkWell(
            onTap: () => unawaited(
              hub(context, Map<String, dynamic>.from(meta),
                  initialSeasonSortKey: seasonNum),
            ),
            child: Text(label, style: linkStyle),
          ),
        );
      } else {
        children.add(Text(label, style: muted));
      }
    }
    if (seasonNum != null && episodeNum != null) {
      children.add(Text(', ', style: muted));
    }
    if (episodeNum != null) {
      final label = 'Episode $episodeNum';
      if (openEp != null) {
        children.add(
          InkWell(
            onTap: () => unawaited(
              openEp(context, Map<String, dynamic>.from(meta)),
            ),
            child: Text(label, style: linkStyle),
          ),
        );
      } else {
        children.add(Text(label, style: muted));
      }
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
