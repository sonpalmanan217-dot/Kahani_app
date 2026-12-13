import { describe, expect, it } from 'vitest';
import {
  checkUploadFile,
  isUuid,
  isValidId,
  normalizeIndianPhone,
  slugify,
  suggestEpisodeId,
  PREMIUM_OUTSIDE_EXCLUSIVE,
  premiumPlacement,
  validateEpisode,
  validateGenre,
  validateSeries,
  validateShort,
  type EpisodeDraft,
} from './validation';
import { compactIndian, formatDuration, parseTags, timeAgo } from './format';
import { moveItem, renumberPlan } from './reorder';

const ep = (over: Partial<EpisodeDraft> = {}): EpisodeDraft => ({
  id: 'mahabharat-untold-09',
  series_id: 'mahabharat-untold',
  episode_number: 9,
  title: 'कर्ण का अंतिम दान',
  app_code: '',
  part_label: '',
  part_label_en: '',
  access: 'free',
  status: 'pending_review',
  publish_at_local: '2026-12-06T06:00',
  duration_sec: 108,
  todays_pick_date: '',
  ...over,
});

describe('ids', () => {
  it('validates ids', () => {
    expect(isValidId('mahabharat-untold-09')).toBe(true);
    expect(isValidId('sh_karna')).toBe(true);
    expect(isValidId('Bad Id')).toBe(false);
    expect(isValidId('-lead')).toBe(false);
    expect(isValidId('')).toBe(false);
  });
  it('slugifies', () => {
    expect(slugify("Karna's Last Gift!")).toBe('karnas-last-gift');
    expect(slugify('  Ram  Setu ')).toBe('ram-setu');
  });
  it('suggests episode ids', () => {
    expect(suggestEpisodeId('ram-setu', 3)).toBe('ram-setu-03');
    expect(suggestEpisodeId('ram-setu', 112)).toBe('ram-setu-112');
  });
  it('detects uuids', () => {
    expect(isUuid('6f1c1b5e-2c1d-4c7a-9a55-1f2e3d4c5b6a')).toBe(true);
    expect(isUuid('nope')).toBe(false);
  });
});

describe('phone', () => {
  it('normalizes Indian numbers', () => {
    expect(normalizeIndianPhone('98765 43210')).toBe('+919876543210');
    expect(normalizeIndianPhone('+91-98765-43210')).toBe('+919876543210');
    expect(normalizeIndianPhone('919876543210')).toBe('+919876543210');
    expect(normalizeIndianPhone('09876543210')).toBe('+919876543210');
    expect(normalizeIndianPhone('12345')).toBeNull();
    expect(normalizeIndianPhone('5876543210')).toBeNull();
    expect(normalizeIndianPhone('+14155550123')).toBe('+14155550123');
  });
});

describe('episode validation', () => {
  it('accepts a good draft', () => {
    expect(validateEpisode(ep())).toEqual({});
  });
  it('flags problems', () => {
    const e = validateEpisode(
      ep({ id: 'Bad', title: ' ', episode_number: 0, app_code: 'K4', access: 'gold', publish_at_local: '' }),
    );
    expect(Object.keys(e).sort()).toEqual(['access', 'app_code', 'episode_number', 'id', 'part_label', 'publish_at', 'title']);
  });
  it('requires a part label with an app code', () => {
    expect(validateEpisode(ep({ app_code: 'K482' })).part_label).toBeTruthy();
    expect(validateEpisode(ep({ app_code: 'K482', part_label_en: 'Part 2' }))).toEqual({});
  });
  it('keeps Premium-only parts in Exclusive series (Android has no Premium)', () => {
    expect(validateEpisode(ep({ access: 'premium', series_exclusive: false })).access).toBe(PREMIUM_OUTSIDE_EXCLUSIVE);
    expect(validateEpisode(ep({ access: 'premium', series_exclusive: true }))).toEqual({});
    // Series list not loaded yet: no false alarm (the server-side tools check again).
    expect(validateEpisode(ep({ access: 'premium' }))).toEqual({});
    expect(validateEpisode(ep({ access: 'ad', series_exclusive: false }))).toEqual({});
  });
  it('lets an older Premium row in a normal series be edited, as the database trigger does', () => {
    const old = { access: 'premium', series_exclusive: false, stored_access: 'premium', stored_series_id: 'mahabharat-untold' };
    // Typo fix / new time on a part that was already Premium only: a warning, not a block.
    expect(premiumPlacement(ep(old))).toBe('warn');
    expect(validateEpisode(ep({ ...old, title: 'नया शीर्षक' }))).toEqual({});
    // Making a part Premium now is blocked.
    expect(premiumPlacement(ep({ ...old, stored_access: 'ad' }))).toBe('block');
    expect(validateEpisode(ep({ ...old, stored_access: 'ad' })).access).toBe(PREMIUM_OUTSIDE_EXCLUSIVE);
    // A new episode (nothing stored) is blocked.
    expect(premiumPlacement(ep({ access: 'premium', series_exclusive: false }))).toBe('block');
    // Moving it to another normal series is blocked.
    expect(validateEpisode(ep({ ...old, stored_series_id: 'other-series' })).access).toBe(PREMIUM_OUTSIDE_EXCLUSIVE);
    // Exclusive series or not Premium: nothing to say.
    expect(premiumPlacement(ep({ ...old, series_exclusive: true }))).toBe('ok');
    expect(premiumPlacement(ep({ ...old, access: 'ad' }))).toBe('ok');
  });
});

