// Supabase Edge Function: admob-ssv. See handler.ts.
import { denoEnv } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createSsvHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", denoEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "");
Deno.serve(createSsvHandler({ rest, env: denoEnv }));
