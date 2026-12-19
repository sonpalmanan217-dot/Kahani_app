// Supabase Edge Function: video-token. See handler.ts for the API.
import { boolEnv, denoEnv, serviceKey } from "../_shared/env.ts";
import { createJwtVerifier } from "../_shared/jwt.ts";
import { Rest } from "../_shared/rest.ts";
import { supabaseVideoTokenDb } from "./db.ts";
import { createVideoTokenHandler } from "./handler.ts";

const supabaseUrl = denoEnv("SUPABASE_URL") ?? "";
const rest = new Rest(supabaseUrl, serviceKey(denoEnv));
// Local JWKS check of the user token (no Auth round trip). Kill switch:
// LOCAL_JWT_VERIFY=false goes back to GET /auth/v1/user on every call.
const verifyLocal = boolEnv(denoEnv, "LOCAL_JWT_VERIFY", true)
  ? createJwtVerifier({ supabaseUrl, prefetch: true })
  : undefined;
Deno.serve(createVideoTokenHandler({ db: supabaseVideoTokenDb(rest, verifyLocal), env: denoEnv }));
