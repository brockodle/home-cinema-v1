/// When playback counts as fully watched (matches desktop + catalog overlay rules).
bool playbackShouldMarkCompleted({
  required double positionSec,
  required double durationSec,
  double ratio = 0.92,
  double minDurationSec = 10,
}) {
  if (durationSec <= minDurationSec) return false;
  if (positionSec < 1) return false;
  return positionSec / durationSec >= ratio;
}

/// In-progress resume worth restoring (not near the end).
double? playbackResumeSecFromEntry(Map<String, dynamic> entry) {
  if (entry['completed'] == true) return null;
  final pos = (entry['positionSec'] as num?)?.toDouble() ?? 0;
  final dur = (entry['durationSec'] as num?)?.toDouble() ?? 0;
  if (pos < 5) return null;
  if (dur > 10 && pos / dur > 0.92) return null;
  return pos;
}
