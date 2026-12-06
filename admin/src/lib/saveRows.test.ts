import { describe, expect, it } from 'vitest';
import { emptyEpisode, emptySeries, emptyShort, type Episode, type Short } from '../api/types';
import { episodeSaveRow, mergePackaged, seriesSaveRow, shortSaveRow } from './saveRows';

const up = (c: string) => c.toUpperCase();

describe('save rows never overwrite packager / counter columns with a stale form copy', () => {
  it('episode update drops media, counters and empty packager fields (clip_url, duration, poster)', () => {
    const e: Episode = { ...emptyEpisode('s'), id: 'e1', clip_url: '', duration_sec: 0, poster_url: '', views: 5, likes: 2 };
    const row = episodeSaveRow(e, false, up);
    for (const k of ['media_path', 'media_ver', 'likes', 'views', 'clip_url', 'duration_sec', 'poster_url']) {
      expect(row).not.toHaveProperty(k);
    }
    const withValues = episodeSaveRow({ ...e, clip_url: 'https://m/p/clip/e1/a.mp4', duration_sec: 61, poster_url: 'p/x.webp' }, false, up);
    expect(withValues).toMatchObject({ clip_url: 'https://m/p/clip/e1/a.mp4', duration_sec: 61, poster_url: 'p/x.webp' });
    expect(episodeSaveRow(e, true, up)).toHaveProperty('clip_url', '');
  });

  it('short update drops empty duration/poster', () => {
    const s: Short = { ...emptyShort('s'), id: 'sh1' };
    const row = shortSaveRow(s, false);
    expect(row).not.toHaveProperty('duration_sec');
    expect(row).not.toHaveProperty('poster_url');
    expect(row).not.toHaveProperty('media_path');
  });

  it('series views only sent when the admin changed it', () => {
    const loaded = { ...emptySeries(), id: 'x', views: 100 };
    expect(seriesSaveRow({ ...loaded, title: 'New' }, false, loaded)).not.toHaveProperty('views');
    expect(seriesSaveRow({ ...loaded, views: 5000 }, false, loaded)).toHaveProperty('views', 5000);
    expect(seriesSaveRow(loaded, false)).not.toHaveProperty('views');
    expect(seriesSaveRow(loaded, true)).toHaveProperty('views', 100);
  });

  it('mergePackaged keeps unsaved edits and takes the packager output', () => {
    const cur: Episode = { ...emptyEpisode('s'), id: 'e1', title: 'edited', poster_url: '' };
    const fresh: Episode = {
      ...cur,
      title: 'old',
      media_path: 'v/e1/a/master.m3u8',
      media_ver: 'a',
      duration_sec: 70,
      poster_url: 'https://m/p/episode/e1/z.webp',
      clip_url: 'https://m/p/clip/e1/z.mp4',
    };
    const m = mergePackaged(cur, fresh);
    expect(m).toMatchObject({ title: 'edited', media_path: 'v/e1/a/master.m3u8', duration_sec: 70, clip_url: fresh.clip_url, poster_url: fresh.poster_url });
    const sh = mergePackaged({ ...emptyShort('s'), id: 'sh', poster_url: 'mine.webp' }, { ...emptyShort('s'), id: 'sh', media_path: 's/sh/a/master.m3u8', duration_sec: 30, poster_url: 'theirs.webp' });
    expect(sh).toMatchObject({ media_path: 's/sh/a/master.m3u8', duration_sec: 30, poster_url: 'mine.webp' });
    expect(sh).not.toHaveProperty('clip_url');
  });
});
