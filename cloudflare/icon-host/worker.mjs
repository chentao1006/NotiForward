const MAX_BYTES = 256 * 1024;
const PNG_SIGNATURE = [137, 80, 78, 71, 13, 10, 26, 10];
const hex = bytes => Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, "0")).join("");
const digest = data => crypto.subtle.digest("SHA-256", data);
const reply = (message, status) => new Response(message, { status });

async function readLimited(request) {
  if (!request.body) return null;
  const reader = request.body.getReader();
  const parts = [];
  let length = 0;
  while (true) {
    const { value, done } = await reader.read();
    if (done) break;
    length += value.length;
    if (length > MAX_BYTES) { await reader.cancel(); return null; }
    parts.push(value);
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  for (const part of parts) { bytes.set(part, offset); offset += part.length; }
  return bytes;
}

function isIconPNG(bytes) {
  if (bytes.length < 45 || !PNG_SIGNATURE.every((b, i) => bytes[i] === b)) return false;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (view.getUint32(8) !== 13 || view.getUint32(12) !== 0x49484452) return false; // IHDR
  const width = view.getUint32(16), height = view.getUint32(20);
  if (width < 1 || height < 1 || width > 256 || height > 256) return false;
  return view.getUint32(bytes.length - 12) === 0 && view.getUint32(bytes.length - 8) === 0x49454e44; // IEND
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const match = /^\/icons\/([a-f0-9]{64})\.png$/.exec(url.pathname);
    if (!match || url.search) return reply("Not found", 404);
    const key = `icons/${match[1]}.png`;
    if (request.method === "PUT") {
      // A distributed desktop app cannot keep a shared upload secret confidential.
      // Bound this public icon-only endpoint at the edge instead.
      if (!env.UPLOAD_LIMITER) return reply("Upload service is unavailable", 503);
      const { success } = await env.UPLOAD_LIMITER.limit({ key: request.headers.get("CF-Connecting-IP") || "unknown" });
      if (!success) return new Response("Too many icon uploads", { status: 429, headers: { "Retry-After": "60" } });
      if (request.headers.get("Content-Type") !== "image/png") return reply("PNG required", 415);
      if (Number(request.headers.get("Content-Length")) > MAX_BYTES) return reply("Icon too large", 413);
      const bytes = await readLimited(request);
      if (!bytes) return reply("Icon too large or missing", 413);
      if (!isIconPNG(bytes)) return reply("Invalid icon PNG", 400);
      if (hex(await digest(bytes)) !== match[1]) return reply("Content hash mismatch", 400);
      if (!await env.ICONS.head(key)) {
        await env.ICONS.put(key, bytes, {
          httpMetadata: { contentType: "image/png", cacheControl: "public, max-age=31536000, immutable" }
        });
      }
      return Response.json({ url: `${url.origin}/${key}` }, { headers: { "Cache-Control": "no-store" } });
    }
    if (request.method !== "GET" && request.method !== "HEAD") {
      return new Response("Method not allowed", { status: 405, headers: { Allow: "GET, HEAD, PUT" } });
    }
    const object = request.method === "HEAD" ? await env.ICONS.head(key) : await env.ICONS.get(key);
    if (!object) return reply("Not found", 404);
    const headers = new Headers({
      "Content-Type": "image/png", "Content-Length": String(object.size),
      "Cache-Control": "public, max-age=31536000, immutable",
      "X-Content-Type-Options": "nosniff", ETag: `"${match[1]}"`
    });
    if (request.headers.get("If-None-Match") === headers.get("ETag")) {
      headers.delete("Content-Length");
      return new Response(null, { status: 304, headers });
    }
    return new Response(request.method === "HEAD" ? null : object.body, { headers });
  }
};
