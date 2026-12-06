import { describe, expect, it } from 'vitest';
import { isKCodeTaken, isValidKCode, kCodeNumber, normalizeKCode, suggestNextKCode } from './kcode';

describe('k-codes', () => {
  it('normalizes', () => {
    expect(normalizeKCode(' k 482 ')).toBe('K482');
    expect(normalizeKCode('482')).toBe('K482');
    expect(normalizeKCode('')).toBe('');
  });
  it('validates format K + 2-5 digits', () => {
    expect(isValidKCode('K48')).toBe(true);
    expect(isValidKCode('K99999')).toBe(true);
    expect(isValidKCode('K4')).toBe(false);
    expect(isValidKCode('K123456')).toBe(false);
    expect(isValidKCode('k482')).toBe(false);
    expect(isValidKCode('X482')).toBe(false);
  });
  it('reads numbers', () => {
    expect(kCodeNumber('K048')).toBe(48);
    expect(kCodeNumber(null)).toBeNull();
    expect(kCodeNumber('bad')).toBeNull();
  });
  it('suggests the next free code', () => {
    expect(suggestNextKCode([])).toBe('K100');
    expect(suggestNextKCode(['K482', null, 'K12', 'junk'])).toBe('K483');
    expect(suggestNextKCode(['K50'])).toBe('K100');
    expect(suggestNextKCode(['K99999', 'K100'])).toBe('K101');
  });
  it('fills gaps when the range top is used', () => {
    expect(suggestNextKCode(['K99999', 'K100', 'K101', 'K103'])).toBe('K102');
  });
  it('checks uniqueness numerically, excluding the current row', () => {
    const rows = [
      { id: 'a', app_code: 'K482' },
      { id: 'b', app_code: null },
    ];
    expect(isKCodeTaken('K482', rows)).toBe(true);
    expect(isKCodeTaken('K0482', rows)).toBe(true);
    expect(isKCodeTaken('K482', rows, 'a')).toBe(false);
    expect(isKCodeTaken('K483', rows)).toBe(false);
  });
});
