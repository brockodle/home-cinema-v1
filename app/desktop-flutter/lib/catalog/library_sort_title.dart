/// Lowercase collation key for A–Z listing: strips a leading English **"The "**
/// (case-insensitive) so e.g. "The Lord of the Rings" sorts under **L**.
String librarySortTitleKey(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return '';
  if (t.length > 4) {
    final lower = t.toLowerCase();
    if (lower.startsWith('the ')) {
      final rest = t.substring(4).trimLeft();
      if (rest.isEmpty) return t.toLowerCase();
      return rest.toLowerCase();
    }
  }
  return t.toLowerCase();
}

/// Prefer [title], then [episodeTitle], then [fileName] (TV episodes often repeat series title).
String librarySortTitleKeyForItem(Map<String, dynamic> m) {
  final t = m['title'];
  if (t is String && t.trim().isNotEmpty) {
    return librarySortTitleKey(t);
  }
  final et = m['episodeTitle'];
  if (et is String && et.trim().isNotEmpty) {
    return librarySortTitleKey(et);
  }
  final f = m['fileName'];
  if (f is String && f.trim().isNotEmpty) {
    return librarySortTitleKey(f);
  }
  return '';
}

int compareLibrarySortTitleStrings(String a, String b) =>
    librarySortTitleKey(a).compareTo(librarySortTitleKey(b));

int compareCatalogItemsByListingTitle(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
) =>
    librarySortTitleKeyForItem(a).compareTo(librarySortTitleKeyForItem(b));

int? catalogMusicTrackSortKey(Map<String, dynamic> r) {
  final v = r['trackNumber'];
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v');
}

int? _catalogMusicTrackFallbackFromFileName(Map<String, dynamic> r) {
  final fn = '${r['fileName'] ?? ''}';
  final lead = RegExp(r'^\s*(\d{1,3})\b').firstMatch(fn);
  if (lead != null) return int.tryParse(lead.group(1)!);
  final mid = RegExp(r'\s[-–—]\s*(\d{1,3})\s+').firstMatch(fn.replaceAll('_', ' '));
  if (mid != null) return int.tryParse(mid.group(1)!);
  return null;
}

/// Music listings: track number (or leading digits in filename), then title.
int compareCatalogItemsByMusicTrackOrder(
  Map<String, dynamic> a,
  Map<String, dynamic> b,
) {
  final at = catalogMusicTrackSortKey(a) ?? _catalogMusicTrackFallbackFromFileName(a);
  final bt = catalogMusicTrackSortKey(b) ?? _catalogMusicTrackFallbackFromFileName(b);
  if (at != null && bt != null && at != bt) return at.compareTo(bt);
  if (at != null && bt == null) return -1;
  if (at == null && bt != null) return 1;
  return compareCatalogItemsByListingTitle(a, b);
}
