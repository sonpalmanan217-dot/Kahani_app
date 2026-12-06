// App codes ("K482") shown on Instagram reels. Format: K + 2–5 digits (DB check
// constraint `^K[0-9]{2,5}$`). Codes are compared by number so K048 and K48 are
// treated as the same code to avoid confusing viewers.

export const KCODE_RE = /^K[0-9]{2,5}$/;
export const KCODE_MAX = 99999;

/** " k 482 " -> "K482"; "482" -> "K482". Does not validate. */
export function normalizeKCode(input: string): string {
  const s = input.replace(/\s+/g, '').toUpperCase();
  if (!s) return '';
  return /^[0-9]+$/.test(s) ? `K${s}` : s;
}

export function isValidKCode(code: string): boolean {
  return KCODE_RE.test(code);
}

export function kCodeNumber(code: string | null | undefined): number | null {
  if (!code) return null;
  const c = normalizeKCode(code);
  return isValidKCode(c) ? Number(c.slice(1)) : null;
}

/**
 * Suggest the next free code: one above the highest code in use (at least
 * `min`, default K100 so codes always look like 3+ digits). If the top of the
 * range is used up, the lowest free number >= min is returned.
 */
export function suggestNextKCode(existing: Iterable<string | null | undefined>, min = 100): string {
  const used = new Set<number>();
  let max = min - 1;
  for (const c of existing) {
    const n = kCodeNumber(c);
    if (n === null) continue;
    used.add(n);
    if (n > max) max = n;
  }
  if (max + 1 <= KCODE_MAX) return `K${max + 1}`;
  for (let n = min; n <= KCODE_MAX; n++) if (!used.has(n)) return `K${n}`;
  throw new Error('All app codes are used');
}

/** True when `code` (by number) is used by any other row. */
export function isKCodeTaken(
  code: string,
  rows: Iterable<{ id: string; app_code: string | null | undefined }>,
  exceptId?: string,
): boolean {
  const n = kCodeNumber(code);
  if (n === null) return false;
  for (const r of rows) {
    if (r.id === exceptId) continue;
    if (kCodeNumber(r.app_code) === n) return true;
  }
  return false;
}
