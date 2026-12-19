import { describe, expect, it } from 'vitest';
import {
  ApiRequestQueue,
  apiDedupeKey,
  apiPriorityFor,
} from './apiRequestQueue';

describe('apiRequestQueue', () => {
  it('classifies status as background and health as critical', () => {
    expect(apiPriorityFor('GET', '/api/library/catalog/status')).toBe(
      'background'
    );
    expect(apiPriorityFor('GET', '/api/health')).toBe('critical');
    expect(apiPriorityFor('PUT', '/api/library/playback-progress')).toBe(
      'critical'
    );
  });

  it('dedupes identical GET keys', async () => {
    let runs = 0;
    const key = apiDedupeKey('GET', '/api/health');
    const a = ApiRequestQueue.enqueue(
      'background',
      async () => {
        runs++;
        await new Promise((r) => setTimeout(r, 30));
        return { ok: true };
      },
      { dedupeKey: key }
    );
    const b = ApiRequestQueue.enqueue(
      'background',
      async () => {
        runs++;
        return { ok: false };
      },
      { dedupeKey: key }
    );
    const [ra, rb] = await Promise.all([a, b]);
    expect(runs).toBe(1);
    expect(ra).toEqual(rb);
  });

  it('holds background work while playback is active', async () => {
    ApiRequestQueue.setPlaybackActive(true);
    let ran = false;
    const p = ApiRequestQueue.enqueue('background', async () => {
      ran = true;
      return 1;
    });
    await new Promise((r) => setTimeout(r, 40));
    expect(ran).toBe(false);
    ApiRequestQueue.setPlaybackActive(false);
    await p;
    expect(ran).toBe(true);
  });
});
