import { publicAppUrl } from "../public-app-url.js";

/**
 * CORS origins for credentialed remote clients.
 * PUBLIC_APP_URL + common LAN / Expo / localhost, plus AUTH_CORS_ORIGINS csv.
 *
 * Private LAN origins are always allowed (Expo Metro on phones uses the
 * machine's LAN IP as Origin). AUTH_CORS_PERMISSIVE widens further when set.
 */
export function allowedCorsOrigins(): string[] {
  const set = new Set<string>();
  const add = (raw: string) => {
    const v = raw.trim().replace(/\/$/, "");
    if (v) set.add(v);
  };

  add(publicAppUrl());
  add("https://cinema.example.com");
  add("http://127.0.0.1:8081");
  add("http://localhost:8081");
  add("http://127.0.0.1:19006");
  add("http://localhost:19006");
  add("http://127.0.0.1:8787");
  add("http://localhost:8787");
  add("http://nas.example:8787");
  add("http://nas.example:8081");

  const extra = (process.env.AUTH_CORS_ORIGINS ?? "").split(",");
  for (const o of extra) add(o);

  return [...set];
}

function isPrivateLanHostname(host: string): boolean {
  return (
    host === "localhost" ||
    host === "127.0.0.1" ||
    /^192\.168\.\d+\.\d+$/.test(host) ||
    /^10\.\d+\.\d+\.\d+$/.test(host) ||
    /^172\.(1[6-9]|2\d|3[0-1])\.\d+\.\d+$/.test(host)
  );
}

export function corsOriginResolver(
  origin: string
): string | undefined | null {
  if (!origin) return undefined;
  const normalized = origin.replace(/\/$/, "");
  const allowed = allowedCorsOrigins();
  if (allowed.includes(normalized)) return origin;

  // Always allow private LAN / loopback — Expo web Origin is often
  // http://192.168.x.x:8081, which is not in the static allowlist.
  try {
    const u = new URL(origin);
    if (isPrivateLanHostname(u.hostname)) return origin;
  } catch {
    /* ignore */
  }

  const permissive =
    (process.env.AUTH_CORS_PERMISSIVE ?? "").trim().toLowerCase() === "1" ||
    (process.env.AUTH_CORS_PERMISSIVE ?? "").trim().toLowerCase() === "true" ||
    process.env.NODE_ENV !== "production";

  if (permissive) {
    // Non-production / explicit permissive: echo back http(s) origins.
    try {
      const u = new URL(origin);
      if (u.protocol === "http:" || u.protocol === "https:") return origin;
    } catch {
      /* ignore */
    }
  }
  return null;
}
