import type { Hono } from "hono";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const WEB_ROOT = path.join(
  path.dirname(fileURLToPath(import.meta.url)),
  "..",
  "web"
);

const MIME: Record<string, string> = {
  ".html": "text/html; charset=utf-8",
  ".js": "application/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".ico": "image/x-icon",
};

function webPathFromUrl(urlPath: string): string | null {
  let p = urlPath.replace(/^\/retro\/?/, "");
  if (!p || p === "/") p = "index.html";
  if (p.endsWith("/")) p += "index.html";
  const resolved = path.normalize(path.join(WEB_ROOT, p));
  if (!resolved.startsWith(WEB_ROOT)) return null;
  return resolved;
}

export function registerWebRoutes(app: Hono): void {
  app.get("/retro", (c) => c.redirect("/retro/"));

  app.get("/retro/*", async (c) => {
    const filePath = webPathFromUrl(c.req.path);
    if (!filePath) return c.json({ error: "not_found" }, 404);
    try {
      const body = await readFile(filePath);
      const ext = path.extname(filePath).toLowerCase();
      const contentType = MIME[ext] ?? "application/octet-stream";
      return new Response(body, {
        status: 200,
        headers: { "Content-Type": contentType, "Cache-Control": "no-cache" },
      });
    } catch {
      return c.json({ error: "not_found" }, 404);
    }
  });
}
