import React, {
  createContext,
  useCallback,
  useContext,
  useMemo,
  useState,
} from 'react';
import { usePathname, useRouter } from 'expo-router';
import { LibraryOverlayDrawer } from './LibraryOverlayDrawer';
import { InteractionPauseController } from '../catalog/interactionPauseController';
import { LibraryUiScheduler } from '../catalog/libraryUiScheduler';
import { LibraryUserPriorityGate } from '../catalog/libraryUserPriorityGate';
import { LibraryMotion } from '../navigation/libraryMotion';
import {
  SECTION_ORDER,
  type LibrarySection,
} from '../theme/tokens';
import { useLibraryTheme } from '../theme/ThemeProvider';

const PATH_TO_SECTION: Record<string, LibrarySection> = {
  home: 'home',
  movies: 'movies',
  tv: 'tv',
  videos: 'musicVideo',
  music: 'music',
  photos: 'photos',
};

const SECTION_TO_HREF: Record<LibrarySection, string> = {
  home: '/home',
  movies: '/movies',
  tv: '/tv',
  musicVideo: '/videos',
  music: '/music',
  photos: '/photos',
};

function sectionFromPath(pathname: string): LibrarySection {
  const seg = pathname.split('/').filter(Boolean)[0] ?? 'home';
  return PATH_TO_SECTION[seg] ?? 'home';
}

type Ctx = {
  openDrawer: () => void;
  closeDrawer: () => void;
  activeSection: LibrarySection;
};

const LibraryNavContext = createContext<Ctx | null>(null);

export function useLibraryNav(): Ctx {
  const v = useContext(LibraryNavContext);
  if (!v) {
    throw new Error('useLibraryNav requires LibraryNavProvider');
  }
  return v;
}

/** Shared overlay drawer for library shell + item / TV / player chrome. */
export function LibraryNavProvider({
  children,
}: {
  children: React.ReactNode;
}) {
  const router = useRouter();
  const pathname = usePathname() || '/home';
  const active = sectionFromPath(pathname);
  const { setTabIndex } = useLibraryTheme();
  const [drawerOpen, setDrawerOpen] = useState(false);

  const openDrawer = useCallback(() => {
    LibraryUserPriorityGate.bumpInteraction();
    InteractionPauseController.pause('drawer');
    setDrawerOpen(true);
  }, []);

  const closeDrawer = useCallback(() => {
    setDrawerOpen(false);
    LibraryUiScheduler.afterDrawerSettled(() => {
      InteractionPauseController.resume();
    }, false);
  }, []);

  const onSelect = useCallback(
    (section: LibrarySection) => {
      const idx = SECTION_ORDER.indexOf(section);
      setTabIndex(idx >= 0 ? idx : 0);
      setDrawerOpen(false);
      LibraryUiScheduler.afterDrawerSettled(() => {
        InteractionPauseController.pauseUntilSettled(
          'tab',
          LibraryMotion.tabBufferMs
        );
        router.replace(SECTION_TO_HREF[section] as never);
        InteractionPauseController.resume();
      }, false);
    },
    [router, setTabIndex]
  );

  const value = useMemo(
    () => ({ openDrawer, closeDrawer, activeSection: active }),
    [openDrawer, closeDrawer, active]
  );

  return (
    <LibraryNavContext.Provider value={value}>
      {children}
      <LibraryOverlayDrawer
        open={drawerOpen}
        active={active}
        onClose={closeDrawer}
        onSelect={onSelect}
      />
    </LibraryNavContext.Provider>
  );
}
