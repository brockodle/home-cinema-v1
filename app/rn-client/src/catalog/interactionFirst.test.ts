import { describe, it, expect, beforeEach, vi } from 'vitest';
import { LibraryMotion } from '../navigation/libraryMotion';
import { InteractionPauseController } from './interactionPauseController';
import { LibraryUserPriorityGate } from './libraryUserPriorityGate';
import { LibraryUiScheduler } from './libraryUiScheduler';
import { SelectionContentGate } from './selectionContentGate';

describe('LibraryMotion', () => {
  it('matches Flutter timings', () => {
    expect(LibraryMotion.forwardMs).toBe(220);
    expect(LibraryMotion.reverseMs).toBe(180);
    expect(LibraryMotion.drawerSettleMs).toBe(236);
    expect(LibraryMotion.tabBufferMs).toBe(420);
  });
});

describe('InteractionPauseController', () => {
  beforeEach(() => {
    while (InteractionPauseController.isPaused) {
      InteractionPauseController.resume();
    }
  });

  it('nests pause/resume', () => {
    expect(InteractionPauseController.isPaused).toBe(false);
    InteractionPauseController.pause('tab');
    expect(InteractionPauseController.isPaused).toBe(true);
    InteractionPauseController.pause('user');
    InteractionPauseController.resume();
    expect(InteractionPauseController.isPaused).toBe(true);
    InteractionPauseController.resume();
    expect(InteractionPauseController.isPaused).toBe(false);
  });
});

describe('SelectionContentGate', () => {
  beforeEach(() => {
    while (InteractionPauseController.isPaused) {
      InteractionPauseController.resume();
    }
  });

  it('updates selected immediately and content after transition', async () => {
    vi.useFakeTimers();
    const gate = new SelectionContentGate<string | null>(null, 220);
    gate.select('a');
    // first bind is immediate
    expect(gate.selected).toBe('a');
    expect(gate.content).toBe('a');
    gate.select('b');
    expect(gate.selected).toBe('b');
    expect(gate.content).toBe('a');
    expect(gate.isGated).toBe(true);
    await vi.advanceTimersByTimeAsync(220);
    expect(gate.content).toBe('b');
    expect(gate.isGated).toBe(false);
    gate.dispose();
    vi.useRealTimers();
  });
});

describe('LibraryUiScheduler', () => {
  it('afterSelectionTransition fires after duration', async () => {
    vi.useFakeTimers();
    let ran = false;
    LibraryUiScheduler.afterSelectionTransition(() => {
      ran = true;
    }, 50);
    expect(ran).toBe(false);
    await vi.advanceTimersByTimeAsync(50);
    expect(ran).toBe(true);
    vi.useRealTimers();
  });

  it('concurrent afterSelectionTransition waits do not cancel each other', async () => {
    vi.useFakeTimers();
    let a = false;
    let b = false;
    LibraryUiScheduler.afterSelectionTransition(() => {
      a = true;
    }, 50);
    LibraryUiScheduler.afterSelectionTransition(() => {
      b = true;
    }, 50);
    await vi.advanceTimersByTimeAsync(50);
    expect(a).toBe(true);
    expect(b).toBe(true);
    vi.useRealTimers();
  });
});

describe('LibraryUserPriorityGate', () => {
  it('defers whenIdle until idle delay', async () => {
    vi.useFakeTimers();
    LibraryUserPriorityGate.bumpInteraction();
    let ran = false;
    LibraryUserPriorityGate.whenIdle(() => {
      ran = true;
    });
    expect(ran).toBe(false);
    await vi.advanceTimersByTimeAsync(2000);
    expect(ran).toBe(true);
    vi.useRealTimers();
  });
});
