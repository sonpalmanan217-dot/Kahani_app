// Supabase Edge Function: video-token. See handler.ts for the API.
import { denoEnv, serviceKey } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { supabaseVideoTokenDb } from "./db.ts";
import { createVideoTokenHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", serviceKey(denoEnv));
Deno.serve(createVideoTokenHandler({ db: supabaseVideoTokenDb(rest), env: denoEnv }));
