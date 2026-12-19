import React, { useEffect, useRef } from 'react';
import {
  Animated,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { useRouter } from 'expo-router';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { LibraryMotion } from '../navigation/libraryMotion';
import {
  SECTION_ACCENTS,
  SECTION_LABELS,
  SECTION_ORDER,
  colors,
  type LibrarySection,
} from '../theme/tokens';
import { InteractionPauseController } from '../catalog/interactionPauseController';
import { LibraryUserPriorityGate } from '../catalog/libraryUserPriorityGate';
import { useNativeDriver } from '../navigation/useNativeDriver';

const DRAWER_W = 280;

type Props = {
  open: boolean;
  active: LibrarySection;
  onClose: () => void;
  onSelect: (section: LibrarySection) => void;
};

export function LibraryOverlayDrawer({
  open,
  active,
  onClose,
  onSelect,
}: Props) {
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const x = useRef(new Animated.Value(-DRAWER_W)).current;
  const scrim = useRef(new Animated.Value(0)).current;

  useEffect(() => {
    Animated.parallel([
      Animated.timing(x, {
        toValue: open ? 0 : -DRAWER_W,
        duration: open ? LibraryMotion.forwardMs : LibraryMotion.reverseMs,
        useNativeDriver,
      }),
      Animated.timing(scrim, {
        toValue: open ? 1 : 0,
        duration: open ? LibraryMotion.forwardMs : LibraryMotion.reverseMs,
        useNativeDriver,
      }),
    ]).start();
  }, [open, x, scrim]);

  return (
    <View
      style={[
        StyleSheet.absoluteFill,
        { pointerEvents: open ? 'auto' : 'none' },
      ]}
    >
      <Animated.View
        style={[
          styles.scrim,
          {
            opacity: scrim.interpolate({
              inputRange: [0, 1],
              outputRange: [0, 0.45],
            }),
          },
        ]}
      >
        <Pressable style={StyleSheet.absoluteFill} onPress={onClose} />
      </Animated.View>
      <Animated.View
        style={[
          styles.panel,
          {
            paddingTop: insets.top + 12,
            paddingBottom: insets.bottom + 12,
            transform: [{ translateX: x }],
          },
        ]}
      >
        <Text style={styles.brand}>Home Cinema</Text>
        <ScrollView>
          {SECTION_ORDER.map((section) => {
            const isActive = section === active;
            const accent = SECTION_ACCENTS[section];
            return (
              <Pressable
                key={section}
                onPress={() => {
                  LibraryUserPriorityGate.bumpInteraction();
                  InteractionPauseController.pauseUntilSettled(
                    'drawer',
                    LibraryMotion.drawerSettleMs
                  );
                  onSelect(section);
                }}
                style={StyleSheet.flatten([
                  styles.row,
                  isActive && {
                    backgroundColor: accent + '24',
                    borderLeftColor: accent,
                    borderLeftWidth: 4,
                  },
                ])}
              >
                <Text
                  style={StyleSheet.flatten([
                    styles.rowLabel,
                    isActive && { color: accent },
                  ])}
                >
                  {SECTION_LABELS[section]}
                </Text>
              </Pressable>
            );
          })}
          <View style={styles.divider} />
          <Pressable
            style={styles.row}
            onPress={() => {
              onClose();
              router.push('/cast' as never);
            }}
          >
            <Text style={styles.rowLabel}>Cast</Text>
          </Pressable>
          <Pressable
            style={styles.row}
            onPress={() => {
              onClose();
              router.push('/settings' as never);
            }}
          >
            <Text style={styles.rowLabel}>Server & account</Text>
          </Pressable>
        </ScrollView>
      </Animated.View>
    </View>
  );
}

const styles = StyleSheet.create({
  scrim: {
    ...StyleSheet.absoluteFill,
    backgroundColor: '#000',
  },
  panel: {
    position: 'absolute',
    left: 0,
    top: 0,
    bottom: 0,
    width: DRAWER_W,
    backgroundColor: colors.surface2,
    borderRightWidth: 1,
    borderRightColor: colors.border,
    paddingHorizontal: 8,
  },
  brand: {
    color: colors.onSurface,
    fontFamily: 'Oxanium_700Bold',
    fontSize: 22,
    paddingHorizontal: 16,
    paddingBottom: 20,
  },
  row: {
    minHeight: 48,
    paddingHorizontal: 16,
    justifyContent: 'center',
    borderLeftWidth: 4,
    borderLeftColor: 'transparent',
    marginVertical: 2,
  },
  rowLabel: {
    color: colors.onSurface,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
  divider: {
    height: StyleSheet.hairlineWidth,
    backgroundColor: colors.border,
    marginVertical: 12,
    marginHorizontal: 16,
  },
});
