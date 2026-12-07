// GET /api/gifts/catalog-meta (disk cache, 2026-12-07): the app keeps the
// full gift catalog on disk and only re-downloads it when this meta
// changes — hash (same giftCatalogVersion() the full catalog returns),
// this user's VIP-gated count, and the last-change stamp.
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

async function fixture() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const DB = new D1Mock(sqlite);
  const secret = "gift-catalog-meta-test-secret";
  const env = { DB, SESSION_SECRET: secret };
  const request = async (path, { method = "GET", body, userId } = {}) => {
    const headers = new Headers();
    if (body != null) headers.set("content-type", "application/json");
    if (userId) headers.set("authorization", `Bearer ${await sessionToken(userId, secret)}`);
    const response = await worker.fetch(new Request(`https://test.invalid${path}`, { method, headers, body: body == null ? undefined : JSON.stringify(body) }), env);
    return { status: response.status, body: await response.json() };
  };
  const now = Date.now();
  sqlite.prepare("INSERT INTO users(id,display_name,created_at,updated_at) VALUES(?,?,?,?)").run("alice", "Alice", now, now);
  const insertGift = (id, price, updatedAt) => sqlite.prepare(
    "INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,json_data,updated_at) VALUES('gift',?,?,1,0,?, ?,?)"
  ).run(id, id, price, JSON.stringify({ emoji: "🌹", category: "normal", asset_key: `${id}.png` }), updatedAt);
  return { request, insertGift, sqlite };
}

test("GET /api/gifts/catalog-meta without a session is rejected", async () => {
  const { request } = await fixture();
  const result = await request("/api/gifts/catalog-meta?user_id=alice");
  assert.equal(result.status, 401);
  assert.equal(result.body.error, "unauthorized");
});

test("GET /api/gifts/catalog-meta returns hash, count and updated_at", async () => {
  const { request } = await fixture();
  const result = await request("/api/gifts/catalog-meta?user_id=alice", { userId: "alice" });
  assert.equal(result.status, 200, JSON.stringify(result.body));
  assert.equal(result.body.ok, true);
  assert.match(result.body.hash, /^[0-9a-f]{64}$/);
  assert.equal(result.body.count, 0);
  assert.equal(typeof result.body.updated_at, "number");
});

test("adding a gift changes the meta hash and count", async () => {
  const { request, insertGift } = await fixture();
  const before = await request("/api/gifts/catalog-meta?user_id=alice", { userId: "alice" });
  assert.equal(before.body.count, 0);
  insertGift("test-rose", 100, Date.now());
  const after = await request("/api/gifts/catalog-meta?user_id=alice", { userId: "alice" });
  assert.equal(after.status, 200, JSON.stringify(after.body));
  assert.equal(after.body.count, 1);
  assert.notEqual(after.body.hash, before.body.hash);
  assert.ok(after.body.updated_at >= before.body.updated_at);
});

test("changing a gift price changes the meta hash, count stays", async () => {
  const { request, insertGift, sqlite } = await fixture();
  insertGift("test-rose", 100, Date.now());
  const before = await request("/api/gifts/catalog-meta?user_id=alice", { userId: "alice" });
  sqlite.prepare("UPDATE owner_catalog SET price_coins=?, updated_at=? WHERE kind='gift' AND id='test-rose'").run(250, Date.now() + 1000);
  const after = await request("/api/gifts/catalog-meta?user_id=alice", { userId: "alice" });
  assert.equal(after.body.count, 1);
  assert.notEqual(after.body.hash, before.body.hash);
});

test("meta count matches the full catalog length", async () => {
  const { request, insertGift } = await fixture();
  insertGift("test-rose", 100, Date.now());
  insertGift("test-crown", 5000, Date.now());
  const meta = await request("/api/gifts/catalog-meta?user_id=alice", { userId: "alice" });
  const catalog = await request("/api/gifts/catalog?user_id=alice", { userId: "alice" });
  assert.equal(catalog.status, 200, JSON.stringify(catalog.body));
  assert.equal(meta.body.count, catalog.body.gifts.length);
  assert.equal(meta.body.hash, catalog.body.catalog_version);
});
