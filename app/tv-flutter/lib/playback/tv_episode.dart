final RegExp _tvEpisodeCode = RegExp(
  r'([Ss])(\d{1,2})([Ee])(\d{1,2})(?=\.[^/]+$)',
);

bool relativePathLooksLikeTvEpisode(String relativePath) {
  return _tvEpisodeCode.hasMatch(relativePath.replaceAll(r'\', '/'));
}

String? guessNextEpisodeRelativePath(String relativePath) {
  final norm = relativePath.replaceAll(r'\', '/');
  final m = _tvEpisodeCode.firstMatch(norm);
  if (m == null) return null;
  final epDigits = m.group(4)!.length;
  final nextEp = int.parse(m.group(4)!) + 1;
  if (nextEp > 999) return null;
  final padEp = nextEp.toString().padLeft(epDigits, '0');
  final replacement = '${m.group(1)}${m.group(2)}${m.group(3)}$padEp';
  return norm.replaceRange(m.start, m.end, replacement);
}

int coerceRoot(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('$v') ?? 0;
}
