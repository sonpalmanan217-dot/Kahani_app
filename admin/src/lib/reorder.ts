export function moveItem<T>(list: readonly T[], from: number, to: number): T[] {
  const out = list.slice();
  if (from < 0 || from >= out.length || to < 0 || to >= out.length || from === to) return out;
  const [x] = out.splice(from, 1);
  out.splice(to, 0, x);
  return out;
}

export interface Renumber {
  id: string;
  from: number;
  to: number;
}

/**
 * Given rows in their new order, number them 1..n and return only the rows
 * whose number changes. Applying them needs two passes (temporary negative
 * numbers first) because (series_id, episode_number) is unique.
 */
export function renumberPlan(ordered: readonly { id: string; episode_number: number }[]): Renumber[] {
  return ordered
    .map((r, i) => ({ id: r.id, from: r.episode_number, to: i + 1 }))
    .filter((r) => r.from !== r.to);
}
