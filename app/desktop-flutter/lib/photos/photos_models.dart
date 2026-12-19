class ImmichAsset {
  const ImmichAsset({
    required this.id,
    required this.type,
    this.originalFileName,
    this.localDateTime,
    this.fileCreatedAt,
    this.thumbhash,
    this.exifInfo,
  });

  final String id;
  final String type;
  final String? originalFileName;
  final DateTime? localDateTime;
  final DateTime? fileCreatedAt;
  final String? thumbhash;
  final Map<String, dynamic>? exifInfo;

  String get displayTitle =>
      (originalFileName?.trim().isNotEmpty == true)
          ? originalFileName!.trim()
          : id;

  DateTime? get sortDate => localDateTime ?? fileCreatedAt;

  factory ImmichAsset.fromJson(Map<String, dynamic> j) {
    return ImmichAsset(
      id: '${j['id'] ?? ''}',
      type: '${j['type'] ?? 'IMAGE'}',
      originalFileName: j['originalFileName'] as String?,
      localDateTime: _parseDate(j['localDateTime']),
      fileCreatedAt: _parseDate(j['fileCreatedAt']),
      thumbhash: j['thumbhash'] as String?,
      exifInfo: j['exifInfo'] is Map
          ? Map<String, dynamic>.from(j['exifInfo'] as Map)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        if (originalFileName != null) 'originalFileName': originalFileName,
        if (localDateTime != null)
          'localDateTime': localDateTime!.toIso8601String(),
        if (fileCreatedAt != null)
          'fileCreatedAt': fileCreatedAt!.toIso8601String(),
        if (thumbhash != null) 'thumbhash': thumbhash,
        if (exifInfo != null) 'exifInfo': exifInfo,
      };
}

class ImmichAlbum {
  const ImmichAlbum({
    required this.id,
    required this.albumName,
    this.description,
    this.assetCount = 0,
    this.thumbnailAssetId,
    this.assets = const [],
  });

  final String id;
  final String albumName;
  final String? description;
  final int assetCount;
  final String? thumbnailAssetId;
  final List<ImmichAsset> assets;

  factory ImmichAlbum.fromJson(Map<String, dynamic> j) {
    final assetsRaw = j['assets'];
    final assets = assetsRaw is List
        ? assetsRaw
            .whereType<Map>()
            .map((e) => ImmichAsset.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <ImmichAsset>[];
    return ImmichAlbum(
      id: '${j['id'] ?? ''}',
      albumName: '${j['albumName'] ?? j['name'] ?? 'Album'}',
      description: j['description'] as String?,
      assetCount: (j['assetCount'] as num?)?.toInt() ?? assets.length,
      thumbnailAssetId: j['albumThumbnailAssetId'] as String? ??
          j['thumbnailAssetId'] as String?,
      assets: assets,
    );
  }
}

class ImmichSearchResult {
  const ImmichSearchResult({
    required this.items,
    this.nextPage,
  });

  final List<ImmichAsset> items;
  final int? nextPage;

  factory ImmichSearchResult.fromSearchResponse(Map<String, dynamic> j) {
    final assetsBlock = j['assets'];
    if (assetsBlock is! Map) {
      return const ImmichSearchResult(items: []);
    }
    final itemsRaw = assetsBlock['items'];
    final items = itemsRaw is List
        ? itemsRaw
            .whereType<Map>()
            .map((e) => ImmichAsset.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : <ImmichAsset>[];
    final next = assetsBlock['nextPage'];
    return ImmichSearchResult(
      items: items,
      nextPage: _parseNextPage(next),
    );
  }
}

int? _parseNextPage(Object? raw) {
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim());
  return null;
}

DateTime? _parseDate(Object? raw) {
  if (raw is! String || raw.trim().isEmpty) return null;
  return DateTime.tryParse(raw);
}
