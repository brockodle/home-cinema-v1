import React, {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
} from 'react';
import {
  clearAuthSession,
  loadAuthToken,
  loadAuthUser,
  onUnauthorized,
  saveAuthSession,
  type AuthUser,
} from './authSession';
import {
  getHomeCinemaClient,
  HomeCinemaHttpError,
  resetHomeCinemaClient,
} from '../api/homeCinemaClient';

type AuthContextValue = {
  user: AuthUser | null;
  token: string | null;
  isAuthenticated: boolean;
  isLoading: boolean;
  login: (email: string, password: string) => Promise<void>;
  register: (email: string, password: string) => Promise<void>;
  logout: () => Promise<void>;
  refreshUser: () => Promise<void>;
};

const AuthContext = createContext<AuthContextValue | undefined>(undefined);

/** Cap auth/me wait so a slow API does not block the shell when a token exists. */
const AUTH_ME_BUDGET_MS = 300;

function isAuthReject(e: unknown): boolean {
  return (
    e instanceof HomeCinemaHttpError && (e.status === 401 || e.status === 403)
  );
}

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const [user, setUser] = useState<AuthUser | null>(null);
  const [token, setToken] = useState<string | null>(null);
  const [isLoading, setIsLoading] = useState(true);

  const clearLocal = useCallback(async () => {
    await clearAuthSession();
    setToken(null);
    setUser(null);
  }, []);

  const refreshUser = useCallback(async () => {
    const client = getHomeCinemaClient();
    const me = await client.authMe();
    setUser(me);
    const t = await loadAuthToken();
    if (t) await saveAuthSession(t, me);
  }, []);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        const stored = await loadAuthToken();
        if (!stored) return;
        setToken(stored);
        const cachedUser = await loadAuthUser();
        if (cachedUser && !cancelled) setUser(cachedUser);
        // Unblock shell as soon as we have a session token (cached user optional).
        if (!cancelled) setIsLoading(false);

        const mePromise = getHomeCinemaClient().authMe();
        type Race =
          | { kind: 'me'; me: AuthUser }
          | { kind: 'timeout' }
          | { kind: 'err'; error: unknown };
        const raced = await Promise.race<Race>([
          mePromise
            .then((me) => ({ kind: 'me' as const, me }))
            .catch((error) => ({ kind: 'err' as const, error })),
          new Promise<Race>((resolve) =>
            setTimeout(() => resolve({ kind: 'timeout' }), AUTH_ME_BUDGET_MS)
          ),
        ]);
        if (cancelled) return;
        if (raced.kind === 'me') {
          setUser(raced.me);
          await saveAuthSession(stored, raced.me);
          return;
        }
        if (raced.kind === 'err') {
          if (isAuthReject(raced.error)) await clearLocal();
          return;
        }
        // Budget elapsed — keep shell up; finish authMe in background.
        void mePromise
          .then(async (me) => {
            if (cancelled) return;
            setUser(me);
            await saveAuthSession(stored, me);
          })
          .catch(async (e) => {
            if (cancelled) return;
            if (isAuthReject(e)) await clearLocal();
          });
      } catch (e) {
        if (isAuthReject(e)) await clearLocal();
      } finally {
        if (!cancelled) setIsLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [clearLocal]);

  useEffect(() => {
    return onUnauthorized(() => {
      void clearLocal();
    });
  }, [clearLocal]);

  const login = useCallback(async (email: string, password: string) => {
    const res = await getHomeCinemaClient().authLogin(email, password);
    await saveAuthSession(res.token, res.user);
    setToken(res.token);
    setUser(res.user);
  }, []);

  const register = useCallback(async (email: string, password: string) => {
    const res = await getHomeCinemaClient().authRegister(email, password);
    await saveAuthSession(res.token, res.user);
    setToken(res.token);
    setUser(res.user);
  }, []);

  const logout = useCallback(async () => {
    try {
      await getHomeCinemaClient().authLogout();
    } catch {
      /* ignore network errors on logout */
    }
    await clearLocal();
    resetHomeCinemaClient();
  }, [clearLocal]);

  const value = useMemo<AuthContextValue>(
    () => ({
      user,
      token,
      // Token alone is enough to enter the shell; user may still be resolving.
      isAuthenticated: Boolean(token),
      isLoading,
      login,
      register,
      logout,
      refreshUser,
    }),
    [user, token, isLoading, login, register, logout, refreshUser]
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthContextValue {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used within AuthProvider');
  return ctx;
}
