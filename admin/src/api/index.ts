import { env } from '../lib/env';
import { DemoApi } from './demoApi';
import { SupabaseApi } from './supabaseApi';
import type { Api } from './types';

/** Api methods that change what the app's public catalog contains. */
export const CONTENT_WRITES = new Set([
  'saveGenre',
  'deleteGenre',
  'reorderGenres',
  'saveSeries',
  'deleteSeries',
  'saveEpisode',
  'deleteEpisode',
  'setEpisodeStatus',
  'renumberEpisodes',
  'saveShort',
  'deleteShort',
  'setShortStatus',
]);

/** Fires 'changed' after any successful content write (Layout auto-publishes the catalog). */
export const contentEvents = new EventTarget();

export function withContentEvents<T extends object>(target: T, events: EventTarget = contentEvents): T {
  return new Proxy(target, {
    get(t, prop, receiver) {
      const v = Reflect.get(t, prop, receiver);
      if (typeof v !== 'function') return v;
      const fn = v as (...a: unknown[]) => unknown;
      if (typeof prop !== 'string' || !CONTENT_WRITES.has(prop)) return fn.bind(t);
      return async (...args: unknown[]) => {
        const out = await fn.apply(t, args);
        events.dispatchEvent(new Event('changed'));
        return out;
      };
    },
  });
}

export const api: Api = withContentEvents<Api>(env.demo ? new DemoApi() : new SupabaseApi());
export * from './types';
export { explainError } from './errors';
