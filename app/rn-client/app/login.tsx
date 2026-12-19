import React, { useState } from 'react';
import {
  ActivityIndicator,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  View,
} from 'react-native';
import { useRouter } from 'expo-router';
import { useAuth } from '../src/auth/AuthContext';
import {
  getStoredApiBaseUrl,
  setStoredApiBaseUrl,
} from '../src/auth/authSession';
import {
  ensureHomeCinemaClientBase,
  HomeCinemaHttpError,
  resetHomeCinemaClient,
} from '../src/api/homeCinemaClient';
import {
  DEFAULT_LAN,
  DEFAULT_PUBLIC,
  readHomeCinemaRuntimeConfig,
} from '../src/config/runtimeConfig';
import { colors, spacing } from '../src/theme/tokens';

export default function LoginScreen() {
  const { login } = useAuth();
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [baseUrl, setBaseUrl] = useState(readHomeCinemaRuntimeConfig().baseUrl);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  React.useEffect(() => {
    void (async () => {
      const stored = await getStoredApiBaseUrl();
      if (stored) setBaseUrl(stored);
    })();
  }, []);

  const submit = async () => {
    setError(null);
    setBusy(true);
    try {
      await setStoredApiBaseUrl(baseUrl);
      resetHomeCinemaClient(baseUrl.trim().replace(/\/+$/, ''));
      await ensureHomeCinemaClientBase();
      await login(email.trim(), password);
      router.replace('/(library)/home' as never);
    } catch (e) {
      if (e instanceof HomeCinemaHttpError) {
        setError(e.body.slice(0, 180) || e.message);
      } else {
        setError(e instanceof Error ? e.message : String(e));
      }
    } finally {
      setBusy(false);
    }
  };

  return (
    <View style={styles.page}>
      <Text style={styles.brand}>Home Cinema</Text>
      <Text style={styles.sub}>
        Sign in with your Home Cinema account
      </Text>

      <Text style={styles.label}>Server URL</Text>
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
        <Pressable
          style={styles.chip}
          onPress={() => setBaseUrl(DEFAULT_PUBLIC)}
        >
          <Text style={styles.chipText}>Public</Text>
        </Pressable>
        <Pressable style={styles.chip} onPress={() => setBaseUrl(DEFAULT_LAN)}>
          <Text style={styles.chipText}>LAN</Text>
        </Pressable>
      </View>

      <Text style={styles.label}>Email</Text>
      <TextInput
        style={styles.input}
        value={email}
        onChangeText={setEmail}
        autoCapitalize="none"
        keyboardType="email-address"
        autoComplete="email"
        placeholder="you@example.com"
        placeholderTextColor={colors.onSurfaceVariant}
      />
      <Text style={styles.label}>Password</Text>
      <TextInput
        style={styles.input}
        value={password}
        onChangeText={setPassword}
        secureTextEntry
        autoComplete="password"
        placeholder="••••••••••"
        placeholderTextColor={colors.onSurfaceVariant}
      />

      {error ? <Text style={styles.error}>{error}</Text> : null}

      <Pressable
        style={[styles.btn, busy && styles.btnDisabled]}
        disabled={busy}
        onPress={() => void submit()}
      >
        {busy ? (
          <ActivityIndicator color={colors.surface} />
        ) : (
          <Text style={styles.btnText}>Sign in</Text>
        )}
      </Pressable>
    </View>
  );
}

const styles = StyleSheet.create({
  page: {
    flex: 1,
    padding: spacing.pageH,
    justifyContent: 'center',
    backgroundColor: colors.surface,
    gap: 6,
  },
  brand: {
    color: colors.onSurface,
    fontSize: 32,
    fontFamily: 'Oxanium_700Bold',
    marginBottom: 4,
  },
  sub: {
    color: colors.onSurfaceVariant,
    fontFamily: 'Exo2_400Regular',
    marginBottom: 20,
  },
  label: {
    color: colors.onSurfaceVariant,
    marginTop: 10,
    fontFamily: 'Exo2_600SemiBold',
  },
  input: {
    borderWidth: 1,
    borderColor: colors.border,
    borderRadius: 12,
    padding: 12,
    color: colors.onSurface,
    backgroundColor: colors.surface2,
    fontFamily: 'Exo2_400Regular',
  },
  row: { flexDirection: 'row', gap: 8, marginTop: 8 },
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
  btnDisabled: { opacity: 0.7 },
  btnText: { color: colors.surface, fontFamily: 'Exo2_600SemiBold' },
  error: {
    marginTop: 12,
    color: '#e86b8a',
    fontFamily: 'Exo2_400Regular',
    fontSize: 13,
  },
});
