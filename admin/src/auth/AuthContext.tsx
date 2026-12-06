import { useCallback, useEffect, useMemo, useState, type ReactNode } from 'react';
import { api, explainError, type AdminSession } from '../api';
import { AuthCtx, type AuthState } from './authState';

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<AdminSession | null>(null);
  const [status, setStatus] = useState<AuthState['status']>('loading');
  const [error, setError] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    try {
      const s = await api.getSession();
      setSession(s);
      setStatus(s ? 'in' : 'out');
      if (s) setError(null);
    } catch (e) {
      setSession(null);
      setStatus('out');
      setError(explainError(e));
    }
  }, []);

  useEffect(() => {
    void refresh();
    return api.onAuthChange(() => void refresh());
  }, [refresh]);

  const signIn = useCallback(async (email: string, password: string) => {
    setError(null);
    const s = await api.signInWithPassword(email, password);
    setSession(s);
    setStatus('in');
  }, []);

  const signOut = useCallback(async () => {
    await api.signOut();
    setSession(null);
    setStatus('out');
  }, []);

  const value = useMemo<AuthState>(
    () => ({ session, status, error, signIn, signOut, refresh }),
    [session, status, error, signIn, signOut, refresh],
  );
  return <AuthCtx.Provider value={value}>{children}</AuthCtx.Provider>;
}
