// H5 signed page links: the app mints a random one-time path via
// /api/h5-sign (120s expiry, tied to the logged-in user) and loads the
// page through it. Direct .html access is blocked; only the random path
// serves .html, and only with a valid session token for the same user.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.js";

class D1Mock {
  constructor(database) { this.database = database; }
  prepare(sql) {
    const database = this.database;
    const makeStatement = (values = []) => ({
      bind(...bound) { return makeStatement(bound); },
      async run() { const result = database.prepare(sql).run(...values); return { meta: { changes: Number(result.changes) } }; },
      async first() { return database.prepare(sql).get(...values) ?? null; },
      async all() { return { results: database.prepare(sql).all(...values) }; },
    });
    return makeStatement();
  }
  async batch(statements) {
    this.database.exec("BEGIN");
    try {
      const results = [];
      for (const statement of statements) results.push(await statement.run());
      this.database.exec("COMMIT");
      return results;
    } catch (error) {
      this.database.exec("ROLLBACK");
      throw error;
    }
  }
}

const base64url = (bytes) => Buffer.from(bytes).toString("base64url");
async function sessionToken(userId, secret) {
  const encode = (value) => base64url(Buffer.from(JSON.stringify(value)));
  const input = `${encode({ alg: "HS256", typ: "JWT" })}.${encode({ sub: userId, exp: Math.floor(Date.now() / 1000) + 3600 })}`;
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(input));
  return `${input}.${base64url(signature)}`;
}

const SECRET = "h5-signed-links-test-secret";
const ASSET_SECRET = "h5-test-asset-secret";

async function fixture() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const DB = new D1Mock(sqlite);
  const stored = new Map([
    ["girls-party.html", "<html>game</html>"],
    ["frame.png", "png-bytes"],
  ]);
  const files = {
    async get(key) {
      const body = stored.get(String(key));
      if (body == null) return null;
      return { body, httpEtag: '"h5-test-etag"', writeHttpMetadata() {} };
    },
  };
  const env = { DB, SESSION_SECRET: SECRET, ASSET_AUTH_SECRET: ASSET_SECRET, FILES: files };
  const request = async (path, { method = "GET", userId, token, headers } = {}) => {
    const h = new Headers(headers ?? {});
    if (userId) h.set("authorization", `Bearer ${await sessionToken(userId, SECRET)}`);
    if (token) h.set("authorization", `Bearer ${token}`);
    const response = await worker.fetch(new Request(`https://test.invalid${path}`, { method, headers: h }), env);
    const text = await response.text();
    let body = null;
    try { body = JSON.parse(text); } catch (_) { /* not json */ }
    return { status: response.status, text, body, headers: response.headers };
  };
  return { sqlite, DB, env, request };
}

async function mint(fx, userId, key) {
  return fx.request(`/api/h5-sign?key=${encodeURIComponent(key)}`, { userId });
}

test("sign needs a valid session", async () => {
  const fx = await fixture();
  const res = await fx.request("/api/h5-sign?key=girls-party.html");
  assert.equal(res.status, 401);
});

test("sign rejects keys that are not app H5 pages", async () => {
  const fx = await fixture();
  for (const key of ["evil.html", "../secret.html", "frame.png", "vip/vip2.html", ""]) {
    const res = await mint(fx, "alice", key);
    assert.equal(res.status, 400, key);
  }
});

test("sign returns a random path valid for ~120s", async () => {
  const fx = await fixture();
  const before = Math.floor(Date.now() / 1000);
  const res = await mint(fx, "alice", "girls-party.html");
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.match(res.body.url, new RegExp(`^https://test\\.invalid/assets/${ASSET_SECRET}/h5/[0-9a-f]{32}/girls-party\\.html$`));
  assert.ok(res.body.exp >= before + 115 && res.body.exp <= before + 125, `exp=${res.body.exp} before=${before}`);
  // A second mint gives a different random path for the same page.
  const res2 = await mint(fx, "alice", "girls-party.html");
  assert.notEqual(res2.body.url, res.body.url);
});

