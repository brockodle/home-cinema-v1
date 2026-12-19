import '../catalog/library_sort_title.dart';
import '../catalog/music_album_display.dart';

enum MusicQueueSource { album, artist }

enum MusicRepeatMode { off, all, one }

MusicRepeatMode cycleMusicRepeatMode(MusicRepeatMode mode) {
  switch (mode) {
    case MusicRepeatMode.off:
      return MusicRepeatMode.all;
    case MusicRepeatMode.all:
      return MusicRepeatMode.one;
    case MusicRepeatMode.one:
      return MusicRepeatMode.off;
  }
}

class MusicQueueEntry {
  const MusicQueueEntry({
    required this.rootId,
    required this.relativePath,
    required this.track,
  });

  final int rootId;
  final String relativePath;
  final Map<String, dynamic> track;

  String get normalizedPath => relativePath.replaceAll(r'\', '/');
}

class MusicPlaybackQueue {
  MusicPlaybackQueue({
    required this.source,
    required this.contextLabel,
    required this.entries,
    required this.currentIndex,
    required this.originalOrder,
    required this.baselineEntries,
    this.artistName,
    this.albumName,
    this.albumYear,
    this.artItem = const {},
  });

  final MusicQueueSource source;
  final String contextLabel;
  final String? artistName;
  final String? albumName;
  final String? albumYear;
  final Map<String, dynamic> artItem;
  final List<MusicQueueEntry> entries;
  final List<int> originalOrder;
  final List<MusicQueueEntry> baselineEntries;
  final int currentIndex;

  int get length => entries.length;

  bool get isEmpty => entries.isEmpty;

  MusicQueueEntry? get current {
    if (currentIndex < 0 || currentIndex >= entries.length) return null;
    return entries[currentIndex];
  }

