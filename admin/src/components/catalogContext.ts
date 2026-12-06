import { createContext, useContext } from 'react';
import type { PublishInfo } from '../api/types';

export interface CatalogState {
  last: PublishInfo | null;
  publishing: boolean;
  publish: () => Promise<void>;
  pending: number;
  refreshPending: () => void;
}

export const CatalogCtx = createContext<CatalogState>({
  last: null,
  publishing: false,
  publish: async () => undefined,
  pending: 0,
  refreshPending: () => undefined,
});
export const useCatalog = () => useContext(CatalogCtx);
