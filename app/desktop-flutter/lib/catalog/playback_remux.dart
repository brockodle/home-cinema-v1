/// Containers that *used to* default to remux in older builds; playback now tries
/// **direct byte-range first** and only uses `?remux=1` after a failure (see player).
///
/// **Seek / scrub:** HTTP proxy playback uses Range and supports reliable seeks.
/// `smb://` direct playback seeks over SMB (same as standalone VLC).
/// `?remux=1` is a live fragmented transmux; the desktop player passes `startSec`
/// so scrub/resume reopen FFmpeg at the requested input offset (short buffer gap).
bool playbackPrefersRemux(String relativePath) {
  final norm = relativePath.replaceAll(r'\', '/');
  final slash = norm.lastIndexOf('/');
  final name = slash >= 0 ? norm.substring(slash + 1) : norm;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot >= name.length - 1) return false;
  final ext = name.substring(dot + 1).toLowerCase();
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
  return want.contains(ext);
}

/// Same extensions as [videoExtensions] on the server (`parse-media-name.ts`).
/// Remux is only offered for these — audio-only files cannot use `remux=1`.
bool playbackRemuxServerEligible(String relativePath) {
  final norm = relativePath.replaceAll(r'\', '/');
  final slash = norm.lastIndexOf('/');
  final name = slash >= 0 ? norm.substring(slash + 1) : norm;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot >= name.length - 1) return false;
  final ext = name.substring(dot + 1).toLowerCase();
  const video = {
    'mkv',
    'mp4',
    'm4v',
    'avi',
    'mov',
    'wmv',
    'webm',
    'mpg',
    'mpeg',
    'ts',
    'm2ts',
    'divx',
    'ogm',
    '3gp',
  };
  return video.contains(ext);
}
