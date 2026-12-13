import { denoEnv } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createHermesHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", denoEnv("SUPABASE_SERVICE_ROLE_KEY") ?? "");
Deno.serve(createHermesHandler({ rest, env: denoEnv }));
