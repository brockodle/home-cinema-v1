import React, {
  createContext,
  useContext,
  useMemo,
  useState,
  type ReactNode,
} from 'react';
import {
  colors,
  SECTION_ACCENTS,
  type LibrarySection,
  sectionFromTabIndex,
} from './tokens';

type ThemeCtx = {
  section: LibrarySection;
  accent: string;
  colors: typeof colors;
  setTabIndex: (index: number) => void;
};

const Ctx = createContext<ThemeCtx | null>(null);

export function ThemeProvider({ children }: { children: ReactNode }) {
  const [tabIndex, setTabIndex] = useState(0);
  const value = useMemo(() => {
    const section = sectionFromTabIndex(tabIndex);
    return {
      section,
      accent: SECTION_ACCENTS[section],
      colors,
      setTabIndex,
    };
  }, [tabIndex]);
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

export function useLibraryTheme(): ThemeCtx {
  const v = useContext(Ctx);
  if (!v) throw new Error('useLibraryTheme outside ThemeProvider');
  return v;
}
