import { formatUnknownError } from "./format-unknown-error.js";

/** Pre-spool cast remux via loopback so Chromecast does not time out on first byte. */
export async function warmCastPlaybackUrl(playbackUrl: string): Promise<boolean> {
  let warmUrl: string;
  try {
    const u = new URL(playbackUrl);
    const port = (process.env.PORT ?? "8787").trim();
    u.hostname = "127.0.0.1";
    u.port = port;
    warmUrl = u.href;
  } catch {
    return false;
  }
  const t0 = Date.now();
  console.log(`[Home Cinema] cast remux warm start ${warmUrl}`);
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 10 * 60_000);
  try {
    const r = await fetch(warmUrl, {
      method: "GET",
      headers: { Range: "bytes=0-0" },
      signal: ctrl.signal,
    });
    if (!r.ok && r.status !== 206) {
      const body = await r.text().catch(() => "");
      console.warn(
        `[Home Cinema] cast remux warm HTTP ${r.status} in ${Date.now() - t0}ms: ${body.slice(0, 200)}`
      );
      return false;
    }
    console.log(
      `[Home Cinema] cast remux warm ready HTTP ${r.status} in ${Date.now() - t0}ms`
    );
    return true;
  } catch (e) {
    console.warn(
      `[Home Cinema] cast remux warm failed in ${Date.now() - t0}ms:`,
      formatUnknownError(e)
    );
    return false;
  } finally {
    clearTimeout(timer);
  }
}
