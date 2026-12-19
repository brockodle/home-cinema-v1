type Listener = () => void;

/**
 * Lightweight signal when SyncPanel / music scan finishes a catalog mutation
 * so Music (and similar) screens can silently reload.
 */
class CatalogRefreshBusImpl {
  private readonly listeners = new Set<Listener>();
  private rev = 0;

  get revision(): number {
    return this.rev;
  }

  subscribe(fn: Listener): () => void {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  }

  /** Call after incremental / music scan kickoff or status returns to idle. */
  notify(): void {
    this.rev++;
    for (const fn of [...this.listeners]) fn();
  }
}

export const CatalogRefreshBus = new CatalogRefreshBusImpl();
