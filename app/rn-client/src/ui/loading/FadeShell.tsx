import React, { useEffect, useRef } from 'react';
import {
  Animated,
  Platform,
  StyleSheet,
  View,
  type ViewStyle,
} from 'react-native';
import { LibraryMotion } from '../../navigation/libraryMotion';
import { useNativeDriver } from '../../navigation/useNativeDriver';
import { colors } from '../../theme/tokens';

type Props = {
  children: React.ReactNode;
  /** Bump to replay fade-in (e.g. section index). */
  fadeKey: string | number;
  style?: ViewStyle;
};

/** Opacity fade when [fadeKey] changes — Flutter LibraryTabFadeShell. */
export function FadeShell({ children, fadeKey, style }: Props) {
  const opacity = useRef(new Animated.Value(1)).current;
  /** Web: skip fade so LCP (Continue watching) is not delayed ~220ms after mount. */
  const skipFade = Platform.OS === 'web';

  useEffect(() => {
    if (skipFade) {
      opacity.setValue(1);
      return;
    }
    opacity.setValue(0);
    Animated.timing(opacity, {
      toValue: 1,
      duration: LibraryMotion.forwardMs,
      useNativeDriver,
    }).start();
  }, [fadeKey, opacity, skipFade]);

  return (
    <Animated.View style={[styles.fill, style, { opacity }]}>
      {children}
    </Animated.View>
  );
}

export function ShellBackground({ children }: { children: React.ReactNode }) {
  return <View style={styles.bg}>{children}</View>;
}

const styles = StyleSheet.create({
  fill: { flex: 1 },
  bg: { flex: 1, backgroundColor: '#0A0C12' },
});
