// Local stand-in for the Supabase gateway: serves the real hermes and
// publish-catalog handlers and proxies /rest/v1 to a private PostgREST.
// Started by stack.py with test-only environment values.
import { Rest } from "../../supabase/functions/_shared/rest.ts";
import { createHermesHandler } from "../../supabase/functions/hermes/handler.ts";
import { createPublishHandler } from "../../supabase/functions/publish-catalog/handler.ts";

const env = (k: string) => Deno.env.get(k);
const rest = new Rest(env("SUPABASE_URL")!, env("SUPABASE_SERVICE_ROLE_KEY")!);
const hermes = createHermesHandler({ rest, env });
const publish = createPublishHandler({ rest, env });

Deno.serve({ hostname: "127.0.0.1", port: Number(env("TEST_PORT")) }, async (req) => {
  const url = new URL(req.url);
  if (url.pathname === "/functions/v1/hermes") return await hermes(req);
  if (url.pathname === "/functions/v1/publish-catalog") return await publish(req);
  if (!url.pathname.startsWith("/rest/v1/")) return new Response(null, { status: 404 });
  const headers = new Headers(req.headers);
  headers.delete("host");
  const r = await fetch(env("TEST_DB") + url.pathname.slice(8) + url.search, {
    method: req.method,
    headers,
    body: req.body ? await req.arrayBuffer() : undefined,
  });
  if (r.status >= 400) console.log(req.method, url.pathname, r.status);
  return r;
});
