import { describe, expect, it } from 'vitest';
import { resolveAutoPlaybackMode } from './resolvePlayable';

describe('resolveAutoPlaybackMode', () => {
  it('remuxes MKV / AVI (non-browser-native) on web and native', () => {
    expect(resolveAutoPlaybackMode('TV/Show/S01E01.mkv')).toBe('remux');
    expect(resolveAutoPlaybackMode('Movies/Film.avi')).toBe('remux');
    expect(resolveAutoPlaybackMode('Movies/Film.mov')).toBe('remux');
  });

  it('prefers direct for browser-native containers', () => {
    expect(resolveAutoPlaybackMode('Movies/Film.mp4')).toBe('direct');
    expect(resolveAutoPlaybackMode('Movies/Film.m4v')).toBe('direct');
    expect(resolveAutoPlaybackMode('Movies/Film.webm')).toBe('direct');
  });

  it('keeps audio paths direct (never remux)', () => {
    expect(resolveAutoPlaybackMode('Music/track.flac')).toBe('direct');
    expect(resolveAutoPlaybackMode('Music/track.mp3')).toBe('direct');
  });
});
