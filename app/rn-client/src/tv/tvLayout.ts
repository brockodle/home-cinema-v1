/**
 * Android TV / 10-foot focus helpers.
 * Use larger hit targets and focus rings when `isTvLayout` is true.
 */
import { Platform, useWindowDimensions } from 'react-native';

function platformIsTv(): boolean {
  const p = Platform as Platform & { isTV?: boolean };
  return Boolean(p.isTV);
}

export function useIsTvLayout(): boolean {
  const { width, height } = useWindowDimensions();
  const longest = Math.max(width, height);
  if (platformIsTv()) return true;
  return longest >= 960 && width > height;
}

export const tvFocusRing = {
  borderWidth: 3,
  borderColor: '#C8CDD8',
  borderRadius: 16,
} as const;

export const tvTypeScale = {
  title: 28,
  body: 18,
  meta: 14,
} as const;
