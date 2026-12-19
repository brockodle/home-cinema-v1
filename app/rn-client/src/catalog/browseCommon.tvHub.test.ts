import { describe, expect, it } from 'vitest';
import { libraryBrowseSearchKey, pickTvBrowseHub } from './browseCommon';

describe('libraryBrowseSearchKey', () => {
  it('treats colon TMDB titles as equal to folder hubs', () => {
    expect(libraryBrowseSearchKey('Star Trek: The Next Generation')).toBe(
      libraryBrowseSearchKey('Star Trek The Next Generation')
    );
  });

  it('collapses punctuation and case', () => {
    expect(libraryBrowseSearchKey("Marvel's Agents of S.H.I.E.L.D.")).toBe(
      'marvel s agents of s h i e l d'
    );
  });
});

describe('pickTvBrowseHub', () => {
  const hubs = [
    { title: 'Star Trek The Next Generation' },
    { title: 'Star Trek Voyager' },
  ];

  it('matches TMDB title with colon to folder hub', () => {
    const hit = pickTvBrowseHub(hubs, 'Star Trek: The Next Generation');
    expect(hit?.title).toBe('Star Trek The Next Generation');
  });

  it('prefers first matching candidate', () => {
    const hit = pickTvBrowseHub(
      hubs,
      'Star Trek Voyager',
      'Star Trek: The Next Generation'
    );
    expect(hit?.title).toBe('Star Trek Voyager');
  });
});
