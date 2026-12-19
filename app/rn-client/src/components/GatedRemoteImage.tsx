import React, { useEffect, useState } from 'react';
import { StyleSheet, View, type StyleProp, type ViewStyle } from 'react-native';
import { Image, type ImageContentFit } from 'expo-image';
import { PosterLoadGate } from '../catalog/posterLoadGate';
import { colors } from '../theme/tokens';

type Props = {
  uri: string | null | undefined;
  style?: StyleProp<ViewStyle>;
  contentFit?: ImageContentFit;
  /** Bump to cancel stale loads (season switch). */
  generation?: number;
};

/**
 * expo-image wrapper that acquires a PosterLoadGate slot before mounting.
 * Prevents season grids from opening dozens of poster GETs at once.
 */
export function GatedRemoteImage({
  uri,
  style,
  contentFit = 'cover',
  generation = 0,
}: Props) {
  const [allowedUri, setAllowedUri] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    let release: (() => void) | null = null;
    setAllowedUri(null);
    if (!uri) return;

    void (async () => {
      release = await PosterLoadGate.acquire();
      if (cancelled) {
        release();
        return;
      }
      setAllowedUri(uri);
    })();

    return () => {
      cancelled = true;
      release?.();
      release = null;
    };
  }, [uri, generation]);

  if (!allowedUri) {
    return <View style={[styles.placeholder, style]} />;
  }

  return (
    <Image
      source={{ uri: allowedUri }}
      style={style as never}
      contentFit={contentFit}
    />
  );
}

const styles = StyleSheet.create({
  placeholder: { backgroundColor: colors.surface3 },
});
