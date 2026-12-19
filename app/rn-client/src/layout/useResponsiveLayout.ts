import { useWindowDimensions } from 'react-native';
import { layoutTierForWidth, type LayoutTier } from './breakpoints';

/** Current viewport layout tier — re-renders on window resize. */
export function useResponsiveLayout(): LayoutTier {
  const { width } = useWindowDimensions();
  return layoutTierForWidth(width);
}
