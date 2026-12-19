#!/usr/bin/env npx tsx
/**
 * Stress-tests TVDB per-episode bulk fetch (same code path as bulk “Fix metadata”).
 * Loads repo-root `.env`. Prefer `TVDB_BULK_SMOKE_SERIES_ID` (Dragon Ball Z ≈ 81463).
 */
import { config } from "dotenv";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
config({ path: resolve(repoRoot, ".env") });

import {
  tvdbBuildDefaultEpisodesLookup,
  tvdbBuildEpisodesLookupForPairs,
  tvdbSearchSeriesSafe,
} from "../src/tvdb-client.js";

async function main(): Promise<void> {
  const envId = (process.env.TVDB_BULK_SMOKE_SERIES_ID ?? "").trim();
  const query = (process.env.TVDB_BULK_SMOKE_QUERY ?? "ドラゴンボールZ").trim();
  let seriesId = envId;
  if (!seriesId) {
    const hits = await tvdbSearchSeriesSafe(query);
    const prefer =
      hits.find((h) => /ドラゴンボール\s*z/i.test(h.name)) ??
      hits.find((h) => /dragon\s*ball\s*z/i.test(h.name)) ??
      hits.find((h) => h.firstAirYear === 1989) ??
      hits[0];
    if (!prefer) {
      console.error("No TVDB hits for query:", query);
      process.exit(1);
    }
    seriesId = prefer.tvdbId;
    console.log("Resolved series:", prefer.name, `(${seriesId})`);
  } else {
    console.log("Using TVDB_BULK_SMOKE_SERIES_ID:", seriesId);
  }

  const tList = Date.now();
  const base = await tvdbBuildDefaultEpisodesLookup(seriesId);
  const listMs = Date.now() - tList;
  console.log(`Default episode list → ${base.size} usable rows in ${listMs}ms`);

  const pairs = [...base.keys()]
    .map((k) => {
      const [s, e] = k.split("_").map((x) => Number(x));
      return { season: s, episode: e };
    })
    .filter((p) => Number.isFinite(p.season) && Number.isFinite(p.episode))
    .sort((a, b) => a.season - b.season || a.episode - b.episode);

  if (pairs.length < 8) {
    console.error("Too few rows; check series id or TVDB_API_KEY.");
    process.exit(1);
  }

  const synthRaw = (process.env.TVDB_BULK_SMOKE_SYNTH_PAIRS ?? "").trim();
  const synthN =
    synthRaw && /^\d+$/.test(synthRaw)
      ? Math.min(320, Math.max(1, Number(synthRaw)))
      : 0;

  const tail =
    synthN > 0
      ? Array.from({ length: synthN }, (_, i) => ({
          season: Math.floor(i / 40) + 1,
          episode: (i % 40) + 1,
        }))
      : pairs.slice(
          -Math.min(
            pairs.length,
            Math.max(8, Number(process.env.TVDB_BULK_SMOKE_TAIL ?? "40") || 40)
          )
        );

  console.log(
    synthN > 0
      ? `Pair-fetch (synthetic ${tail.length} pairs, many may be empty on TVDB)…`
      : `Pair-fetch (bulk apply path): ${tail.length} episodes (tail of ${pairs.length})…`
  );

  const t1 = Date.now();
  const m = await tvdbBuildEpisodesLookupForPairs(seriesId, tail, {
    onChunkProgress(c, t, d) {
      const hint = d ? ` ${d}` : "";
      process.stdout.write(`\r  ${c} / ${t}${hint}   `);
    },
  });
  const pairMs = Date.now() - t1;
  process.stdout.write("\n");
  console.log(`Pair-fetch finished in ${pairMs}ms, merged map size ${m.size}`);

  const maxMs = Number(process.env.TVDB_BULK_SMOKE_MAX_MS ?? "180000");
  if (!Number.isFinite(maxMs) || maxMs < 1) {
    console.error("Invalid TVDB_BULK_SMOKE_MAX_MS");
    process.exit(1);
  }
  if (pairMs > maxMs) {
    console.error(`FAIL: ${pairMs}ms exceeds TVDB_BULK_SMOKE_MAX_MS=${maxMs}`);
    process.exit(1);
  }
  console.log("OK (within max duration).");
}

void main().catch((e) => {
  console.error(e);
  process.exit(1);
});
