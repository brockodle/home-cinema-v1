import { describe, expect, it } from 'vitest';
import { theaterDetailFieldsFromMeta } from './theaterDetailFields';

describe('theaterDetailFieldsFromMeta', () => {
  it('prefers episode title and plot for TV', () => {
    const f = theaterDetailFieldsFromMeta(
      {
        title: 'Star Trek: The Next Generation',
        tvShowTitle: 'Star Trek: The Next Generation',
        episodeTitle: 'The Hunted',
        overview: 'Series synopsis about Picard.',
        episodeOverview:
          'Stardate: 43489.2 A potentially new member of the Federation.',
        season: 3,
        episode: 11,
        relPath: 'Star Trek The Next Generation/Season 3/S03E11.mkv',
      },
      'Star Trek The Next Generation/Season 3/S03E11.mkv'
    );
    expect(f.isTv).toBe(true);
    expect(f.title).toBe('The Hunted');
    expect(f.showEyebrow).toBe('Star Trek: The Next Generation');
    expect(f.seasonEpisodeLine).toBe('Season 3, Episode 11');
    expect(f.overview).toMatch(/Stardate/);
    expect(f.seriesOverview).toMatch(/Picard/);
  });

  it('infers S/E from path when meta uses season/episode aliases', () => {
    const f = theaterDetailFieldsFromMeta(
      {
        episodeTitle: 'Darmok',
        tvShowTitle: 'Star Trek: The Next Generation',
        episodeOverview: 'Picard must communicate with an alien captain.',
      },
      'Star Trek The Next Generation/Season 5/S05E02.mkv'
    );
    expect(f.seasonEpisodeLine).toBe('Season 5, Episode 2');
    expect(f.title).toBe('Darmok');
  });
});
