import { describe, expect, it } from 'vitest';
import {
  DEFAULT_PUBLIC,
  readHomeCinemaRuntimeConfig,
} from './runtimeConfig';

describe('readHomeCinemaRuntimeConfig', () => {
  it('falls back to the public tunnel URL when env is empty', () => {
    const prev = process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL;
    const prev2 = process.env.HOMECINEMA_BASE_URL;
    const prev3 = process.env.EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL;
    delete process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL;
    delete process.env.HOMECINEMA_BASE_URL;
    delete process.env.EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL;
    const cfg = readHomeCinemaRuntimeConfig();
    expect(cfg.baseUrl).toBe(DEFAULT_PUBLIC);
    expect(cfg.publicUrl).toBe(DEFAULT_PUBLIC);
    if (prev != null) process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL = prev;
    if (prev2 != null) process.env.HOMECINEMA_BASE_URL = prev2;
    if (prev3 != null) process.env.EXPO_PUBLIC_HOMECINEMA_PUBLIC_URL = prev3;
  });

  it('uses EXPO_PUBLIC_HOMECINEMA_BASE_URL when set', () => {
    const prev = process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL;
    process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL = 'http://10.0.0.5:8787/';
    const cfg = readHomeCinemaRuntimeConfig();
    expect(cfg.baseUrl).toBe('http://10.0.0.5:8787');
    if (prev != null) process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL = prev;
    else delete process.env.EXPO_PUBLIC_HOMECINEMA_BASE_URL;
  });
});
