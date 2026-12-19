import { createRequire } from "node:module";
import util from "node:util";

import { Bonjour } from "bonjour-service";

import { castReceiverAppId } from "./cast-playback.js";

const require = createRequire(import.meta.url);
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const Client = require("castv2-client").Client as any;
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const Application = require("castv2-client").Application as any;
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const DefaultMediaReceiver = require("castv2-client").DefaultMediaReceiver as any;

export interface CastDevice {
  id: string;
  name: string;
  host: string;
  port: number;
}

let discoveryCache: { at: number; devices: CastDevice[] } | null = null;
const DISCOVERY_CACHE_MS = 10_000;

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function deviceHost(service: {
  referer?: { address?: string };
  addresses?: string[];
  host?: string;
}): string {
  const ref = service.referer?.address;
  if (ref) return ref;
  if (service.addresses?.length) return service.addresses[0];
  return service.host ?? "";
}

function serviceToDevice(service: {
  referer?: { address?: string };
  addresses?: string[];
  host?: string;
  port?: number;
  txt?: { id?: string; fn?: string };
  name?: string;
}): CastDevice | null {
  const host = deviceHost(service);
  if (!host) return null;
  const txt = service.txt;
  const id = (txt?.id ?? `${host}:${service.port ?? 8009}`).trim();
  const name = (txt?.fn ?? service.name ?? id).trim() || id;
  return {
    id,
    name,
    host,
    port: service.port ?? 8009,
  };
}

/** Optional static devices when mDNS from Docker is unavailable: `Name|ip,Name2|ip2`. */
export function parseCastDeviceHostsFromEnv(): CastDevice[] {
  const raw = (process.env.CAST_DEVICE_HOSTS ?? "").trim();
  if (!raw) return [];
  const out: CastDevice[] = [];
  for (const part of raw.split(",")) {
    const seg = part.trim();
    if (!seg) continue;
    const pipe = seg.indexOf("|");
    const name = pipe >= 0 ? seg.slice(0, pipe).trim() : seg;
    const host = pipe >= 0 ? seg.slice(pipe + 1).trim() : seg;
    if (!host) continue;
    const id = `static:${host}`;
    out.push({ id, name: name || host, host, port: 8009 });
  }
  return out;
}

/** One Cast host may advertise multiple mDNS records; castv2 uses port 8009. */
function dedupeDevicesByHost(devices: CastDevice[]): CastDevice[] {
  const byHost = new Map<string, CastDevice>();
  for (const d of devices) {
    const host = d.host.trim();
    if (!host) continue;
    const prev = byHost.get(host);
    if (!prev) {
      byHost.set(host, d);
      continue;
    }
    const prefer =
      d.port === 8009 && prev.port !== 8009
        ? d
        : prev.port === 8009 && d.port !== 8009
          ? prev
          : d.name.length > prev.name.length
            ? d
            : prev;
    byHost.set(host, prefer);
  }
  return [...byHost.values()];
}

function mergeDevices(
  discovered: CastDevice[],
  configured: CastDevice[]
): CastDevice[] {
  const byKey = new Map<string, CastDevice>();
  for (const d of dedupeDevicesByHost([...configured, ...discovered])) {
    const key = d.id.startsWith("static:") ? d.id : `${d.host}:${d.port}`;
    if (!byKey.has(key)) byKey.set(key, d);
  }
  return [...byKey.values()].sort((a, b) =>
    a.name.localeCompare(b.name, undefined, { sensitivity: "base" })
  );
}

export function isCastReceiverNotFoundError(err: unknown): boolean {
  const msg =
    err instanceof Error
      ? err.message
      : typeof err === "string"
        ? err
        : "";
  return /NOT_FOUND/i.test(msg);
}

/** CAF launch failed but Default Media Receiver may still play the LAN/HLS URL. */
export function isCastCafLaunchFallbackError(err: unknown): boolean {
  if (isCastReceiverNotFoundError(err)) return true;
  const msg =
    err instanceof Error
      ? err.message
      : typeof err === "string"
        ? err
        : "";
  return /cast_launch_timeout|cast_connect_timeout|cast_load_timeout|CAST_INIT_TIMEOUT/i.test(
    msg
  );
}

