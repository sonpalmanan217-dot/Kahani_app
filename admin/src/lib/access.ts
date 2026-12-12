import type { Access } from '../api/types';

/** Parts that are free by default; later parts default to ad unlock. */
export const FREE_PARTS_DEFAULT = 2;

/** Default access for a NEW episode: parts 1–2 free, 3 onwards ad unlock. Never applied to saved episodes. */
export function defaultAccessFor(episodeNumber: number): Access {
  return episodeNumber <= FREE_PARTS_DEFAULT ? 'free' : 'ad';
}

/** What viewers really get: every episode of an exclusive series is Premium only (same rule as the app and video-token). */
export function effectiveAccess(access: Access, seriesExclusive: boolean | undefined): Access {
  return seriesExclusive ? 'premium' : access;
}
