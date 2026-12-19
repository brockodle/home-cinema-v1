import type { Hono } from "hono";
import { corsOriginResolver } from "./auth/auth-cors.js";

/** Home Cinema-owned `/api` routes — never forwarded to Immich. */
const HOME_CINEMA_API_PREFIXES = [
  "/api/health",
  "/api/auth",
  "/api/library",
  "/api/cast",
  "/api/games",
  "/api/config",
  "/api/file",
  "/api/diag",
  "/api/now-playing",
] as const;

export function immichUpstreamBase(): string | null {
  const raw = (process.env.IMMICH_UPSTREAM_URL ?? "http://127.0.0.1:2283")
    .trim()
    .replace(/\/+$/, "");
  if (!raw || raw === "0" || raw.toLowerCase() === "off") return null;
  return raw;
}

function isHomeCinemaApiPath(pathname: string): boolean {
  return HOME_CINEMA_API_PREFIXES.some(
    (prefix) => pathname === prefix || pathname.startsWith(`${prefix}/`),
  );
}

/** Immich often returns a fixed ACAO (e.g. localhost:8081); strip and re-apply ours. */
function applyBrowserCors(outHeaders: Headers, requestOrigin: string | undefined): void {
  for (const key of [...outHeaders.keys()]) {
    if (key.toLowerCase().startsWith("access-control-")) {
      outHeaders.delete(key);
    }
  }
  const allowed = requestOrigin
    ? corsOriginResolver(requestOrigin)
    : undefined;
  if (allowed) {
    outHeaders.set("Access-Control-Allow-Origin", allowed);
    outHeaders.set("Access-Control-Allow-Credentials", "true");
    outHeaders.set(
      "Access-Control-Expose-Headers",
      "Content-Length, Content-Range, ETag, x-immich-cid"
    );
    outHeaders.set("Vary", "Origin");
  }
}

/**
 * Forwards unmatched `/api/*` requests to the Immich container on the NAS.
 *
 * Desktop Photos uses `{HOMECINEMA_BASE_URL}/api` (same origin as the library API).
 * Cloudflare Tunnel → `:8787` → Home Cinema → Immich upstream (`:2283` by default).
 */
export function registerImmichProxy(app: Hono): void {
  app.notFound(async (c) => {
    const upstream = immichUpstreamBase();
    const reqUrl = new URL(c.req.url);
    const { pathname } = reqUrl;
    if (!upstream) {
      return c.json({ error: "not_found" }, 404);
    }
    if (!pathname.startsWith("/api/") || isHomeCinemaApiPath(pathname)) {
      console.warn(
        `[Home Cinema] unmatched ${c.req.method} ${pathname}${reqUrl.search || ""}`
      );
      return c.json(
        {
          error: "not_found",
          hint:
            "No Home Cinema route matched this path. Check method (GET vs POST) and trailing slashes; redeploy the server if the API was recently added.",
        },
        404
      );
    }

    const target = `${upstream}${pathname}${reqUrl.search}`;
    const headers = new Headers(c.req.raw.headers);
    headers.delete("host");

    const method = c.req.method;
    const body =
      method !== "GET" && method !== "HEAD"
        ? await c.req.raw.clone().arrayBuffer()
        : undefined;

    const res = await fetch(target, {
      method,
      headers,
      body,
      redirect: "manual",
    });

    const outHeaders = new Headers(res.headers);
    outHeaders.delete("transfer-encoding");
    applyBrowserCors(outHeaders, c.req.header("Origin") ?? undefined);
    return new Response(res.body, {
      status: res.status,
      statusText: res.statusText,
      headers: outHeaders,
    });
  });
}
