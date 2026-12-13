// Room Speaker (2026-12-13): POST /api/owner/listen-token is
// owner-only, resolves the user's current room from room_members,
// 404s user_not_in_room when absent, and mints a subscribe-only
// 15-minute LiveKit token. No voice is recorded or stored.
import test from "node:test";
import assert from "node:assert/strict";
import { createHash, createHmac } from "node:crypto";
import { DatabaseSync } from "node:sqlite";
import { readFile } from "node:fs/promises";

let moduleCounter = 0;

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

const OWNER_TOKEN = "owner-test-token";
const sha256 = (value) => createHash("sha256").update(String(value)).digest("hex");

async function setup() {
  const { handleOwnerApi } = await import(
    `../src/owner_api.js?fresh=${++moduleCounter}`
  );
  const db = new D1Mock(new DatabaseSync(":memory:"));
  const env = {
    DB: db,
    OWNER_ADMIN_TOKEN: OWNER_TOKEN,
    LIVEKIT_URL: "wss://voice.example.test",
    LIVEKIT_API_KEY: "test-key",
    LIVEKIT_API_SECRET: "test-secret",
  };
  await handleOwnerApi(
    new Request("https://owner.test/api/owner/session"),
    env,
    new URL("https://owner.test/api/owner/session"),
  );
  const nowMs = Date.now();
  await db.prepare(
    "INSERT INTO users(id,public_id,display_name,role,coins,diamonds,vip_level,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)"
  ).bind("u-in", "91000001", "In Room", "user", 0, 0, 0, nowMs, nowMs).run();
  await db.prepare(
    "INSERT INTO users(id,public_id,display_name,role,coins,diamonds,vip_level,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?,?)"
  ).bind("u-out", "91000002", "No Room", "user", 0, 0, 0, nowMs, nowMs).run();
  await db.prepare(
    "INSERT INTO rooms(id,owner_user_id,name,seat_count,locked,created_at,updated_at) VALUES(?,?,?,?,?,?,?)"
  ).bind("room-1", "u-in", "Party Room", 12, 0, nowMs, nowMs).run();
  await db.prepare(
    "INSERT INTO room_members(room_id,user_id,seat_index,mic_muted,joined_at,updated_at) VALUES(?,?,?,?,?,?)"
  ).bind("room-1", "u-in", 0, 0, nowMs, nowMs).run();

  async function call(body, token = OWNER_TOKEN) {
    const headers = { "content-type": "application/json" };
    if (token) headers.authorization = `Bearer ${token}`;
    const response = await handleOwnerApi(
      new Request("https://owner.test/api/owner/listen-token", {
        method: "POST", headers, body: JSON.stringify(body),
      }),
      env,
      new URL("https://owner.test/api/owner/listen-token"),
    );
    return { status: response.status, body: await response.json() };
  }
  return { db, env, call };
}

test("listen-token: no auth is 401", async () => {
  const { call } = await setup();
  const res = await call({ user_id: "91000001" }, null);
  assert.equal(res.status, 401);
});

test("listen-token: staff is 403 owner_only", async () => {
  const { db, call } = await setup();
  const nowMs = Date.now();
  await db.prepare(
    `INSERT INTO owner_staff(id,display_name,role,token_hash,email,password_salt,password_hash,password_iterations,permissions_json,enabled,created_at,updated_at)
     VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`
  ).bind("s1", "Staff", "admin", sha256("legacy-s1"), "", "", "", 120000, "[]", 1, nowMs, nowMs).run();
  await db.prepare(
    "INSERT INTO owner_staff_sessions(token_hash,staff_id,created_at,expires_at,last_used_at) VALUES(?,?,?,?,?)"
  ).bind(sha256("staff-token"), "s1", nowMs, nowMs + 86400000, nowMs).run();
  const res = await call({ user_id: "91000001" }, "staff-token");
  assert.equal(res.status, 403);
  assert.equal(res.body.error, "owner_only");
});

test("listen-token: user in no room is 404 user_not_in_room", async () => {
  const { call } = await setup();
  const res = await call({ user_id: "91000002" });
  assert.equal(res.status, 404);
  assert.equal(res.body.error, "user_not_in_room");
});

test("listen-token: owner gets subscribe-only 15min token for current room + audit", async () => {
  const { db, call } = await setup();
  const res = await call({ user_id: "91000001" });
  assert.equal(res.status, 200);
  assert.equal(res.body.room, "room-1");
  assert.equal(res.body.server_url, "wss://voice.example.test");
  const [head, payload, signature] = res.body.token.split(".");
  const expected = createHmac("sha256", "test-secret")
    .update(`${head}.${payload}`).digest("base64url");
  assert.equal(signature, expected);
  const claims = JSON.parse(Buffer.from(payload, "base64url").toString());
  assert.equal(claims.iss, "test-key");
  assert.equal(claims.exp - claims.nbf, 15 * 60 + 5);
  assert.deepEqual(claims.video, {
    room: "room-1",
    roomJoin: true,
    canPublish: false,
    canSubscribe: true,
    canPublishData: false,
  });
  const audit = await db.prepare(
    "SELECT action, target_id FROM owner_audit WHERE action='room_speaker_listen'"
  ).first();
  assert.equal(audit.target_id, "u-in");
});

test("panel has exactly one Room Speaker section wired to listen-token", async () => {
  const html = await readFile(new URL("../../owner_panel/index.html", import.meta.url), "utf8");
  const js = await readFile(new URL("../../owner_panel/app.js", import.meta.url), "utf8");
  assert.equal(html.split("Room Speaker — Live Voice").length - 1, 1);
  assert.equal(html.split('id="speakerBtn"').length - 1, 1);
  assert.ok(html.includes("livekit-client@2"));
  assert.ok(js.includes('"/api/owner/listen-token"'));
  assert.ok(js.includes("ActiveSpeakersChanged"));
  assert.ok(js.includes("user_not_in_room"));
});
