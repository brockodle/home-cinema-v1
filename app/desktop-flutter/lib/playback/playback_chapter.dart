/// MKV / container chapter from item-detail-bundle `chapters[]`.
class PlaybackChapter {
  const PlaybackChapter({
    required this.startSec,
    required this.endSec,
    this.title = '',
  });

  final double startSec;
  final double endSec;
  final String title;

  Duration get start => Duration(milliseconds: (startSec * 1000).round());

  String displayTitle({int? index1Based}) {
    final t = title.trim();
    if (t.isNotEmpty) return t;
    if (index1Based != null && index1Based > 0) {
      return 'Chapter $index1Based';
    }
    return 'Chapter';
  }

  static List<PlaybackChapter> parseList(dynamic raw) {
    if (raw is! List) return const [];
    final out = <PlaybackChapter>[];
    for (final row in raw) {
      if (row is! Map) continue;
      final start = _asDouble(row['startSec']);
      final end = _asDouble(row['endSec']);
      if (start == null || start < 0) continue;
      if (end == null || end <= start) continue;
      final title = '${row['title'] ?? ''}'.trim();
      out.add(PlaybackChapter(startSec: start, endSec: end, title: title));
    }
    out.sort((a, b) => a.startSec.compareTo(b.startSec));
    return out;
  }

  static List<PlaybackChapter> fromBundle(Map<String, dynamic>? bundle) {
    if (bundle == null) return const [];
    final fromTop = parseList(bundle['chapters']);
    if (fromTop.isNotEmpty) return fromTop;
    final meta = bundle['meta'];
    if (meta is Map) {
      return parseList(meta['chapters']);
    }
    return const [];
  }

  static double? _asDouble(dynamic v) {
    if (v is num && v.isFinite) return v.toDouble();
    if (v is String) {
      final n = double.tryParse(v.trim());
      if (n != null && n.isFinite) return n;
    }
    return null;
  }
}
