// Fake Supabase REST backend for handler tests.
import { Rest } from "../_shared/rest.ts";

export const SERVICE_KEY = "test-service-key";
export const USERS: Record<string, { id: string; is_anonymous?: boolean }> = {
  "jwt-viewer": { id: "00000000-0000-0000-0000-000000000003", is_anonymous: true },
  "jwt-admin": { id: "00000000-0000-0000-0000-000000000002" },
};
export const ADMIN_IDS = new Set(["00000000-0000-0000-0000-000000000002"]);

export interface Call {
  method: string;
  path: string;
  query: string;
  body: unknown;
  prefer: string | null;
  /** The `apikey` / `authorization` headers the Rest client sent. */
  apikey: string | null;
  authorization: string | null;
}

export type Route = (c: Call) => unknown | Response | undefined;

/** A Rest client whose fetch is served by `route`; every call is recorded. */
export function fakeRest(route: Route, key = SERVICE_KEY): { rest: Rest; calls: Call[] } {
  const calls: Call[] = [];
  const f = async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = new URL(typeof input === "string" ? input : input instanceof URL ? input.href : input.url);
    const headers = new Headers(init?.headers);
    const body = init?.body ? JSON.parse(String(init.body)) : undefined;
    const call: Call = {
      method: init?.method ?? "GET",
      path: url.pathname,
      query: decodeURIComponent(url.search),
      body,
      prefer: headers.get("prefer"),
      apikey: headers.get("apikey"),
      authorization: headers.get("authorization"),
    };
    calls.push(call);
    if (url.pathname === "/auth/v1/user") {
      const jwt = (headers.get("authorization") ?? "").replace("Bearer ", "");
      const u = USERS[jwt];
      return u ? Response.json(u) : new Response("{}", { status: 401 });
    }
    if (url.pathname === "/rest/v1/admins") {
      const id = /user_id=eq\.([^&]+)/.exec(call.query)?.[1] ?? "";
      return Response.json(ADMIN_IDS.has(id) ? [{ role: "editor", user_id: id }] : []);
    }
    const out = await route(call);
    if (out instanceof Response) return out;
    return Response.json(out ?? []);
  };
  return { rest: new Rest("https://proj.supabase.co", key, f as typeof fetch), calls };
}

export function envOf(vars: Record<string, string>): (k: string) => string | undefined {
  return (k) => vars[k];
}
