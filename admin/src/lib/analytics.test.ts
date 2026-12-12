import { describe, expect, it } from 'vitest';
import { demoAnalytics, metric, parseAnalytics, pct, premiumOf, retentionRate, shortDay, total } from './analytics';

describe('parseAnalytics', () => {
  it('fills every field and turns counts into numbers', () => {
    const r = parseAnalytics({
      from: '2026-12-11',
      today: '2026-12-12',
      days: [
        { day: '2026-12-11', dau: '10', ad_unlock: 2 },
        { day: '2026-12-12', dau: 12, 'premium_purchase:app': 1 },
      ],
      sources: { referrer: '4' },
      funnel: null,
      retention: [{ day: '2026-12-11', new_users: 5, d1: 2 }],
      series: [{ id: 'lt', title: 'Last Train', parts: [{ ep: 2, starts: 3 }, { ep: 1, starts: 9, completes: 7 }] }],
    });
    expect(r.days[0].dau).toBe(10);
    expect(r.sources).toEqual({ referrer: 4 });
    expect(r.funnel).toEqual({});
    expect(r.shares).toEqual({});
    expect(r.retention[0]).toEqual({ day: '2026-12-11', new_users: 5, d1: 2, d7: 0 });
    expect(r.series[0].parts.map((p) => p.ep)).toEqual([1, 2]);
    expect(r.series[0].parts[1].completes).toBe(0);
    expect(total(r, 'dau')).toBe(22);
    expect(total(r, 'dau', 1)).toBe(12);
    expect(metric(r.days[0], 'missing')).toBe(0);
  });

  it('survives garbage', () => {
    const r = parseAnalytics(null);
    expect(r.days).toEqual([]);
    expect(r.series).toEqual([]);
  });
});

describe('helpers', () => {
  it('premium prefers store counts, falls back to the app', () => {
    expect(premiumOf({ day: 'x', 'premium_purchase:trial': 2, 'premium_purchase:paid': 1, 'premium_purchase:app': 9 })).toBe(3);
    expect(premiumOf({ day: 'x', 'premium_purchase:app': 4 })).toBe(4);
  });

  it('pct', () => {
    expect(pct(1, 0)).toBe('—');
    expect(pct(1, 3)).toBe('33%');
    expect(pct(1, 40)).toBe('2.5%');
  });

  it('retention only counts cohorts old enough', () => {
    const r = parseAnalytics({
      today: '2026-12-12',
      days: [],
      retention: [
        { day: '2026-12-01', new_users: 10, d1: 4, d7: 2 },
        { day: '2026-12-10', new_users: 10, d1: 5, d7: 0 },
        { day: '2026-12-12', new_users: 50, d1: 0, d7: 0 },
      ],
    });
    expect(retentionRate(r, 'd1')).toEqual({ kept: 9, of: 20 });
    expect(retentionRate(r, 'd7')).toEqual({ kept: 2, of: 10 });
  });

  it('shortDay', () => {
    expect(shortDay('2026-12-05')).toBe('5 Dec');
  });
});

describe('demoAnalytics', () => {
  it('is stable and complete', () => {
    const a = demoAnalytics(30, '2026-12-12', [{ id: 'lt', title: 'Last Train' }]);
    const b = demoAnalytics(30, '2026-12-12', [{ id: 'lt', title: 'Last Train' }]);
    expect(a).toEqual(b);
    expect(a.days).toHaveLength(30);
    expect(a.days[0].day).toBe('2026-11-13');
    expect(a.days[29].day).toBe('2026-12-12');
    expect(total(a, 'dau')).toBeGreaterThan(0);
    expect(a.funnel.insta).toBeGreaterThan(a.funnel.part2);
    expect(a.series[0].parts[0].starts).toBeGreaterThan(a.series[0].parts[1].starts);
    expect(a.retention[29].d1).toBe(0); // today's new users can't be back yet
  });
});

describe('demoAnalytics windows', () => {
  it('7 and 30 day views show the same days', () => {
    const a = demoAnalytics(7, '2026-12-12', []);
    const b = demoAnalytics(30, '2026-12-12', []);
    expect(a.days).toEqual(b.days.slice(-7));
  });
});
