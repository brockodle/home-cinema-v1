import 'package:flutter/material.dart';

import '../api/tv_client.dart';
import '../widgets/focus_poster_tile.dart';
import '../widgets/poster_image.dart';
import 'player_screen.dart';
import 'tv_episodes_screen.dart';

class BrowseScreen extends StatefulWidget {
  const BrowseScreen({
    super.key,
    required this.client,
    required this.category,
    required this.title,
  });

  final TvClient client;
  final String category;
  final String title;

  @override
  State<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends State<BrowseScreen> {
  final List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load(offset: 0);
  }

  Future<void> _load({required int offset}) async {
    if (offset == 0) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _loadingMore = true);
    }
    try {
      final resp = await widget.client.libraryBrowse(
        category: widget.category,
        offset: offset,
        limit: 48,
      );
      final rows = (resp['rows'] as List?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          [];
      if (!mounted) return;
      setState(() {
        if (offset == 0) _rows.clear();
        _rows.addAll(rows);
        _hasMore = resp['hasMore'] == true;
        _loading = false;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _loadingMore = false;
      });
    }
  }

  void _onRowTap(Map<String, dynamic> row) {
    if (widget.category == 'tv') {
      final hub = row['_tvHubEpisodes'];
      if (hub is List && hub.isNotEmpty) {
        final episodes = hub
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TvEpisodesScreen(
              client: widget.client,
              showTitle: rowTitle(row),
              episodes: episodes,
              posterUri: posterFromRow(row, widget.client.base),
            ),
          ),
        );
        return;
      }
    }
    _playMovieRow(row);
  }

  void _playMovieRow(Map<String, dynamic> row) {
    final root = (row['root'] as num?)?.toInt() ?? 0;
    final path = '${row['path'] ?? ''}';
    if (path.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          client: widget.client,
          root: root,
          relativePath: path,
          title: rowTitle(row),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D1117),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(widget.title),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)))
              : GridView.builder(
                  padding: const EdgeInsets.all(32),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 180,
                    mainAxisSpacing: 20,
                    crossAxisSpacing: 20,
                    childAspectRatio: 0.55,
                  ),
                  itemCount: _rows.length + (_hasMore ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= _rows.length) {
                      if (!_loadingMore) _load(offset: _rows.length);
                      return const Center(child: CircularProgressIndicator());
                    }
                    final row = _rows[i];
                    final poster = posterFromRow(row, widget.client.base);
                    final title = rowTitle(row);
                    final subtitle = '${row['gridSubtitle'] ?? ''}';
                    return FocusPosterTile(
                      autofocus: i == 0,
                      onActivate: () => _onRowTap(row),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: PosterImage(
                              uri: poster,
                              width: double.infinity,
                              height: double.infinity,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 15),
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white54, fontSize: 13),
                            ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
