// Tiny Supabase REST client (PostgREST + Auth) using the server's secret key
// (sb_secret_…, or the legacy service_role JWT as a fallback: env.ts serviceKey()).
// No dependencies, so functions deploy fast and tests can pass a fake fetch.
import { looksLikeJwt } from "./env.ts";

export interface AuthUser {
  id: string;
  created_at?: string;
  email?: string | null;
  phone?: string | null;
  is_anonymous?: boolean;
  /** Linked sign-in identities (google, apple, phone...). */
  identities?: { provider: string; id?: string; provider_id?: string; identity_data?: { sub?: string } }[];
}

export class RestError extends Error {
  constructor(public status: number, public body: string) {
    super(`Supabase REST ${status}: ${body.slice(0, 300)}`);
  }
}

/** Supabase Auth could not answer (5xx, 429, network): NOT the same as "bad token". */
export class AuthUnavailableError extends Error {
  constructor(public status: number) {
    super(`Supabase Auth unavailable (${status})`);
  }
}

export class Rest {
  constructor(
    private baseUrl: string,
    private serviceKey: string,
    private fetchFn: typeof fetch = fetch,
  ) {
    this.baseUrl = baseUrl.replace(/\/+$/, "");
  }

  private headers(extra: Record<string, string> = {}): Record<string, string> {
    const h: Record<string, string> = { apikey: this.serviceKey, "content-type": "application/json", ...extra };
    // New sb_secret_ keys are not JWTs: apikey only (the gateway turns them into
    // a short-lived service_role JWT). A legacy service_role key IS a JWT and is
    // also sent as the Bearer, as before.
    if (looksLikeJwt(this.serviceKey)) h.authorization = `Bearer ${this.serviceKey}`;
    return h;
  }

  private async call(path: string, init: RequestInit): Promise<unknown> {
    const res = await this.fetchFn(`${this.baseUrl}${path}`, init);
    const text = await res.text();
    if (!res.ok) throw new RestError(res.status, text);
    return text ? JSON.parse(text) : null;
  }

  /** GET /rest/v1/<table>?<query> */
  select<T>(table: string, query: string): Promise<T[]> {
    return this.call(`/rest/v1/${table}?${query}`, { headers: this.headers() }) as Promise<T[]>;
  }

  /**
   * Every row of a query, page by page. PostgREST silently caps a response at
   * max_rows (1000 on Supabase), so one big select can lose rows without error.
   * `query` must have a total `order` (end it with a unique column such as id).
   */
  async selectAll<T>(table: string, query: string, pageSize = 1000): Promise<T[]> {
    const out: T[] = [];
    for (let offset = 0;; offset += pageSize) {
      const page = await this.select<T>(table, `${query}&limit=${pageSize}&offset=${offset}`);
      out.push(...page);
      if (page.length < pageSize) return out;
      if (offset > 1_000_000) throw new Error(`selectAll ${table}: too many rows`);
    }
  }

  /** POST rows. onConflict + mode -> upsert ("merge") or insert-if-missing ("ignore"). */
  insert<T>(
    table: string,
    rows: unknown,
    opts: { onConflict?: string; mode?: "merge" | "ignore"; returning?: boolean } = {},
  ): Promise<T[]> {
    const prefer = [opts.returning === false ? "return=minimal" : "return=representation"];
    if (opts.mode === "merge") prefer.push("resolution=merge-duplicates");
    if (opts.mode === "ignore") prefer.push("resolution=ignore-duplicates");
    const q = opts.onConflict ? `?on_conflict=${encodeURIComponent(opts.onConflict)}` : "";
    return this.call(`/rest/v1/${table}${q}`, {
      method: "POST",
      headers: this.headers({ prefer: prefer.join(",") }),
      body: JSON.stringify(rows),
    }).then((r) => (r ?? []) as T[]);
  }

  /** Conditional writes with a returned row count, including zero on a lost race. */
  mutate<T>(table: string, filter: string, values: Record<string, unknown> | null): Promise<T[]> {
    if (!filter.includes("=")) throw new Error("mutation without a filter");
    return this.call(`/rest/v1/${table}?${filter}`, {
      method: values == null ? "DELETE" : "PATCH",
      headers: this.headers({ prefer: "return=representation" }),
      body: values == null ? undefined : JSON.stringify(values),
    }) as Promise<T[]>;
  }

  async count(table: string, filter = ""): Promise<number> {
    const response = await this.fetchFn(`${this.baseUrl}/rest/v1/${table}?select=id&${filter}`, {
      method: "HEAD",
      headers: this.headers({ prefer: "count=exact" }),
    });
    const count = response.headers.get("content-range")?.split("/")[1];
    if (!response.ok || !count || !/^\d+$/.test(count)) throw new RestError(response.status, "Count unavailable");
    return Number(count);
  }

  /** DELETE /rest/v1/<table>?<query> (the query must filter). */
  async remove(table: string, query: string): Promise<void> {
    if (!query.includes("=")) throw new Error("remove without a filter");
    await this.call(`/rest/v1/${table}?${query}`, {
      method: "DELETE",
      headers: this.headers({ prefer: "return=minimal" }),
    });
  }

  /** Deletes an Auth user (Auth admin API). Rows referencing it cascade. */
  async deleteUser(id: string): Promise<void> {
    await this.call(`/auth/v1/admin/users/${encodeURIComponent(id)}`, {
      method: "DELETE",
      headers: this.headers(),
    });
  }

  rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
    return this.call(`/rest/v1/rpc/${fn}`, {
      method: "POST",
      headers: this.headers(),
      body: JSON.stringify(args),
    }) as Promise<T>;
  }

  /**
   * Validates a user's access token with Supabase Auth (GET /auth/v1/user), so
   * it works with any JWT signing key (asymmetric ES256/RS256 keys or the legacy
   * shared secret) and honours sign-out / deleted users. null = invalid/expired
   * (401/403/400), or an API key (sb_publishable_… / sb_secret_…) presented as
   * if it were a user token: a key is never a user. Throws AuthUnavailableError
   * when Auth itself is failing, so callers answer 503 (retry) instead of
   * "unauthorized".
   */
  async getUser(jwt: string): Promise<AuthUser | null> {
    if (!jwt || jwt.startsWith("sb_") || /\s/.test(jwt)) return null;
    let res: Response;
    try {
      res = await this.fetchFn(`${this.baseUrl}/auth/v1/user`, {
        headers: { apikey: this.serviceKey, authorization: `Bearer ${jwt}` },
      });
    } catch {
      throw new AuthUnavailableError(0);
    }
    if (!res.ok) {
      await res.body?.cancel();
      if (res.status === 400 || res.status === 401 || res.status === 403 || res.status === 404) return null;
      throw new AuthUnavailableError(res.status);
    }
    const u = await res.json() as AuthUser;
    return u && typeof u.id === "string" ? u : null;
  }
}

/** PostgREST filter value quoting for eq./in. filters. */
export function pgrstValue(v: string): string {
  return encodeURIComponent(/^[A-Za-z0-9_.:-]+$/.test(v) ? v : `"${v.replace(/"/g, '\\"')}"`);
}