export function castPlaybackContentType(
  playbackUrl: string,
  opts?: { remux?: boolean; streamMode?: "hls" | "progressive"; hlsUrl?: string | null }
): string {
  if (opts?.streamMode === "hls" || (opts?.hlsUrl && playbackUrl.includes(".m3u8"))) {
    return "application/vnd.apple.mpegurl";
  }
  if (opts?.remux) return "video/mp4";
  try {
    const u = new URL(playbackUrl);
    const pathname = u.pathname.toLowerCase();
    const remux =
      u.searchParams.get("remux") === "1" || u.searchParams.get("remux") === "true";
    if (pathname.endsWith(".mp4") || remux) return "video/mp4";
    if (pathname.endsWith(".webm")) return "video/webm";
    if (pathname.endsWith(".m3u8")) return "application/vnd.apple.mpegurl";
  } catch {
    /* ignore */
  }
  return "video/mp4";
}

function discoverViaMdns(timeoutMs: number): Promise<CastDevice[]> {
  return new Promise((resolve) => {
    const bonjour = new Bonjour();
    const found = new Map<string, CastDevice>();
    const browser = bonjour.find({ type: "googlecast" }, (service: {
      referer?: { address?: string };
      addresses?: string[];
      host?: string;
      port?: number;
      txt?: { id?: string; fn?: string };
      name?: string;
    }) => {
      const dev = serviceToDevice(service);
      if (!dev) return;
      // Key by LAN IP — Cast may emit multiple mDNS records per host.
      found.set(`${dev.host}:${dev.port}`, dev);
    });
    const finish = () => {
      try {
        browser.stop();
      } catch {
        /* ignore */
      }
      try {
        bonjour.destroy();
      } catch {
        /* ignore */
      }
      resolve([...found.values()]);
    };
    setTimeout(finish, timeoutMs);
  });
}

function castDiscoveryTimeoutMs(): number {
  const raw = (process.env.CAST_DISCOVERY_TIMEOUT_MS ?? "").trim();
  const n = raw ? Number(raw) : 7000;
  if (!Number.isFinite(n) || n < 2000) return 7000;
  return Math.min(15_000, Math.floor(n));
}

let discoveryInFlight: Promise<CastDevice[]> | null = null;

export async function discoverCastDevices(
  timeoutMs = castDiscoveryTimeoutMs()
): Promise<CastDevice[]> {
  const now = Date.now();
  if (discoveryCache && now - discoveryCache.at < DISCOVERY_CACHE_MS) {
    return discoveryCache.devices;
  }
  if (discoveryInFlight) {
    return discoveryInFlight;
  }
  discoveryInFlight = (async () => {
    const configured = parseCastDeviceHostsFromEnv();
    let discovered: CastDevice[] = [];
    try {
      discovered = await discoverViaMdns(timeoutMs);
    } catch (e) {
      console.warn("[Home Cinema] Cast mDNS discovery failed:", e);
    }
    const devices = mergeDevices(discovered, configured);
    if (discovered.length === 0 && configured.length === 0) {
      console.warn(
        "[Home Cinema] Cast mDNS found no devices; add CAST_DEVICE_HOSTS=Name|ip to .env"
      );
    } else if (discovered.length < configured.length && configured.length > 0) {
      console.log(
        `[Home Cinema] Cast mDNS found ${discovered.length} device(s); merged with ${configured.length} configured host(s) → ${devices.length} total`
      );
    }
    discoveryCache = { at: Date.now(), devices };
    return devices;
  })();
  try {
    return await discoveryInFlight;
  } finally {
    discoveryInFlight = null;
  }
}

export function findCastDeviceById(
  devices: CastDevice[],
  deviceId: string
): CastDevice | undefined {
  const id = deviceId.trim();
  return devices.find((d) => d.id === id);
}

