// Supabase Edge Function: publish-catalog. See handler.ts for the API.
import { denoEnv, serviceKey } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createPublishHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", serviceKey(denoEnv));
Deno.serve(createPublishHandler({ rest, env: denoEnv }));
