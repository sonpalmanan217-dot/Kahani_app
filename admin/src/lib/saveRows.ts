// What the admin sends on save. Some columns are owned by someone else on an
// existing row (the packager, the live counters) and must not be overwritten
// with the stale copy that was loaded into the form.
import type { Episode, Series, Short } from '../api/types';

type Row = Record<string, unknown>;

/** Packager output: only sent when the form actually has a value. */
function dropEmptyPackagerFields(row: Row) {
  if (!row.duration_sec) delete row.duration_sec;
  if (!String(row.poster_url ?? '').trim()) delete row.poster_url;
  if ('clip_url' in row && !String(row.clip_url ?? '').trim()) delete row.clip_url;
}

export function seriesSaveRow(s: Series, isNew: boolean, loaded?: Series | null): Partial<Series> {
  const row: Partial<Series> = { ...s };
  delete row.created_at;
  delete (row as Row).updated_at;
  // series.views is bumped by every counted episode view: only send it when the admin edited it.
  if (!isNew && (!loaded || s.views === loaded.views)) delete row.views;
  return row;
}

export function episodeSaveRow(e: Episode, isNew: boolean, normalizeCode: (c: string) => string): Partial<Episode> {
  const row: Partial<Episode> = { ...e, app_code: e.app_code ? normalizeCode(e.app_code) : null };
  delete row.created_at;
  delete row.updated_at;
  if (isNew) row.source = row.source || 'admin';
  else {
    delete row.media_path;
    delete row.media_ver;
    delete row.likes;
    delete row.views;
    dropEmptyPackagerFields(row as Row);
  }
  return row;
}

export function shortSaveRow(s: Short, isNew: boolean): Partial<Short> {
  const row: Partial<Short> = { ...s };
  delete row.created_at;
  delete row.updated_at;
  if (!isNew) {
    delete row.media_path;
    delete row.media_ver;
    delete row.likes;
    delete (row as Row).views; // counter owned by bump_view()
    dropEmptyPackagerFields(row as Row);
  }
  return row;
}

/** After packaging: take the packager's fields, keep the admin's unsaved edits. */
export function mergePackaged<T extends Episode | Short>(current: T, fresh: T): T {
  const out = {
    ...current,
    media_path: fresh.media_path,
    media_ver: fresh.media_ver,
    duration_sec: fresh.duration_sec || current.duration_sec,
    poster_url: current.poster_url || fresh.poster_url,
  } as T;
  if ('clip_url' in current) {
    (out as Episode).clip_url = (current as Episode).clip_url || (fresh as Episode).clip_url;
  }
  return out;
}
