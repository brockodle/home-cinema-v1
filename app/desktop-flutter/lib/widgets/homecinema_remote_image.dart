import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:flutter/foundation.dart';

import '../api/homecinema_client.dart';
import '../storage/poster_disk_cache.dart';

/// Loads remote `http(s)` artwork via [HomeCinemaClient.readHttpBytes] (timeouts + shared
/// client) instead of [Image.network], which can hang on some CDNs from the Flutter engine.
class HomeCinemaRemoteImage extends StatefulWidget {
  const HomeCinemaRemoteImage({
    super.key,
    required this.client,
    required this.url,
    this.localKey,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    this.alignment = Alignment.center,
    this.filterQuality = FilterQuality.low,
    this.fetchTimeout = const Duration(seconds: 45),
    /// When true, expands to fill tight parent constraints (hero backdrop).
    this.fillParent = false,
    this.placeholder,
    this.error,
    this.onLoaded,
  });

  final HomeCinemaClient client;
  final String url;
  final String? localKey;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final int? cacheHeight;
  final Alignment alignment;
  final FilterQuality filterQuality;
  final Duration fetchTimeout;
  final bool fillParent;
  final Widget? placeholder;
  final Widget? error;
  final VoidCallback? onLoaded;

  @override
  State<HomeCinemaRemoteImage> createState() => _HomeCinemaRemoteImageState();
}

class _HomeCinemaRemoteImageState extends State<HomeCinemaRemoteImage> {
  Uint8List? _bytes;
  bool _failed = false;
  String? _lastUrl;
  File? _diskFile;

  @override
  void initState() {
    super.initState();
    _lastUrl = widget.url;
    unawaited(_resolveDiskThenLoad());
  }

  @override
  void didUpdateWidget(covariant HomeCinemaRemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.localKey != widget.localKey ||
        oldWidget.fetchTimeout != widget.fetchTimeout) {
      _lastUrl = widget.url;
      _bytes = null;
      _failed = false;
      _diskFile = null;
      unawaited(_resolveDiskThenLoad());
    }
  }

  Future<void> _resolveDiskThenLoad() async {
    await PosterDiskCache.instance.prepare();
    if (!mounted) return;
    final local = PosterDiskCache.instance.localFileForArtwork(
      localKey: widget.localKey,
      fetchUri: widget.url,
    );
    if (local != null) {
      setState(() => _diskFile = local);
      widget.onLoaded?.call();
      return;
    }
    await _load();
  }

  Future<void> _load() async {
    final u = widget.url.trim();
    if (u.isEmpty || !(u.startsWith('http://') || u.startsWith('https://'))) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    try {
      final parsed = Uri.parse(u);
      final bytes = await widget.client.readHttpBytes(
        parsed,
        timeout: widget.fetchTimeout,
      );
      if (!mounted || _lastUrl != widget.url) return;
      if (bytes == null || bytes.length < 32) {
        setState(() => _failed = true);
        return;
      }
      setState(() {
        _bytes = Uint8List.fromList(bytes);
        _failed = false;
      });
      widget.onLoaded?.call();
    } catch (_) {
      if (!mounted || _lastUrl != widget.url) return;
      setState(() => _failed = true);
    }
  }

  Widget _buildImage(Uint8List bytes) {
    if (widget.fillParent) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          return Image.memory(
            bytes,
            fit: widget.fit,
            width: w.isFinite && w > 0 ? w : null,
            height: h.isFinite && h > 0 ? h : null,
            alignment: widget.alignment,
            filterQuality: widget.filterQuality,
            gaplessPlayback: true,
            cacheWidth: widget.cacheWidth,
            cacheHeight: widget.cacheHeight,
            errorBuilder: (_, __, ___) => _errorWidget(),
          );
        },
      );
    }
    return Image.memory(
      bytes,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      alignment: widget.alignment,
      filterQuality: widget.filterQuality,
      gaplessPlayback: true,
      cacheWidth: widget.cacheWidth,
      cacheHeight: widget.cacheHeight,
      errorBuilder: (_, __, ___) => _errorWidget(),
    );
  }

  Widget _buildDiskImage(File file) {
    final img = Image.file(
      file,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      alignment: widget.alignment,
      filterQuality: widget.filterQuality,
      gaplessPlayback: true,
      cacheWidth: widget.cacheWidth,
      cacheHeight: widget.cacheHeight,
      errorBuilder: (_, __, ___) => _errorWidget(),
    );
    if (widget.fillParent) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          final h = constraints.maxHeight;
          return Image.file(
            file,
            fit: widget.fit,
            width: w.isFinite && w > 0 ? w : null,
            height: h.isFinite && h > 0 ? h : null,
            alignment: widget.alignment,
            filterQuality: widget.filterQuality,
            gaplessPlayback: true,
            cacheWidth: widget.cacheWidth,
            cacheHeight: widget.cacheHeight,
            errorBuilder: (_, __, ___) => _errorWidget(),
          );
        },
      );
    }
    return img;
  }

  Widget _errorWidget() =>
      widget.error ??
      Icon(
        Icons.broken_image_outlined,
        color: Colors.white.withValues(alpha: 0.35),
        size: 28,
      );

  @override
  Widget build(BuildContext context) {
    final disk = _diskFile;
    if (disk != null) {
      final img = _buildDiskImage(disk);
      return widget.fillParent ? SizedBox.expand(child: img) : img;
    }
    if (_failed) {
      final err = widget.error ??
          ColoredBox(
            color: const Color(0xFF1A1D28),
            child: Icon(
              Icons.broken_image_outlined,
              color: Colors.white.withValues(alpha: 0.35),
              size: 28,
            ),
          );
      return widget.fillParent ? SizedBox.expand(child: err) : err;
    }
    final b = _bytes;
    if (b == null) {
      final ph = widget.placeholder ??
          const Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
          );
      return widget.fillParent ? SizedBox.expand(child: ph) : ph;
    }
    final img = _buildImage(b);
    return widget.fillParent ? SizedBox.expand(child: img) : img;
  }
}
