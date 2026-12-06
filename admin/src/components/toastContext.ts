import { createContext, useContext } from 'react';

export type ToastKind = 'ok' | 'bad' | 'info';
export const ToastCtx = createContext<{ push: (text: string, kind?: ToastKind) => void }>({ push: () => undefined });
export const useToast = () => useContext(ToastCtx);
