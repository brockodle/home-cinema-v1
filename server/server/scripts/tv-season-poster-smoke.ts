#!/usr/bin/env npx tsx
/**
 * Smoke-test per-season TVDB poster URLs (The IT Crowd default, TVDB 80168).
 * Loads repo-root `.env` (needs TVDB_API_KEY).
 *
 * Usage:
 *   npx tsx scripts/tv-season-poster-smoke.ts
 *   TV_SEASON_POSTER_SMOKE_SERIES_ID=79216 npx tsx scripts/tv-season-poster-smoke.ts
 */
import { config } from "dotenv";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
config({ path: resolve(repoRoot, ".env") });

import {
  tvdbLoadSeriesExtended,
  tvdbSeasonPosterUrls,
} from "../src/tvdb-client.js";

const DEFAULT_SERIES_ID = "79216"; // The IT Crowd (2006)

async function main(): Promise<void> {
  const seriesId = (
    process.env.TV_SEASON_POSTER_SMOKE_SERIES_ID ?? DEFAULT_SERIES_ID
  ).trim();
  if (!(process.env.TVDB_API_KEY ?? "").trim()) {
    console.error("TVDB_API_KEY is required in .env");
    process.exit(1);
  }

  console.log("Loading series extended:", seriesId);
  const bundle = await tvdbLoadSeriesExtended(seriesId);
  if (!bundle) {
    console.error("Series not found:", seriesId);
    process.exit(1);
  }
  console.log("Series:", bundle.resolved.name);
  console.log("Series poster:", bundle.resolved.posterUrl ?? "(none)");

  const rows = await tvdbSeasonPosterUrls(seriesId, {
    extendedJson: bundle.raw,
  });
  if (rows.length === 0) {
    console.error("FAIL: no season posters returned");
    process.exit(1);
  }

  console.log("\nSeason posters:");
  for (const r of rows) {
    console.log(`  S${r.season}: ${r.posterUrl}`);
  }

  const bySeason = new Map(rows.map((r) => [r.season, r.posterUrl]));
  const required = [1, 2, 3, 4];
  for (const sn of required) {
    const url = bySeason.get(sn);
    if (!url?.startsWith("https://artworks.thetvdb.com/")) {
      console.error(`FAIL: season ${sn} missing valid poster URL`);
      process.exit(1);
    }
  }

  const s1 = bySeason.get(1)!;
  const seriesPoster = bundle.resolved.posterUrl ?? "";
  if (seriesPoster && s1 === seriesPoster) {
    console.warn(
      "WARN: season 1 poster equals series poster (may be OK for some shows)"
    );
  }

  const uniqueUrls = new Set(
    required.map((sn) => bySeason.get(sn)).filter(Boolean)
  );
  if (uniqueUrls.size < 2) {
    console.error(
      "FAIL: seasons 1–4 should include at least two distinct poster URLs"
    );
    process.exit(1);
  }

  console.log("\nOK: per-season posters loaded for The IT Crowd testbed.");
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
