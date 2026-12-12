// Sign in with Apple server calls: client secret (ES256 JWT signed with the
// .p8 key), authorization-code exchange and token revocation. Needed for
// account deletion (App Store guideline 5.1.1(v): revoke the user's tokens).
// https://developer.apple.com/documentation/sign_in_with_apple/revoke_tokens
import { b64Decode, b64urlEncode, utf8, utf8d } from "./encoding.ts";
import type { EnvGet } from "./env.ts";

export const APPLE_ISSUER = "https://appleid.apple.com";

export interface AppleConfig {
  teamId: string;
  keyId: string;
  /** PKCS#8 PEM of the .p8 key ("\n" escapes accepted). */
  privateKey: string;
  /** The app's bundle id (native Sign in with Apple) = the code's client_id. */
  clientId: string;
}

export function appleConfigFromEnv(env: EnvGet): AppleConfig | null {
  const teamId = env("APPLE_TEAM_ID") ?? "";
  const keyId = env("APPLE_KEY_ID") ?? "";
  const privateKey = env("APPLE_PRIVATE_KEY") ?? "";
  const clientId = env("APPLE_CLIENT_ID") ?? "";
  if (!teamId || !keyId || !privateKey || !clientId) return null;
  return { teamId, keyId, privateKey, clientId };
}

async function importKey(pem: string): Promise<CryptoKey> {
  const body = pem.replace(/\\n/g, "\n").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  return await crypto.subtle.importKey(
    "pkcs8",
    b64Decode(body) as Uint8Array<ArrayBuffer>,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
}

/** client_secret for appleid.apple.com: ES256 JWT, valid 5 minutes. */
export async function appleClientSecret(cfg: AppleConfig, now: Date): Promise<string> {
  const iat = Math.floor(now.getTime() / 1000);
  const enc = (o: unknown) => b64urlEncode(utf8.encode(JSON.stringify(o)));
  const input = `${enc({ alg: "ES256", kid: cfg.keyId })}.${
    enc({ iss: cfg.teamId, iat, exp: iat + 300, aud: APPLE_ISSUER, sub: cfg.clientId })
  }`;
  // WebCrypto ECDSA signatures are already raw r||s, the JWS format.
  const sig = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    await importKey(cfg.privateKey),
    utf8.encode(input),
  );
  return `${input}.${b64urlEncode(new Uint8Array(sig))}`;
}

/** `sub` of an (unverified) JWT payload; Apple's own TLS response is the trust here. */
export function jwtSub(jwt: string | undefined): string | null {
  const part = jwt?.split(".")[1];
  if (!part) return null;
  try {
    const sub = JSON.parse(utf8d.decode(b64Decode(part))).sub;
    return typeof sub === "string" ? sub : null;
  } catch {
    return null;
  }
}

export type RevokeOutcome = "revoked" | "not_configured" | "wrong_account" | "failed";

/**
 * Exchanges a fresh authorization code from the app and revokes the refresh
 * token it yields, which ends the app's Sign in with Apple authorization.
 * [expectedSub] = the user's Apple identity (the code must belong to it).
 */
export async function revokeAppleAuthorization(
  cfg: AppleConfig | null,
  code: string,
  expectedSub: string,
  fetchFn: typeof fetch,
  now: Date,
): Promise<RevokeOutcome> {
  if (!cfg) return "not_configured";
  const secret = await appleClientSecret(cfg, now);
  const form = (o: Record<string, string>) => ({
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(o).toString(),
  });
  const tokenRes = await fetchFn(
    `${APPLE_ISSUER}/auth/token`,
    form({ client_id: cfg.clientId, client_secret: secret, code, grant_type: "authorization_code" }),
  );
  if (!tokenRes.ok) {
    console.warn("apple token exchange failed", tokenRes.status, (await tokenRes.text()).slice(0, 200));
    return "failed";
  }
  const tokens = await tokenRes.json() as { refresh_token?: string; access_token?: string; id_token?: string };
  if (jwtSub(tokens.id_token) !== expectedSub) return "wrong_account";
  const token = tokens.refresh_token ?? tokens.access_token;
  if (!token) return "failed";
  const revokeRes = await fetchFn(
    `${APPLE_ISSUER}/auth/revoke`,
    form({
      client_id: cfg.clientId,
      client_secret: secret,
      token,
      token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token",
    }),
  );
  await revokeRes.body?.cancel();
  return revokeRes.ok ? "revoked" : "failed";
}
