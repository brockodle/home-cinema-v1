import type { RomDelivery } from "./rom-types.js";
import { emulatorJsCoreForPlatform } from "./platform-map.js";

const DEFAULT_THRESHOLD = 32 * 1024 * 1024;

export function streamThresholdBytes(): number {
  const raw = (process.env.ROM_STREAM_THRESHOLD_BYTES ?? "").trim();
  if (!raw) return DEFAULT_THRESHOLD;
  const n = Number(raw);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : DEFAULT_THRESHOLD;
}

export function streamUrlForRomId(id: string): string {
  return `/api/retro/roms/${id}/file`;
}

export function computeDelivery(
  platform: string,
  size: number,
  emulatorJsCore: string | null
): RomDelivery {
  if (!emulatorJsCore) return "download";
  if (size > streamThresholdBytes()) return "download";
  return "browser";
}

export function buildRomDeliveryFields(
  id: string,
  platform: string,
  size: number
): {
  delivery: RomDelivery;
  streamUrl: string;
  emulatorJsCore: string | null;
} {
  const emulatorJsCore = emulatorJsCoreForPlatform(platform);
  return {
    delivery: computeDelivery(platform, size, emulatorJsCore),
    streamUrl: streamUrlForRomId(id),
    emulatorJsCore,
  };
}
