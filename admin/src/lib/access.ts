import type { Access } from '../api/types';

// The release app never promotes restricted content to free. Avoid approving
// a draft (including older imports) that the app would have to discard.
export function launchIssue(series: { exclusive?: boolean } | undefined, access: Access = 'free'): string | null {
  if (!series) return 'Check the series before publishing.';
  if (series.exclusive) return 'This series is exclusive. Choose a non-exclusive series for the free launch.';
  if (access !== 'free') return 'This episode is restricted. Review its rights and set access to Free before publishing.';
  return null;
}

/** What viewers really get: every episode of an exclusive series is Premium only (same rule as the app and video-token). */
export function effectiveAccess(access: Access, seriesExclusive: boolean | undefined): Access {
  return seriesExclusive ? 'premium' : access;
}
