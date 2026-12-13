// AWS Signature Version 4 for the S3 API (Cloudflare R2: region "auto", service "s3").
// Header signing (server-side PUT) and query-string presigning (browser uploads).
import { hex, hmacSha256, sha256Hex, utf8 } from "./encoding.ts";

export interface Credentials {
  accessKeyId: string;
  secretAccessKey: string;
  region: string; // R2: "auto"
  service: string; // "s3"
}

export const EMPTY_SHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";
export const UNSIGNED_PAYLOAD = "UNSIGNED-PAYLOAD";

/** RFC 3986 encoding as AWS wants it (unreserved: A-Z a-z 0-9 - _ . ~). */
export function awsEncode(s: string, keepSlash = false): string {
  let out = "";
  for (const byte of utf8.encode(s)) {
    const c = String.fromCharCode(byte);
    if (/[A-Za-z0-9\-_.~]/.test(c) || (keepSlash && c === "/")) out += c;
    else out += "%" + byte.toString(16).toUpperCase().padStart(2, "0");
  }
  return out;
}

export function amzDate(d: Date): { amz: string; day: string } {
  const amz = d.toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
  return { amz, day: amz.slice(0, 8) };
}

/** S3-style canonical URI: each segment encoded once (no normalisation). */
function canonicalUri(pathname: string): string {
  const decoded = pathname.split("/").map((seg) => {
    try {
      return decodeURIComponent(seg);
    } catch {
      return seg;
    }
  });
  const p = decoded.map((seg) => awsEncode(seg)).join("/");
  return p === "" ? "/" : p;
}

function canonicalQuery(params: URLSearchParams): string {
  const pairs: [string, string][] = [];
  params.forEach((v, k) => pairs.push([awsEncode(k), awsEncode(v)]));
  pairs.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] < b[1] ? -1 : a[1] > b[1] ? 1 : 0));
  return pairs.map(([k, v]) => `${k}=${v}`).join("&");
}

async function signingKey(c: Credentials, day: string): Promise<Uint8Array> {
  const kDate = await hmacSha256("AWS4" + c.secretAccessKey, day);
  const kRegion = await hmacSha256(kDate, c.region);
  const kService = await hmacSha256(kRegion, c.service);
  return hmacSha256(kService, "aws4_request");
}

export interface SignInput {
  method: string;
  url: string;
  headers?: Record<string, string>;
  /** Hex SHA-256 of the body, or UNSIGNED_PAYLOAD. Default: hash of `body`. */
  payloadHash?: string;
  body?: Uint8Array | string;
  date?: Date;
  /** Add x-amz-content-sha256 (S3 requires it). Default: true when service is s3. */
  contentSha256Header?: boolean;
}

export interface SignDebug {
  canonicalRequest: string;
  stringToSign: string;
  signature: string;
}

/** Returns the headers to send (incl. Authorization, x-amz-date, host). */
export async function signRequest(
  c: Credentials,
  input: SignInput,
): Promise<{ headers: Record<string, string>; debug: SignDebug }> {
  const url = new URL(input.url);
  const { amz, day } = amzDate(input.date ?? new Date());
  const payloadHash = input.payloadHash ??
    (input.body === undefined ? EMPTY_SHA256 : await sha256Hex(input.body));

  const headers: Record<string, string> = {};
  for (const [k, v] of Object.entries(input.headers ?? {})) headers[k.toLowerCase()] = v;
  headers["host"] = url.host;
  headers["x-amz-date"] = amz;
  if (input.contentSha256Header ?? c.service === "s3") headers["x-amz-content-sha256"] = payloadHash;

  const names = Object.keys(headers).sort();
  const canonHeaders = names.map((n) => `${n}:${headers[n].trim().replace(/\s+/g, " ")}\n`).join("");
  const signedHeaders = names.join(";");
  const canonicalRequest = [
    input.method.toUpperCase(),
    canonicalUri(url.pathname),
    canonicalQuery(url.searchParams),
    canonHeaders,
    signedHeaders,
    payloadHash,
  ].join("\n");
  const scope = `${day}/${c.region}/${c.service}/aws4_request`;
  const stringToSign = ["AWS4-HMAC-SHA256", amz, scope, await sha256Hex(canonicalRequest)].join("\n");
  const signature = hex(await hmacSha256(await signingKey(c, day), stringToSign));

  headers["authorization"] =
    `AWS4-HMAC-SHA256 Credential=${c.accessKeyId}/${scope}, SignedHeaders=${signedHeaders}, Signature=${signature}`;
  return { headers, debug: { canonicalRequest, stringToSign, signature } };
}

