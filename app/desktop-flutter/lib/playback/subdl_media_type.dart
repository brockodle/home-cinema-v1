/// SubDL `type` resolution — mirrors server path silos over metadata `kind`.
String subdlMediaType({
  required String relativePath,
  Map<String, dynamic>? meta,
}) {
  final norm = relativePath.replaceAll(r'\', '/');
  final segs = norm
      .split('/')
      .where((s) => s.trim().isNotEmpty)
      .map(_normLibraryDirSegment)
      .toList();

  for (final s in segs) {
    if (_movieSiloNames.contains(s)) return 'movie';
  }
  for (final s in segs) {
    if (_tvSiloNames.contains(s)) return 'tv';
  }

  final base = segs.isNotEmpty ? segs.last : norm;
  if (RegExp(r'[Ss]\d{1,2}[Ee]\d{1,4}').hasMatch(base)) return 'tv';
  if (RegExp(r'\b\d{1,2}[xX]\d{1,4}\b').hasMatch(base)) return 'tv';

  final m = meta;
  if (m != null) {
    final c = '${m['category'] ?? ''}'.toLowerCase();
    final k = '${m['kind'] ?? ''}'.toLowerCase();
    if (c == 'movie') return 'movie';
    if (c == 'tv') return 'tv';
    if (k == 'tv') return 'tv';
  }
  return 'movie';
}

bool subdlMediaTypeIsTv({
  required String relativePath,
  Map<String, dynamic>? meta,
}) {
  return subdlMediaType(relativePath: relativePath, meta: meta) == 'tv';
}

String _normLibraryDirSegment(String name) {
  return name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
}

const _movieSiloNames = {'movies', 'movie', 'films', 'video'};
const _tvSiloNames = {'tv shows', 'tv-shows', 'tv show'};
