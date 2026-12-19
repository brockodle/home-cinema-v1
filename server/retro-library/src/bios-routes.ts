import type { Hono } from "hono";
import { readdir, stat } from "node:fs/promises";
import path from "node:path";
import { createReadStream, statSync } from "node:fs";
import { Readable } from "node:stream";
import type { BiosEntry } from "./rom-types.js";

function biosRootFromEnv(): string {
  return (process.env.BIOS_LIBRARY_ROOT ?? "/bios").trim().replace(/\/+$/, "");
}

function safeBiosName(name: string): string | null {
  const base = path.basename(name);
  if (!base || base.includes("..") || base.includes("/") || base.includes("\\")) {
    return null;
  }
  return base;
}

async function listBiosFiles(root: string): Promise<BiosEntry[]> {
  try {
    const names = await readdir(root);
    const out: BiosEntry[] = [];
    for (const name of names) {
      const safe = safeBiosName(name);
      if (!safe) continue;
      const abs = path.join(root, safe);
      try {
        const st = await stat(abs);
        if (!st.isFile()) continue;
        out.push({
          name: safe,
          size: st.size,
          url: `/api/retro/bios/${encodeURIComponent(safe)}`,
        });
      } catch {
        /* skip */
      }
    }
    out.sort((a, b) => a.name.localeCompare(b.name));
    return out;
  } catch {
    return [];
  }
}

export function registerBiosRoutes(app: Hono): void {
  const root = biosRootFromEnv();

  app.get("/api/retro/bios", async (c) => {
    const files = await listBiosFiles(root);
    return c.json({ bios: files, count: files.length, biosRoot: root });
  });

  app.get("/api/retro/bios/:name", async (c) => {
    const safe = safeBiosName(c.req.param("name"));
    if (!safe) return c.json({ error: "invalid_name" }, 400);
    const abs = path.join(root, safe);
    let size: number;
    try {
      size = statSync(abs).size;
    } catch {
      return c.json({ error: "not_found" }, 404);
    }
    const headers = new Headers();
    headers.set("Content-Type", "application/octet-stream");
    headers.set("Content-Length", String(size));
    headers.set("Cache-Control", "public, max-age=86400");
    const rs = createReadStream(abs);
    return new Response(Readable.toWeb(rs) as BodyInit, { status: 200, headers });
  });
}

export { biosRootFromEnv, listBiosFiles };
