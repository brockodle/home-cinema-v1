import React from 'react';
import { ActivityIndicator, StyleSheet, View } from 'react-native';
import { colors } from '../../theme/tokens';

type Props = {
  accent?: string;
  size?: 'small' | 'large';
};

export function HomeCinemaLoader({
  accent = colors.neutralPrimary,
  size = 'small',
}: Props) {
  return (
    <View style={styles.wrap}>
      <ActivityIndicator color={accent} size={size} />
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { padding: 16, alignItems: 'center', justifyContent: 'center' },
});
