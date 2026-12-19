import { InteractionPauseController } from './interactionPauseController';

type Listener = () => void;

/**
 * User-first gate: defer heavy background work until idle (~2s).
 * Mirrors desktop-flutter LibraryUserPriorityGate.
 */
class LibraryUserPriorityGateImpl {
  static readonly idleDelayMs = 2000;

  private lastInteraction = Date.now();
  private idleTimer: ReturnType<typeof setTimeout> | null = null;
  private idle = false;
  private userBusyDepth = 0;
  private readonly idleQueue: Array<() => void> = [];
  private readonly listeners = new Set<Listener>();

  onUserInteraction: Listener | null = null;
  onUserIdle: Listener | null = null;

  get isUserBusy(): boolean {
    return this.userBusyDepth > 0;
  }

  get isUserIdle(): boolean {
    return this.idle;
  }

  get canRunHeavyBackgroundWork(): boolean {
    return (
      this.idle &&
      !InteractionPauseController.isPaused &&
      this.userBusyDepth === 0
    );
  }

  subscribe(listener: Listener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private emit(): void {
    for (const l of [...this.listeners]) l();
  }

  armInitialIdle(): void {
    this.ensureIdleTimer();
  }

  async runWithUserBusy<T>(action: () => Promise<T>): Promise<T> {
    this.userBusyDepth++;
    this.bumpInteraction();
    try {
      return await action();
    } finally {
      if (this.userBusyDepth > 0) this.userBusyDepth--;
      this.bumpInteraction();
    }
  }

  bumpInteraction(): void {
    this.lastInteraction = Date.now();
    if (this.idle) {
      this.idle = false;
      this.onUserInteraction?.();
      this.emit();
    }
    if (this.idleTimer) clearTimeout(this.idleTimer);
    this.idleTimer = setTimeout(
      () => this.tryMarkIdle(),
      LibraryUserPriorityGateImpl.idleDelayMs
    );
  }

  whenIdle(action: () => void): void {
    if (this.canRunHeavyBackgroundWork) {
      action();
      return;
    }
    this.idleQueue.push(action);
    this.ensureIdleTimer();
  }

  private ensureIdleTimer(): void {
    if (this.idleTimer != null) return;
    const elapsed = Date.now() - this.lastInteraction;
    const wait = Math.max(
      0,
      LibraryUserPriorityGateImpl.idleDelayMs - elapsed
    );
    this.idleTimer = setTimeout(() => this.tryMarkIdle(), wait);
  }

  private tryMarkIdle(): void {
    this.idleTimer = null;
    if (
      Date.now() - this.lastInteraction <
      LibraryUserPriorityGateImpl.idleDelayMs
    ) {
      this.ensureIdleTimer();
      return;
    }
    if (InteractionPauseController.isPaused) {
      this.idleTimer = setTimeout(() => this.tryMarkIdle(), 250);
      return;
    }
    this.idle = true;
    this.onUserIdle?.();
    this.emit();
    const pending = [...this.idleQueue];
    this.idleQueue.length = 0;
    for (const cb of pending) cb();
  }
}

export const LibraryUserPriorityGate = new LibraryUserPriorityGateImpl();
