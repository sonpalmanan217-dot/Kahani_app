// Supabase Edge Function: track. See handler.ts for the API.
import { denoEnv } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { supabaseTrackDb } from "./db.ts";
import { createTrackHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", denoEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "");
Deno.serve(createTrackHandler({ db: supabaseTrackDb(rest), env: denoEnv }));
