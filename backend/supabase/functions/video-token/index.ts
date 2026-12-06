// Supabase Edge Function: video-token. See handler.ts for the API.
import { denoEnv } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { supabaseVideoTokenDb } from "./db.ts";
import { createVideoTokenHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", denoEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "");
Deno.serve(createVideoTokenHandler({ db: supabaseVideoTokenDb(rest), env: denoEnv }));
