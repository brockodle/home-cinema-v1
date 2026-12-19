import React, { useState } from 'react';
import { Pressable, StyleSheet, Switch, Text, TextInput, View } from 'react-native';
import { useRouter } from 'expo-router';
import { useAuth } from '../src/auth/AuthContext';
import {
  getStoredApiBaseUrl,
  setStoredApiBaseUrl,
} from '../src/auth/authSession';
import { resetHomeCinemaClient } from '../src/api/homeCinemaClient';
import {
  DEFAULT_LAN,
  DEFAULT_PUBLIC,
  readHomeCinemaRuntimeConfig,
} from '../src/config/runtimeConfig';
import { loadDataSaver, setDataSaver } from '../src/playback/dataSaver';
import { colors, spacing } from '../src/theme/tokens';

export default function ServerSettingsScreen() {
  const { logout, user, isAuthenticated } = useAuth();
  const router = useRouter();
  const [baseUrl, setBaseUrl] = useState(readHomeCinemaRuntimeConfig().baseUrl);
  const [dataSaver, setDataSaverUi] = useState(false);
  const [saved, setSaved] = useState(false);

  React.useEffect(() => {
    void (async () => {
      const stored = await getStoredApiBaseUrl();
      if (stored) setBaseUrl(stored);
      setDataSaverUi(await loadDataSaver());
    })();
  }, []);

  const onSave = async () => {
    const trimmed = baseUrl.trim().replace(/\/+$/, '');
    await setStoredApiBaseUrl(trimmed);
    await setDataSaver(dataSaver);
    resetHomeCinemaClient(trimmed);
    setSaved(true);
    await logout();
    router.replace('/login' as never);
  };

  return (
    <View style={styles.page}>
      <Text style={styles.hint}>
        {isAuthenticated && user
          ? `Signed in as ${user.email}`
          : 'Not signed in'}
      </Text>
      <Text style={styles.label}>Home Cinema server URL</Text>
      <TextInput
        style={styles.input}
        value={baseUrl}
        onChangeText={setBaseUrl}
        autoCapitalize="none"
        autoCorrect={false}
        placeholder={DEFAULT_PUBLIC}
        placeholderTextColor={colors.onSurfaceVariant}
      />
      <View style={styles.row}>
        <Pressable style={styles.chip} onPress={() => setBaseUrl(DEFAULT_PUBLIC)}>
          <Text style={styles.chipText}>Public tunnel</Text>
        </Pressable>
        <Pressable style={styles.chip} onPress={() => setBaseUrl(DEFAULT_LAN)}>
          <Text style={styles.chipText}>LAN</Text>
        </Pressable>
      </View>

      <View style={styles.switchRow}>
        <View style={{ flex: 1 }}>
          <Text style={styles.label}>Data saver</Text>
          <Text style={styles.hint}>
            Cap remote remux at 480p (720p when off and not on LAN)
          </Text>
        </View>
        <Switch
          value={dataSaver}
          onValueChange={(v) => {
            setDataSaverUi(v);
            void setDataSaver(v);
          }}
        />
      </View>

      <Pressable style={styles.btn} onPress={() => void onSave()}>
        <Text style={styles.btnText}>
          {saved ? 'Saved — sign in again' : 'Save & re-login'}
        </Text>
      </Pressable>
      {isAuthenticated ? (
        <Pressable
          style={styles.logout}
          onPress={() => {
            void logout().then(() => router.replace('/login' as never));
          }}
        >
          <Text style={styles.logoutText}>Sign out</Text>
        </Pressable>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  page: {
    flex: 1,
    padding: spacing.pageH,
    backgroundColor: colors.surface,
    gap: 8,
  },
  hint: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    marginBottom: 8,
    fontSize: 13,
  },
  label: {
    color: colors.onSurfaceVariant,
    marginTop: 12,
    fontFamily: 'Exo2_600SemiBold',
  },
  input: {
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: 12,
    padding: 12,
    color: colors.onSurface,
    backgroundColor: colors.surface2,
  },
  row: { flexDirection: 'row', gap: 8, marginTop: 8, flexWrap: 'wrap' },
  switchRow: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 12,
    marginTop: 8,
  },
  chip: {
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: 8,
    backgroundColor: colors.surface2,
    borderWidth: 1,
    borderColor: colors.border,
  },
  chipText: { color: colors.onSurface, fontFamily: 'Exo2_600SemiBold', fontSize: 12 },
  btn: {
    marginTop: 24,
    padding: 14,
    borderRadius: 12,
    alignItems: 'center',
    backgroundColor: colors.neutralPrimary,
  },
  btnText: { color: colors.surface, fontFamily: 'Exo2_600SemiBold' },
  logout: { marginTop: 16, alignItems: 'center', padding: 12 },
  logoutText: { color: '#e86b8a', fontFamily: 'Exo2_600SemiBold' },
});
