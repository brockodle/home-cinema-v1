import {
  beginMetadataApplyMutation,
  endMetadataApplyMutation,
} from "./metadata-apply-active.js";

export type UserMetadataApplyQueueStats = {
  userApplyQueueDepth: number;
  userApplyWaitingCount: number;
  userApplyRunning: boolean;
  userApplyActiveJobId: string | null;
};

type QueuedWork<T> = {
  jobId: string;
  fn: () => Promise<T>;
  resolve: (v: T) => void;
  reject: (e: unknown) => void;
  onDequeued?: () => void;
};

let pumpRunning = false;
let activeJobId: string | null = null;
const waitQueue: QueuedWork<unknown>[] = [];

export function isUserMetadataApplyQueueBusy(): boolean {
  return pumpRunning || waitQueue.length > 0;
}

export function getUserMetadataApplyQueueStats(): UserMetadataApplyQueueStats {
  return {
    userApplyQueueDepth: waitQueue.length + (pumpRunning ? 1 : 0),
    userApplyWaitingCount: waitQueue.length,
    userApplyRunning: pumpRunning,
    userApplyActiveJobId: activeJobId,
  };
}

/** 1-based position when queued; 0 means running now. */
export function userMetadataApplyQueuePosition(jobId: string): number {
  if (activeJobId === jobId) return 0;
  const idx = waitQueue.findIndex((w) => w.jobId === jobId);
  return idx >= 0 ? idx + 1 : -1;
}

/**
 * FIFO user metadata apply work — one job runs at a time. Background reconcile
 * should defer while [isUserMetadataApplyQueueBusy].
 */
export function enqueueUserMetadataApply<T>(
  jobId: string,
  fn: () => Promise<T>,
  options?: { onDequeued?: () => void; priority?: boolean }
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const work: QueuedWork<T> = {
      jobId,
      fn,
      resolve,
      reject,
      onDequeued: options?.onDequeued,
    };
    if (options?.priority) {
      waitQueue.unshift(work as QueuedWork<unknown>);
    } else {
      waitQueue.push(work as QueuedWork<unknown>);
    }
    void pumpQueue();
  });
}

async function pumpQueue(): Promise<void> {
  if (pumpRunning || waitQueue.length === 0) return;
  pumpRunning = true;
  beginMetadataApplyMutation();
  try {
    while (waitQueue.length > 0) {
      const job = waitQueue.shift()!;
      activeJobId = job.jobId;
      try {
        job.onDequeued?.();
        const result = await job.fn();
        job.resolve(result);
      } catch (e) {
        job.reject(e);
      } finally {
        activeJobId = null;
      }
    }
  } finally {
    pumpRunning = false;
    endMetadataApplyMutation();
  }
}

/** Test-only reset. */
export function resetUserMetadataApplyQueueForTests(): void {
  waitQueue.length = 0;
  if (pumpRunning) {
    pumpRunning = false;
    endMetadataApplyMutation();
  }
  activeJobId = null;
}
