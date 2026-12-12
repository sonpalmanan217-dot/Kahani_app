import { describe, expect, it } from 'vitest';
import { defaultAccessFor, effectiveAccess } from './access';

describe('episode access helpers', () => {
  it('defaults new episodes: 1–2 free, 3+ ad', () => {
    expect(defaultAccessFor(0)).toBe('free');
    expect(defaultAccessFor(1)).toBe('free');
    expect(defaultAccessFor(2)).toBe('free');
    expect(defaultAccessFor(3)).toBe('ad');
    expect(defaultAccessFor(40)).toBe('ad');
  });
  it('exclusive series show every episode as Premium', () => {
    expect(effectiveAccess('free', true)).toBe('premium');
    expect(effectiveAccess('ad', true)).toBe('premium');
    expect(effectiveAccess('ad', false)).toBe('ad');
    expect(effectiveAccess('free', undefined)).toBe('free');
  });
});
