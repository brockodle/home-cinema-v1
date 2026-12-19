import { LibraryMotion } from '../navigation/libraryMotion';
import { LibraryUserPriorityGate } from './libraryUserPriorityGate';

type Cancel = () => void;

/**
 * Defers heavy work until after interaction / paint / idle.
 * Mirrors desktop-flutter LibraryUiScheduler — do not invent one-off timers.
 *
 * Selection waits are independent: each `afterSelectionTransition` has its own
 * timer. Callers that need debounce (SelectionContentGate) must cancel their
 * prior handle before scheduling again — do not clear siblings.
 */
class LibraryUiSchedulerImpl {
  static readonly drawerSettleMs = LibraryMotion.drawerSettleMs;
  static readonly tabAnimationBufferMs = LibraryMotion.tabBufferMs;
  static readonly selectionTransitionMs = LibraryMotion.forwardMs;
  static readonly defaultYieldMs = 48;

  private drawerTimer: ReturnType<typeof setTimeout> | null = null;
  private tabTimer: ReturnType<typeof setTimeout> | null = null;

  afterInteraction(action: () => void): void {
    queueMicrotask(action);
  }

  afterFrame(action: () => void): void {
    if (typeof requestAnimationFrame === 'function') {
      requestAnimationFrame(() => action());
    } else {
      setTimeout(action, 0);
    }
  }

  afterSelectionTransition(
    action: () => void,
    durationMs: number = LibraryUiSchedulerImpl.selectionTransitionMs
  ): Cancel {
    let cancelled = false;
    const timer = setTimeout(() => {
      if (!cancelled) action();
    }, durationMs);
    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }

  afterPaintThenIdle(action: () => void): Cancel {
    let cancelled = false;
    this.afterFrame(() => {
      this.afterFrame(() => {
        if (cancelled) return;
        const run = () => {
          if (cancelled) return;
          action();
        };
        if (LibraryUserPriorityGate.canRunHeavyBackgroundWork) {
          run();
          return;
        }
        LibraryUserPriorityGate.whenIdle(run);
      });
    });
    return () => {
      cancelled = true;
    };
  }

  yieldToMain(
    timeoutMs = LibraryUiSchedulerImpl.defaultYieldMs
  ): Promise<void> {
    return new Promise((resolve) => {
      queueMicrotask(() => {
        setTimeout(resolve, timeoutMs);
      });
    });
  }

  afterDrawerSettled(action: () => void, drawerOpen = false): void {
    if (this.drawerTimer) clearTimeout(this.drawerTimer);
    if (drawerOpen) {
      this.afterInteraction(action);
      return;
    }
    this.drawerTimer = setTimeout(action, LibraryUiSchedulerImpl.drawerSettleMs);
  }

  afterTabAnimation(action: () => void): void {
    if (this.tabTimer) clearTimeout(this.tabTimer);
    this.tabTimer = setTimeout(() => {
      this.tabTimer = null;
      action();
    }, LibraryUiSchedulerImpl.tabAnimationBufferMs);
  }
}

export const LibraryUiScheduler = new LibraryUiSchedulerImpl();
