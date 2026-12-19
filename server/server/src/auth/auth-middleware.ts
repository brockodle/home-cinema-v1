import type { Context, MiddlewareHandler, Next } from "hono";
import { createMiddleware } from "hono/factory";
import { verifyAuthToken } from "./auth-jwt.js";
import { findUserById, publicUser, type AuthUserRow } from "./auth-store.js";
import { clientIpFromRequest } from "./auth-rate-limit.js";
import { publicAppUrl } from "../public-app-url.js";

export type AuthVariables = {
  authUser: ReturnType<typeof publicUser>;
};

function bearerToken(c: Context): string | null {
  const header = c.req.header("authorization") ?? c.req.header("Authorization");
  if (header) {
    const m = /^Bearer\s+(.+)$/i.exec(header.trim());
    if (m?.[1]?.trim()) return m[1].trim();
  }
  // Image / AV players often cannot set Authorization — allow query for GET/HEAD.
  if (c.req.method === "GET" || c.req.method === "HEAD") {
    try {
      const url = new URL(c.req.url);
      const q =
        url.searchParams.get("access_token") ??
        url.searchParams.get("token");
      if (q?.trim()) return q.trim();
    } catch {
      /* ignore */
    }
  }
  return null;
}

/** RFC1918 / loopback — used so Flutter desktop on LAN keeps working without JWT. */
export function isPrivateClientIp(ip: string): boolean {
  const v = ip.trim().toLowerCase();
  if (!v || v === "unknown") return false;
  if (v === "127.0.0.1" || v === "::1" || v === "localhost") return true;
  if (v.startsWith("::ffff:")) {
    return isPrivateClientIp(v.slice("::ffff:".length));
  }
  if (/^192\.168\.\d{1,3}\.\d{1,3}$/.test(v)) return true;
  if (/^10\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(v)) return true;
  if (/^172\.(1[6-9]|2\d|3[0-1])\.\d{1,3}\.\d{1,3}$/.test(v)) return true;
  return false;
}

/**
 * When enabled (default), private-LAN clients may call the API without a JWT.
 * Public / tunnel clients still require Bearer. Set AUTH_LAN_OPEN=0 to require
 * JWT everywhere (desktop must then send tokens).
 */
export function lanOpenAuthEnabled(): boolean {
  const raw = (process.env.AUTH_LAN_OPEN ?? "1").trim().toLowerCase();
  if (raw === "0" || raw === "false" || raw === "no") return false;
  return true;
}

/** True when the request Host is the public tunnel hostname (never LAN-open). */
export function isPublicAppHost(c: Context): boolean {
  const host = (c.req.header("host") ?? "").split(":")[0]?.toLowerCase() ?? "";
  if (!host) return false;
  const extras = (process.env.AUTH_PUBLIC_HOSTS ?? "")
    .split(",")
    .map((s) => s.trim().toLowerCase())
    .filter(Boolean);
  const known = new Set<string>([
    "cinema.example.com",
    ...extras,
  ]);
  try {
    known.add(new URL(publicAppUrl()).hostname.toLowerCase());
  } catch {
    /* ignore */
  }
  return known.has(host);
}

/**
 * LAN open only for private clients hitting a LAN host — not the public tunnel.
 * (Behind Docker/Caddy, peer IP is often 172.x even for tunnel traffic.)
 *
 * Loopback Host (`127.0.0.1` / `localhost`) is always treated as LAN-open so
 * in-process ffprobe / subtitle extract can hit `/api/library/file` without
 * `X-Forwarded-For` (Node otherwise reports client IP as `unknown` → 401).
 */
export function shouldAllowLanOpen(c: Context): boolean {
  if (!lanOpenAuthEnabled()) return false;
  if (isPublicAppHost(c)) return false;
  const host = (c.req.header("host") ?? "").split(":")[0]?.toLowerCase() ?? "";
  if (host === "127.0.0.1" || host === "localhost" || host === "::1") {
    return true;
  }
  return isPrivateClientIp(clientIpFromRequest(c));
}

