/// Shared fade/cascade timing for progressive content reveal.
enum ProgressiveFadePhase {
  idle,
  fadeOut,
  loading,
  cascadeIn,
}

const Duration kProgressiveFadeOutDuration = Duration(milliseconds: 200);
const Duration kProgressiveFadeInDuration = Duration(milliseconds: 220);
const Duration kProgressiveCascadeStagger = Duration(milliseconds: 40);
const int kProgressiveCascadeMaxStaggerMs = 800;

/// Per-tile stagger for [itemCount] items (matches TV episode cascade).
Duration progressiveCascadeStaggerForCount(int itemCount) {
  if (itemCount <= 0) return kProgressiveCascadeStagger;
  final ms = (kProgressiveCascadeMaxStaggerMs / itemCount)
      .clamp(1, kProgressiveCascadeStagger.inMilliseconds)
      .round();
  return Duration(milliseconds: ms);
}

/// Opacity for tile at [index] during cascade reveal.
double progressiveCascadeOpacity({
  required int index,
  required int visibleCount,
}) {
  if (visibleCount <= 0) return 0;
  return index < visibleCount ? 1.0 : 0.0;
}