  MusicPlaybackQueue copyWith({
    List<MusicQueueEntry>? entries,
    List<int>? originalOrder,
    List<MusicQueueEntry>? baselineEntries,
    int? currentIndex,
  }) {
    return MusicPlaybackQueue(
      source: source,
      contextLabel: contextLabel,
      artistName: artistName,
      albumName: albumName,
      albumYear: albumYear,
      artItem: artItem,
      entries: entries ?? this.entries,
      originalOrder: originalOrder ?? this.originalOrder,
      baselineEntries: baselineEntries ?? this.baselineEntries,
      currentIndex: currentIndex ?? this.currentIndex,
    );
  }
}

int _coerceRootId(Map<String, dynamic> track, int fallbackRootId) {
  if (fallbackRootId > 0) return fallbackRootId;
  final r = track['root'] ?? track['smbRoot'];
  if (r is int) return r;
  if (r is num) return r.toInt();
  return int.tryParse('$r') ?? 0;
}

String _trackRelativePath(Map<String, dynamic> track) {
  for (final k in ['path', 'smbPath', 'relPath']) {
    final v = track[k];
    if (v is String && v.trim().isNotEmpty) {
      return v.trim().replaceAll(r'\', '/');
    }
  }
  return '';
}

Map<String, dynamic> _artItemFromTracks(List<Map<String, dynamic>> tracks) {
  for (final t in tracks) {
    final lk = '${t['posterLocalKey'] ?? ''}'.trim();
    final pu = '${t['posterUrl'] ?? ''}'.trim();
    if (lk.isNotEmpty || pu.isNotEmpty) {
      return <String, dynamic>{
        if (lk.isNotEmpty) 'posterLocalKey': lk,
        if (pu.isNotEmpty) 'posterUrl': pu,
      };
    }
  }
  return const {};
}

List<MusicQueueEntry> _entriesFromTracks(
  List<Map<String, dynamic>> tracks, {
  required int fallbackRootId,
}) {
  final out = <MusicQueueEntry>[];
  for (final t in tracks) {
    final rel = _trackRelativePath(t);
    if (rel.isEmpty) continue;
    final root = _coerceRootId(t, fallbackRootId);
    if (root <= 0) continue;
    out.add(MusicQueueEntry(rootId: root, relativePath: rel, track: t));
  }
  return out;
}

MusicPlaybackQueue buildAlbumQueue({
  required List<Map<String, dynamic>> tracks,
  required int startIndex,
  required String albumName,
  required String artistName,
  required int fallbackRootId,
}) {
  final sorted = List<Map<String, dynamic>>.from(tracks)
    ..sort(compareCatalogItemsByMusicTrackOrder);
  final entries = _entriesFromTracks(sorted, fallbackRootId: fallbackRootId);
  final idx = startIndex.clamp(0, entries.isEmpty ? 0 : entries.length - 1);
  return MusicPlaybackQueue(
    source: MusicQueueSource.album,
    contextLabel: albumName,
    artistName: artistName,
    albumName: albumName,
    albumYear: musicAlbumDisplayYear(sorted),
    artItem: _artItemFromTracks(sorted),
    entries: entries,
    originalOrder: List<int>.generate(entries.length, (i) => i),
    baselineEntries: List<MusicQueueEntry>.from(entries),
    currentIndex: entries.isEmpty ? 0 : idx,
  );
}

MusicPlaybackQueue buildArtistQueue({
  required List<Map<String, dynamic>> tracks,
  required int startIndex,
  required String artistName,
}) {
  final sorted = List<Map<String, dynamic>>.from(tracks)
    ..sort(compareCatalogItemsByMusicTrackOrder);
  final entries = _entriesFromTracks(sorted, fallbackRootId: 0);
  final idx = startIndex.clamp(0, entries.isEmpty ? 0 : entries.length - 1);
  return MusicPlaybackQueue(
    source: MusicQueueSource.artist,
    contextLabel: artistName,
    artistName: artistName,
    artItem: _artItemFromTracks(sorted),
    entries: entries,
    originalOrder: List<int>.generate(entries.length, (i) => i),
    baselineEntries: List<MusicQueueEntry>.from(entries),
    currentIndex: entries.isEmpty ? 0 : idx,
  );
}

/// Fisher–Yates shuffle of [0..length), keeping [pinnedIndex] first when set.
List<int> shuffledOrder(int length, {int? pinnedIndex, int seed = 0}) {
  if (length <= 1) return List<int>.generate(length, (i) => i);
  final order = List<int>.generate(length, (i) => i);
  var state = seed == 0 ? 0x9E3779B9 : seed;
  int next() {
    state = (state * 1103515245 + 12345) & 0x7fffffff;
    return state;
  }

  for (var i = order.length - 1; i > 0; i--) {
    final j = next() % (i + 1);
    final tmp = order[i];
    order[i] = order[j];
    order[j] = tmp;
  }

  if (pinnedIndex != null &&
      pinnedIndex >= 0 &&
      pinnedIndex < order.length &&
      order[0] != pinnedIndex) {
    final pi = order.indexOf(pinnedIndex);
    if (pi > 0) {
      order[pi] = order[0];
      order[0] = pinnedIndex;
    }
  }
  return order;
}

MusicPlaybackQueue applyShuffleToQueue(
  MusicPlaybackQueue queue, {
  required bool shuffleEnabled,
  int seed = 0,
}) {
  if (!shuffleEnabled) {
    final current = queue.current;
    if (current == null) return queue;
    var origIdx = 0;
    for (var i = 0; i < queue.baselineEntries.length; i++) {
      final b = queue.baselineEntries[i];
      if (b.rootId == current.rootId &&
          b.normalizedPath == current.normalizedPath) {
        origIdx = i;
        break;
      }
    }
    return queue.copyWith(
      entries: List<MusicQueueEntry>.from(queue.baselineEntries),
      currentIndex: origIdx,
    );
  }

  final order = shuffledOrder(
    queue.entries.length,
    pinnedIndex: queue.currentIndex,
    seed: seed,
  );
  final shuffled = [for (final i in order) queue.entries[i]];
  return queue.copyWith(entries: shuffled, currentIndex: 0);
}

int? nextQueueIndex({
  required int currentIndex,
  required int length,
  required MusicRepeatMode repeat,
}) {
  if (length <= 0) return null;
  if (repeat == MusicRepeatMode.one) return currentIndex;
  if (currentIndex + 1 < length) return currentIndex + 1;
  if (repeat == MusicRepeatMode.all) return 0;
  return null;
}

int? previousQueueIndex({
  required int currentIndex,
  required int length,
  required MusicRepeatMode repeat,
}) {
  if (length <= 0) return null;
  if (repeat == MusicRepeatMode.one) return currentIndex;
  if (currentIndex > 0) return currentIndex - 1;
  if (repeat == MusicRepeatMode.all) return length - 1;
  return null;
}

bool queueHasNext({
  required int currentIndex,
  required int length,
  required MusicRepeatMode repeat,
}) {
  return nextQueueIndex(
        currentIndex: currentIndex,
        length: length,
        repeat: repeat,
      ) !=
      null;
}

bool queueHasPrevious({
  required int currentIndex,
  required int length,
  required MusicRepeatMode repeat,
}) {
  return previousQueueIndex(
        currentIndex: currentIndex,
        length: length,
        repeat: repeat,
      ) !=
      null;
}

bool tracksMatchQueueEntry(
  MusicQueueEntry entry,
  int rootId,
  String relativePath,
) {
  final norm = relativePath.replaceAll(r'\', '/');
  return entry.rootId == rootId && entry.normalizedPath == norm;
}
