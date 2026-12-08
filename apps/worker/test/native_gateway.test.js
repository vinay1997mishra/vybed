import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const read = async (path) => readFile(new URL(path, import.meta.url), "utf8");
const worker = await read("../src/index.js");

const gatewayStart = worker.indexOf("Native backend gateway");
assert.ok(gatewayStart >= 0, "gateway block is present");
const gatewayEnd = worker.indexOf("    }\n\n    try {", gatewayStart);
assert.ok(gatewayEnd > gatewayStart, "gateway block end is found");
const gateway = worker.slice(gatewayStart, gatewayEnd);
assert.ok(gateway.length > 1000, "gateway block is present");

// Native backend gateway (Mr. Wrong, 2026-12-08 — Phase A-1, server safe
// rakhna hai): /api/native/* -> backend /api/*. Static checks only — the
// live proof (401 without a session, generic error body) runs against the
// deployed Worker after merge.

test("gateway route exists under /api/native and strips the prefix", () => {
  assert.match(worker, /url\.pathname === "\/api\/native"/);
  assert.match(worker, /url\.pathname\.startsWith\("\/api\/native\/"\)/);
  assert.match(worker, /const upstreamPath = "\/api" \+ url\.pathname\.slice\("\/api\/native"\.length\)/);
});

test("backend origin comes only from the NATIVE_BACKEND_ORIGIN secret", () => {
  assert.match(worker, /env\.NATIVE_BACKEND_ORIGIN/);
  // No literal origin in code: no http(s) URL, no IP-looking string,
  // no port next to the gateway code.
  assert.doesNotMatch(gateway, /https?:\/\//);
  assert.doesNotMatch(gateway, /\b\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}\b/);
  assert.doesNotMatch(gateway, /:8080|:7880/);
});

test("gateway forwards Authorization and body as-is, adds no auth of its own", () => {
  assert.match(gateway, /forwardHeaders\.set\("authorization", authorization\)/);
  assert.match(gateway, /init\.body = await request\.arrayBuffer\(\)/);
  assert.doesNotMatch(gateway, /Bearer/);
});

test("gateway never forwards an upstream error body — only a generic reason", () => {
  // Any non-2xx upstream answer becomes the same generic body; the
  // upstream body is never read or copied into the response.
  assert.match(worker, /return json\(\{ ok: false, error: "failed" \}, \{ status: errorStatus \}\)/);
  assert.match(worker, /const errorStatus = upstream\.status >= 500 \? 502 : upstream\.status/);
  assert.match(worker, /catch \(_\) \{\s*return json\(\{ ok: false, error: "failed" \}, \{ status: 502 \}\)/);
});

test("gateway never forwards upstream headers — only its own generic headers", () => {
  // Success responses rebuild the headers from scratch (content-type +
  // CORS only); no upstream header — server name, address, port or
  // version — can ever reach the app.
  assert.match(worker, /headers: \{ "content-type": contentTypeOut, \.\.\.corsHeaders \}/);
  assert.doesNotMatch(worker, /upstream\.headers\.forEach|new Headers\(upstream\.headers\)/);
});

test("gateway does not clash with existing Worker /api/* routes", () => {
  // The gateway prefix is its own namespace; no existing Worker route
  // lives under /api/native.
  const existingNative = worker.match(/url\.pathname === "\/api\/native[^"]*"/g) ?? [];
  assert.deepEqual(existingNative, [`url.pathname === "/api/native"`]);
});
