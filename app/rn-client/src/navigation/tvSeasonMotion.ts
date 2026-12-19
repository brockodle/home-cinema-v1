/** Flutter progressive_fade timings for TV season switches. */
export type SeasonTransitionPhase =
  | 'idle'
  | 'fadeOut'
  | 'loading'
  | 'cascadeIn';

export const TvSeasonMotion = {
  fadeOutMs: 200,
  cascadeStaggerMs: 40,
  cascadeMaxStaggerMs: 800,
  tileFadeMs: 220,
} as const;

export function cascadeStaggerMs(itemCount: number): number {
  if (itemCount <= 0) return TvSeasonMotion.cascadeStaggerMs;
  return Math.max(
    1,
    Math.min(
      TvSeasonMotion.cascadeStaggerMs,
      Math.ceil(TvSeasonMotion.cascadeMaxStaggerMs / itemCount)
    )
  );
}
