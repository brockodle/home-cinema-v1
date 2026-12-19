/** Visual tokens mirrored from desktop-flutter app_theme / section_accent / spacing. */

export const colors = {
  onSurface: '#E8EAEF',
  onSurfaceVariant: '#8B92A8',
  surface: '#0A0C10',
  surface2: '#141820',
  surface3: '#1C2230',
  border: '#2A3140',
  neutralPrimary: '#C8CDD8',
  transparent: 'transparent',
} as const;

export type LibrarySection =
  | 'home'
  | 'movies'
  | 'tv'
  | 'musicVideo'
  | 'music'
  | 'photos';

export const SECTION_ORDER: LibrarySection[] = [
  'home',
  'movies',
  'tv',
  'musicVideo',
  'music',
  'photos',
];

export const SECTION_LABELS: Record<LibrarySection, string> = {
  home: 'Home',
  movies: 'Movies',
  tv: 'TV',
  musicVideo: 'Videos',
  music: 'Music',
  photos: 'Photos',
};

export const SECTION_ACCENTS: Record<LibrarySection, string> = {
  home: '#E8A849',
  movies: '#7C6BF0',
  tv: '#2EBFA5',
  musicVideo: '#E86B8A',
  music: '#5CB85C',
  photos: '#F0A050',
};

export function sectionFromTabIndex(index: number): LibrarySection {
  return SECTION_ORDER[index] ?? 'home';
}

export const spacing = {
  pageH: 22,
  chromeH: 18,
  pageV: 12,
  sectionGap: 14,
  pageBottom: 32,
  panelInset: 28,
  gridOuter: 22,
  detailHeroH: 20,
  detailSectionV: 14,
} as const;

export const radii = {
  card: 16,
  button: 12,
  chip: 8,
} as const;
