// Local stand-in for the Supabase gateway: serves the real hermes and
// publish-catalog handlers and proxies /rest/v1 to a private PostgREST.
// Started by stack.py with test-only environment values.
//
// Like Supabase with the new API keys: an sb_secret_ key is accepted in the
// `apikey` header only and is swapped for a short-lived service_role JWT
// (GATEWAY_SERVICE_JWT) before PostgREST; `Authorization: Bearer sb_…` is
// refused with "Invalid JWT".
import { secretKeys, serviceKey } from "../../supabase/functions/_shared/env.ts";
import { Rest } from "../../supabase/functions/_shared/rest.ts";
import { createHermesHandler } from "../../supabase/functions/hermes/handler.ts";
import { createPublishHandler } from "../../supabase/functions/publish-catalog/handler.ts";

const env = (k: string) => Deno.env.get(k);
// SUPABASE_SECRET_KEYS is set, so this is the sb_secret_ key (the legacy
// SUPABASE_SERVICE_ROLE_KEY the stack also sets is deliberately invalid).
const rest = new Rest(env("SUPABASE_URL")!, serviceKey(env));
const accepted = Object.values(secretKeys(env));
const hermes = createHermesHandler({ rest, env });
const publish = createPublishHandler({ rest, env });

Deno.serve({ hostname: "127.0.0.1", port: Number(env("TEST_PORT")) }, async (req) => {
  const url = new URL(req.url);
  if (url.pathname === "/functions/v1/hermes") return await hermes(req);
  if (url.pathname === "/functions/v1/publish-catalog") return await publish(req);
  if (!url.pathname.startsWith("/rest/v1/")) return new Response(null, { status: 404 });
  const headers = new Headers(req.headers);
  headers.delete("host");
  const auth = headers.get("authorization") ?? "";
  if (/^Bearer\s+sb_/i.test(auth)) return Response.json({ message: "Invalid JWT" }, { status: 401 });
  const apikey = headers.get("apikey") ?? "";
  if (apikey.startsWith("sb_")) {
    if (!accepted.includes(apikey)) return Response.json({ message: "Invalid API key" }, { status: 401 });
    if (!auth) headers.set("authorization", "Bearer " + env("GATEWAY_SERVICE_JWT"));
  }
  const r = await fetch(env("TEST_DB") + url.pathname.slice(8) + url.search, {
    method: req.method,
    headers,
    body: req.body ? await req.arrayBuffer() : undefined,
  });
  if (r.status >= 400) console.log(req.method, url.pathname, r.status);
  return r;
});
