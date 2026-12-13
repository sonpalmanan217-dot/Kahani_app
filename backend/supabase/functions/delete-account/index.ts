// Supabase Edge Function: delete-account. See handler.ts for the API.
import { denoEnv, serviceKey } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createDeleteAccountHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", serviceKey(denoEnv));
Deno.serve(createDeleteAccountHandler({ rest, env: denoEnv }));
