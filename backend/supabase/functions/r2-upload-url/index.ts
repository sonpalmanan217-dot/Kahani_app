// Supabase Edge Function: r2-upload-url. See handler.ts for the API.
import { denoEnv, serviceKey } from "../_shared/env.ts";
import { Rest } from "../_shared/rest.ts";
import { createUploadHandler } from "./handler.ts";

const rest = new Rest(denoEnv("SUPABASE_URL") ?? "", serviceKey(denoEnv));
Deno.serve(createUploadHandler({ rest, env: denoEnv }));
