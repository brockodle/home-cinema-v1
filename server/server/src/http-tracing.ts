/**
 * Verbose HTTP / outbound logging for local dev (see `HOMECINEMA_HTTP_TRACE` in `package.json` dev script).
 * Production: off unless `HOMECINEMA_HTTP_TRACE` is set to a non-off value.
 */

import type { MiddlewareHandler } from "hono";
import { randomBytes } from "node:crypto";

let fetchPatched = false;

function envRaw(): string {
  return (process.env.HOMECINEMA_HTTP_TRACE ?? "").trim().toLowerCase();
}

/** Incoming request line + catalog mutation spans. */
export function isHttpRequestTraceEnabled(): boolean {
  const v = envRaw();
  if (v === "0" || v === "off" || v === "false" || v === "no") return false;
  if (v === "fetch" || v === "outbound") return false;
  return (
    v === "1" ||
    v === "all" ||
    v === "true" ||
    v === "yes" ||
    v === "requests" ||
    v === "verbose"
  );
}

/** Wrap `globalThis.fetch` (TMDB/TVDB/posters/IMVDb, etc.). */
export function isOutboundFetchTraceEnabled(): boolean {
  const v = envRaw();
  if (v === "0" || v === "off" || v === "false" || v === "no") return false;
  if (v === "fetch" || v === "outbound") return true;
  return v === "1" || v === "all" || v === "true" || v === "yes" || v === "verbose";
}

export function isCatalogMutationTraceEnabled(): boolean {
  return isHttpRequestTraceEnabled();
}

function ts(): string {
  return new Date().toISOString();
}

function shortenUrl(u: string, max = 160): string {
  const s = u.replace(/\s+/g, " ").trim();
  if (s.length <= max) return s;
  return `${s.slice(0, max)}…`;
}

function requestUrlSummary(c: { req: { url: string } }): string {
  try {
    const u = new URL(c.req.url);
    const q = u.search;
    const path = u.pathname + (q.length > 120 ? `${q.slice(0, 120)}…` : q);
    return path || "/";
  } catch {
    return c.req.url;
  }
}

/**
 * Log every API request with timing + status. Long-lived streams (SSE) show time-to-first-byte only.
 */
export function httpTraceMiddleware(): MiddlewareHandler {
  return async (c, next) => {
    if (!isHttpRequestTraceEnabled()) {
      return next();
    }
    const id = randomBytes(4).toString("hex");
    const method = c.req.method;
    const summary = requestUrlSummary(c);
    const ua = (c.req.header("user-agent") ?? "").trim();
    const uaShort = ua.length > 80 ? `${ua.slice(0, 80)}…` : ua;
    const client = c.req.header("x-forwarded-for") ?? c.req.header("x-real-ip") ?? "";
    const who = client ? ` client=${client}` : "";
    const uaLog = uaShort ? ` ua=${JSON.stringify(uaShort)}` : "";
    console.log(`[${ts()}] [http ${id}] → ${method} ${summary}${who}${uaLog}`);

    const t0 = Date.now();
    try {
      await next();
    } catch (e) {
      console.warn(
        `[${ts()}] [http ${id}] ✗ ${method} ${summary} ${Date.now() - t0}ms`,
        e instanceof Error ? e.message : e
      );
      throw e;
    }
    const ms = Date.now() - t0;
    let status = 0;
    try {
      status = c.res.status;
    } catch {
      status = 0;
    }
    console.log(
      `[${ts()}] [http ${id}] ← ${status || "?"} ${ms}ms ${method} ${summary}`
    );
  };
}

/**
 * Patches `globalThis.fetch` once to log outbound HTTP used by TMDB/TVDB/poster-cache/etc.
 * Does not log SMB (smb2) — only `fetch()`.
 */
export function installGlobalFetchInterceptor(): void {
  if (fetchPatched) return;
  if (!isOutboundFetchTraceEnabled()) return;

  const native = globalThis.fetch.bind(globalThis) as typeof fetch;
  fetchPatched = true;

  globalThis.fetch = async (input, init) => {
    let urlStr = "";
    let method = (init?.method ?? "GET").toUpperCase();
    try {
      if (typeof input === "string") {
        urlStr = input;
      } else if (input instanceof URL) {
        urlStr = input.href;
      } else {
        urlStr = input.url;
        method = (init?.method ?? input.method ?? "GET").toUpperCase();
      }
    } catch {
      urlStr = "(unparseable-url)";
    }

    const scheme = urlStr.slice(0, 8).toLowerCase();
    if (
      scheme.startsWith("file:") ||
      scheme.startsWith("data:") ||
      scheme.startsWith("blob:")
    ) {
      return native(input, init);
    }

    const short = shortenUrl(urlStr, 200);
    const t0 = Date.now();
    console.log(`[${ts()}] [fetch] → ${method} ${short}`);
    try {
      const res = await native(input, init);
      console.log(
        `[${ts()}] [fetch] ← ${res.status} ${Date.now() - t0}ms ${method} ${short}`
      );
      return res;
    } catch (e) {
      console.warn(
        `[${ts()}] [fetch] ✗ ${Date.now() - t0}ms ${method} ${short}`,
        e instanceof Error ? e.message : e
      );
      throw e;
    }
  };

  console.log(
    `[${ts()}] [Home Cinema] HOMECINEMA_HTTP_TRACE: outbound fetch logging enabled (global fetch wrapper).`
  );
}

export function logCatalogMutationPhase(phase: string, detail?: string): void {
  if (!isCatalogMutationTraceEnabled()) return;
  const d = detail ? ` ${detail}` : "";
  console.log(`[${ts()}] [catalog] ${phase}${d}`);
}

/** Long-lived streams, SMB-adjacent notes, etc. (same flag as incoming HTTP trace). */
export function logHttpDevExtra(message: string): void {
  if (!isHttpRequestTraceEnabled()) return;
  console.log(`[${ts()}] [http] ${message}`);
}
