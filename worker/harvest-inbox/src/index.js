// Harvest Inbox — authenticated chunk drop-box to Backblaze B2 (S3 API).
//
// Endpoints:
//   GET  /health                     -> 200 ok
//   PUT  /chunks/:install/:chunk     -> writes <contributor>/<install>/<chunk>.txt[.gz] to B2
//
// Auth: Authorization: Bearer <token> (looked up in KV binding TOKENS -> contributor_id)

const MAX_BYTES = 1024 * 1024; // 1 MB per chunk
const INSTALL_RE = /^[A-Za-z0-9]{1,64}$/;
const CHUNK_RE = /^[0-9]{1,10}$/;
const CONTRIBUTOR_RE = /^[A-Za-z0-9_-]{1,64}$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (request.method === "GET" && url.pathname === "/health") {
      return new Response("ok\n", { status: 200 });
    }

    if (request.method !== "PUT") {
      return new Response("method not allowed\n", { status: 405 });
    }

    // 1. Authenticate bearer token -> contributor_id
    const auth = request.headers.get("Authorization") || "";
    if (!auth.startsWith("Bearer ")) {
      return new Response("missing bearer token\n", { status: 401 });
    }
    const token = auth.slice(7).trim();
    if (token.length < 16 || token.length > 128) {
      return new Response("invalid token\n", { status: 401 });
    }
    const contributor = await env.TOKENS.get(token);
    if (!contributor || !CONTRIBUTOR_RE.test(contributor)) {
      return new Response("unauthorized\n", { status: 401 });
    }

    // 2. Validate route: /chunks/:install/:chunk
    const parts = url.pathname.split("/").filter(Boolean);
    if (parts.length !== 3 || parts[0] !== "chunks") {
      return new Response("not found\n", { status: 404 });
    }
    const [, install, chunk] = parts;
    if (!INSTALL_RE.test(install) || !CHUNK_RE.test(chunk)) {
      return new Response("invalid install or chunk id\n", { status: 400 });
    }

    // 3. Read and size-check body
    const body = await request.arrayBuffer();
    if (body.byteLength === 0) {
      return new Response("empty body\n", { status: 400 });
    }
    if (body.byteLength > MAX_BYTES) {
      return new Response("payload too large\n", { status: 413 });
    }

    // 4. Detect gzip (magic bytes 1f 8b) or Content-Encoding: gzip
    const bytes = new Uint8Array(body);
    const isGzip =
      (bytes.length >= 2 && bytes[0] === 0x1f && bytes[1] === 0x8b) ||
      (request.headers.get("Content-Encoding") || "").toLowerCase() === "gzip";
    const ext = isGzip ? "txt.gz" : "txt";
    const key = `${contributor}/${install}/${chunk}.${ext}`;
    const contentType = isGzip ? "application/gzip" : "text/plain; charset=utf-8";

    // 5. PUT to Backblaze B2 via S3 Signature V4
    const resp = await s3Put(env, key, bytes, contentType);
    if (!resp.ok) {
      const errText = await resp.text();
      return new Response(`b2 error (${resp.status}): ${errText}\n`, { status: 502 });
    }

    return Response.json({ ok: true, key, bytes: bytes.byteLength }, { status: 201 });
  },
};

async function s3Put(env, key, bytes, contentType) {
  const host = `${env.B2_BUCKET}.${env.B2_ENDPOINT}`;
  const path = "/" + key.split("/").map(encodeURIComponent).join("/");
  const now = new Date();
  const amzDate = now.toISOString().replace(/[:-]|\.\d{3}/g, "");
  const dateStamp = amzDate.slice(0, 8);
  const payloadHash = await sha256Hex(bytes);

  const canonicalHeaders =
    `content-type:${contentType}\n` +
    `host:${host}\n` +
    `x-amz-content-sha256:${payloadHash}\n` +
    `x-amz-date:${amzDate}\n`;
  const signedHeaders = "content-type;host;x-amz-content-sha256;x-amz-date";

  const canonicalRequest = [
    "PUT",
    path,
    "",
    canonicalHeaders,
    signedHeaders,
    payloadHash,
  ].join("\n");

  const credentialScope = `${dateStamp}/${env.B2_REGION}/s3/aws4_request`;
  const stringToSign = [
    "AWS4-HMAC-SHA256",
    amzDate,
    credentialScope,
    await sha256Hex(new TextEncoder().encode(canonicalRequest)),
  ].join("\n");

  const signingKey = await getSignatureKey(env.B2_APP_KEY, dateStamp, env.B2_REGION, "s3");
  const signature = toHex(await hmac(signingKey, stringToSign));

  const authorization =
    `AWS4-HMAC-SHA256 Credential=${env.B2_KEY_ID}/${credentialScope}, ` +
    `SignedHeaders=${signedHeaders}, Signature=${signature}`;

  return fetch(`https://${host}${path}`, {
    method: "PUT",
    headers: {
      "Content-Type": contentType,
      "x-amz-content-sha256": payloadHash,
      "x-amz-date": amzDate,
      Authorization: authorization,
    },
    body: bytes,
  });
}

async function sha256Hex(data) {
  const hash = await crypto.subtle.digest("SHA-256", data);
  return toHex(new Uint8Array(hash));
}

async function hmac(key, msg) {
  const keyBytes = typeof key === "string" ? new TextEncoder().encode(key) : key;
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    keyBytes,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const sig = await crypto.subtle.sign("HMAC", cryptoKey, new TextEncoder().encode(msg));
  return new Uint8Array(sig);
}

async function getSignatureKey(secretKey, dateStamp, region, service) {
  const kDate = await hmac("AWS4" + secretKey, dateStamp);
  const kRegion = await hmac(kDate, region);
  const kService = await hmac(kRegion, service);
  return hmac(kService, "aws4_request");
}

function toHex(bytes) {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}
