import 'package:flutter/material.dart';

class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.uri,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  final String? uri;
  final double? width;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final w = width ?? 140;
    final h = height ?? 210;
    if (uri == null || uri!.isEmpty) {
      return Container(
        width: w,
        height: h,
        color: Colors.grey.shade800,
        child: const Icon(Icons.movie, size: 48, color: Colors.white54),
      );
    }
    return Image.network(
      uri!,
      width: w,
      height: h,
      fit: fit,
      errorBuilder: (_, __, ___) => Container(
        width: w,
        height: h,
        color: Colors.grey.shade800,
        child: const Icon(Icons.broken_image, color: Colors.white54),
      ),
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return Container(
          width: w,
          height: h,
          color: Colors.grey.shade900,
          alignment: Alignment.center,
          child: const CircularProgressIndicator(strokeWidth: 2),
        );
      },
    );
  }
}

String? posterFromRow(Map<String, dynamic> row, String serverBase) {
  final p = row['posterUrl'];
  if (p is String && p.trim().isNotEmpty) {
    final s = p.trim();
    if (s.startsWith('http')) return s;
    return '$serverBase${s.startsWith('/') ? '' : '/'}$s';
  }
  final key = row['posterLocalKey'];
  if (key is String && key.trim().isNotEmpty) {
    return '$serverBase/api/library/poster/${Uri.encodeComponent(key.trim())}';
  }
  return null;
}

String rowTitle(Map<String, dynamic> row) {
  final t = row['title'] ?? row['tvShowTitle'] ?? row['fileName'];
  return '$t'.trim().isEmpty ? 'Untitled' : '$t'.trim();
}
