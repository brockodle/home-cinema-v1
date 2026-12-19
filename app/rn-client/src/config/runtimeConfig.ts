/**
 * Runtime config for packaged APKs / IPA.
 *
 * EAS cloud Metro does not see the repo-root `.env`. Package scripts bake
 * `EXPO_PUBLIC_*` into `eas.json` env, `rn-client/.env`, and `extra.homeCinema`
 * (expo-constants) so LAN URLs and Immich keys are in the binary.
 *
 * Prod default is the public Cloudflare Tunnel host; LAN override via
 * Settings / EXPO_PUBLIC_HOMECINEMA_BASE_URL for home/dev.
 */

export type HomeCinemaRuntimeConfig = {
  baseUrl: string;
  publicUrl: string;
  immichApiKey: string;
  immichBaseUrl: string;
};

const DEFAULT_PUBLIC = 'https://cinema.example.com';
const DEFAULT_LAN = 'http://nas.example:8787';

function trimBase(s: string): string {
  return s.replace(/\/+$/, '').trim();
}

function envStr(...keys: string[]): string {
  if (typeof process === 'undefined') return '';
  for (const k of keys) {
    const v = process.env?.[k];
    if (typeof v === 'string' && v.trim()) return v.trim();
  }
  return '';
}

function extraHomeCinema(): Record<string, unknown> {
  try {
    // Lazy require so unit tests / node don't need native Constants.
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const Constants = require('expo-constants').default as {
      expoConfig?: { extra?: { homeCinema?: Record<string, unknown> } };
    };
    return Constants.expoConfig?.extra?.homeCinema ?? {};
  } catch {
    return {};
  }
}

function extraStr(key: string): string {
  const v = extraHomeCinema()[key];
  return typeof v === 'string' && v.trim() ? v.trim() : '';
}

export function readHomeCinemaRuntimeConfig(): HomeCinemaRuntimeConfig {
  const publicUrl =
    extraStr('publicUrl') ||
    envStr('EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL') ||
    DEFAULT_PUBLIC;

  // Explicit LAN / custom base wins; otherwise public tunnel URL.
  const baseUrl =
    extraStr('baseUrl') ||
    envStr('EXPO_PUBLIC_HOMECINEMA_BASE_URL', 'HOMECINEMA_BASE_URL') ||
    publicUrl ||
    DEFAULT_PUBLIC;

  const immichApiKey =
    extraStr('immichApiKey') ||
    envStr('EXPO_PUBLIC_IMMICH_API_KEY', 'IMMICH_API_KEY');
  const immichBaseUrl =
    extraStr('immichBaseUrl') ||
    envStr('EXPO_PUBLIC_IMMICH_BASE_URL', 'IMMICH_BASE_URL');
  return {
    baseUrl: trimBase(baseUrl),
    publicUrl: trimBase(publicUrl),
    immichApiKey,
    immichBaseUrl: immichBaseUrl ? trimBase(immichBaseUrl) : '',
  };
}

export { DEFAULT_PUBLIC, DEFAULT_LAN };
