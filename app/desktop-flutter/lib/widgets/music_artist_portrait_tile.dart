import 'dart:async';

import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../catalog/library_user_priority_gate.dart';
import '../catalog/music_library_path.dart';
import 'catalog_poster_image.dart';

/// Artist grid portrait: catalog [artistPortraitLocalKey], then artist-meta cache.
class MusicArtistPortraitTile extends StatefulWidget {
  const MusicArtistPortraitTile({
    super.key,
    required this.client,
    required this.tracks,
    required this.placeholder,
    this.warmupToken = 0,
    this.prefetchMbids = const {},
  });

  final HomeCinemaClient client;
  final List<Map<String, dynamic>> tracks;
  final Widget placeholder;
  /// Bumped after batch prefetch so tiles re-resolve artist-meta portraits.
  final int warmupToken;
  /// MBIDs already covered by batch prefetch — skip per-tile artist-meta calls.
  final Set<String> prefetchMbids;

  @override
  State<MusicArtistPortraitTile> createState() => _MusicArtistPortraitTileState();
}

class _MusicArtistPortraitTileState extends State<MusicArtistPortraitTile> {
  String? _portraitKey;
  int _resolveToken = 0;
  static final Set<String> _recentFailedMbids = {};

  @override
  void initState() {
    super.initState();
    _maybeResolvePortrait();
  }

  @override
  void didUpdateWidget(covariant MusicArtistPortraitTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tracks != widget.tracks ||
        oldWidget.warmupToken != widget.warmupToken) {
      _maybeResolvePortrait();
    }
  }

  @override
  void dispose() {
    LibraryUserPriorityGate.instance.idleReady
        .removeListener(_onUserIdleForPortrait);
    super.dispose();
  }

  void _maybeResolvePortrait() {
    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) {
      LibraryUserPriorityGate.instance.idleReady
          .addListener(_onUserIdleForPortrait);
      return;
    }
    unawaited(_resolvePortrait());
  }

  void _onUserIdleForPortrait() {
    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) return;
    LibraryUserPriorityGate.instance.idleReady
        .removeListener(_onUserIdleForPortrait);
    unawaited(_resolvePortrait());
  }

  Future<void> _resolvePortrait() async {
    final t = ++_resolveToken;
    final catalogKey = musicArtistPortraitLocalKeyForTrackGroup(widget.tracks);
    if (catalogKey.isNotEmpty) {
      if (mounted && t == _resolveToken) {
        setState(() => _portraitKey = catalogKey);
      }
      return;
    }

    final mbid = musicArtistMbidForTrackGroup(widget.tracks);
    if (mbid.isEmpty) {
      if (mounted && t == _resolveToken) {
        setState(() => _portraitKey = null);
      }
      return;
    }

    if (widget.prefetchMbids.contains(mbid) && !_recentFailedMbids.contains(mbid)) {
      // Batch prefetch registered — avoid N parallel artist-meta calls on tab entry.
      if (widget.warmupToken == 0) return;
      if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) return;
      final key = await resolveMusicArtistPortraitLocalKey(
        widget.client,
        widget.tracks,
      );
      if (!mounted || t != _resolveToken) return;
      setState(() => _portraitKey = key.isNotEmpty ? key : null);
      return;
    }

    if (!LibraryUserPriorityGate.instance.canRunHeavyBackgroundWork) return;

    try {
      final key = await resolveMusicArtistPortraitLocalKey(
        widget.client,
        widget.tracks,
      );
      if (!mounted || t != _resolveToken) return;
      if (key.isEmpty) {
        _recentFailedMbids.add(mbid);
      }
      setState(() => _portraitKey = key.isNotEmpty ? key : null);
    } catch (_) {
      _recentFailedMbids.add(mbid);
      if (mounted && t == _resolveToken) {
        setState(() => _portraitKey = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final key = _portraitKey?.trim() ?? '';
    if (key.isEmpty) return widget.placeholder;
    return CatalogPosterImage(
      key: ValueKey<String>('artistPortrait|$key'),
      client: widget.client,
      item: <String, dynamic>{'posterLocalKey': key},
      fit: BoxFit.cover,
      placeholder: widget.placeholder,
      errorPlaceholder: widget.placeholder,
      showNetworkProgress: false,
    );
  }
}
