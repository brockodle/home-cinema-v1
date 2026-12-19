import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:http/http.dart' as http;

import '../api/homecinema_client.dart';
import '../catalog/catalog_poster_uri.dart' show catalogPosterFetchUris;
import '../storage/poster_disk_cache.dart';

/// Compact square loader for poster [Image.network] resolve/decode: centered, equal
/// width/height, optional determinate ring + % when [ImageChunkEvent] reports totals.
///
/// [Image.loadingBuilder] is only invoked **while** the image is still resolving; when
/// loading finishes, this builder is **not** called again. A null [progress] means
/// *indeterminate* progress, not "done" — do not return [child] early or the loader never shows.
Widget catalogPosterNetworkLoadingBuilder(
  BuildContext context,
  Widget? child,
  ImageChunkEvent? progress,
) {
  final tb = progress?.expectedTotalBytes;
  final loaded = progress?.cumulativeBytesLoaded ?? 0;
  double? indicatorValue;
  int? pct;
  if (tb != null && tb > 0) {
    indicatorValue = (loaded / tb).clamp(0.0, 1.0);
    pct = ((loaded / tb) * 100).round().clamp(0, 100);
  }

  return Stack(
    fit: StackFit.expand,
    alignment: Alignment.center,
    children: [
      ColoredBox(
        color: const Color(0xFF1A1D28),
        child: Opacity(
          opacity: 0.28,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
      SizedBox.square(
        dimension: 44,
        child: Center(
          child: SizedBox.square(
            dimension: 34,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  strokeWidth: 2.5,
                  value: indicatorValue,
                ),
                if (pct != null)
                  Text(
                    '$pct%',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      height: 1,
                      color: Theme.of(context).colorScheme.onSurface,
                      shadows: const [
                        Shadow(
                          blurRadius: 3,
                          color: Color(0xCC000000),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

/// Caps concurrent poster byte fetches so reconciliation + grid scroll do not
/// open hundreds of hung [Image.network] streams against the server.
abstract final class _PosterFetchGate {
  static const _maxConcurrent = 8;
  static int _inFlight = 0;
  static final _waitQueue = <Completer<void>>[];

  static Future<T> run<T>(Future<T> Function() action) async {
    while (_inFlight >= _maxConcurrent) {
      final ticket = Completer<void>();
      _waitQueue.add(ticket);
      await ticket.future;
    }
    _inFlight++;
    try {
      return await action();
    } finally {
      _inFlight--;
      if (_waitQueue.isNotEmpty) {
        _waitQueue.removeAt(0).complete();
      }
    }
  }
}

/// Poster bytes via [HomeCinemaClient.readHttpBytes] / timed HTTP GET — avoids
/// [Image.network] hangs under heavy catalog load.
class _PosterBytesImage extends StatefulWidget {
  const _PosterBytesImage({
    super.key,
    required this.client,
    required this.uri,
    required this.fit,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    required this.loadingBuilder,
    required this.errorChild,
    this.onPermanentError,
  });

  final HomeCinemaClient client;
  final String uri;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final int? cacheHeight;
  final Widget Function(BuildContext, Widget, ImageChunkEvent?) loadingBuilder;
  final Widget errorChild;
  final VoidCallback? onPermanentError;

  @override
  State<_PosterBytesImage> createState() => _PosterBytesImageState();
}

class _PosterBytesImageState extends State<_PosterBytesImage> {
  Uint8List? _bytes;
  bool _failed = false;
  int _attempt = 0;
  static const int _maxAttempts = 3;
  static const Duration _fetchTimeout = Duration(seconds: 22);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _PosterBytesImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) {
      _bytes = null;
      _failed = false;
      _attempt = 0;
      _load();
    }
  }

  Future<List<int>?> _fetchBytes(String uri) async {
    final parsed = Uri.parse(uri);
    if (widget.client.uriLooksSameOrigin(uri)) {
      return widget.client.readHttpBytes(parsed, timeout: _fetchTimeout);
    }
    try {
      final r = await http.get(parsed).timeout(_fetchTimeout);
      if (r.statusCode < 200 || r.statusCode >= 300) return null;
      return r.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    final uri = widget.uri;
    try {
      final raw = await _PosterFetchGate.run(() => _fetchBytes(uri));
      if (!mounted || uri != widget.uri) return;
      if (raw == null || raw.length < 32) {
        _scheduleRetryOrFail();
        return;
      }
      setState(() {
        _bytes = Uint8List.fromList(raw);
        _failed = false;
      });
    } catch (_) {
      if (!mounted || uri != widget.uri) return;
      _scheduleRetryOrFail();
    }
  }

  void _scheduleRetryOrFail() {
    if (_attempt + 1 < _maxAttempts) {
      final next = _attempt + 1;
      Future<void>.delayed(Duration(milliseconds: 200 * next), () {
        if (!mounted) return;
        setState(() => _attempt = next);
        _load();
      });
      return;
    }
    widget.onPermanentError?.call();
    if (mounted) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return widget.errorChild;
    final b = _bytes;
    if (b == null) {
      return widget.loadingBuilder(context, const SizedBox.shrink(), null);
    }
    return Image.memory(
      b,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      cacheWidth: widget.cacheWidth,
      cacheHeight: widget.cacheHeight,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => widget.errorChild,
    );
  }
}

/// Poster from catalog item: on-device cache (if prefetched), else network.
class CatalogPosterImage extends StatefulWidget {
  const CatalogPosterImage({
    super.key,
    required this.client,
    required this.item,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
    this.errorPlaceholder,
    this.showNetworkProgress = true,
  });

  final HomeCinemaClient client;
  final Map<String, dynamic> item;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget? errorPlaceholder;
  /// When false, network resolve shows [placeholder] without a centered spinner.
  final bool showNetworkProgress;

  @override
  State<CatalogPosterImage> createState() => _CatalogPosterImageState();
}

class _CatalogPosterImageState extends State<CatalogPosterImage> {
  String _uriSignature = '';
  ValueListenable<int>? _artworkRevision;

  void _attachArtworkRevisionListener() {
    final lk = widget.item['posterLocalKey'] is String
        ? widget.item['posterLocalKey'] as String
        : null;
    final uris = catalogPosterFetchUris(widget.client, widget.item);
    final uri = uris.isNotEmpty ? uris.first : null;
    final next = PosterDiskCache.instance.revisionForArtwork(
      localKey: lk,
      fetchUri: uri,
    );
    if (identical(next, _artworkRevision)) return;
    _artworkRevision?.removeListener(_onPosterCacheRevision);
    _artworkRevision = next;
    _artworkRevision!.addListener(_onPosterCacheRevision);
  }

  @override
  void initState() {
    super.initState();
    _attachArtworkRevisionListener();
    PosterDiskCache.instance.prepare().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _artworkRevision?.removeListener(_onPosterCacheRevision);
    super.dispose();
  }

  void _onPosterCacheRevision() {
    if (mounted) setState(() {});
  }

  int? _decodeCacheDimension(double? logical, BuildContext context) {
    if (logical == null || !logical.isFinite || logical <= 0) return null;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return (logical * dpr).round();
  }

  @override
  void didUpdateWidget(covariant CatalogPosterImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _attachArtworkRevisionListener();
    final next = catalogPosterFetchUris(widget.client, widget.item).join('\u0001');
    if (next != _uriSignature) {
      _uriSignature = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final uris = catalogPosterFetchUris(widget.client, widget.item);
    _uriSignature = uris.join('\u0001');
    if (uris.isEmpty) {
      return widget.placeholder ??
          ColoredBox(
            color: const Color(0xFF1A1D28),
            child: Icon(
              Icons.image_not_supported_outlined,
              size: 40,
              color: const Color(0xFF8B92A8),
            ),
          );
    }
    final onErr = widget.errorPlaceholder ??
        widget.placeholder ??
        const SizedBox.shrink();
    final onLoad = widget.placeholder ?? const SizedBox.shrink();
    final loadingBuilder = widget.showNetworkProgress
        ? catalogPosterNetworkLoadingBuilder
        : (BuildContext context, Widget? child, ImageChunkEvent? progress) =>
            onLoad;
    for (final uri in uris) {
      final lk = widget.item['posterLocalKey'] is String
          ? widget.item['posterLocalKey'] as String
          : null;
      final local = PosterDiskCache.instance.localFileForArtwork(
        localKey: lk,
        fetchUri: uri,
      );
      if (local != null) {
        final lk = widget.item['posterLocalKey'] is String
            ? widget.item['posterLocalKey'] as String
            : null;
        return Image.file(
          local,
          fit: widget.fit,
          width: widget.width,
          height: widget.height,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) {
            unawaited(
              PosterDiskCache.instance.invalidateCorruptArtwork(
                localKey: lk,
                fetchUri: uri,
              ),
            );
            return onErr;
          },
        );
      }
    }
    final cacheW = _decodeCacheDimension(widget.width, context);
    final cacheH = _decodeCacheDimension(widget.height, context);
    return _PosterUriNetworkChain(
      client: widget.client,
      uris: uris,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      cacheWidth: cacheW,
      cacheHeight: cacheH,
      loadingBuilder: loadingBuilder,
      errorChild: onErr,
    );
  }
}

/// Tries each poster URL in order (server cache, then TMDB, etc.).
class _PosterUriNetworkChain extends StatefulWidget {
  const _PosterUriNetworkChain({
    required this.client,
    required this.uris,
    required this.fit,
    this.width,
    this.height,
    this.cacheWidth,
    this.cacheHeight,
    required this.loadingBuilder,
    required this.errorChild,
  });

  final HomeCinemaClient client;
  final List<String> uris;
  final BoxFit fit;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final int? cacheHeight;
  final Widget Function(BuildContext, Widget, ImageChunkEvent?) loadingBuilder;
  final Widget errorChild;

  @override
  State<_PosterUriNetworkChain> createState() => _PosterUriNetworkChainState();
}

class _PosterUriNetworkChainState extends State<_PosterUriNetworkChain> {
  int _index = 0;

  void _tryNextUri() {
    if (_index + 1 >= widget.uris.length) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _index++);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.uris.isEmpty) return widget.errorChild;
    final uri = widget.uris[_index.clamp(0, widget.uris.length - 1)];
    return _PosterBytesImage(
      key: ValueKey<String>('poster-bytes|$uri'),
      client: widget.client,
      uri: uri,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      cacheWidth: widget.cacheWidth,
      cacheHeight: widget.cacheHeight,
      loadingBuilder: widget.loadingBuilder,
      errorChild: _index + 1 < widget.uris.length
          ? widget.loadingBuilder(context, const SizedBox.shrink(), null)
          : widget.errorChild,
      onPermanentError: _index + 1 < widget.uris.length ? _tryNextUri : null,
    );
  }
}
