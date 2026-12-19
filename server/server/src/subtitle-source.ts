/** How an SRT was produced / which cache slot it occupies. */
export type SubtitleSource = "embedded" | "subdl" | "sibling";

export function parseSubtitleSource(
  raw: string | undefined | null
): SubtitleSource | null {
  const s = (raw ?? "").trim().toLowerCase();
  if (s === "embedded" || s === "subdl" || s === "sibling") return s;
  return null;
}
