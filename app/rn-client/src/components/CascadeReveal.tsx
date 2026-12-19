import React, { type ReactNode } from 'react';
import { View, type StyleProp, type ViewStyle } from 'react-native';

type Props = {
  children: ReactNode;
  style?: StyleProp<ViewStyle>;
  /** Ignored — cascade animation stripped for interaction-first performance. */
  itemCount?: number;
  generation?: string | number;
};

/**
 * Passthrough host (was staggered opacity cascade). Kept as a stable import
 * surface so browse grids / home do not need a wide rename; no timers/Animated.
 */
export function CascadeReveal({ children, style }: Props) {
  return <View style={style}>{children}</View>;
}
