// Supabase Edge Function: delete-account. See handler.ts for the API.
import { denoEnv } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createDeleteAccountHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", denoEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "");
Deno.serve(createDeleteAccountHandler({ rest, env: denoEnv }));
