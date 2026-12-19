/// LRU cache of catalog rows by `root:path` for thin-client detail lookups.
class DetailRowCache {
  DetailRowCache({this.maxEntries = 200});

  final int maxEntries;
  final Map<String, Map<String, dynamic>> _rows = {};
  final List<String> _order = [];

  static String keyFor(int root, String path) => '$root:$path';

  Map<String, dynamic>? get(int root, String path) {
    return _rows[keyFor(root, path)];
  }

  void put(int root, String path, Map<String, dynamic> row) {
    final k = keyFor(root, path);
    if (_rows.containsKey(k)) {
      _order.remove(k);
    }
    _rows[k] = Map<String, dynamic>.from(row);
    _order.add(k);
    while (_order.length > maxEntries) {
      final old = _order.removeAt(0);
      _rows.remove(old);
    }
  }

  void putAll(Iterable<Map<String, dynamic>> rows) {
    for (final row in rows) {
      final root = (row['root'] as num?)?.toInt();
      final path = row['path'] as String?;
      if (root == null || path == null || path.isEmpty) continue;
      put(root, path, row);
    }
  }

  void remove(int root, String path) {
    final k = keyFor(root, path);
    _rows.remove(k);
    _order.remove(k);
  }

  void clear() {
    _rows.clear();
    _order.clear();
  }
}

/// Thin session: revision + detail cache (no full-library mirror).
class LibrarySessionState {
  LibrarySessionState();

  int? catalogRevision;
  final DetailRowCache detailRows = DetailRowCache();
}
