/**
 * Convert poster cache jpg/png → webp and delete legacy siblings.
 *
 * From repo root: `npm run migrate:poster-webp -w server`
 */
import { migrateAllPosterCacheToWebp, posterCacheDir } from "../src/poster-cache.js";

async function main() {
  console.log(`[migrate:poster-webp] dir=${posterCacheDir()}`);
  const stats = await migrateAllPosterCacheToWebp();
  console.log("[migrate:poster-webp] done", stats);
}

main().catch((err) => {
  console.error("[migrate:poster-webp] failed", err);
  process.exit(1);
});
