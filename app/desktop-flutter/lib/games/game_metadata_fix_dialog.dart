import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart';
import '../games/games_models.dart';
import '../widgets/catalog_poster_image.dart';

/// Search IGDB and apply a manual match (Fix metadata for games).
Future<void> openGameMetadataFixFlow(
  BuildContext context, {
  required HomeCinemaClient client,
  required GameLibraryItem game,
  void Function(GameLibraryItem updated)? onGameUpdated,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => _GameMetadataFixDialog(
      client: client,
      game: game,
      onGameUpdated: onGameUpdated,
    ),
  );
}

class _GameMetadataFixDialog extends StatefulWidget {
  const _GameMetadataFixDialog({
    required this.client,
    required this.game,
    this.onGameUpdated,
  });

  final HomeCinemaClient client;
  final GameLibraryItem game;
  final void Function(GameLibraryItem updated)? onGameUpdated;

  @override
  State<_GameMetadataFixDialog> createState() => _GameMetadataFixDialogState();
}

class _GameMetadataFixDialogState extends State<_GameMetadataFixDialog> {
  late final TextEditingController _queryCtrl;
  Timer? _debounce;
  bool _searching = false;
  bool _applying = false;
  Object? _searchError;
  List<Map<String, dynamic>> _results = const [];
  bool _igdbConfigured = true;

  @override
  void initState() {
    super.initState();
    final seed = widget.game.title.trim().isNotEmpty
        ? widget.game.title.trim()
        : widget.game.name.trim();
    _queryCtrl = TextEditingController(text: seed);
    _queryCtrl.addListener(_onQueryChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runSearch(_queryCtrl.text));
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_runSearch(_queryCtrl.text));
    });
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _searchError = null;
        _searching = false;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final raw = await widget.client.gamesMetadataSearch(q);
      if (!mounted) return;
      setState(() {
        _igdbConfigured = raw['configured'] == true;
        final rows = raw['results'];
        _results = rows is List
            ? rows.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
            : const [];
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searchError = e;
        _searching = false;
      });
    }
  }

  Future<void> _applyHit(Map<String, dynamic> hit) async {
    final id = hit['id'];
    final igdbId = id is num ? id.toInt() : int.tryParse('$id');
    if (igdbId == null || igdbId <= 0) return;
    setState(() => _applying = true);
    try {
      final raw = await widget.client.gamesMetadataApply(
        appId: widget.game.steamAppId,
        igdbId: igdbId,
      );
      if (!mounted) return;
      final row = raw['game'];
      if (row is Map<String, dynamic>) {
        final updated = GameLibraryItem.fromJson(row);
        widget.onGameUpdated?.call(updated);
      }
      if (!mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Metadata updated for ${widget.game.title}.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _applying = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Fix metadata failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Fix metadata'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Steam App ${widget.game.steamAppId} · ${widget.game.name}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _queryCtrl,
              decoration: InputDecoration(
                labelText: 'Search IGDB',
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        icon: const Icon(Icons.search),
                        onPressed: () => unawaited(_runSearch(_queryCtrl.text)),
                      ),
              ),
              onSubmitted: (_) => unawaited(_runSearch(_queryCtrl.text)),
            ),
            if (!_igdbConfigured) ...[
              const SizedBox(height: 8),
              Text(
                'IGDB is not configured on the server (IGDB_CLIENT_ID / IGDB_CLIENT_SECRET).',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (_searchError != null) ...[
              const SizedBox(height: 8),
              Text(
                'Search failed: $_searchError',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            SizedBox(
              height: 360,
              child: _results.isEmpty && !_searching
                    ? Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          _queryCtrl.text.trim().isEmpty
                              ? 'Enter a game title to search IGDB.'
                              : 'No IGDB matches.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final hit = _results[i];
                          final name = '${hit['name'] ?? ''}';
                          final release = '${hit['releaseDate'] ?? ''}'.trim();
                          final cover = hit['coverUrl'];
                          final itemMap = <String, dynamic>{
                            if (cover is String && cover.isNotEmpty)
                              'posterUrl': cover,
                          };
                          return ListTile(
                            enabled: !_applying,
                            leading: SizedBox(
                              width: 40,
                              height: 56,
                              child: catalogPosterFetchUris(
                                widget.client,
                                itemMap,
                              ).isNotEmpty
                                  ? CatalogPosterImage(
                                      client: widget.client,
                                      item: itemMap,
                                      fit: BoxFit.cover,
                                    )
                                  : const ColoredBox(
                                      color: Color(0xFF1A1D28),
                                      child: Icon(Icons.sports_esports_outlined),
                                    ),
                            ),
                            title: Text(name),
                            subtitle: release.isNotEmpty ? Text(release) : null,
                            onTap: () => unawaited(_applyHit(hit)),
                          );
                        },
                      ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _applying ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
