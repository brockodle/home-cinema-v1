export type InteractionKind = 'drawer' | 'tab' | 'route' | 'user';

type Listener = () => void;

/** Global gate for poster prefetch, catalog merge, and similar background tasks. */
class InteractionPauseControllerImpl {
  private depth = 0;
  private activeKind: InteractionKind | null = null;
  private readonly listeners = new Set<Listener>();

  get isPaused(): boolean {
    return this.depth > 0;
  }

  get active(): InteractionKind | null {
    return this.activeKind;
  }

  subscribe(listener: Listener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private emit(): void {
    for (const l of [...this.listeners]) l();
  }

  pause(kind: InteractionKind): void {
    this.depth++;
    this.activeKind = kind;
    this.emit();
  }

  resume(): void {
    if (this.depth <= 0) return;
    this.depth--;
    if (this.depth <= 0) {
      this.depth = 0;
      this.activeKind = null;
    }
    this.emit();
  }

  async runWhilePaused<T>(
    kind: InteractionKind,
    action: () => Promise<T>
  ): Promise<T> {
    this.pause(kind);
    try {
      return await action();
    } finally {
      this.resume();
    }
  }

  pauseUntilSettled(
    kind: InteractionKind,
    durationMs = 220
  ): void {
    this.pause(kind);
    setTimeout(() => this.resume(), durationMs);
  }
}

export const InteractionPauseController =
  new InteractionPauseControllerImpl();
