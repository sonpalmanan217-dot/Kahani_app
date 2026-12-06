import { createContext, useContext } from 'react';
import type { AdminSession } from '../api/types';

export interface AuthState {
  session: AdminSession | null;
  status: 'loading' | 'in' | 'out';
  error: string | null;
  signIn: (email: string, password: string) => Promise<void>;
  signOut: () => Promise<void>;
  refresh: () => Promise<void>;
}

export const AuthCtx = createContext<AuthState | null>(null);

export function useAuth(): AuthState {
  const v = useContext(AuthCtx);
  if (!v) throw new Error('useAuth outside AuthProvider');
  return v;
}
