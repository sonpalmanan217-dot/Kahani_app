// Supabase Edge Function: revenuecat-webhook. See handler.ts.
import { denoEnv } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createRevenueCatHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", denoEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "");
Deno.serve(createRevenueCatHandler({ rest, env: denoEnv }));
