import { describe, expect, it } from 'vitest';
import { isJobActive, isJobBlocking, type MediaJob } from '../api/types';

const job = (status: string, ageH: number, now: number): MediaJob => ({
  id: 'j',
  kind: 'episode',
  target_id: 'ep',
  incoming_key: 'incoming/x.mp4',
  status,
  error: null,
  created_at: new Date(now - ageH * 3600_000).toISOString(),
});

describe('isJobActive (media_jobs statuses from schema v4)', () => {
  const now = Date.parse('2026-12-05T06:00:00Z');
  it('treats uploading/queued/processing as active and terminal states as finished', () => {
    for (const s of ['uploading', 'queued', 'processing']) expect(isJobActive(job(s, 0.1, now), now)).toBe(true);
    for (const s of ['done', 'failed', 'cancelled']) expect(isJobActive(job(s, 0.1, now), now)).toBe(false);
  });
  it('an uploading job older than the 6 h presigned URL is abandoned', () => {
    expect(isJobActive(job('uploading', 7, now), now)).toBe(false);
    expect(isJobActive(job('queued', 7, now), now)).toBe(true);
  });
  it('a processing job whose packager died (started > 1 h ago) is no longer active', () => {
    const p = { ...job('processing', 2, now), started_at: new Date(now - 2 * 3600_000).toISOString() };
    expect(isJobActive(p, now)).toBe(false);
    expect(isJobActive({ ...p, started_at: new Date(now - 600_000).toISOString() }, now)).toBe(true);
  });
  it("an unfinished 'uploading' job does not block a new upload", () => {
    expect(isJobBlocking(job('uploading', 0.5, now), now)).toBe(false);
    expect(isJobBlocking(job('queued', 0.5, now), now)).toBe(true);
    expect(isJobBlocking(job('processing', 0.1, now), now)).toBe(true);
  });
});
