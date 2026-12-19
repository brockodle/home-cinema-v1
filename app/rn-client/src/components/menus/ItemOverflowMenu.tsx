import React, { useState } from 'react';
import {
  Modal,
  Pressable,
  StyleSheet,
  Text,
  View,
  type StyleProp,
  type ViewStyle,
} from 'react-native';
import { colors } from '../../theme/tokens';

export type OverflowAction = {
  id: string;
  label: string;
  destructive?: boolean;
  onPress: () => void;
};

type Props = {
  actions: OverflowAction[];
  accent?: string;
  accessibilityLabel?: string;
  /** Custom trigger content; defaults to "⋯". */
  children?: React.ReactNode;
  triggerStyle?: StyleProp<ViewStyle>;
};

/** Web/touch-friendly overflow menu (Flutter secondary-tap parity). */
export function ItemOverflowMenu({
  actions,
  accent = colors.neutralPrimary,
  accessibilityLabel = 'More actions',
  children,
  triggerStyle,
}: Props) {
  const [open, setOpen] = useState(false);
  if (!actions.length) return null;

  return (
    <>
      <Pressable
        accessibilityLabel={accessibilityLabel}
        hitSlop={8}
        onPress={() => setOpen(true)}
        style={[styles.trigger, triggerStyle]}
      >
        {children ?? <Text style={styles.dots}>⋯</Text>}
      </Pressable>
      <Modal
        visible={open}
        transparent
        animationType="fade"
        onRequestClose={() => setOpen(false)}
      >
        <Pressable style={styles.scrim} onPress={() => setOpen(false)}>
          <View style={styles.sheet}>
            {actions.map((a) => (
              <Pressable
                key={a.id}
                style={styles.row}
                onPress={() => {
                  setOpen(false);
                  a.onPress();
                }}
              >
                <Text
                  style={[
                    styles.rowText,
                    a.destructive && { color: '#E86B8A' },
                    !a.destructive && { color: accent },
                  ]}
                >
                  {a.label}
                </Text>
              </Pressable>
            ))}
            <Pressable style={styles.row} onPress={() => setOpen(false)}>
              <Text style={styles.cancel}>Cancel</Text>
            </Pressable>
          </View>
        </Pressable>
      </Modal>
    </>
  );
}

const styles = StyleSheet.create({
  trigger: {
    minWidth: 40,
    minHeight: 40,
    alignItems: 'center',
    justifyContent: 'center',
  },
  dots: {
    color: colors.onSurface,
    fontSize: 22,
    fontWeight: '700',
    lineHeight: 24,
  },
  scrim: {
    flex: 1,
    backgroundColor: 'rgba(0,0,0,0.55)',
    justifyContent: 'flex-end',
  },
  sheet: {
    backgroundColor: colors.surface2,
    borderTopLeftRadius: 14,
    borderTopRightRadius: 14,
    paddingBottom: 24,
    paddingTop: 8,
  },
  row: {
    minHeight: 48,
    paddingHorizontal: 20,
    justifyContent: 'center',
  },
  rowText: {
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
  cancel: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_600SemiBold',
    fontSize: 15,
  },
});
