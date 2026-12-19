const TOKEN_URL = "https://id.twitch.tv/oauth2/token";
const IGDB_BASE = "https://api.igdb.com/v4";

/** IGDB allows 4 requests/second; default ~3.5/s to stay under the cap. */
const DEFAULT_MIN_REQUEST_INTERVAL_MS = 280;
const MAX_429_RETRIES = 5;

let cachedToken: { value: string; expiresAtMs: number } | null = null;
let igdbRequestChain: Promise<void> = Promise.resolve();
let lastIgdbRequestAt = 0;

export function igdbConfigured(): boolean {
  return (
    Boolean((process.env.IGDB_CLIENT_ID ?? "").trim()) &&
    Boolean((process.env.IGDB_CLIENT_SECRET ?? "").trim())
  );
}

function clientId(): string {
  return (
    process.env.IGDB_CLIENT_ID ??
    process.env.TWITCH_CLIENT_ID ??
    ""
  ).trim();
}

function clientSecret(): string {
  return (
    process.env.IGDB_CLIENT_SECRET ??
    process.env.TWITCH_CLIENT_SECRET ??
    ""
  ).trim();
}

function igdbMinRequestIntervalMs(): number {
  const raw = Number(process.env.IGDB_MIN_REQUEST_INTERVAL_MS ?? "");
  if (Number.isFinite(raw) && raw >= 100) return raw;
  return DEFAULT_MIN_REQUEST_INTERVAL_MS;
}

async function waitForIgdbSlot(): Promise<void> {
  const run = igdbRequestChain.then(async () => {
    const minGap = igdbMinRequestIntervalMs();
    const now = Date.now();
    const wait = Math.max(0, lastIgdbRequestAt + minGap - now);
    if (wait > 0) {
      await new Promise((r) => setTimeout(r, wait));
    }
    lastIgdbRequestAt = Date.now();
  });
  igdbRequestChain = run.then(
    () => undefined,
    () => undefined
  );
  await run;
}

function parseRetryAfterMs(headers: Headers): number | null {
  const raw = headers.get("Retry-After")?.trim();
  if (!raw) return null;
  const asNum = Number(raw);
  if (Number.isFinite(asNum) && asNum > 0) {
    return asNum < 1000 ? asNum * 1000 : asNum;
  }
  const asDate = Date.parse(raw);
  if (!Number.isNaN(asDate)) {
    return Math.max(0, asDate - Date.now());
  }
  return null;
}

async function fetchAccessToken(): Promise<string> {
  const id = clientId();
  const secret = clientSecret();
  if (!id || !secret) {
    throw new Error("Set IGDB_CLIENT_ID and IGDB_CLIENT_SECRET in .env");
  }
  const now = Date.now();
  if (cachedToken && cachedToken.expiresAtMs > now + 60_000) {
    return cachedToken.value;
  }
  const url = `${TOKEN_URL}?client_id=${encodeURIComponent(id)}&client_secret=${encodeURIComponent(secret)}&grant_type=client_credentials`;
  const r = await fetch(url, { method: "POST" });
  if (!r.ok) {
    const t = await r.text();
    throw new Error(`IGDB token failed ${r.status}: ${t.slice(0, 200)}`);
  }
  const j = (await r.json()) as { access_token?: string; expires_in?: number };
  const token = j.access_token?.trim();
  if (!token) throw new Error("IGDB token response missing access_token");
  const expiresIn = typeof j.expires_in === "number" ? j.expires_in : 3600;
  cachedToken = { value: token, expiresAtMs: now + expiresIn * 1000 };
  return token;
}

async function igdbPostOnce<T>(
  endpoint: string,
  body: string
): Promise<{ ok: true; data: T[] } | { ok: false; status: number; text: string; headers: Headers }> {
  const token = await fetchAccessToken();
  const r = await fetch(`${IGDB_BASE}/${endpoint.replace(/^\//, "")}`, {
    method: "POST",
    headers: {
      "Client-ID": clientId(),
      Authorization: `Bearer ${token}`,
      Accept: "application/json",
      "Content-Type": "text/plain",
    },
    body,
  });
  if (!r.ok) {
    const t = await r.text();
    return { ok: false, status: r.status, text: t, headers: r.headers };
  }
  const j = (await r.json()) as unknown;
  return { ok: true, data: Array.isArray(j) ? (j as T[]) : [] };
}

export async function igdbPost<T = unknown>(
  endpoint: string,
  body: string
): Promise<T[]> {
  for (let attempt = 0; attempt < MAX_429_RETRIES; attempt++) {
    await waitForIgdbSlot();
    const result = await igdbPostOnce<T>(endpoint, body);
    if (result.ok) {
      return result.data;
    }
    if (result.status === 429 && attempt < MAX_429_RETRIES - 1) {
      const retryAfter = parseRetryAfterMs(result.headers);
      const backoff =
        retryAfter ?? Math.min(12_000, 1000 * 2 ** attempt);
      console.warn(
        `[Home Cinema] IGDB ${endpoint} rate limited (429); retry in ${backoff}ms`
      );
      await new Promise((r) => setTimeout(r, backoff));
      continue;
    }
    throw new Error(
      `IGDB ${endpoint} ${result.status}: ${result.text.slice(0, 300)}`
    );
  }
  throw new Error(`IGDB ${endpoint} rate limited after ${MAX_429_RETRIES} retries`);
}

/** Reset token cache (tests). */
export function igdbResetTokenCacheForTests(): void {
  cachedToken = null;
}

/** Reset request pacing (tests). */
export function igdbResetRateLimiterForTests(): void {
  igdbRequestChain = Promise.resolve();
  lastIgdbRequestAt = 0;
}
