/**
 * Global priority queue for Home Cinema JSON API calls.
 * Prevents idle/browse/status storms from starving playback.
 */

export type ApiRequestPriority = 'critical' | 'interactive' | 'background';

type QueueJob<T> = {
  priority: ApiRequestPriority;
  key?: string;
  run: () => Promise<T>;
  resolve: (v: T) => void;
  reject: (e: unknown) => void;
};

const PRIORITY_RANK: Record<ApiRequestPriority, number> = {
  critical: 0,
  interactive: 1,
  background: 2,
};

const MAX_GLOBAL = 6;
const MAX_BACKGROUND = 2;

class ApiRequestQueueImpl {
  private readonly waiting: QueueJob<unknown>[] = [];
  private active = 0;
  private activeBackground = 0;
  private readonly inflightGets = new Map<string, Promise<unknown>>();
  private playbackActive = false;

  /** While theater player is open, background jobs wait. */
  setPlaybackActive(active: boolean): void {
    if (this.playbackActive === active) return;
    this.playbackActive = active;
    this.pump();
  }

  get isPlaybackActive(): boolean {
    return this.playbackActive;
  }

  enqueue<T>(
    priority: ApiRequestPriority,
    run: () => Promise<T>,
    opts?: { dedupeKey?: string }
  ): Promise<T> {
    if (opts?.dedupeKey) {
      const existing = this.inflightGets.get(opts.dedupeKey);
      if (existing) return existing as Promise<T>;
    }

    const promise = new Promise<T>((resolve, reject) => {
      this.waiting.push({
        priority,
        key: opts?.dedupeKey,
        run: run as () => Promise<unknown>,
        resolve: resolve as (v: unknown) => void,
        reject,
      });
      this.waiting.sort(
        (a, b) => PRIORITY_RANK[a.priority] - PRIORITY_RANK[b.priority]
      );
      this.pump();
    });

    if (opts?.dedupeKey) {
      this.inflightGets.set(opts.dedupeKey, promise as Promise<unknown>);
      void promise.finally(() => {
        if (this.inflightGets.get(opts.dedupeKey!) === promise) {
          this.inflightGets.delete(opts.dedupeKey!);
        }
      });
    }

    return promise;
  }

  private pump(): void {
    while (this.active < MAX_GLOBAL) {
      const idx = this.waiting.findIndex((j) => {
        if (j.priority === 'background') {
          if (this.playbackActive) return false;
          if (this.activeBackground >= MAX_BACKGROUND) return false;
        }
        return true;
      });
      if (idx < 0) return;
      const job = this.waiting.splice(idx, 1)[0]!;
      this.active++;
      if (job.priority === 'background') this.activeBackground++;
      void (async () => {
        try {
          const v = await job.run();
          job.resolve(v);
        } catch (e) {
          job.reject(e);
        } finally {
          this.active--;
          if (job.priority === 'background') this.activeBackground--;
          this.pump();
        }
      })();
    }
  }
}

export const ApiRequestQueue = new ApiRequestQueueImpl();

/** Alias used by SyncPanel / player to pause background API work. */
export const ApiBackgroundPaused = {
  setPlaybackActive(active: boolean): void {
    ApiRequestQueue.setPlaybackActive(active);
  },
};

export function apiDedupeKey(
  method: string,
  path: string,
  query?: Record<string, string | number | boolean | undefined>
): string {
  const parts: string[] = [method.toUpperCase(), path];
  if (query) {
    const keys = Object.keys(query).sort();
    for (const k of keys) {
      const v = query[k];
      if (v === undefined) continue;
      parts.push(`${k}=${v}`);
    }
  }
  return parts.join('|');
}

/** Infer queue priority from API path + method. */
export function apiPriorityFor(
  method: string,
  path: string
): ApiRequestPriority {
  const m = method.toUpperCase();
  const p = path;

  if (
    p.includes('/playback-progress') ||
    p.includes('/now-playing') ||
    p === '/api/health'
  ) {
    return 'critical';
  }

  if (p.includes('/catalog/status') || p.includes('/remux/warm')) {
    return 'background';
  }

  if (m === 'GET') return 'interactive';
  return 'interactive';
}
