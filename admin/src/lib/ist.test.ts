import { describe, expect, it } from 'vitest';
import { formatIst, istDate, istLocalToIso, isoToIstLocal, nextIstSlot, scheduleState } from './ist';

describe('IST conversion', () => {
  it('converts IST wall clock to UTC ISO', () => {
    expect(istLocalToIso('2026-12-06T06:00')).toBe('2026-12-06T00:30:00.000Z');
    expect(istLocalToIso('2026-12-06T03:00')).toBe('2026-12-05T21:30:00.000Z');
    expect(istLocalToIso('2026-01-01T00:00:30')).toBe('2025-12-31T18:30:30.000Z');
  });
  it('rejects invalid input', () => {
    expect(istLocalToIso('')).toBeNull();
    expect(istLocalToIso('2026-02-31T10:00')).toBeNull();
    expect(istLocalToIso('2026-13-01T10:00')).toBeNull();
    expect(istLocalToIso('2026-12-06 06:00')).toBeNull();
    expect(istLocalToIso('2026-12-06T24:00')).toBeNull();
  });
  it('converts any ISO to IST local text', () => {
    expect(isoToIstLocal('2026-12-06T00:30:00Z')).toBe('2026-12-06T06:00');
    expect(isoToIstLocal('2026-12-06T06:00:00+05:30')).toBe('2026-12-06T06:00');
    expect(isoToIstLocal('2026-12-05T20:00:00-05:00')).toBe('2026-12-06T06:30');
    expect(isoToIstLocal(null)).toBe('');
    expect(isoToIstLocal('nope')).toBe('');
  });
  it('round-trips', () => {
    for (const s of ['2026-03-01T00:00', '2026-12-31T23:59', '2024-02-29T12:15']) {
      expect(isoToIstLocal(istLocalToIso(s))).toBe(s);
    }
  });
  it('gives the IST calendar date', () => {
    expect(istDate('2026-12-05T18:29:00Z')).toBe('2026-12-05');
    expect(istDate('2026-12-05T18:30:00Z')).toBe('2026-12-06');
  });
  it('formats for humans', () => {
    expect(formatIst('2026-12-06T00:30:00Z')).toBe('6 Dec 2026, 6:00 AM IST');
    expect(formatIst('2026-12-06T07:00:00Z', false)).toBe('6 Dec 2026, 12:30 PM');
    expect(formatIst('2026-12-05T18:30:00Z')).toBe('6 Dec 2026, 12:00 AM IST');
    expect(formatIst(undefined)).toBe('—');
  });
  it('finds the next daily slot', () => {
    const now = Date.parse('2026-12-06T02:00:00Z'); // 07:30 IST
    expect(nextIstSlot(6, 0, now)).toBe('2026-12-07T06:00');
    expect(nextIstSlot(9, 0, now)).toBe('2026-12-06T09:00');
  });
});

describe('scheduleState', () => {
  const now = Date.parse('2026-12-06T00:00:00Z');
  it('classifies rows', () => {
    expect(scheduleState('pending_review', null, now)).toBe('draft');
    expect(scheduleState('rejected', null, now)).toBe('rejected');
    expect(scheduleState('published', '2026-12-05T00:00:00Z', now)).toBe('live');
    expect(scheduleState('published', '2026-12-06T12:00:00Z', now)).toBe('scheduled'); // no Premium early access
    expect(scheduleState('published', '2026-12-08T00:00:00Z', now)).toBe('scheduled');
  });
});
