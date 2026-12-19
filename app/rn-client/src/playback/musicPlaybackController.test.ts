import { describe, expect, it } from 'vitest';
import { musicPlaybackController } from './musicPlaybackController';

describe('musicPlaybackController native toggle', () => {
  it('flips playing without HTMLAudioElement', () => {
    musicPlaybackController.seedQueueForTest([
      {
        path: 'Music/a.flac',
        root: 0,
        title: 'A',
        durationSec: 60,
      },
    ]);
    expect(musicPlaybackController.snapshot().playing).toBe(false);
    musicPlaybackController.togglePlayPause();
    expect(musicPlaybackController.snapshot().playing).toBe(true);
    musicPlaybackController.togglePlayPause();
    expect(musicPlaybackController.snapshot().playing).toBe(false);
    musicPlaybackController.stop();
  });

  it('pauseForFocus keeps queue but stops playing', () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/c.mp3', root: 0, title: 'C', durationSec: 40 },
    ]);
    musicPlaybackController.togglePlayPause();
    expect(musicPlaybackController.snapshot().playing).toBe(true);
    musicPlaybackController.pauseForFocus();
    expect(musicPlaybackController.snapshot().playing).toBe(false);
    expect(musicPlaybackController.snapshot().queue).toHaveLength(1);
    musicPlaybackController.stop();
  });

  it('bumps nativeSeekGen on scrub without Audio', () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/d.mp3', root: 0, title: 'D', durationSec: 80 },
    ]);
    const before = musicPlaybackController.nativeSeekGen();
    musicPlaybackController.seekToFraction(0.25);
    expect(musicPlaybackController.nativeSeekGen()).toBeGreaterThan(before);
    expect(musicPlaybackController.snapshot().positionSec).toBeCloseTo(20, 0);
    expect(musicPlaybackController.consumeNativeSeekTarget()).toBeCloseTo(20, 0);
    expect(musicPlaybackController.consumeNativeSeekTarget()).toBeNull();
    musicPlaybackController.stop();
  });

  it('playMediaId q:index selects queue item', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/e1.mp3', root: 0, title: 'E1', durationSec: 10 },
      { path: 'Music/e2.mp3', root: 1, title: 'E2', durationSec: 10 },
    ]);
    await musicPlaybackController.playMediaId('q:1');
    expect(musicPlaybackController.snapshot().index).toBe(1);
    musicPlaybackController.stop();
  });

  it('loadGen aborts stale loadAndPlay after overlapping playAt', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/g1.mp3', root: 0, title: 'G1', durationSec: 10 },
      { path: 'Music/g2.mp3', root: 0, title: 'G2', durationSec: 10 },
      { path: 'Music/g3.mp3', root: 0, title: 'G3', durationSec: 10 },
    ]);
    const before = musicPlaybackController.loadGenForTest();
    const p0 = musicPlaybackController.playAt(0);
    const p2 = musicPlaybackController.playAt(2);
    await Promise.all([p0, p2]);
    expect(musicPlaybackController.loadGenForTest()).toBeGreaterThan(before);
    expect(musicPlaybackController.snapshot().index).toBe(2);
    expect(musicPlaybackController.snapshot().playing).toBe(true);
    musicPlaybackController.stop();
  });

  it('skipNext is single-flight (overlapping skips ignored)', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/s1.mp3', root: 0, title: 'S1', durationSec: 10 },
      { path: 'Music/s2.mp3', root: 0, title: 'S2', durationSec: 10 },
      { path: 'Music/s3.mp3', root: 0, title: 'S3', durationSec: 10 },
    ]);
    const a = musicPlaybackController.skipNext();
    const b = musicPlaybackController.skipNext();
    await Promise.all([a, b]);
    expect(musicPlaybackController.snapshot().index).toBe(1);
    musicPlaybackController.stop();
  });

  it('notifyTrackEnded respects quiet window', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/q1.mp3', root: 0, title: 'Q1', durationSec: 10 },
      { path: 'Music/q2.mp3', root: 0, title: 'Q2', durationSec: 10 },
    ]);
    musicPlaybackController.setIgnoreEndedUntilForTest(Date.now() + 10_000);
    await musicPlaybackController.notifyTrackEnded();
    expect(musicPlaybackController.snapshot().index).toBe(0);
    musicPlaybackController.stop();
  });

  it('notifyTrackEnded ignores spurious ended near t=0', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/q1.mp3', root: 0, title: 'Q1', durationSec: 10 },
      { path: 'Music/q2.mp3', root: 0, title: 'Q2', durationSec: 10 },
    ]);
    musicPlaybackController.setIgnoreEndedUntilForTest(0);
    musicPlaybackController.reportNativeProgress(0.1, 10);
    await musicPlaybackController.notifyTrackEnded();
    expect(musicPlaybackController.snapshot().index).toBe(0);
    musicPlaybackController.stop();
  });

  it('hasActiveTrack is true while queue seeded', () => {
    expect(musicPlaybackController.hasActiveTrack()).toBe(false);
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/h.mp3', root: 0, title: 'H', durationSec: 10 },
    ]);
    expect(musicPlaybackController.hasActiveTrack()).toBe(true);
    musicPlaybackController.stop();
    expect(musicPlaybackController.hasActiveTrack()).toBe(false);
  });

  it('notifyTrackEnded ignores spurious ended near t=0', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/z1.mp3', root: 0, title: 'Z1', durationSec: 100 },
      { path: 'Music/z2.mp3', root: 0, title: 'Z2', durationSec: 100 },
    ]);
    musicPlaybackController.setIgnoreEndedUntilForTest(0);
    musicPlaybackController.reportNativeProgress(0.1, 100);
    await musicPlaybackController.notifyTrackEnded();
    expect(musicPlaybackController.snapshot().index).toBe(0);
    musicPlaybackController.stop();
  });

  it('togglePlayPause ignores pause click-through while loadInFlight', () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/c1.mp3', root: 0, title: 'C1', durationSec: 30 },
    ]);
    musicPlaybackController.setLoadInFlightForTest(true);
    musicPlaybackController.togglePlayPause();
    expect(musicPlaybackController.snapshot().playing).toBe(false);
    musicPlaybackController.setLoadInFlightForTest(false);
    musicPlaybackController.stop();
  });

  it('skipNext ignores dock click-through while loadInFlight', async () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/a.mp3', root: 0, title: 'A', durationSec: 30 },
      { path: 'Music/b.mp3', root: 0, title: 'B', durationSec: 30 },
    ]);
    musicPlaybackController.setLoadInFlightForTest(true);
    await musicPlaybackController.skipNext();
    expect(musicPlaybackController.snapshot().index).toBe(0);
    musicPlaybackController.setLoadInFlightForTest(false);
    musicPlaybackController.stop();
  });

  it('stop ignores dock close click-through while loadInFlight', () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/c2.mp3', root: 0, title: 'C2', durationSec: 30 },
    ]);
    musicPlaybackController.setLoadInFlightForTest(true);
    musicPlaybackController.stop();
    expect(musicPlaybackController.snapshot().track?.path).toBe('Music/c2.mp3');
    expect(musicPlaybackController.snapshot().loadInFlight).toBe(true);
    musicPlaybackController.setLoadInFlightForTest(false);
    musicPlaybackController.stop();
    expect(musicPlaybackController.snapshot().track).toBeNull();
  });

  it('reportNativeProgress throttles emit to ~1Hz', () => {
    musicPlaybackController.seedQueueForTest([
      { path: 'Music/p.mp3', root: 0, title: 'P', durationSec: 100 },
    ]);
    let emits = 0;
    const unsub = musicPlaybackController.subscribe(() => {
      emits += 1;
    });
    musicPlaybackController.reportNativeProgress(1, 100);
    musicPlaybackController.reportNativeProgress(2, 100);
    musicPlaybackController.reportNativeProgress(3, 100);
    expect(emits).toBe(1);
    expect(musicPlaybackController.snapshot().positionSec).toBe(3);
    unsub();
    musicPlaybackController.stop();
  });
});
