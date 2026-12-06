import { describe, expect, it } from 'vitest';
import { extendPremium, premiumActive } from './premium';

const now = Date.parse('2026-12-06T00:00:00Z');
const ent = (until: string | null) => ({ user_id: 'u', premium_until: until, source: 'admin', updated_at: null });

describe('premium helpers', () => {
  it('detects active premium', () => {
    expect(premiumActive(null, now)).toBe(false);
    expect(premiumActive(ent(null), now)).toBe(false);
    expect(premiumActive(ent('2026-12-05T00:00:00Z'), now)).toBe(false);
    expect(premiumActive(ent('2026-12-07T00:00:00Z'), now)).toBe(true);
  });
  it('extends from the later of now and the current end', () => {
    expect(extendPremium(null, 30, now)).toBe('2027-01-05T00:00:00.000Z');
    expect(extendPremium(ent('2026-12-10T00:00:00Z'), 30, now)).toBe('2027-01-09T00:00:00.000Z');
    expect(extendPremium(ent('2026-01-01T00:00:00Z'), 1, now)).toBe('2026-12-07T00:00:00.000Z');
  });
});
