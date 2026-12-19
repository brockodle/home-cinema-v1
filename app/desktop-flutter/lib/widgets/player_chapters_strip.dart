import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../playback/playback_chapter.dart';
import '../playback/transport_bar.dart';
/// Horizontal Soft Stack chapter tiles below the video (split / episode page).
class PlayerChaptersStrip extends StatelessWidget {
  const PlayerChaptersStrip({
    super.key,
    required this.client,
    required this.rootId,
    required this.relativePath,
    required this.chapters,
    required this.onChapterSelected,
  });

  final HomeCinemaClient client;
  final int rootId;
  final String relativePath;
  final List<PlaybackChapter> chapters;
  final ValueChanged<PlaybackChapter> onChapterSelected;

  @override
  Widget build(BuildContext context) {
    if (chapters.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Chapters',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 118,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: chapters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final ch = chapters[i];
                final uri = client.libraryChapterThumbUri(
                  root: rootId,
                  path: relativePath,
                  startSec: ch.startSec,
                );
                final title = ch.displayTitle(index1Based: i + 1);
                return _ChapterTile(
                  title: title,
                  timeLabel: TransportBar.fmt(ch.start),
                  imageUrl: uri.toString(),
                  surface: cs.surfaceContainerHighest,
                  onTap: () => onChapterSelected(ch),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ChapterTile extends StatefulWidget {
  const _ChapterTile({
    required this.title,
    required this.timeLabel,
    required this.imageUrl,
    required this.surface,
    required this.onTap,
  });

  final String title;
  final String timeLabel;
  final String imageUrl;
  final Color surface;
  final VoidCallback onTap;

  @override
  State<_ChapterTile> createState() => _ChapterTileState();
}

class _ChapterTileState extends State<_ChapterTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(8),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 168,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _hover
                    ? cs.primary.withValues(alpha: 0.85)
                    : cs.outlineVariant.withValues(alpha: 0.45),
                width: _hover ? 1.5 : 1,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ColoredBox(
                    color: widget.surface,
                    child: Image.network(
                      widget.imageUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Center(
                        child: Icon(
                          Icons.movie_outlined,
                          color: cs.onSurfaceVariant,
                          size: 28,
                        ),
                      ),
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: cs.primary.withValues(alpha: 0.7),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      Text(
                        widget.timeLabel,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: cs.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
