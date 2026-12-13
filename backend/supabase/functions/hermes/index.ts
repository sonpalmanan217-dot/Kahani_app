import { denoEnv, serviceKey } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createHermesHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", serviceKey(denoEnv));
Deno.serve(createHermesHandler({ rest, env: denoEnv }));
