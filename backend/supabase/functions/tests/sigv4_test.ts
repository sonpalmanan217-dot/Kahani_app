// SigV4 against AWS's published examples:
//  - aws-sig-v4-test-suite "get-vanilla" (service "service", us-east-1)
//  - S3 docs "Signature Calculations for the Authorization Header" (GET with Range, PUT object)
//  - S3 docs "Authenticating Requests: Using Query Parameters" (presigned GET)
import { assertEquals } from "./assert.ts";
import { presignUrl, r2ConfigFromEnv, r2ObjectUrl, r2Put, signRequest } from "../_shared/sigv4.ts";

const SUITE = {
  accessKeyId: "AKIDEXAMPLE",
  secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY",
  region: "us-east-1",
  service: "service",
};
const S3 = {
  accessKeyId: "AKIAIOSFODNN7EXAMPLE",
  secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
  region: "us-east-1",
  service: "s3",
};
const D2013 = new Date("2013-05-24T00:00:00Z");

Deno.test("sigv4: aws test suite get-vanilla", async () => {
  const { headers, debug } = await signRequest(SUITE, {
    method: "GET",
    url: "https://example.amazonaws.com/",
    date: new Date("2015-08-30T12:36:00Z"),
  });
  assertEquals(debug.signature, "5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31");
  assertEquals(
    headers["authorization"],
    "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, SignedHeaders=host;x-amz-date, Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31",
  );
});

Deno.test("sigv4: S3 GET object with Range (docs example)", async () => {
  const { debug } = await signRequest(S3, {
    method: "GET",
    url: "https://examplebucket.s3.amazonaws.com/test.txt",
    headers: { Range: "bytes=0-9" },
    date: D2013,
  });
  assertEquals(debug.signature, "f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41");
});

Deno.test("sigv4: S3 PUT object (docs example)", async () => {
  const { debug } = await signRequest(S3, {
    method: "PUT",
    url: "https://examplebucket.s3.amazonaws.com/test$file.text",
    headers: { Date: "Fri, 24 May 2013 00:00:00 GMT", "x-amz-storage-class": "REDUCED_REDUNDANCY" },
    body: "Welcome to Amazon S3.",
    date: D2013,
  });
  assertEquals(
    debug.canonicalRequest.split("\n").at(-1),
    "44ce7dd67c959e0d3524ffac1771dfbba87d2b6b4b4e99e42034a8b803f8b072",
  );
  assertEquals(debug.canonicalRequest.split("\n")[1], "/test%24file.text");
  assertEquals(debug.signature, "98ad721746da40c64f1a55b78f14c238d841ea1380cd77a1b5971af0ece108bd");
});

Deno.test("sigv4: S3 presigned GET (docs example)", async () => {
  const url = await presignUrl(S3, {
    method: "GET",
    url: "https://examplebucket.s3.amazonaws.com/test.txt",
    expiresIn: 86400,
    date: D2013,
  });
  assertEquals(
    url,
    "https://examplebucket.s3.amazonaws.com/test.txt?X-Amz-Algorithm=AWS4-HMAC-SHA256" +
      "&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request" +
      "&X-Amz-Date=20130524T000000Z&X-Amz-Expires=86400&X-Amz-SignedHeaders=host" +
      "&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404",
  );
});

Deno.test("r2: config from env + object url + signed PUT", async () => {
  const env: Record<string, string> = {
    R2_ACCOUNT_ID: "acc123",
    R2_ACCESS_KEY_ID: "AK",
    R2_SECRET_ACCESS_KEY: "SK",
  };
  const cfg = r2ConfigFromEnv((k) => env[k])!;
  assertEquals(cfg.bucket, "kahani-media");
  assertEquals(
    r2ObjectUrl(cfg, "catalog/v1.json"),
    "https://acc123.r2.cloudflarestorage.com/kahani-media/catalog/v1.json",
  );
  assertEquals(r2ConfigFromEnv(() => undefined), null);
  let seen: Request | null = null;
  const fake = (input: RequestInfo | URL, init?: RequestInit) => {
    seen = new Request(input, init);
    return Promise.resolve(new Response("", { status: 200 }));
  };
  const res = await r2Put(cfg, "catalog/v1.json", new TextEncoder().encode("{}"), {
    "content-type": "application/json",
  }, fake);
  assertEquals(res.status, 200);
  const req = seen as unknown as Request;
  assertEquals(req.method, "PUT");
  const auth = req.headers.get("authorization")!;
  assertEquals(auth.startsWith("AWS4-HMAC-SHA256 Credential=AK/"), true);
  assertEquals(auth.includes("/auto/s3/aws4_request"), true);
  assertEquals(auth.includes("SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date"), true);
  assertEquals(
    req.headers.get("x-amz-content-sha256"),
    "44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a",
  );
});
