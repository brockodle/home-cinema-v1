bool playbackPrefersRemux(String relativePath) {
  final norm = relativePath.replaceAll(r'\', '/');
  final slash = norm.lastIndexOf('/');
  final name = slash >= 0 ? norm.substring(slash + 1) : norm;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot >= name.length - 1) return false;
  const want = {
    'mkv',
    'avi',
    'wmv',
    'mpeg',
    'mpg',
    'm2ts',
    'mts',
    'vob',
    'ts',
    'm2v',
    'evo',
  };
  return want.contains(name.substring(dot + 1).toLowerCase());
}
