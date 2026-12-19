import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../api/homecinema_client.dart';
import '../storage/poster_disk_cache.dart';
import 'homecinema_remote_image.dart';

/// Disk-first artwork: local key / URI hash, then network fetch with decode sizing.
class CachedArtworkImage extends StatefulWidget {
  const CachedArtworkImage({
    super.key,
    required this.client,
    this.localKey,
    required this.fetchUri,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.filterQuality = FilterQuality.low,
    this.fillParent = false,
    this.placeholder,
    this.error,
  });

  final HomeCinemaClient client;
  final String? localKey;
  final String fetchUri;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Alignment alignment;
  final FilterQuality filterQuality;
  final bool fillParent;
  final Widget? placeholder;
  final Widget? error;

  @override
  State<CachedArtworkImage> createState() => _CachedArtworkImageState();
}

class _CachedArtworkImageState extends State<CachedArtworkImage> {
  ValueListenable<int>? _revision;

  @override
  void initState() {
    super.initState();
    _attachRevision();
    unawaited(PosterDiskCache.instance.prepare().then((_) {
      if (mounted) setState(() {});
    }));
  }

  @override
  void dispose() {
    _revision?.removeListener(_onRevision);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CachedArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _attachRevision();
  }

  void _attachRevision() {
    _revision?.removeListener(_onRevision);
    _revision = PosterDiskCache.instance.revisionForArtwork(
      localKey: widget.localKey,
      fetchUri: widget.fetchUri,
    );
    _revision?.addListener(_onRevision);
  }

  void _onRevision() {
    if (mounted) setState(() {});
  }

  int? _decodeDim(double? logical) {
    if (logical == null || !logical.isFinite || logical <= 0) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (logical * dpr).round();
  }

  @override
  Widget build(BuildContext context) {
    final onErr = widget.error ??
        widget.placeholder ??
        const ColoredBox(color: Color(0xFF1A1D28));
    final cacheW = _decodeDim(widget.width);
    final cacheH = _decodeDim(widget.height);

    final local = PosterDiskCache.instance.localFileForArtwork(
      localKey: widget.localKey,
      fetchUri: widget.fetchUri,
    );
    if (local != null) {
      final img = Image.file(
        local,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        alignment: widget.alignment,
        filterQuality: widget.filterQuality,
        cacheWidth: cacheW,
        cacheHeight: cacheH,
        errorBuilder: (_, __, ___) => onErr,
      );
      if (widget.fillParent) {
        return SizedBox.expand(child: img);
      }
      return img;
    }

    return HomeCinemaRemoteImage(
      client: widget.client,
      url: widget.fetchUri,
      localKey: widget.localKey,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      alignment: widget.alignment,
      filterQuality: widget.filterQuality,
      fillParent: widget.fillParent,
      placeholder: widget.placeholder ?? const ColoredBox(color: Color(0xFF1A1D28)),
      error: widget.error,
      cacheWidth: cacheW,
      cacheHeight: cacheH,
    );
  }
}
