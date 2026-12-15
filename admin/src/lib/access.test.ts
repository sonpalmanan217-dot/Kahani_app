import { describe, expect, it } from 'vitest';
import { emptyEpisode } from '../api/types';
import { effectiveAccess, launchIssue } from './access';

describe('episode access helpers', () => {
  it('keeps new episodes free even after part two', () => {
    const draft = emptyEpisode('series');
    for (const n of [1, 2, 3, 40]) {
      const part = { ...draft, episode_number: n };
      expect(part.access).toBe('free');
      expect(launchIssue({ exclusive: false }, part.access)).toBeNull();
    }
  });
  it('blocks missing series, exclusive series and legacy restricted uploads', () => {
    expect(launchIssue(undefined)).toBeTruthy();
    expect(launchIssue({ exclusive: true }, 'free')).toBeTruthy();
    expect(launchIssue({ exclusive: false }, 'ad')).toBeTruthy();
    expect(launchIssue({ exclusive: false }, 'premium')).toBeTruthy();
    expect(launchIssue({ exclusive: true })).toBeTruthy();
  });
  it('exclusive series show every episode as Premium', () => {
    expect(effectiveAccess('free', true)).toBe('premium');
    expect(effectiveAccess('ad', true)).toBe('premium');
    expect(effectiveAccess('ad', false)).toBe('ad');
    expect(effectiveAccess('free', undefined)).toBe('free');
  });
});
