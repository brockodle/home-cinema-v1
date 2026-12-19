import 'package:flutter/material.dart';

import '../api/tv_client.dart';
import '../playback/playback_progress.dart';
import '../widgets/focus_poster_tile.dart';
import '../widgets/poster_image.dart';
import 'browse_screen.dart';
import 'player_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.client});

  final TvClient client;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Map<String, dynamic>> _continue = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await widget.client.libraryPlaybackProgressList();
      final active = entries.where((e) {
        final completed = e['completed'] == true;
        final pos = (e['positionSec'] as num?)?.toDouble() ?? 0;
        final dur = (e['durationSec'] as num?)?.toDouble() ?? 0;
        if (completed) return false;
        if (dur > 10 && pos / dur > 0.92) return false;
        return pos > 5;
      }).toList();
      if (!mounted) return;
      setState(() {
        _continue = active;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  void _openCategory(String category, String title) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BrowseScreen(
          client: widget.client,
          category: category,
          title: title,
        ),
      ),
    );
  }

  void _resume(Map<String, dynamic> entry) {
    final root = (entry['root'] as num?)?.toInt() ?? 0;
    final path = '${entry['path'] ?? ''}';
    if (path.isEmpty) return;
    final pos = playbackResumeSecFromEntry(entry);
    final title = '${entry['title'] ?? entry['episodeTitle'] ?? path.split('/').last}';
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          client: widget.client,
          root: root,
          relativePath: path,
          title: title,
          resumeSec: pos,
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
        title: const Text('Home Cinema'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(32, 8, 32, 48),
                  children: [
                    if (_continue.isNotEmpty) ...[
                      _sectionTitle('Continue Watching'),
                      SizedBox(
                        height: 240,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _continue.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 16),
                          itemBuilder: (context, i) {
                            final e = _continue[i];
                            final poster = posterFromRow(e, widget.client.base);
                            final title = rowTitle(e);
                            return FocusPosterTile(
                              autofocus: i == 0,
                              onActivate: () => _resume(e),
                              child: SizedBox(
                                width: 160,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    PosterImage(uri: poster, width: 160, height: 200),
                                    const SizedBox(height: 8),
                                    Text(
                                      title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 32),
                    ],
                    _sectionTitle('Browse'),
                    Row(
                      children: [
                        _categoryCard(
                          'TV Shows',
                          Icons.live_tv,
                          () => _openCategory('tv', 'TV Shows'),
                          autofocus: _continue.isEmpty,
                        ),
                        const SizedBox(width: 24),
                        _categoryCard(
                          'Movies',
                          Icons.movie,
                          () => _openCategory('movie', 'Movies'),
                        ),
                      ],
                    ),
                  ],
                ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 26,
            fontWeight: FontWeight.w600,
          ),
        ),
      );

  Widget _categoryCard(
    String label,
    IconData icon,
    VoidCallback onTap, {
    bool autofocus = false,
  }) {
    return FocusPosterTile(
      autofocus: autofocus,
      onActivate: onTap,
      child: Container(
        width: 280,
        height: 140,
        padding: const EdgeInsets.all(24),
        color: const Color(0xFF161B22),
        child: Row(
          children: [
            Icon(icon, size: 48, color: Colors.white70),
            const SizedBox(width: 20),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 22),
            ),
          ],
        ),
      ),
    );
  }
}
