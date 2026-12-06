import { errorMessage } from '../lib/format';

interface PgError {
  code?: string;
  message?: string;
  details?: string;
  hint?: string;
}

/** Turn PostgREST / network errors into something a non-technical owner can act on. */
export function explainError(e: unknown): string {
  const pg = (typeof e === 'object' && e ? e : {}) as PgError;
  const msg = errorMessage(e);
  const code = pg.code ?? '';
  if (code === '42501' || /row-level security|permission denied/i.test(msg))
    return 'Permission denied by the database. Make sure your account is in the admins table and schema v4 (admin policies) has been run.';
  if (code === 'PGRST204' || /Could not find the '.+' column/i.test(msg)) {
    const col = /'([^']+)' column/.exec(msg)?.[1];
    return `The database is missing column ${col ? `"${col}"` : ''} — run backend/supabase/schema.sql (v4) in the Supabase SQL editor.`;
  }
  if (code === '42P01' || code === 'PGRST205' || /relation .* does not exist|Could not find the table/i.test(msg))
    return 'A table is missing — run backend/supabase/schema.sql (v4) in the Supabase SQL editor.';
  if (code === '23505') return `Already exists: ${pg.details ?? msg}`;
  if (code === '23503') return `Linked record problem: ${pg.details ?? msg}`;
  if (code === '23514') return `Value not allowed: ${pg.details ?? msg}`;
  if (/Failed to fetch|NetworkError|Load failed/i.test(msg))
    return 'Network error — check your internet connection and that the URL in settings is correct.';
  return msg;
}
