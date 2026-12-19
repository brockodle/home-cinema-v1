import React, { useEffect, useMemo, useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { Slot, usePathname } from 'expo-router';
import { AppChrome } from './AppChrome';
import { FadeShell, ShellBackground } from '../ui/loading/FadeShell';
import {
  SECTION_ACCENTS,
  SECTION_LABELS,
  SECTION_ORDER,
  type LibrarySection,
} from '../theme/tokens';
import { useLibraryTheme } from '../theme/ThemeProvider';
import { useLibraryNav } from './LibraryNavProvider';

const PATH_TO_SECTION: Record<string, LibrarySection> = {
  home: 'home',
  movies: 'movies',
  tv: 'tv',
  videos: 'musicVideo',
  music: 'music',
  photos: 'photos',
};

function sectionFromPath(pathname: string): LibrarySection {
  const seg = pathname.split('/').filter(Boolean)[0] ?? 'home';
  return PATH_TO_SECTION[seg] ?? 'home';
}

/** Flutter-style library chrome: AppBar + overlay drawer + faded section body. */
export function LibraryShell({ children }: { children?: React.ReactNode }) {
  const pathname = usePathname() || '/home';
  const active = sectionFromPath(pathname);
  const { setTabIndex } = useLibraryTheme();
  const { activeSection } = useLibraryNav();
  const sectionAccent = SECTION_ACCENTS[active];
  const title = SECTION_LABELS[active];

  useEffect(() => {
    const idx = SECTION_ORDER.indexOf(active);
    setTabIndex(idx >= 0 ? idx : 0);
  }, [active, setTabIndex]);

  const body = useMemo(
    () => (
      <FadeShell fadeKey={activeSection}>
        {children ?? <Slot />}
      </FadeShell>
    ),
    [activeSection, children]
  );

  return (
    <ShellBackground>
      <AppChrome title={title} accent={sectionAccent} />
      <View style={styles.body}>{body}</View>
    </ShellBackground>
  );
}

const styles = StyleSheet.create({
  body: { flex: 1, paddingBottom: 56 },
});
