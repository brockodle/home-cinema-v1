import React from 'react';
import {
  ActivityIndicator,
  StyleSheet,
  View,
  type StyleProp,
  type ViewStyle,
} from 'react-native';
import { colors } from '../../theme/tokens';

type Props = {
  masked: boolean;
  children: React.ReactNode;
  style?: StyleProp<ViewStyle>;
  accent?: string;
};

/** Dim + small loader over existing content (Flutter MaskedContentHost). */
export function MaskedContentHost({
  masked,
  children,
  style,
  accent = colors.neutralPrimary,
}: Props) {
  return (
    <View style={[styles.host, style]}>
      {children}
      {masked ? (
        <View style={[styles.mask, { pointerEvents: 'none' }]}>
          <ActivityIndicator color={accent} size="small" />
        </View>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  host: { flex: 1 },
  mask: {
    ...StyleSheet.absoluteFill,
    backgroundColor: 'rgba(10,12,18,0.72)',
    alignItems: 'center',
    justifyContent: 'center',
  },
});
