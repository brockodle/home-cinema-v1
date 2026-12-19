import { LibraryMotion } from '../navigation/libraryMotion';
import { InteractionPauseController } from './interactionPauseController';
import { LibraryUiScheduler } from './libraryUiScheduler';
import { LibraryUserPriorityGate } from './libraryUserPriorityGate';

type Listener = () => void;

/**
 * Splits immediate selection chrome from deferred content load.
 * Mirrors desktop-flutter SelectionContentGate.
 */
export class SelectionContentGate<T> {
  private selectedValue: T | null;
  private contentValue: T | null;
  private cancelGate: (() => void) | null = null;
  private pauseHeld = false;
  private firstBind: boolean;
  private readonly listeners = new Set<Listener>();

  constructor(
    initial: T | null = null,
    private readonly transitionMs = LibraryMotion.forwardMs,
    private readonly pauseWhileGated = true
  ) {
    this.selectedValue = initial;
    this.contentValue = initial;
    this.firstBind = initial == null;
  }

  get selected(): T | null {
    return this.selectedValue;
  }

  get content(): T | null {
    return this.contentValue;
  }

  get isGated(): boolean {
    return this.selectedValue !== this.contentValue;
  }

  subscribe(listener: Listener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  private emit(): void {
    for (const l of [...this.listeners]) l();
  }

  select(next: T | null): void {
    if (this.selectedValue === next) return;
    LibraryUserPriorityGate.bumpInteraction();
    this.selectedValue = next;
    this.cancelGate?.();
    this.cancelGate = null;

    if (this.firstBind) {
      this.firstBind = false;
      this.bindContent(next);
      this.emit();
      return;
    }

    this.ensurePaused(true);
    this.emit();

    if (next == null) {
      this.bindContent(null);
      return;
    }

    this.cancelGate = LibraryUiScheduler.afterSelectionTransition(() => {
      this.cancelGate = null;
      if (this.selectedValue !== next) return;
      this.bindContent(next);
    }, this.transitionMs);
  }

  private bindContent(next: T | null): void {
    this.contentValue = next;
    this.ensurePaused(false);
    this.emit();
  }

  private ensurePaused(shouldPause: boolean): void {
    if (!this.pauseWhileGated) return;
    if (shouldPause && !this.pauseHeld) {
      InteractionPauseController.pause('user');
      this.pauseHeld = true;
    } else if (!shouldPause && this.pauseHeld) {
      InteractionPauseController.resume();
      this.pauseHeld = false;
    }
  }

  dispose(): void {
    this.cancelGate?.();
    this.ensurePaused(false);
    this.listeners.clear();
  }
}
