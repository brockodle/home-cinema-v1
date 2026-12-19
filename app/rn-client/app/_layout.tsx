import React, { Suspense, useEffect, useState } from 'react';
import {
  ActivityIndicator,
  Platform,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { Stack, useRouter, useSegments } from 'expo-router';
import { StatusBar } from 'expo-status-bar';
import {
  useFonts,
  Oxanium_600SemiBold,
  Oxanium_700Bold,
} from '@expo-google-fonts/oxanium';
import {
  Exo2_400Regular,
  Exo2_600SemiBold,
} from '@expo-google-fonts/exo-2';
import * as Font from 'expo-font';
import * as SplashScreen from 'expo-splash-screen';
import { ThemeProvider } from '../src/theme/ThemeProvider';
import { colors } from '../src/theme/tokens';
import {
  ensureHomeCinemaClientBase,
  getHomeCinemaClient,
} from '../src/api/homeCinemaClient';
import { ApiRequestQueue } from '../src/api/apiRequestQueue';
import { LibraryUserPriorityGate } from '../src/catalog/libraryUserPriorityGate';
import { LibraryUiScheduler } from '../src/catalog/libraryUiScheduler';
import { LibraryNavProvider } from '../src/components/LibraryNavProvider';
import { AuthProvider, useAuth } from '../src/auth/AuthContext';
import { loadAuthToken } from '../src/auth/authSession';

SplashScreen.preventAutoHideAsync().catch(() => undefined);

const PlaybackDockOverlay = React.lazy(() =>
  import('../src/components/PlaybackDockOverlay').then((m) => ({
    default: m.PlaybackDockOverlay,
  }))
);
const MusicAudioHost = React.lazy(() =>
  import('../src/playback/MusicAudioHost').then((m) => ({
    default: m.MusicAudioHost,
  }))
);
const VideoPlayerRestoreHost = React.lazy(() =>
  import('../src/playback/VideoPlayerRestoreHost').then((m) => ({
    default: m.VideoPlayerRestoreHost,
  }))
);

function AuthGate({ children }: { children: React.ReactNode }) {
  const { isAuthenticated, isLoading, token } = useAuth();
  const segments = useSegments();
  const router = useRouter();
  const onLogin = String(segments[0] ?? '') === 'login';

  useEffect(() => {
    if (isLoading) return;
    if (!isAuthenticated && !onLogin) {
      router.replace('/login' as never);
    } else if (isAuthenticated && onLogin) {
      // Prefer replace over back — login is often the only stack entry after boot.
      router.replace('/(library)/home' as never);
    }
  }, [isAuthenticated, isLoading, onLogin, router]);

  // Soft gate: only hard-block when we know there is no session.
  // With a token, show the shell while auth/me may still be resolving.
  if (isLoading && !token && !onLogin) {
    return (
      <View style={styles.boot}>
        <ActivityIndicator color={colors.neutralPrimary} />
        <Text style={styles.bootText}>Home Cinema</Text>
      </View>
    );
  }
  return <>{children}</>;
}

function RootLayoutNav() {
  // Brand / Continue watching heading — load Oxanium first; defer Exo2.
  const [oxaniumLoaded] = useFonts({
    Oxanium_600SemiBold,
    Oxanium_700Bold,
  });
  const [bootError, setBootError] = useState<string | null>(null);
  const [hostsReady, setHostsReady] = useState(Platform.OS !== 'web');

  useEffect(() => {
    if (!oxaniumLoaded) return;
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      void Font.loadAsync({
        Exo2_400Regular,
        Exo2_600SemiBold,
      }).catch(() => undefined);
    });
    return cancel;
  }, [oxaniumLoaded]);

  useEffect(() => {
    LibraryUserPriorityGate.armInitialIdle();
    let cancelled = false;
    let unbindAuto: () => void = () => {};

    // Android Auto is native-only — never pull bridge work onto web boot.
    if (Platform.OS === 'android') {
      void import('../src/playback/androidAutoBridge').then((m) => {
        if (!cancelled) unbindAuto = m.bindAndroidAutoBridge();
      });
    }

    // Health is non-blocking: mount Stack immediately; banner + soft retries.
    void (async () => {
      try {
        await loadAuthToken();
        await ensureHomeCinemaClientBase();
      } catch {
        /* base URL may still resolve later from settings */
      }
      const tryHealth = async (attempt: number): Promise<void> => {
        try {
          await getHomeCinemaClient().health();
          if (!cancelled) setBootError(null);
        } catch (e) {
          if (cancelled) return;
          if (attempt < 2) {
            await new Promise((r) => setTimeout(r, 600 * (attempt + 1)));
            return tryHealth(attempt + 1);
          }
          if (!cancelled) {
            setBootError(e instanceof Error ? e.message : String(e));
          }
        }
      };
      void tryHealth(0);
    })();

    const recover = setInterval(() => {
      if (cancelled) return;
      if (ApiRequestQueue.isPlaybackActive) return;
      if (!LibraryUserPriorityGate.canRunHeavyBackgroundWork) return;
      void getHomeCinemaClient()
        .healthSoft()
        .then((r) => {
          if (!cancelled && r.ok) setBootError(null);
        });
    }, 20_000);

    return () => {
      cancelled = true;
      clearInterval(recover);
      unbindAuto();
    };
  }, []);

  useEffect(() => {
    if (!oxaniumLoaded) return;
    SplashScreen.hideAsync().catch(() => undefined);
  }, [oxaniumLoaded]);

  useEffect(() => {
    if (Platform.OS !== 'web') return;
    const cancel = LibraryUiScheduler.afterPaintThenIdle(() => {
      setHostsReady(true);
    });
    return cancel;
  }, []);

  if (!oxaniumLoaded) {
    return (
      <View style={styles.boot}>
        <ActivityIndicator color={colors.neutralPrimary} />
        <Text style={styles.bootText}>Home Cinema</Text>
      </View>
    );
  }

  return (
    <AuthGate>
      <ThemeProvider>
        <LibraryNavProvider>
          <StatusBar style="light" />
          <Stack
            screenOptions={{
              headerStyle: { backgroundColor: colors.surface },
              headerTintColor: colors.onSurface,
              headerTitleStyle: { fontFamily: 'Oxanium_600SemiBold' },
              contentStyle: { backgroundColor: colors.surface },
              animation: 'fade',
              animationDuration: 220,
            }}
          >
            <Stack.Screen name="index" options={{ headerShown: false }} />
            <Stack.Screen name="login" options={{ headerShown: false }} />
            <Stack.Screen
              name="settings"
              options={{ title: 'Server', presentation: 'modal' }}
            />
            <Stack.Screen name="(library)" options={{ headerShown: false }} />
            <Stack.Screen
              name="item/[path]"
              options={{ headerShown: false, title: 'Details' }}
            />
            <Stack.Screen
              name="tv/show"
              options={{ headerShown: false, title: 'TV Show' }}
            />
            <Stack.Screen name="music/artist" options={{ title: 'Artist' }} />
            <Stack.Screen
              name="player/[path]"
              options={{ title: 'Player', headerShown: false }}
            />
            <Stack.Screen
              name="music/now-playing"
              options={{ title: 'Now Playing' }}
            />
            <Stack.Screen
              name="photos/gallery"
              options={{ title: 'Photo gallery' }}
            />
            <Stack.Screen
              name="photos/settings"
              options={{ title: 'Immich settings', presentation: 'modal' }}
            />
            <Stack.Screen name="photos/asset" options={{ title: 'Photo' }} />
            <Stack.Screen
              name="cast/index"
              options={{ title: 'Cast', presentation: 'modal' }}
            />
            <Stack.Screen name="modal" options={{ presentation: 'modal' }} />
          </Stack>
          {hostsReady ? (
            <Suspense fallback={null}>
              <MusicAudioHost />
              <VideoPlayerRestoreHost />
              <PlaybackDockOverlay />
            </Suspense>
          ) : null}
          {bootError ? (
            <View style={[styles.banner, { pointerEvents: 'none' }]}>
              <Text style={styles.bannerText}>Server: {bootError}</Text>
            </View>
          ) : null}
        </LibraryNavProvider>
      </ThemeProvider>
    </AuthGate>
  );
}

export default function RootLayout() {
  return (
    <AuthProvider>
      <RootLayoutNav />
    </AuthProvider>
  );
}

const styles = StyleSheet.create({
  boot: {
    flex: 1,
    backgroundColor: colors.surface,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 16,
  },
  bootText: {
    color: colors.onSurface,
    fontSize: 22,
    fontWeight: '700',
    fontFamily: 'Oxanium_700Bold',
  },
  banner: {
    position: 'absolute',
    bottom: 64,
    left: 12,
    right: 12,
    padding: 8,
    borderRadius: 8,
    backgroundColor: 'rgba(232,107,138,0.2)',
    zIndex: 50,
  },
  bannerText: {
    color: colors.onSurfaceVariant,
    fontSize: 11,
    textAlign: 'center',
  },
});
