import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/cast_display.dart';
import '../widgets/playback_options_panel.dart';
import 'playback_preferences.dart';
import 'subdl_media_type.dart';
import 'srt_cues.dart';

String _friendlyHttp(Object e) {
  if (e is HomeCinemaHttpException) {
    try {
      final j = jsonDecode(e.body);
      String msg = '';
      if (j is Map && j['message'] is String) {
        msg = (j['message'] as String).trim();
        if (msg.isNotEmpty) return msg;
      }
      if (j is Map && j['error'] is String) {
        final c = (j['error'] as String).trim();
        if (c == 'subdl_not_configured') {
          return 'SubDL is not configured on the server. '
              'Add SUBDL_API_KEY to the Home Cinema server .env (free key from subdl.com → API panel).';
        }
        if (c == 'subtitle_ocr_unavailable') {
          return 'Server needs pgsrip for bitmap/PGS → SRT '
              '(pip install \'pgsrip[rapidocr]\').';
        }
        if (c == 'subtitle_ocr_failed') {
          return msg.isNotEmpty
              ? msg
              : 'OCR conversion of this subtitle track failed.';
        }
        if (c == 'subdl_download_timeout' || c == 'subdl_timeout') {
          return 'SubDL download timed out (120s). Try again or pick another subtitle.';
        }
        if (c == 'subdl_subtitle_not_found') {
          return 'That subtitle is no longer available from SubDL.';
        }
      }
    } catch (_) {}
    return e.toString();
  }
  final s = e.toString();
  if (s.contains('TimeoutException') || s.contains('timed out')) {
    return 'The request timed out. The server or SubDL may be slow.\n$s';
  }
  return s;
}

int? _intFrom(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v'.trim());
}

/// Player subtitle sheet: embedded/sibling extract + [SubDL](https://subdl.com/) search.
Future<void> showSubdlSubtitleSheet({
  required BuildContext context,
  required HomeCinemaClient client,
  required int libraryRootId,
  required String relativePath,
  Map<String, dynamic>? catalogMeta,
  MediaStreamsSnapshot? streams,
  SubtitleDelivery subtitleDelivery = SubtitleDelivery.off,
  int? selectedEmbeddedIndex,
  required void Function(List<SrtCue> cues, String srtBody) onCuesLoaded,
  VoidCallback? onClearSubtitles,
  Future<void> Function(MediaStreamEntry track)? onPickEmbedded,
  Future<void> Function()? onPickSibling,
  void Function(MediaStreamsSnapshot streams)? onStreamsLoaded,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => _SubdlSubtitleSheet(
      client: client,
      libraryRootId: libraryRootId,
      relativePath: relativePath,
      catalogMeta: catalogMeta,
      streams: streams,
      subtitleDelivery: subtitleDelivery,
      selectedEmbeddedIndex: selectedEmbeddedIndex,
      onCuesLoaded: onCuesLoaded,
      onClearSubtitles: onClearSubtitles,
      onPickEmbedded: onPickEmbedded,
      onPickSibling: onPickSibling,
      onStreamsLoaded: onStreamsLoaded,
    ),
  );
}

class _SubdlSubtitleSheet extends StatefulWidget {
  const _SubdlSubtitleSheet({
    required this.client,
    required this.libraryRootId,
    required this.relativePath,
    required this.catalogMeta,
    required this.onCuesLoaded,
    this.streams,
    this.subtitleDelivery = SubtitleDelivery.off,
    this.selectedEmbeddedIndex,
    this.onClearSubtitles,
    this.onPickEmbedded,
    this.onPickSibling,
    this.onStreamsLoaded,
  });

  final HomeCinemaClient client;
  final int libraryRootId;
  final String relativePath;
  final Map<String, dynamic>? catalogMeta;
  final MediaStreamsSnapshot? streams;
  final SubtitleDelivery subtitleDelivery;
  final int? selectedEmbeddedIndex;
  final void Function(List<SrtCue> cues, String srtBody) onCuesLoaded;
  final VoidCallback? onClearSubtitles;
  final Future<void> Function(MediaStreamEntry track)? onPickEmbedded;
  final Future<void> Function()? onPickSibling;
  final void Function(MediaStreamsSnapshot streams)? onStreamsLoaded;

  @override
  State<_SubdlSubtitleSheet> createState() => _SubdlSubtitleSheetState();
}

