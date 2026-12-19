import type { Hono } from "hono";
import { createHash } from "node:crypto";
import {
  getCatalogSnapshot,
  getRomById,
  listRomEntries,
  loadCatalog,
  recordRomLaunch,
} from "./rom-store.js";
import { resolveRomAbsolutePath, scanRomLibrary } from "./rom-scanner.js";
import {
  respondWithRomFileRange,
  romFileHeadResponse,
} from "./file-range-response.js";
import { streamThresholdBytes } from "./rom-delivery.js";
import { registerBiosRoutes } from "./bios-routes.js";
import { retroListenPort } from "./listen-port.js";

function formatUnknownError(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

function romRootFromEnv(): string {
  return (process.env.ROM_LIBRARY_ROOT ?? "/roms").trim().replace(/\/+$/, "");
}

function romEtag(entry: { relativePath: string; size: number; updatedAt: string }): string {
  return `"${createHash("md5").update(`${entry.relativePath}:${entry.size}:${entry.updatedAt}`).digest("hex")}"`;
}

export function registerRomRoutes(app: Hono): void {
  const root = romRootFromEnv();
  registerBiosRoutes(app);

  app.get("/api/retro/health", async (c) => {
    const cat = getCatalogSnapshot() ?? (await loadCatalog(root));
    const ready = Object.values(cat.entries).filter((e) => e.status === "ready");
    const browserCount = ready.filter((e) => e.delivery === "browser").length;
    return c.json({
      ok: true,
      service: "retro-library",
      romRoot: cat.romRoot,
      scannedAt: cat.scannedAt,
      romCount: ready.length,
      browserPlayCount: browserCount,
      streamThresholdBytes: streamThresholdBytes(),
      port: retroListenPort(),
      webUi: "/retro/",
    });
  });

  app.get("/api/retro/roms", async (c) => {
    const cat = getCatalogSnapshot() ?? (await loadCatalog(root));
    const platform = c.req.query("platform")?.trim();
    const q = c.req.query("q")?.trim();
    const offset = Math.max(0, Number(c.req.query("offset") ?? 0) || 0);
    const limitRaw = Number(c.req.query("limit") ?? 200) || 200;
    const limit = Math.min(500, Math.max(1, limitRaw));
    const { roms, total } = listRomEntries(cat.entries, {
      platform,
      q,
      offset,
      limit,
    });
    return c.json({
      roms,
      count: roms.length,
      total,
      offset,
      limit,
      scannedAt: cat.scannedAt,
    });
  });

  app.post("/api/retro/roms/scan", async (c) => {
    try {
      const { catalog, summary } = await scanRomLibrary(root);
      const ready = Object.values(catalog.entries).filter((e) => e.status === "ready");
      return c.json({
        ok: true,
        summary,
        count: ready.length,
        scannedAt: catalog.scannedAt,
      });
    } catch (e) {
      return c.json(
        { error: "scan_failed", message: formatUnknownError(e) },
        500
      );
    }
  });

  app.get("/api/retro/roms/:id", async (c) => {
    const id = c.req.param("id");
    const entry = await getRomById(id);
    if (!entry || entry.status !== "ready") {
      return c.json({ error: "not_found" }, 404);
    }
    return c.json(entry);
  });

  app.get("/api/retro/roms/:id/file", async (c) => {
    const id = c.req.param("id");
    const entry = await getRomById(id);
    if (!entry || entry.status !== "ready") {
      return c.json({ error: "not_found" }, 404);
    }
    const abs = resolveRomAbsolutePath(root, entry);
    return respondWithRomFileRange(c, abs, entry.filename, romEtag(entry));
  });

  app.on("HEAD", "/api/retro/roms/:id/file", async (c) => {
    const id = c.req.param("id");
    const entry = await getRomById(id);
    if (!entry || entry.status !== "ready") {
      return c.json({ error: "not_found" }, 404);
    }
    const abs = resolveRomAbsolutePath(root, entry);
    return romFileHeadResponse(abs, entry.filename, romEtag(entry));
  });

  app.post("/api/retro/roms/:id/launch", async (c) => {
    const id = c.req.param("id");
    const entry = await recordRomLaunch(id);
    if (!entry) return c.json({ error: "not_found" }, 404);
    return c.json(entry);
  });
}

export async function bootstrapCatalog(): Promise<void> {
  const root = romRootFromEnv();
  await loadCatalog(root);
  try {
    await scanRomLibrary(root);
    console.log(`[retro-library] initial scan complete: ${root}`);
  } catch (e) {
    console.warn("[retro-library] initial scan failed:", formatUnknownError(e));
  }
}

export function startRescanInterval(): void {
  const raw = (process.env.ROM_CATALOG_RESCAN_SECONDS ?? "300").trim();
  const seconds = Number(raw);
  if (!Number.isFinite(seconds) || seconds <= 0) return;
  const root = romRootFromEnv();
  setInterval(() => {
    void scanRomLibrary(root).catch((e) => {
      console.warn("[retro-library] periodic scan failed:", formatUnknownError(e));
    });
  }, seconds * 1000);
}
