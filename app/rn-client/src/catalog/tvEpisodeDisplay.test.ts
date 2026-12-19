import { describe, expect, it } from 'vitest';
import {
  episodeOverviewSnippet,
  tvEpisodePrimaryTitleForMap,
} from './tvEpisodeDisplay';
import {
  seasonHeading,
  tvEpisodeNumberFromItem,
  tvSeasonSortKeyFromItem,
} from './tvSeasonEpisode';
import { cascadeStaggerMs } from '../navigation/tvSeasonMotion';

describe('tvEpisodePrimaryTitleForMap', () => {
  it('prefers episodeTitle over series title', () => {
    expect(
      tvEpisodePrimaryTitleForMap({
        title: 'Star Trek The Next Generation',
        tvShowTitle: 'Star Trek The Next Generation',
        episodeTitle: 'Encounter at Farpoint',
        episodeNumber: 1,
      })
    ).toBe('Encounter at Farpoint');
  });

  it('falls back to Episode N when title is the show', () => {
    expect(
      tvEpisodePrimaryTitleForMap({
        title: 'Star Trek The Next Generation',
        tvShowTitle: 'Star Trek The Next Generation',
        episodeNumber: 3,
      })
    ).toBe('Episode 3');
  });

  it('rejects filename junk episodeTitle', () => {
    expect(
      tvEpisodePrimaryTitleForMap({
        episodeTitle: 'S01E02',
        title: 'Show',
        tvShowTitle: 'Show',
        episodeNumber: 2,
      })
    ).toBe('Episode 2');
  });
});

describe('tv season/episode keys', () => {
  it('reads season/episode from path when metadata disagrees', () => {
    const item = {
      path: 'TV Shows/Foo/Season 2/Foo - S02E05.mkv',
      seasonNumber: 1,
      episodeNumber: 1,
    };
    expect(tvSeasonSortKeyFromItem(item)).toBe(2);
    expect(tvEpisodeNumberFromItem(item)).toBe(5);
    expect(seasonHeading(0)).toBe('Specials & extras');
  });
});

describe('episodeOverviewSnippet', () => {
  it('requires minimum length', () => {
    expect(episodeOverviewSnippet({ episodeOverview: 'short' })).toBeNull();
    expect(
      episodeOverviewSnippet({
        episodeOverview: 'A long enough overview for the hub tile snippet.',
      })
    ).toContain('long enough');
  });
});

describe('cascadeStaggerMs', () => {
  it('clamps per-tile stagger', () => {
    expect(cascadeStaggerMs(1)).toBeGreaterThan(0);
    expect(cascadeStaggerMs(100)).toBeLessThanOrEqual(40);
  });
});