class _SubdlSubtitleSheetState extends State<_SubdlSubtitleSheet> {
  late final TextEditingController _searchQueryController;
  bool _includeFullSeason = false;
  bool _loading = false;
  bool _downloading = false;
  bool _pickingLocal = false;
  bool _streamsLoading = false;
  String? _downloadingId;
  String? _error;
  String? _streamsError;
  MediaStreamsSnapshot? _streams;
  List<Map<String, dynamic>> _candidates = [];
  int? _totalCount;

  Future<void> _loadEmbeddedTracks() async {
    setState(() {
      _streamsLoading = true;
      _streamsError = null;
    });
    try {
      final snap = await fetchMediaStreamsSnapshot(
        widget.client,
        root: widget.libraryRootId,
        path: widget.relativePath,
      );
      if (!mounted) return;
      final resolved = snap ?? const MediaStreamsSnapshot();
      setState(() {
        _streams = resolved;
        _streamsLoading = false;
      });
      widget.onStreamsLoaded?.call(resolved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _streams = const MediaStreamsSnapshot();
        _streamsLoading = false;
        _streamsError = friendlyMediaStreamsError(e) ??
            'Could not read tracks from this file.';
      });
    }
  }

  Future<void> _pickEmbedded(MediaStreamEntry track) async {
    final pick = widget.onPickEmbedded;
    if (pick == null || _pickingLocal || _downloading) return;
    setState(() {
      _pickingLocal = true;
      _error = null;
    });
    try {
      await pick(track);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyHttp(e));
    } finally {
      if (mounted) setState(() => _pickingLocal = false);
    }
  }

  Future<void> _pickSibling() async {
    final pick = widget.onPickSibling;
    if (pick == null || _pickingLocal || _downloading) return;
    setState(() {
      _pickingLocal = true;
      _error = null;
    });
    try {
      await pick();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _friendlyHttp(e));
    } finally {
      if (mounted) setState(() => _pickingLocal = false);
    }
  }

  List<Widget> _localTrackTiles() {
    if (_streamsLoading) {
      return const [
        ListTile(
          dense: true,
          leading: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          title: Text('Reading embedded tracks…'),
        ),
      ];
    }
    final streams = _streams ?? const MediaStreamsSnapshot();
    final tiles = <Widget>[];
    if (_streamsError != null) {
      tiles.add(
        ListTile(
          leading: const Icon(Icons.refresh),
          title: const Text('Retry reading tracks'),
          subtitle: Text(_streamsError!),
          onTap: () => unawaited(_loadEmbeddedTracks()),
        ),
      );
    }
    if (streams.hasSiblingSubtitles) {
      final selected = widget.subtitleDelivery == SubtitleDelivery.sibling;
      tiles.add(
        ListTile(
          leading: _pickingLocal
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  selected
                      ? Icons.check_circle
                      : Icons.attach_file_outlined,
                ),
          title: Text(
            selected
                ? 'Sidecar .srt (on)'
                : 'Sidecar .srt (${streams.siblingSubtitles.length})',
          ),
          subtitle: Text(streams.siblingSubtitles.first.displayLabel()),
          onTap: _pickingLocal || _downloading
              ? null
              : () => unawaited(_pickSibling()),
        ),
      );
    }
    for (final s in streams.subtitles) {
      final bitmap = mediaStreamCodecIsBitmapSubtitle(s.codec);
      final selected = widget.subtitleDelivery == SubtitleDelivery.embedded &&
          widget.selectedEmbeddedIndex == s.index;
      tiles.add(
        ListTile(
          enabled: !_pickingLocal && !_downloading,
          leading: _pickingLocal &&
                  widget.selectedEmbeddedIndex == s.index
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  selected
                      ? Icons.check_circle
                      : Icons.closed_caption_outlined,
                ),
          title: Text(s.displayLabel(fallback: 'Track ${s.index}')),
          subtitle: Text(
            bitmap
                ? 'Bitmap/PGS — convert with OCR (first time may take a few minutes)'
                : 'Extract from this file (SRT overlay)',
          ),
          onTap: _pickingLocal || _downloading
              ? null
              : () => unawaited(_pickEmbedded(s)),
        ),
      );
    }
    if (tiles.isEmpty) {
      tiles.add(
        ListTile(
          dense: true,
          leading: const Icon(Icons.info_outline),
          title: const Text('No embedded text tracks'),
          subtitle: const Text('Use SubDL search below, or add a sidecar .srt'),
          onTap: () => unawaited(_loadEmbeddedTracks()),
        ),
      );
    }
    return tiles;
  }

  @override
  void initState() {
    super.initState();
    final m = widget.catalogMeta;
    final initial =
        '${m?['title'] ?? m?['name'] ?? ''}'.trim();
    _searchQueryController = TextEditingController(text: initial);
    final seed = widget.streams;
    if (seed != null &&
        (seed.subtitles.isNotEmpty || seed.hasSiblingSubtitles)) {
      _streams = seed;
      _streamsLoading = false;
    } else {
      _streamsLoading = true;
      unawaited(_loadEmbeddedTracks());
    }
    unawaited(_runSearch(useLibraryIds: true));
  }

  @override
  void dispose() {
    _searchQueryController.dispose();
    super.dispose();
  }

  Future<void> _runSearch({required bool useLibraryIds}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final m = widget.catalogMeta;
      final tid = _intFrom(m?['tmdbId']);
      final title = '${m?['title'] ?? ''}'.trim();
      final type = subdlMediaType(
        relativePath: widget.relativePath,
        meta: m,
      );
      final isTv = type == 'tv';
      final se = isTv
          ? tvSeasonEpisodeNumbers(
              m,
              relativePath: widget.relativePath,
            )
          : (null, null);
      final season = se.$1;
      final episode = se.$2;

      final manual = _searchQueryController.text.trim();
      final data = await widget.client.subdlSubtitleSearch(
        widget.relativePath,
        root: widget.libraryRootId,
        tmdbId: useLibraryIds ? tid : null,
        filmName: useLibraryIds
            ? (title.isNotEmpty ? title : null)
            : (manual.isNotEmpty ? manual : null),
        type: type,
        seasonNumber: season,
        episodeNumber: episode,
        ignoreCatalogIds: !useLibraryIds,
      );
      if (!mounted) return;
      if (data['ok'] != true) {
        setState(() {
          _loading = false;
          _error = '${data['error'] ?? 'search_failed'}: ${data['message'] ?? ''}';
          _candidates = [];
          _totalCount = null;
        });
        return;
      }
      final raw = (data['candidates'] as List<dynamic>?) ?? const [];
      final list = <Map<String, dynamic>>[];
      for (final e in raw) {
        if (e is Map<String, dynamic>) {
          list.add(e);
        } else if (e is Map) {
          list.add(Map<String, dynamic>.from(e));
        }
      }
      final filtered = _includeFullSeason
          ? list
          : list.where((row) {
              final fullSeason =
                  row['fullSeason'] == true || row['full_season'] == true;
              return !fullSeason;
            }).toList();
      // Season packs are often the only SubDL hits for older shows — don't leave
      // the sheet empty when the user left "full season" unchecked.
      final shown = filtered.isNotEmpty
          ? filtered
          : (_includeFullSeason ? filtered : list);
      setState(() {
        _loading = false;
        _candidates = shown;
        _totalCount = _intFrom(data['totalCount']);
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _friendlyHttp(e);
        _candidates = [];
        _totalCount = null;
      });
    }
  }

  Future<void> _pick(String subtitleId) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _downloading = true;
      _downloadingId = subtitleId;
      _error = null;
    });
    try {
      final result = await widget.client.subdlSubtitleDownload(
        subtitleId,
        root: widget.libraryRootId,
        relativePath: widget.relativePath,
        requestTimeout: const Duration(seconds: 120),
      );
      if (!mounted) return;
      final cues = parseSrt(result.body);
      if (cues.isEmpty) {
        setState(() {
          _downloading = false;
          _downloadingId = null;
          _error = 'Could not parse as SRT. Try another row.';
        });
        return;
      }
      final cachedCount = result.episodesCached;
      if (cachedCount != null && cachedCount > 1) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Cached for $cachedCount episodes'),
            duration: const Duration(seconds: 4),
          ),
        );
      }
      widget.onCuesLoaded(cues, result.body);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _downloadingId = null;
        _error = _friendlyHttp(e);
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(_friendlyHttp(e)),
          duration: const Duration(seconds: 8),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTv = subdlMediaTypeIsTv(
      relativePath: widget.relativePath,
      meta: widget.catalogMeta,
    );
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.72,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ListView(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.closed_caption_disabled_outlined),
                      title: const Text('Off'),
                      subtitle: const Text('Hide the subtitle overlay'),
                      onTap: () {
                        widget.onClearSubtitles?.call();
                        if (mounted) Navigator.pop(context);
                      },
                    ),
                    const Divider(height: 1),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        'From this file',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    ..._localTrackTiles(),
                    const Divider(height: 1),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        'Download (SubDL)',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        'Search subdl.com when the file has no text track, or '
                        'you want a different language. Wrong title? Use the '
                        'field below and ignore library TMDB.',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        controller: _searchQueryController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          isDense: true,
                          border: const OutlineInputBorder(),
                          labelText: 'Title search (film or show name)',
                          hintText: 'e.g. Batman Begins · The Matrix',
                          suffixIcon: IconButton(
                            tooltip: 'Search SubDL with this title',
                            onPressed: _loading
                                ? null
                                : () =>
                                    unawaited(_runSearch(useLibraryIds: false)),
                            icon: const Icon(Icons.search),
                          ),
                        ),
                        onSubmitted: (_) {
                          if (!_loading) {
                            unawaited(_runSearch(useLibraryIds: false));
                          }
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: FilledButton.tonalIcon(
                        onPressed: _loading
                            ? null
                            : () => unawaited(_runSearch(useLibraryIds: false)),
                        icon: const Icon(Icons.subtitles_outlined),
                        label: const Text(
                          'Search by title above (ignore library TMDB)',
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                      child: Row(
                        children: [
                          TextButton.icon(
                            onPressed: _loading
                                ? null
                                : () {
                                    final m = widget.catalogMeta;
                                    final t =
                                        '${m?['title'] ?? m?['name'] ?? ''}'
                                            .trim();
                                    _searchQueryController.text = t;
                                    unawaited(
                                      _runSearch(useLibraryIds: true),
                                    );
                                  },
                            icon: _loading
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.auto_awesome),
                            label: const Text('Library match'),
                          ),
                          if (_totalCount != null)
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(
                                '$_totalCount subtitle(s)',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (isTv)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                        child: CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: _includeFullSeason,
                          onChanged: _loading
                              ? null
                              : (v) {
                                  setState(
                                    () => _includeFullSeason = v ?? false,
                                  );
                                  unawaited(
                                    _runSearch(useLibraryIds: true),
                                  );
                                },
                          title: const Text('Include full-season ZIP packs'),
                          subtitle: const Text(
                            'Usually not needed; if you pick one, the server will try to extract the correct episode.',
                          ),
                        ),
                      ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    for (final row in _candidates) ...[
                      Builder(
                        builder: (_) {
                          final id = '${row['fileId'] ?? ''}'.trim();
                          final label = '${row['release'] ?? ''}'.trim();
                          final lang = '${row['language'] ?? ''}'.trim();
                          final fn = '${row['fileName'] ?? ''}'.trim();
                          final s = _intFrom(row['season']);
                          final e = _intFrom(row['episode']);
                          final ef = _intFrom(
                            row['episodeFrom'] ?? row['episode_from'],
                          );
                          final ee = _intFrom(
                            row['episodeEnd'] ?? row['episode_end'],
                          );
                          final fullSeason = row['fullSeason'] == true ||
                              row['full_season'] == true;
                          String? epLabel() {
                            if (s == null) return null;
                            if (ef != null && ee != null && ef != ee) {
                              return 'S${s.toString().padLeft(2, '0')}E${ef.toString().padLeft(2, '0')}-${ee.toString().padLeft(2, '0')}';
                            }
                            if (e != null) {
                              return 'S${s.toString().padLeft(2, '0')}E${e.toString().padLeft(2, '0')}';
                            }
                            if (ef != null && ee != null) {
                              return 'S${s.toString().padLeft(2, '0')}E${ef.toString().padLeft(2, '0')}-${ee.toString().padLeft(2, '0')}';
                            }
                            if (fullSeason) return 'Season $s';
                            return null;
                          }
                          final ep = epLabel();
                          final fallbackTitleBits = [
                            if (ep != null) ep,
                            if (lang.isNotEmpty) lang,
                          ].where((x) => x.isNotEmpty).join(' · ');
                          return ListTile(
                            leading: _downloading && _downloadingId == id
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.subtitles_outlined),
                            title: Text(
                              label.isNotEmpty
                                  ? label
                                  : (fallbackTitleBits.isNotEmpty
                                      ? fallbackTitleBits
                                      : 'Subtitle'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                if (ep != null && label.isNotEmpty) ep,
                                if (lang.isNotEmpty) lang,
                                if (fullSeason) 'full season',
                                if (fn.isNotEmpty && label.isEmpty) fn,
                              ]
                                  .where((s) => s.isNotEmpty)
                                  .join(' · '),
                            ),
                            onTap: id.isEmpty || _downloading || _pickingLocal
                                ? null
                                : () => unawaited(_pick(id)),
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