describe('other validators', () => {
  it('genre', () => {
    expect(validateGenre({ id: 'horror', title: 'डरावनी', title_en: 'Horror', sort_order: 1 })).toEqual({});
    expect(Object.keys(validateGenre({ id: '', title: '', title_en: '', sort_order: 1.5 }))).toHaveLength(4);
  });
  it('series', () => {
    expect(
      validateSeries({ id: 'ram-setu', genre: 'mythology', title: 'राम सेतु', title_en: '', total_episodes: 10, sort_order: 0 }),
    ).toEqual({});
    expect(validateSeries({ id: 'x', genre: '', title: '', title_en: '', total_episodes: -1, sort_order: 0 })).toHaveProperty('genre');
  });
  it('short', () => {
    expect(
      validateShort({ id: 'sh-1', series_id: 's', title: 't', status: 'published', publish_at_local: '2026-12-06T06:00' }),
    ).toEqual({});
    expect(validateShort({ id: 'sh-1', series_id: '', title: '', status: 'x', publish_at_local: '' })).toHaveProperty('series_id');
  });
  it('upload files', () => {
    expect(checkUploadFile({ name: 'ep.MP4', size: 10 }, 'video')).toBeNull();
    expect(checkUploadFile({ name: 'ep.avi', size: 10 }, 'video')).toMatch(/mp4/);
    expect(checkUploadFile({ name: 'p.webp', size: 0 }, 'image')).toBe('File is empty');
    expect(checkUploadFile({ name: 'p.png', size: 16 * 1024 ** 2 }, 'image')).toMatch(/15 MB/);
  });
});

describe('format + reorder', () => {
  it('formats counts the Indian way', () => {
    expect(compactIndian(950)).toBe('950');
    expect(compactIndian(12000)).toBe('12K');
    expect(compactIndian(210000)).toBe('2.1L');
    expect(compactIndian(12_000_000)).toBe('1.2Cr');
  });
  it('formats durations and tags', () => {
    expect(formatDuration(108)).toBe('1:48');
    expect(parseTags('Karna, daan ,karna,,')).toEqual(['karna', 'daan']);
  });
  it('time ago', () => {
    const now = Date.parse('2026-12-06T00:00:00Z');
    expect(timeAgo('2026-12-05T23:55:00Z', now)).toBe('5 min ago');
    expect(timeAgo('2026-12-05T21:00:00Z', now)).toBe('3 h ago');
  });
  it('moves and renumbers', () => {
    const rows = [1, 2, 3, 4].map((n) => ({ id: `e${n}`, episode_number: n }));
    const moved = moveItem(rows, 3, 0);
    expect(moved.map((r) => r.id)).toEqual(['e4', 'e1', 'e2', 'e3']);
    expect(renumberPlan(moved)).toEqual([
      { id: 'e4', from: 4, to: 1 },
      { id: 'e1', from: 1, to: 2 },
      { id: 'e2', from: 2, to: 3 },
      { id: 'e3', from: 3, to: 4 },
    ]);
    expect(renumberPlan(rows)).toEqual([]);
  });
});