function createHomeCinemaApp(appId: string): typeof Application {
  function HomeCinemaApp(this: unknown, client: unknown, session: unknown): void {
    Application.apply(this, [client, session]);
  }
  util.inherits(HomeCinemaApp, Application);
  Object.assign(HomeCinemaApp, { APP_ID: appId });
  return HomeCinemaApp as typeof Application;
}

export function castSenderAvailable(): boolean {
  return Boolean(castReceiverAppId());
}

function castDmrFirstEnabled(): boolean {
  const raw = (process.env.CAST_DMR_FIRST ?? "").trim().toLowerCase();
  return raw === "1" || raw === "true" || raw === "yes";
}

function castCafLaunchTimeoutMs(): number {
  const raw = (process.env.CAST_CAF_LAUNCH_TIMEOUT_MS ?? "").trim();
  const n = raw ? Number(raw) : 25_000;
  if (!Number.isFinite(n) || n < 5000) return 25_000;
  return Math.min(120_000, Math.floor(n));
}

function castDmrLoadTimeoutMs(): number {
  const raw = (process.env.CAST_DMR_LOAD_TIMEOUT_MS ?? "").trim();
  const n = raw ? Number(raw) : 45_000;
  if (!Number.isFinite(n) || n < 10_000) return 45_000;
  return Math.min(120_000, Math.floor(n));
}

/** Launch registered CAF receiver on a Cast device (sender disconnects; receiver stays up). */
export function launchCastReceiver(
  device: CastDevice,
  appId?: string
): Promise<void> {
  const receiverId = (appId ?? castReceiverAppId()).trim();
  if (!receiverId) {
    return Promise.reject(new Error("cast_receiver_app_id_missing"));
  }
  const HomeCinemaApp = createHomeCinemaApp(receiverId);
  const client = new Client();
  return new Promise((resolve, reject) => {
    let settled = false;
    const finish = (err?: Error) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      clearTimeout(connectTimer);
      try {
        client.close();
      } catch {
        /* ignore */
      }
      if (err) reject(err);
      else resolve();
    };
    const timer = setTimeout(() => {
      finish(new Error("cast_launch_timeout"));
    }, castCafLaunchTimeoutMs());
    const connectTimer = setTimeout(() => {
      finish(new Error("cast_connect_timeout"));
    }, 30_000);
    client.on("error", (err: Error) => finish(err));
    client.connect(
      { host: device.host, port: device.port },
      () => {
        clearTimeout(connectTimer);
        client.launch(HomeCinemaApp, (err: Error | null) => {
          if (err) finish(err);
          else finish();
        });
      }
    );
  });
}

export type CastDmrPlayer = {
  load: (
    media: Record<string, unknown>,
    opts: Record<string, unknown>,
    cb: (e: Error | null) => void
  ) => void;
  on: (event: string, cb: (status: unknown) => void) => void;
  removeListener: (event: string, cb: (status: unknown) => void) => void;
  getStatus: (cb: (err: Error | null, status?: unknown) => void) => void;
};