/** Presigned URL (query auth). Only `host` is signed, so any Content-Type may be sent. */
export async function presignUrl(
  c: Credentials,
  input: { method: string; url: string; expiresIn: number; date?: Date },
): Promise<string> {
  const url = new URL(input.url);
  const { amz, day } = amzDate(input.date ?? new Date());
  const scope = `${day}/${c.region}/${c.service}/aws4_request`;
  url.searchParams.set("X-Amz-Algorithm", "AWS4-HMAC-SHA256");
  url.searchParams.set("X-Amz-Credential", `${c.accessKeyId}/${scope}`);
  url.searchParams.set("X-Amz-Date", amz);
  url.searchParams.set("X-Amz-Expires", String(input.expiresIn));
  url.searchParams.set("X-Amz-SignedHeaders", "host");
  const query = canonicalQuery(url.searchParams);
  const canonicalRequest = [
    input.method.toUpperCase(),
    canonicalUri(url.pathname),
    query,
    `host:${url.host}\n`,
    "host",
    UNSIGNED_PAYLOAD,
  ].join("\n");
  const stringToSign = ["AWS4-HMAC-SHA256", amz, scope, await sha256Hex(canonicalRequest)].join("\n");
  const signature = hex(await hmacSha256(await signingKey(c, day), stringToSign));
  return `${url.origin}${canonicalUri(url.pathname)}?${query}&X-Amz-Signature=${signature}`;
}

// ---------------------------------------------------------------- R2 helpers
export interface R2Config {
  accountId: string;
  accessKeyId: string;
  secretAccessKey: string;
  bucket: string;
  endpoint: string; // https://<account>.r2.cloudflarestorage.com
}

export function r2ConfigFromEnv(get: (k: string) => string | undefined): R2Config | null {
  const accountId = get("R2_ACCOUNT_ID") ?? "";
  const accessKeyId = get("R2_ACCESS_KEY_ID") ?? "";
  const secretAccessKey = get("R2_SECRET_ACCESS_KEY") ?? "";
  if (!accessKeyId || !secretAccessKey || (!accountId && !get("R2_ENDPOINT"))) return null;
  return {
    accountId,
    accessKeyId,
    secretAccessKey,
    bucket: get("R2_BUCKET") || "kahani-media",
    endpoint: (get("R2_ENDPOINT") || `https://${accountId}.r2.cloudflarestorage.com`).replace(/\/+$/, ""),
  };
}

export function r2Credentials(cfg: R2Config): Credentials {
  return { accessKeyId: cfg.accessKeyId, secretAccessKey: cfg.secretAccessKey, region: "auto", service: "s3" };
}

export function r2ObjectUrl(cfg: R2Config, key: string): string {
  return `${cfg.endpoint}/${cfg.bucket}/${key.split("/").map((s) => awsEncode(s)).join("/")}`;
}

export async function r2Put(
  cfg: R2Config,
  key: string,
  body: Uint8Array,
  headers: Record<string, string>,
  fetchFn: typeof fetch = fetch,
): Promise<Response> {
  const url = r2ObjectUrl(cfg, key);
  const signed = await signRequest(r2Credentials(cfg), { method: "PUT", url, headers, body });
  const h = { ...signed.headers };
  delete h["host"];
  return fetchFn(url, { method: "PUT", headers: h, body: body as BodyInit });
}

/** DELETE one object (204 even when it is already gone). */
export async function r2Delete(cfg: R2Config, key: string, fetchFn: typeof fetch = fetch): Promise<Response> {
  const url = r2ObjectUrl(cfg, key);
  const signed = await signRequest(r2Credentials(cfg), { method: "DELETE", url });
  const h = { ...signed.headers };
  delete h["host"];
  return fetchFn(url, { method: "DELETE", headers: h });
}

/** HEAD of one object (status, ETag, Last-Modified, x-amz-meta-* headers). */
export async function r2Head(cfg: R2Config, key: string, fetchFn: typeof fetch = fetch): Promise<Response> {
  const url = r2ObjectUrl(cfg, key);
  const signed = await signRequest(r2Credentials(cfg), { method: "HEAD", url });
  const h = { ...signed.headers };
  delete h["host"];
  return fetchFn(url, { method: "HEAD", headers: h });
}
