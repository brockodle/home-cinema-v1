import { describe, expect, it } from 'vitest';
import {
  collapseContinueWatchingByShow,
  continueWatchingLabels,
  inferTvShowFolderTitleFromRelPath,
  isAudioLibraryPath,
  isBrowserNativeVideoPath,
} from './continueWatching';

describe('continueWatching', () => {
  it('infers show title from path', () => {
    expect(
      inferTvShowFolderTitleFromRelPath(
        'Star Trek The Next Generation/Season 3/S03E11.mkv'
      )
    ).toBe('Star Trek The Next Generation');
  });

  it('builds TV labels with season episode and time', () => {
    const { title, subtitle, isTv } = continueWatchingLabels(
      'Doctor Who (2005)/Series 12/S12E06.mkv',
      88,
      696,
      { tvShowTitle: 'Doctor Who (2005)', episodeTitle: 'Praxeus' }
    );
    expect(isTv).toBe(true);
    expect(title).toBe('Doctor Who (2005)');
    expect(subtitle).toContain('Season 12 · Episode 6');
    expect(subtitle).toContain('Praxeus');
    expect(subtitle).toMatch(/\d{2}:\d{2} \/ \d{2}:\d{2}/);
  });

  it('collapses multiple episodes of one show to the newest', () => {
    const rows = collapseContinueWatchingByShow([
      {
        root: 9,
        path: 'Star Trek The Next Generation/Season 1/S01E01.mkv',
        positionSec: 10,
        durationSec: 3600,
        updatedAt: '2026-01-01T00:00:00.000Z',
      },
      {
        root: 9,
        path: 'Star Trek The Next Generation/Season 3/S03E11.mkv',
        positionSec: 100,
        durationSec: 2700,
        updatedAt: '2026-08-01T00:00:00.000Z',
      },
      {
        root: 4,
        path: 'Batman Begins (2005).mkv',
        positionSec: 60,
        durationSec: 8400,
        updatedAt: '2026-07-01T00:00:00.000Z',
      },
    ]);
    const tng = rows.filter((r) =>
      r.title.toLowerCase().includes('star trek')
    );
    expect(tng).toHaveLength(1);
    expect(tng[0]!.path).toContain('S03E11');
    expect(rows.some((r) => r.title.includes('Batman') || r.path.includes('Batman'))).toBe(
      true
    );
  });

  it('detects browser-native containers', () => {
    expect(isBrowserNativeVideoPath('a.mp4')).toBe(true);
    expect(isBrowserNativeVideoPath('a.mkv')).toBe(false);
  });

  it('detects audio library paths', () => {
    expect(isAudioLibraryPath('Artist/Album/track.flac')).toBe(true);
    expect(isAudioLibraryPath('Movie.mkv')).toBe(false);
  });
});
