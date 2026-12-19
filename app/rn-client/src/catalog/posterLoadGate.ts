/**
 * Cap concurrent remote poster/still GETs (Flutter catalog_poster_image gate).
 */

const MAX_CONCURRENT = 8;

type Waiter = () => void;

class PosterLoadGateImpl {
  private inFlight = 0;
  private readonly waiters: Waiter[] = [];

  get activeCount(): number {
    return this.inFlight;
  }

  get maxConcurrent(): number {
    return MAX_CONCURRENT;
  }

  async acquire(): Promise<() => void> {
    while (this.inFlight >= MAX_CONCURRENT) {
      await new Promise<void>((resolve) => {
        this.waiters.push(resolve);
      });
    }
    this.inFlight++;
    let released = false;
    return () => {
      if (released) return;
      released = true;
      this.inFlight = Math.max(0, this.inFlight - 1);
      const next = this.waiters.shift();
      if (next) next();
    };
  }
}

export const PosterLoadGate = new PosterLoadGateImpl();
