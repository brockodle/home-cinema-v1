import { runWithMetadataExternalFetchAllowed } from "./metadata-external-fetch-gate.js";
import type { LibraryRootEntry } from "./library-config.js";
import type { CatalogItem } from "./library-catalog.js";
import { translateEpisodeRowIfNeeded } from "./metadata-translate.js";

export function isIdleTranslateEnabled(): boolean {
  return (process.env.SMB_TRANSLATE_ON_IDLE ?? "").trim() === "1";
}

export function idleTranslateMaxPerPass(): number {
  const raw = (process.env.SMB_TRANSLATE_IDLE_MAX_PER_PASS ?? "5").trim();
  const n = Math.floor(Number(raw));
  if (!Number.isFinite(n) || n <= 0) return 5;
  return Math.min(n, 50);
}

/** Background reconcile hook: translate up to N newly enriched TV episode rows. */
export async function runIdleTvTranslationPass(
  roots: LibraryRootEntry[],
  candidates: CatalogItem[]
): Promise<number> {
  if (!isIdleTranslateEnabled()) return 0;
  const tvRows = candidates.filter(
    (it) => it.category === "tv" || it.kind === "tv"
  );
  if (tvRows.length === 0) return 0;

  const max = idleTranslateMaxPerPass();
  let translated = 0;

  for (const row of tvRows.slice(0, max)) {
    const entry = roots.find((r) => r.id === row.root);
    if (!entry) continue;
    try {
      const ok = await runWithMetadataExternalFetchAllowed(() =>
        translateEpisodeRowIfNeeded(entry, row)
      );
      if (ok) translated++;
    } catch (e) {
      console.warn(
        "[Home Cinema] idle TV translate:",
        e instanceof Error ? e.message : e
      );
    }
  }

  if (translated > 0) {
    console.log(
      `[Home Cinema] idle TV translate: ${translated} episode row(s) updated to English.`
    );
  }
  return translated;
}