test("sign mints the ranking pages", async () => {
  const fx = await fixture();
  for (const key of ["ranking.html", "room-gift-ranking.html"]) {
    const res = await mint(fx, "alice", key);
    assert.equal(res.status, 200, key + ": " + JSON.stringify(res.body));
    assert.match(res.body.url, new RegExp(`^https://test\\.invalid/assets/${ASSET_SECRET}/h5/[0-9a-f]{32}/${key}$`));
  }
});

test("signed link loads the page with the same user's token, no-store", async () => {
  const fx = await fixture();
  const signed = await mint(fx, "alice", "girls-party.html");
  const token = await sessionToken("alice", SECRET);
  const page = await fx.request(new URL(signed.body.url).pathname + `?token=${token}&t=1`);
  assert.equal(page.status, 200, JSON.stringify(page.body));
  assert.equal(page.text, "<html>game</html>");
  assert.equal(page.headers.get("cache-control"), "private, no-store");
});

test("signed link without a token is 403", async () => {
  const fx = await fixture();
  const signed = await mint(fx, "alice", "girls-party.html");
  const page = await fx.request(new URL(signed.body.url).pathname);
  assert.equal(page.status, 403);
});

test("signed link with another user's token is 403", async () => {
  const fx = await fixture();
  const signed = await mint(fx, "alice", "girls-party.html");
  const token = await sessionToken("mallory", SECRET);
  const page = await fx.request(new URL(signed.body.url).pathname + `?token=${token}`);
  assert.equal(page.status, 403);
});

test("signed link with an unknown id is 403", async () => {
  const fx = await fixture();
  const token = await sessionToken("alice", SECRET);
  const page = await fx.request(`/assets/${ASSET_SECRET}/h5/${"0".repeat(32)}/girls-party.html?token=${token}`);
  assert.equal(page.status, 403);
});

test("relative asset under the signed path loads (no token needed)", async () => {
  const fx = await fixture();
  const signed = await mint(fx, "alice", "girls-party.html");
  const assetPath = new URL(signed.body.url).pathname.replace(/girls-party\.html$/, "frame.png");
  const res = await fx.request(assetPath);
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(res.text, "png-bytes");
});

test("another .html page under the same signed id is 403", async () => {
  const fx = await fixture();
  const signed = await mint(fx, "alice", "girls-party.html");
  const token = await sessionToken("alice", SECRET);
  const otherPath = new URL(signed.body.url).pathname.replace(/girls-party\.html$/, "wishing-well.html");
  const res = await fx.request(`${otherPath}?token=${token}`);
  assert.equal(res.status, 403);
});

test("expired signed link is 403", async () => {
  const fx = await fixture();
  const id = "a".repeat(32);
  const past = Math.floor(Date.now() / 1000) - 60;
  fx.sqlite.prepare(
    "INSERT INTO h5_signed_links(id, r2_key, user_id, exp, created_at) VALUES(?,?,?,?,?)"
  ).run(id, "girls-party.html", "alice", past, Date.now());
  const token = await sessionToken("alice", SECRET);
  const page = await fx.request(`/assets/${ASSET_SECRET}/h5/${id}/girls-party.html?token=${token}`);
  assert.equal(page.status, 403);
  const row = fx.sqlite.prepare("SELECT id FROM h5_signed_links WHERE id = ?").get(id);
  assert.equal(row, undefined, "expired link must be deleted");
});

test("direct .html access is blocked even with the asset secret", async () => {
  const fx = await fixture();
  const token = await sessionToken("alice", SECRET);
  const page = await fx.request(`/assets/${ASSET_SECRET}/girls-party.html?token=${token}`);
  assert.equal(page.status, 403);
  const noToken = await fx.request(`/assets/${ASSET_SECRET}/girls-party.html`);
  assert.equal(noToken.status, 403);
});

test("non-HTML assets are unchanged (secret only, no token needed)", async () => {
  const fx = await fixture();
  const res = await fx.request(`/assets/${ASSET_SECRET}/frame.png`);
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(res.text, "png-bytes");
});
