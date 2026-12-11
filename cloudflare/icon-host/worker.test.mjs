import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import worker from './worker.mjs';

const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=', 'base64');
const hash = data => createHash('sha256').update(data).digest('hex');
const url = `https://icons.example.com/icons/${hash(png)}.png`;
function fixture() {
  const objects = new Map();
  return { UPLOAD_LIMITER: { async limit() { return { success: true }; } }, ICONS: {
    writes: 0,
    async head(key) { const data = objects.get(key); return data ? { size: data.length } : null; },
    async get(key) { const data = objects.get(key); return data ? { size: data.length, body: data } : null; },
    async put(key, data) { this.writes++; objects.set(key, data); }
  } };
}
function put(body = png, target = url, headers = {}) {
  return new Request(target, { method: 'PUT', headers: { 'Content-Type': 'image/png', ...headers }, body });
}

test('zero-configuration upload, anonymous exact-byte download, HEAD, ETag and deduplication', async () => {
  const env = fixture();
  const uploaded = await worker.fetch(put(), env);
  assert.equal(uploaded.status, 200);
  assert.deepEqual(await uploaded.json(), { url });
  assert.equal((await worker.fetch(put(), env)).status, 200);
  assert.equal(env.ICONS.writes, 1);
  const response = await worker.fetch(new Request(url), env);
  assert.equal(response.headers.get('Content-Type'), 'image/png');
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), png);
  const head = await worker.fetch(new Request(url, { method: 'HEAD' }), env);
  assert.equal(head.status, 200);
  assert.equal(await head.text(), '');
  assert.equal(head.headers.get('Content-Length'), String(png.length));
  assert.equal((await worker.fetch(new Request(url, { headers: { 'If-None-Match': `"${hash(png)}"` } }), env)).status, 304);
});

test('rejects invalid routes, oversized uploads and non-icons', async () => {
  const env = fixture();
  assert.equal((await worker.fetch(put(png, url, { 'Content-Type': 'text/html' }), env)).status, 415);
  assert.equal((await worker.fetch(put(Buffer.alloc(262145)), env)).status, 413);
  assert.equal((await worker.fetch(put(Buffer.from('not png')), env)).status, 400);
  const other = new URL(url); other.pathname = `/icons/${'0'.repeat(64)}.png`;
  assert.equal((await worker.fetch(put(png, other), env)).status, 400);
  assert.equal((await worker.fetch(new Request(other), env)).status, 404);
  assert.equal((await worker.fetch(new Request('https://icons.example.com/'), env)).status, 404);
  assert.equal((await worker.fetch(new Request(url, { method: 'DELETE' }), env)).status, 405);
  assert.equal(env.ICONS.writes, 0);
});

test('unconfigured service cannot receive uploads', async () => {
  const env = fixture(); delete env.UPLOAD_LIMITER;
  assert.equal((await worker.fetch(put(), env)).status, 503);
});

test('rate limits public uploads before reading or writing objects', async () => {
  const env = fixture();
  let key;
  env.UPLOAD_LIMITER.limit = async input => { key = input.key; return { success: false }; };
  const response = await worker.fetch(put(png, url, { 'CF-Connecting-IP': '192.0.2.1' }), env);
  assert.equal(response.status, 429);
  assert.equal(response.headers.get('Retry-After'), '60');
  assert.equal(key, '192.0.2.1');
  assert.equal(env.ICONS.writes, 0);
});