export async function resolveAuthUser(
  c: Context
): Promise<AuthUserRow | null> {
  const token = bearerToken(c);
  if (!token) return null;
  const claims = await verifyAuthToken(token);
  if (!claims) return null;
  const user = findUserById(claims.userId);
  if (!user) return null;
  if (user.sessionVersion !== claims.sessionVersion) return null;
  return user;
}

/** Require valid Bearer JWT + matching sessionVersion. */
export const requireAuth: MiddlewareHandler = createMiddleware(
  async (c, next) => {
    const user = await resolveAuthUser(c);
    if (!user) {
      return c.json({ error: "unauthorized", message: "Access token required" }, 401);
    }
    (c as Context<{ Variables: AuthVariables }>).set(
      "authUser",
      publicUser(user)
    );
    await next();
  }
);

/**
 * Paths that stay reachable without a JWT (health, cast receiver media on LAN,
 * Chromecast progressive remux with cast=1, Immich proxy uses its own key).
 */
export function isPublicApiPath(pathname: string, search: string): boolean {
  if (pathname === "/api/health" || pathname.startsWith("/api/health/")) {
    return true;
  }
  if (pathname === "/api/config") return true;
  if (pathname.startsWith("/api/auth/")) return true;
  if (pathname.startsWith("/cast-receiver")) return true;
  if (pathname === "/" || pathname === "/tv" || pathname === "/tv/") return true;
  // Cast discovery / receiver config — no secrets; play POSTs still need auth.
  if (
    pathname === "/api/cast/diag" ||
    pathname === "/api/cast/config" ||
    pathname === "/api/cast/devices" ||
    pathname === "/api/cast/session" ||
    pathname === "/api/cast/session/events" ||
    pathname === "/api/cast/binge-queue"
  ) {
    return true;
  }
  // Chromecast HLS + cast remux (device cannot attach Bearer).
  if (pathname.startsWith("/api/library/cast/")) return true;
  if (
    (pathname === "/api/library/file" || pathname === "/api/file") &&
    /(?:^|[?&])cast=1(?:&|$)/.test(search)
  ) {
    return true;
  }
  // Immich uses x-api-key; leave proxy open at app layer (tunnel still gated).
  if (
    pathname.startsWith("/api/immich") ||
    pathname.startsWith("/api/assets") ||
    pathname.startsWith("/api/albums") ||
    pathname.startsWith("/api/search") ||
    pathname.startsWith("/api/server") ||
    pathname.startsWith("/photos")
  ) {
    return true;
  }
  return false;
}

/** Skip auth for OPTIONS and public paths; require Bearer elsewhere under /api. */
export function createApiAuthGate(): MiddlewareHandler {
  return createMiddleware(async (c, next) => {
    if (c.req.method === "OPTIONS") {
      await next();
      return;
    }
    const url = new URL(c.req.url);
    const pathname = url.pathname;
    if (!pathname.startsWith("/api/")) {
      await next();
      return;
    }
    if (isPublicApiPath(pathname, url.search)) {
      await next();
      return;
    }
    const user = await resolveAuthUser(c);
    if (user) {
      (c as Context<{ Variables: AuthVariables }>).set(
        "authUser",
        publicUser(user)
      );
      await next();
      return;
    }
    // Flutter desktop on LAN Host (not public tunnel hostname).
    if (shouldAllowLanOpen(c)) {
      await next();
      return;
    }
    return c.json(
      { error: "unauthorized", message: "Access token required" },
      401
    );
  });
}

export async function optionalAuth(c: Context, next: Next): Promise<Response | void> {
  const user = await resolveAuthUser(c);
  if (user) {
    (c as Context<{ Variables: AuthVariables }>).set(
      "authUser",
      publicUser(user)
    );
  }
  await next();
}
