// Supabase Edge Function: track. See handler.ts for the API.
import { denoEnv, serviceKey } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { supabaseTrackDb } from "./db.ts";
import { createTrackHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", serviceKey(denoEnv));
Deno.serve(createTrackHandler({ db: supabaseTrackDb(rest), env: denoEnv }));
