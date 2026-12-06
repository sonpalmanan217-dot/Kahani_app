// CORS for browser callers (admin panel). The mobile app doesn't need CORS.
// ALLOWED_ORIGINS = comma-separated list, e.g. "https://admin.kahani.app,http://localhost:5173".
// Unset = allow any origin (safe: these functions use bearer tokens, never cookies).

export function allowedOrigin(origin: string | null, allowList: string | undefined): string | null {
  if (!origin) return null;
  const list = (allowList ?? "").split(",").map((s) => s.trim()).filter(Boolean);
  if (list.length === 0 || list.includes("*")) return origin;
  return list.includes(origin) ? origin : null;
}

export function corsHeaders(req: Request, allowList: string | undefined): Record<string, string> {
  const origin = allowedOrigin(req.headers.get("origin"), allowList);
  if (!origin) return {};
  return {
    "access-control-allow-origin": origin,
    "access-control-allow-methods": "GET, POST, OPTIONS",
    "access-control-allow-headers": "authorization, x-client-info, apikey, content-type",
    "access-control-max-age": "86400",
    "vary": "Origin",
  };
}

/** Answers a preflight, or returns null for normal requests. */
export function preflight(req: Request, allowList: string | undefined): Response | null {
  if (req.method !== "OPTIONS") return null;
  return new Response(null, { status: 204, headers: corsHeaders(req, allowList) });
}

export function json(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...extra },
  });
}

/** Adds CORS headers to a finished response. */
export function withCors(res: Response, req: Request, allowList: string | undefined): Response {
  const h = new Headers(res.headers);
  for (const [k, v] of Object.entries(corsHeaders(req, allowList))) h.set(k, v);
  return new Response(res.body, { status: res.status, headers: h });
}
