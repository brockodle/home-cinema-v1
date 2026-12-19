/**
 * Live check against api.subdl.com (HTTPS). Run from repo:
 *   cd server && SUBDL_API_KEY=… npm run subdl:smoke
 *
 * Without a key: exits 0 after printing SKIP (CI-friendly).
 */
import "dotenv/config";

import {
  extractFirstSrtFromZipBuffer,
  subdlApiKeyConfigured,
  subdlDownloadSubtitleSrt,
  subdlSearchSubtitles,
} from "../src/subdl-client.js";

async function main(): Promise<void> {
  if (!subdlApiKeyConfigured()) {
    console.log(
      "[subdl:smoke] SKIP — set SUBDL_API_KEY (https://subdl.com/panel/api) to run live checks."
    );
    process.exit(0);
  }

  console.log("[subdl:smoke] Search Inception (movie, EN)…");
  const search = await subdlSearchSubtitles({
    filmName: "Inception",
    type: "movie",
    languages: "EN",
    fileName: "Inception.2010.mkv",
  });
  console.log(
    `[subdl:smoke] candidates=${search.totalCount} (first keys logged if any)`
  );
  const first = search.candidates[0];
  if (!first) {
    console.error("[subdl:smoke] FAIL — no subtitle rows returned.");
    process.exit(1);
  }
  console.log("[subdl:smoke] first candidate:", JSON.stringify(first));

  console.log(`[subdl:smoke] Download subtitle id=${first.fileId} (${first.downloadKind}) …`);
  const srt = await subdlDownloadSubtitleSrt(first.fileId);
  if (!srt.includes("-->")) {
    console.error("[subdl:smoke] FAIL — SRT body missing cue arrows.");
    process.exit(1);
  }
  console.log(`[subdl:smoke] SRT ok, length=${srt.length} bytes`);

  if (first.downloadKind === "zip") {
    const buf = Buffer.from(
      await (
        await fetch(
          `https://dl.subdl.com/subtitle/${encodeURIComponent(first.fileId)}.zip`
        )
      ).arrayBuffer()
    );
    const again = extractFirstSrtFromZipBuffer(buf);
    if (again.length < 50) {
      console.error("[subdl:smoke] FAIL — zip re-parse suspiciously short.");
      process.exit(1);
    }
  }

  console.log("[subdl:smoke] OK — SubDL HTTPS search + download→SRT verified.");
}

main().catch((e) => {
  console.error("[subdl:smoke] FAIL:", e);
  process.exit(1);
});