function launchDefaultMediaPlayback(
  device: CastDevice,
  playbackUrl: string,
  opts?: {
    title?: string;
    remux?: boolean;
    streamMode?: "hls" | "progressive";
    hlsUrl?: string | null;
    durationSec?: number | null;
  }
): Promise<{ player: CastDmrPlayer; client: InstanceType<typeof Client> }> {
  const client = new Client();
  const streamUrl =
    opts?.streamMode === "hls" && opts.hlsUrl ? opts.hlsUrl : playbackUrl;
  const contentType = castPlaybackContentType(streamUrl, opts);
  return new Promise((resolve, reject) => {
    let settled = false;
    const finish = (err?: Error, loaded?: { player: CastDmrPlayer }) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      if (err) {
        try {
          client.close();
        } catch {
          /* ignore */
        }
        reject(err);
        return;
      }
      if (loaded) {
        resolve({ player: loaded.player, client });
        return;
      }
      try {
        client.close();
      } catch {
        /* ignore */
      }
      reject(new Error("cast_player_missing"));
    };
    const timer = setTimeout(
      () => finish(new Error("cast_load_timeout")),
      castDmrLoadTimeoutMs()
    );
    client.on("error", (err: Error) => finish(err));
    client.connect(
      { host: device.host, port: device.port },
      () => {
        client.launch(
          DefaultMediaReceiver,
          (
            err: Error | null,
            player: {
              load: (
                media: Record<string, unknown>,
                opts: Record<string, unknown>,
                cb: (e: Error | null) => void
              ) => void;
            } | null
          ) => {
            if (err || !player) {
              finish(err ?? new Error("cast_player_missing"));
              return;
            }
            const duration =
              opts?.durationSec != null &&
              Number.isFinite(opts.durationSec) &&
              opts.durationSec > 0
                ? Number(opts.durationSec)
                : undefined;
            const media: Record<string, unknown> = {
              contentId: streamUrl,
              contentType,
              // VOD HLS (even while ffmpeg is still segmenting) must be BUFFERED —
              // LIVE makes DMR treat it as a finite live window and stall ~3 min in.
              streamType: "BUFFERED",
              metadata: opts?.title
                ? {
                    type: 0,
                    metadataType: 0,
                    title: opts.title,
                  }
                : undefined,
            };
            if (duration != null) media.duration = duration;
            player.load(media, { autoplay: true }, (loadErr: Error | null) => {
              if (loadErr) finish(loadErr);
              else finish(undefined, { player: player as CastDmrPlayer });
            });
          }
        );
      }
    );
  });
}

export type CastLaunchResult =
  | { mode: "caf" }
  | {
      mode: "default_media";
      player: CastDmrPlayer;
      client: InstanceType<typeof Client>;
    };

/**
 * Launch CAF receiver when registered on the device; otherwise fall back to
 * Default Media Receiver with a direct LAN stream URL.
 */
export async function launchCastPlayback(
  device: CastDevice,
  opts: {
    playbackUrl: string;
    progressiveRemuxUrl?: string | null;
    title?: string;
    remux?: boolean;
    streamMode?: "hls" | "progressive";
    hlsUrl?: string | null;
    durationSec?: number | null;
    appId?: string;
    settleMs?: number;
  }
): Promise<CastLaunchResult> {
  const settleMs = opts.settleMs ?? 1500;
  const dmrOpts = {
    title: opts.title,
    remux: opts.remux,
    streamMode: opts.streamMode,
    hlsUrl: opts.streamMode === "hls" ? opts.hlsUrl : null,
    durationSec: opts.durationSec,
  };
  // Progressive full-file spool blocks on SSH/MKV encode; prefer HLS when that's the session URL.
  const fallbackUrl = opts.playbackUrl;

  if (castDmrFirstEnabled()) {
    console.log(
      `[Home Cinema] CAST_DMR_FIRST: launching Default Media Receiver on ${device.name} (${device.host})`
    );
    const dmr = await launchDefaultMediaPlayback(device, fallbackUrl, dmrOpts);
    return { mode: "default_media", ...dmr };
  }

  try {
    await launchCastReceiver(device, opts.appId);
    await sleep(settleMs);
    return { mode: "caf" };
  } catch (e) {
    if (!isCastCafLaunchFallbackError(e)) throw e;
    console.warn(
      `[Home Cinema] CAF receiver launch failed on ${device.name} (${device.host}): ${
        e instanceof Error ? e.message : String(e)
      }; trying Default Media Receiver`
    );
    await sleep(2500);
    const dmr = await launchDefaultMediaPlayback(device, fallbackUrl, {
      ...dmrOpts,
    });
    return { mode: "default_media", ...dmr };
  }
}

export async function launchCastReceiverAndWait(
  device: CastDevice,
  settleMs = 1500
): Promise<void> {
  await launchCastReceiver(device);
  await sleep(settleMs);
}

export function clearCastDiscoveryCache(): void {
  discoveryCache = null;
}

/** Test helper */
export function _clearCastDiscoveryCacheForTest(): void {
  clearCastDiscoveryCache();
}
