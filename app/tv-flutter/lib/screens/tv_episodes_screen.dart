import 'package:flutter/material.dart';

import '../api/tv_client.dart';
import '../playback/tv_episode.dart';
import '../widgets/focus_poster_tile.dart';
import '../widgets/poster_image.dart';
import 'player_screen.dart';

class TvEpisodesScreen extends StatelessWidget {
  const TvEpisodesScreen({
    super.key,
    required this.client,
    required this.showTitle,
    required this.episodes,
    this.posterUri,
  });

  final TvClient client;
  final String showTitle;
  final List<Map<String, dynamic>> episodes;
  final String? posterUri;

  String? _episodePoster(Map<String, dynamic> ep) {
    final still = ep['episodeStillUrl'];
    if (still is String && still.startsWith('http')) return still;
    final row = posterFromRow(ep, client.base);
    return row ?? posterUri;
  }

  String _episodeLabel(Map<String, dynamic> ep) {
    final et = '${ep['episodeTitle'] ?? ''}'.trim();
    if (et.isNotEmpty) return et;
    final en = ep['episodeNumber'];
    final sn = ep['seasonNumber'];
    if (en != null && sn != null) return 'S$sn E$en';
    return '${ep['fileName'] ?? ep['path'] ?? 'Episode'}';
  }

  @override
  Widget build(BuildContext context) {
    final sorted = [...episodes];
    sorted.sort((a, b) {
      final sa = (a['seasonNumber'] as num?)?.toInt() ?? 0;
      final sb = (b['seasonNumber'] as num?)?.toInt() ?? 0;
      if (sa != sb) return sa.compareTo(sb);
      final ea = (a['episodeNumber'] as num?)?.toInt() ?? 0;
      final eb = (b['episodeNumber'] as num?)?.toInt() ?? 0;
      return ea.compareTo(eb);
    });

    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(showTitle),
      ),
      body: GridView.builder(
        padding: const EdgeInsets.all(32),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 280,
          mainAxisSpacing: 20,
          crossAxisSpacing: 20,
          childAspectRatio: 1.35,
        ),
        itemCount: sorted.length,
        itemBuilder: (context, i) {
          final ep = sorted[i];
          final root = coerceRoot(ep['root']);
          final path = '${ep['path'] ?? ''}';
          return FocusPosterTile(
            autofocus: i == 0,
            onActivate: () {
              if (path.isEmpty) return;
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => PlayerScreen(
                    client: client,
                    root: root,
                    relativePath: path,
                    title: '$showTitle · ${_episodeLabel(ep)}',
                  ),
                ),
              );
            },
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PosterImage(
                  uri: _episodePoster(ep),
                  width: 160,
                  height: 90,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _episodeLabel(ep),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 16),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'S${ep['seasonNumber'] ?? '?'} E${ep['episodeNumber'] ?? '?'}',
                        style: const TextStyle(color: Colors.white54),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
