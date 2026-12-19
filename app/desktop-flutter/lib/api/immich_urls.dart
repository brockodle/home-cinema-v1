/// URL builders for Immich asset media (base already includes `/api`).
class ImmichUrls {
  ImmichUrls._();

  static String normalizeBase(String base) {
    return base.trim().replaceAll(RegExp(r'/+$'), '');
  }

  static String thumbnail(
    String base,
    String assetId, {
    String size = 'preview',
  }) {
    final b = normalizeBase(base);
    final id = Uri.encodeComponent(assetId);
    return '$b/assets/$id/thumbnail?size=${Uri.encodeQueryComponent(size)}';
  }

  static String original(String base, String assetId) {
    final b = normalizeBase(base);
    final id = Uri.encodeComponent(assetId);
    return '$b/assets/$id/original';
  }

  static String assetJson(String base, String assetId) {
    final b = normalizeBase(base);
    final id = Uri.encodeComponent(assetId);
    return '$b/assets/$id';
  }

  static String albumJson(String base, String albumId) {
    final b = normalizeBase(base);
    final id = Uri.encodeComponent(albumId);
    return '$b/albums/$id';
  }

  /// Thumbnail sizes to try when preview is not ready yet.
  static const thumbnailFallbackSizes = ['preview', 'thumbnail'];
}
