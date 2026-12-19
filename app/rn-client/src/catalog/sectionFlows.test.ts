import { describe, expect, it } from 'vitest';
import {
  musicArtistGroupingKey,
  musicArtistKeyFromItem,
  parseStandardMusicLayout,
} from './musicLibraryPath';
import { musicLetterMatchesName } from './musicAlphabetFilter';
import {
  catalogItemMatchesCategory,
  isImvdbMusicVideoRow,
} from './lazyCatalogByCategory';

describe('musicLibraryPath', () => {
  it('parses Music/Artist/Album/track layout', () => {
    const layout = parseStandardMusicLayout(
      'Music/Radiohead/OK Computer/01 Airbag.flac'
    );
    expect(layout.pathArtist).toBe('Radiohead');
    expect(layout.pathAlbum).toBe('OK Computer');
    expect(musicArtistKeyFromItem({ path: 'Music/Radiohead feat Guest/OK Computer/01.flac' })).toBe(
      'Radiohead'
    );
    expect(musicArtistGroupingKey('Artist ft. Other')).toBe('Artist');
  });
});

describe('musicAlphabetFilter', () => {
  it('matches letter buckets', () => {
    expect(musicLetterMatchesName('Radiohead', null)).toBe(true);
    expect(musicLetterMatchesName('Radiohead', 'R')).toBe(true);
    expect(musicLetterMatchesName('Radiohead', 'A')).toBe(false);
    expect(musicLetterMatchesName('123', '#')).toBe(true);
  });
});

describe('lazyCatalogByCategory', () => {
  it('separates music vs music_video rows', () => {
    expect(catalogItemMatchesCategory({ category: 'music' }, 'music')).toBe(true);
    expect(
      catalogItemMatchesCategory({ category: 'music_video' }, 'music')
    ).toBe(false);
    expect(
      catalogItemMatchesCategory({ category: 'music_video' }, 'music_video')
    ).toBe(true);
    expect(isImvdbMusicVideoRow({ source: 'imvdb' })).toBe(true);
    expect(
      catalogItemMatchesCategory(
        { category: 'movie', source: 'imvdb' },
        'music_video'
      )
    ).toBe(true);
  });
});
