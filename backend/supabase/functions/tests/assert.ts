// Minimal assertions (no network needed to run the tests).
export function assert(cond: unknown, msg = "assertion failed"): asserts cond {
  if (!cond) throw new Error(msg);
}

export function assertEquals<T>(actual: T, expected: T, msg = ""): void {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) throw new Error(`${msg ? msg + ": " : ""}expected ${e}, got ${a}`);
}

export async function assertRejects(fn: () => Promise<unknown>, msg = "expected rejection"): Promise<void> {
  try {
    await fn();
  } catch {
    return;
  }
  throw new Error(msg);
}
