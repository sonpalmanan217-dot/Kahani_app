// admob-ssv: AdMob calls this after a rewarded ad finishes; we verify Google's
// signature and record ad_unlocks(user, episode) for the episode and the next 'ad'
// parts of its series (AD_UNLOCK_EPISODES in total, see _shared/ad_unlocks.ts).
// AdMob > app > ad unit > "Server-side verification" callback URL =
// https://<project>.supabase.co/functions/v1/admob-ssv
//
// Google signs callbacks for EVERY AdMob publisher with the same keys, so a valid
// signature alone proves nothing about whose ad was watched. We also require the
// callback's ad_unit to be one of Kahani's own rewarded ad units (ADMOB_AD_UNIT_IDS)
// and the callback to be recent (ADMOB_SSV_MAX_AGE_SEC, default 6 h, at most 7
// days: admob_ssv_log keeps transaction ids for 30 days, so older ones could replay).
import { adUnlockCount, recordAdUnlocks } from "../_shared/ad_unlocks.ts";
import { json } from "../_shared/cors.ts";
import { type EnvGet, intEnv } from "../_shared/env.ts";
import { type Rest, RestError } from "../_shared/rest.ts";
import { GOOGLE_KEYS_URL, type GoogleKeyFile, importGoogleKeys, parseCustomData, verifySsv } from "./ssv.ts";

export interface SsvDeps {
  rest: Rest;
  env: EnvGet;
  /** Returns Google's verifier keys; injected in tests. */
  loadKeys?: (force: boolean) => Promise<Map<string, CryptoKey>>;
  now?: () => Date;
}

/** Upper bound for ADMOB_SSV_MAX_AGE_SEC; well inside the 30-day admob_ssv_log retention. */
export const MAX_SSV_AGE_SEC = 7 * 86400;

let cache: { keys: Map<string, CryptoKey>; at: number } | null = null;

export function googleKeyLoader(fetchFn: typeof fetch = fetch): (force: boolean) => Promise<Map<string, CryptoKey>> {
  return async (force: boolean) => {
    if (!force && cache && Date.now() - cache.at < 12 * 3600 * 1000) return cache.keys;
    const res = await fetchFn(GOOGLE_KEYS_URL);
    if (!res.ok) throw new Error(`verifier keys ${res.status}`);
    const keys = await importGoogleKeys(await res.json() as GoogleKeyFile);
    cache = { keys, at: Date.now() };
    return keys;
  };
}

/**
 * ADMOB_AD_UNIT_IDS: comma-separated rewarded ad unit ids. Accepts the numeric
 * part ("1234567890") or the full id ("ca-app-pub-123~/1234567890" or ".../1234567890").
 */
export function adUnitAllowlist(env: EnvGet): Set<string> {
  return new Set(
    (env("ADMOB_AD_UNIT_IDS") ?? "")
      .split(",")
      .map((s) => s.trim().split("/").pop()!.trim())
      .filter((s) => /^[0-9]+$/.test(s)),
  );
}

export function createSsvHandler(deps: SsvDeps): (req: Request) => Promise<Response> {
  const { rest, env } = deps;
  const loadKeys = deps.loadKeys ?? googleKeyLoader();
  const now = deps.now ?? (() => new Date());

  return async (req: Request) => {
    if (req.method !== "GET") return json({ error: "method_not_allowed" }, 405);
    const raw = new URL(req.url).search.replace(/^\?/, "");
    // AdMob's "verify URL" check calls without parameters.
    if (!raw.includes("signature=")) return json({ ok: true, note: "no signature; nothing recorded" });
    try {
      let result = await verifySsv(raw, await loadKeys(false));
      if (!result.ok && result.reason === "unknown_key") result = await verifySsv(raw, await loadKeys(true));
      if (!result.ok) return json({ error: "invalid_signature", reason: result.reason }, 403);

      const p = result.params;
      // 200 (not 4xx) for callbacks we deliberately ignore, so AdMob does not retry them.
      const allowed = adUnitAllowlist(env);
      if (allowed.size === 0) {
        console.error("admob-ssv: ADMOB_AD_UNIT_IDS is not set; ignoring every callback");
        return json({ ok: true, ignored: "ad_unit_not_configured" });
      }
      if (!allowed.has(p.get("ad_unit") ?? "")) {
        console.warn("admob-ssv: callback for a foreign ad unit");
        return json({ ok: true, ignored: "ad_unit" });
      }
      const ts = Number(p.get("timestamp") ?? "");
      const maxAgeMs = Math.min(intEnv(env, "ADMOB_SSV_MAX_AGE_SEC", 6 * 3600), MAX_SSV_AGE_SEC) * 1000;
      const ageMs = now().getTime() - ts;
      if (!Number.isFinite(ts) || ts <= 0 || ageMs > maxAgeMs || ageMs < -10 * 60 * 1000) {
        return json({ ok: true, ignored: "timestamp" });
      }

      const target = parseCustomData(p.get("custom_data"), p.get("user_id"));
      const transactionId = p.get("transaction_id") ?? "";
      if (!target || !transactionId) {
        console.warn("admob-ssv: unusable custom_data");
        return json({ ok: true, ignored: "custom_data" });
      }
      // Unlock first, then remember the transaction. If the unlock fails, AdMob retries
      // and the retry is NOT treated as a duplicate. The batch is taken at the time the
      // ad was watched (the signed timestamp), so a retry or duplicate delivery unlocks
      // the same parts, never ones released in between.
      const watchedAt = new Date(Math.min(ts, now().getTime()));
      let unlocked: string[] | null;
      try {
        unlocked = await recordAdUnlocks(rest, target.userId, target.episodeId, "ssv", adUnlockCount(env), watchedAt);
      } catch (e) {
        if (e instanceof RestError && (e.status === 409 || e.body.includes("23503"))) {
          return json({ ok: true, ignored: "unknown user or episode" });
        }
        throw e;
      }
      if (!unlocked) return json({ ok: true, ignored: "unknown user or episode" });
      const fresh = await rest.insert("admob_ssv_log", {
        transaction_id: transactionId,
        user_id: target.userId,
        episode_id: target.episodeId,
        ad_unit: p.get("ad_unit"),
      }, { onConflict: "transaction_id", mode: "ignore" });
      if (fresh.length === 0) return json({ ok: true, duplicate: true });
      return json({ ok: true, user_id: target.userId, episode_id: target.episodeId, unlocked });
    } catch (e) {
      console.error("admob-ssv error", e instanceof Error ? e.message : e);
      return json({ error: "internal" }, 500);
    }
  };
}
