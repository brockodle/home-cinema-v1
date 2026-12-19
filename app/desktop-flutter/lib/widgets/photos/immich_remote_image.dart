import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../api/immich_api_client.dart';
import '../../api/immich_urls.dart';

/// Loads Immich thumbnails/originals with `x-api-key` (not [Image.network]).
class ImmichRemoteImage extends StatefulWidget {
  const ImmichRemoteImage({
    super.key,
    required this.client,
    required this.assetId,
    this.fit = BoxFit.cover,
    this.useOriginal = false,
    this.placeholder,
    this.error,
  });

  final ImmichApiClient client;
  final String assetId;
  final BoxFit fit;
  final bool useOriginal;
  final Widget? placeholder;
  final Widget? error;

  @override
  State<ImmichRemoteImage> createState() => _ImmichRemoteImageState();
}

class _ImmichRemoteImageState extends State<ImmichRemoteImage> {
  Uint8List? _bytes;
  bool _failed = false;
  int _fallbackIndex = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ImmichRemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId ||
        oldWidget.useOriginal != widget.useOriginal) {
      _bytes = null;
      _failed = false;
      _fallbackIndex = 0;
      _load();
    }
  }

  List<Uri> _candidateUris() {
    final base = widget.client.base;
    final id = widget.assetId;
    if (widget.useOriginal) {
      return [Uri.parse(ImmichUrls.original(base, id))];
    }
    final sizes = ImmichUrls.thumbnailFallbackSizes;
    final uris = <Uri>[
      for (final size in sizes)
        Uri.parse(ImmichUrls.thumbnail(base, id, size: size)),
      Uri.parse(ImmichUrls.original(base, id)),
    ];
    return uris;
  }

  Future<void> _load() async {
    final uris = _candidateUris();
    for (var i = _fallbackIndex; i < uris.length; i++) {
      final bytes = await widget.client.readAuthenticatedBytes(uris[i]);
      if (!mounted) return;
      if (bytes != null && bytes.isNotEmpty) {
        setState(() {
          _bytes = Uint8List.fromList(bytes);
          _failed = false;
          _fallbackIndex = i;
        });
        return;
      }
    }
    if (mounted) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_bytes != null) {
      return Image.memory(
        _bytes!,
        fit: widget.fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      );
    }
    if (_failed) {
      return widget.error ??
          ColoredBox(
            color: const Color(0xFF1A1D28),
            child: Icon(
              Icons.broken_image_outlined,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          );
    }
    return widget.placeholder ??
        const ColoredBox(
          color: Color(0xFF1A1D28),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
  }
}
