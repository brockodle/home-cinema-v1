#!/usr/bin/env npx tsx
/**
 * Proves TV show hero backdrop acquisition end-to-end:
 * TVDB resolve → HTTP 200 → server poster cache → optional live API route.
 *
 *   npm run verify:tv-hero-backdrop -w server
 *   HOMECINEMA_E2E_BASE=http://nas.example:8787 npm run verify:tv-hero-backdrop -w server
 */
import { config } from "dotenv";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { isTvdbSeriesHeroBackdropUrl } from "../src/tvdb-client.js";
import { resolveAndCacheTvSeriesHeroBackdrop } from "../src/tv-hero-backdrop.js";

const __dirname = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(__dirname, "../..");
config({ path: resolve(repoRoot, ".env") });

const BASE = (process.env.HOMECINEMA_E2E_BASE ?? "http://127.0.0.1:8787").replace(
  /\/$/,
  ""
);

const SHOWS: { label: string; tvdbId: string }[] = [
  { label: "Star Trek: TNG", tvdbId: "71470" },
  { label: "Samurai Jack", tvdbId: "75164" },
];

async function verifyLocal(tvdbId: string, label: string): Promise<void> {
  const r = await resolveAndCacheTvSeriesHeroBackdrop(tvdbId);
  if (!r.ok || !r.backdropUrl) {
    throw new Error(`${label}: resolve failed (tvdbId=${tvdbId})`);
  }
  if (!isTvdbSeriesHeroBackdropUrl(r.backdropUrl)) {
    throw new Error(`${label}: not a hero URL: ${r.backdropUrl}`);
  }
  if (r.bytesCached < 32) {
    throw new Error(
      `${label}: image bytes too small (${r.bytesCached}) for ${r.backdropUrl}`
    );
  }
  console.log(
    `  ok ${label}: ${r.backdropUrl} (${r.bytesCached} bytes` +
      (r.backdropLocalKey ? `, cached ${r.backdropLocalKey}` : "") +
      ")"
  );
}

async function verifyLiveRoute(tvdbId: string, label: string): Promise<void> {
  const url = `${BASE}/api/library/metadata/tv-series-backdrop?tvdbId=${encodeURIComponent(tvdbId)}`;
  let res: Response;
  try {
    res = await fetch(url);
  } catch (e) {
    console.warn(
      `  skip live route ${label}: ${e instanceof Error ? e.message : e}`
    );
    return;
  }
  if (res.status === 404) {
    const body = await res.text();
    if (body.includes("no_background")) {
      throw new Error(`${label}: live route returned no_background`);
    }
    console.warn(
      `  skip live route ${label}: HTTP 404 (deploy server with tv-series-backdrop)`
    );
    return;
  }
  if (!res.ok) {
    throw new Error(`${label}: live route HTTP ${res.status}: ${await res.text()}`);
  }
  const j = (await res.json()) as Record<string, unknown>;
  if (j.ok !== true) {
    throw new Error(`${label}: live route ok!=true: ${JSON.stringify(j)}`);
  }
  const bytes = Number(j.bytesCached ?? 0);
  if (bytes < 32) {
    throw new Error(`${label}: live route bytesCached=${bytes}`);
  }
  console.log(
    `  ok live ${label}: ${j.backdropUrl} (${bytes} bytes, acquired=${j.acquired})`
  );
}

async function main(): Promise<void> {
  if (!(process.env.TVDB_API_KEY ?? "").trim()) {
    console.error("TVDB_API_KEY missing — set it in repo .env");
    process.exit(1);
  }

  console.log("Local TVDB + cache acquisition:");
  for (const s of SHOWS) {
    await verifyLocal(s.tvdbId, s.label);
  }

  console.log(`\nLive API (${BASE}):`);
  for (const s of SHOWS) {
    await verifyLiveRoute(s.tvdbId, s.label);
  }

  console.log("\nAll TV hero backdrop checks passed.");
}

main().catch((e) => {
  console.error(e instanceof Error ? e.message : e);
  process.exit(1);
});
