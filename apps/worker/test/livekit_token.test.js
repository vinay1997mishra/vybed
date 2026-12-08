// LiveKit tokens — least privilege, mirroring the seat-token audit (2026-11-22).
// The Worker already had handleLiveKitToken, but it was dead code (never
// routed) and minted full publish rights for everyone. Now /livekit/token
// is routed, honours maintenance mode, validates room_type, and applies
// the same seat-based grants: a seatless party listener can only
// join and subscribe, a direct call is audio-only (never data), seated
// members and the room owner keep full publish rights. The token is a
// standard HS256 JWT (iss = API key, video.room = the room id).
import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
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

// Decode a LiveKit JWT payload and verify its HMAC-SHA-256 signature
// against the API secret (the server only ever mints what it signs).
function decodeLiveKitPayload(token) {
  const parts = String(token).split(".");
  assert.equal(parts.length, 3, "LiveKit token must be a 3-part JWT");
  return JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
}

async function verifyLiveKitSignature(token, secret) {
  const [header, payload, signature] = String(token).split(".");
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify(
    "HMAC", key, Buffer.from(signature, "base64url"),
    new TextEncoder().encode(`${header}.${payload}`),
  );
  assert.equal(ok, true, "LiveKit token signature must verify with the API secret");
}

async function fixture() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const DB = new D1Mock(sqlite);
  const secret = "livekit-token-test-secret";
  const apiKey = "LKtestapikey123";
  const apiSecret = "livekit-test-api-secret";
  const env = {
    DB, SESSION_SECRET: secret,
    LIVEKIT_URL: "ws://127.0.0.1:7880",
    LIVEKIT_API_KEY: apiKey,
    LIVEKIT_API_SECRET: apiSecret,
  };
  async function request(path, { method = "GET", body, token, deviceKey } = {}) {
    const headers = new Headers();
    if (body != null) headers.set("content-type", "application/json");
    if (token) headers.set("authorization", `Bearer ${token}`);
    if (deviceKey) headers.set("x-device-id", deviceKey);
    const response = await worker.fetch(new Request(`https://test.invalid${path}`, { method, headers, body: body == null ? undefined : JSON.stringify(body) }), env);
    return { status: response.status, body: await response.json() };
  }
  const ts = Date.now();
  const insertUser = sqlite.prepare("INSERT INTO users(id,display_name,coins,created_at,updated_at) VALUES(?,?,?,?,?)");
  for (const id of ["owner", "seated", "listener", "caller", "receiver"]) {
    insertUser.run(id, id, 1000000, ts, ts);
  }
  sqlite.prepare(
    "INSERT INTO rooms(id,owner_user_id,name,seat_count,locked,vip_only,country_code,created_at,updated_at) VALUES(?,?,?,?,0,0,'IN',?,?)",
  ).run("room-1", "owner", "room 1", 12, ts, ts);
  const insertMember = sqlite.prepare(
    "INSERT INTO room_members(room_id,user_id,seat_index,mic_muted,joined_at,updated_at) VALUES(?,?,?,?,?,?)",
  );
  insertMember.run("room-1", "owner", null, 1, ts, ts);
  insertMember.run("room-1", "seated", 3, 1, ts, ts);
  insertMember.run("room-1", "listener", null, 1, ts, ts);
  sqlite.prepare(
    "INSERT INTO game_rooms(id,owner_user_id,name,created_at,updated_at) VALUES(?,?,?,?,?)",
  ).run("game-1", "owner", "game 1", ts, ts);
  sqlite.prepare(
    "INSERT INTO game_room_members(room_id,user_id,seat_index,joined_at) VALUES(?,?,?,?)",
  ).run("game-1", "seated", 2, ts);
  sqlite.prepare(
    "INSERT INTO direct_calls(id,caller_user_id,receiver_user_id,state,created_at,updated_at) VALUES(?,?,?,?,?,?)",
  ).run("call-1", "caller", "receiver", "active", ts, ts);
  const tokens = {};
  for (const id of ["owner", "seated", "listener", "caller", "receiver"]) {
    tokens[id] = await sessionToken(id, secret);
  }
  async function mintToken(userId, roomId, roomType) {
    const result = await request("/livekit/token", {
      method: "POST", token: tokens[userId],
      body: { room_id: roomId, room_type: roomType },
    });
    assert.equal(result.status, 200, JSON.stringify(result.body));
    assert.equal(result.body.url, "ws://127.0.0.1:7880");
    assert.equal(result.body.room, roomId);
    assert.equal(result.body.identity, userId);
    assert.ok(Number(result.body.expires_at) > Math.floor(Date.now() / 1000));
    await verifyLiveKitSignature(result.body.token, apiSecret);
    const payload = decodeLiveKitPayload(result.body.token);
    assert.equal(payload.iss, apiKey);
    assert.equal(payload.sub, userId);
    assert.equal(payload.video.room, roomId);
    assert.equal(payload.video.roomJoin, true);
    return payload.video;
  }
  return { sqlite, request, tokens, mintToken, env };
}

test("a seatless party listener can only join and subscribe, never publish", async () => {
  const { mintToken } = await fixture();
  const video = await mintToken("listener", "room-1", "party");
  assert.equal(video.canPublish, false);
  assert.equal(video.canSubscribe, true);
  assert.equal(video.canPublishData, false);
});

test("a seated party member keeps full publish rights", async () => {
  const { mintToken } = await fixture();
  const video = await mintToken("seated", "room-1", "party");
  assert.equal(video.canPublish, true);
  assert.equal(video.canSubscribe, true);
  assert.equal(video.canPublishData, true);
});

test("a seatless room owner keeps full publish rights (the host speaks without a seat)", async () => {
  const { mintToken } = await fixture();
  const video = await mintToken("owner", "room-1", "party");
  assert.equal(video.canPublish, true);
  assert.equal(video.canPublishData, true);
});

test("a direct call gets publish audio but never publish data", async () => {
  const { mintToken } = await fixture();
  const video = await mintToken("caller", "call-call-1", "call");
  assert.equal(video.canPublish, true);
  assert.equal(video.canSubscribe, true);
  assert.equal(video.canPublishData, false);
});

test("a game room member keeps full publish rights (always seated)", async () => {
  const { mintToken } = await fixture();
  const video = await mintToken("seated", "game-1", "game");
  assert.equal(video.canPublish, true);
  assert.equal(video.canPublishData, true);
});

test("a non-member still gets room_membership_required, not a listener token", async () => {
  const { request, tokens } = await fixture();
  const result = await request("/livekit/token", {
    method: "POST", token: tokens.caller,
    body: { room_id: "room-1", room_type: "party" },
  });
  assert.equal(result.status, 403);
  assert.equal(result.body.error, "room_membership_required");
});

test("/livekit/token without a session is unauthorized", async () => {
  const { request } = await fixture();
  const result = await request("/livekit/token", {
    method: "POST",
    body: { room_id: "room-1", room_type: "party" },
  });
  assert.equal(result.status, 401);
  assert.equal(result.body.error, "unauthorized");
});

test("/livekit/token rejects GET with method_not_allowed", async () => {
  const { request, tokens } = await fixture();
  const result = await request("/livekit/token", { token: tokens.seated });
  assert.equal(result.status, 405);
  assert.equal(result.body.error, "method_not_allowed");
});

test("/livekit/token rejects an invalid room_type", async () => {
  const { request, tokens } = await fixture();
  const result = await request("/livekit/token", {
    method: "POST", token: tokens.seated,
    body: { room_id: "room-1", room_type: "bogus" },
  });
  assert.equal(result.status, 400);
  assert.equal(result.body.error, "invalid_room_type");
});

test("/livekit/token honours maintenance mode", async () => {
  const { sqlite, request, tokens } = await fixture();
  sqlite.prepare(
    "INSERT INTO owner_settings(key,value_json,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,updated_at=excluded.updated_at",
  ).run("maintenance", JSON.stringify({ enabled: true, message: "down for work" }), Date.now());
  const down = await request("/livekit/token", {
    method: "POST", token: tokens.seated,
    body: { room_id: "room-1", room_type: "party" },
  });
  assert.equal(down.status, 503);
  assert.equal(down.body.error, "maintenance");
  sqlite.prepare("DELETE FROM owner_settings WHERE key=?").run("maintenance");
  const up = await request("/livekit/token", {
    method: "POST", token: tokens.seated,
    body: { room_id: "room-1", room_type: "party" },
  });
  assert.equal(up.status, 200);
});

test("/livekit/token without LiveKit credentials is voice_not_configured", async () => {
  const { env } = await fixture();
  const { LIVEKIT_URL: _url, LIVEKIT_API_KEY: _key, LIVEKIT_API_SECRET: _secret, ...bareEnv } = env;
  const response = await worker.fetch(new Request("https://test.invalid/livekit/token", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ room_id: "room-1", room_type: "party" }),
  }), bareEnv);
  assert.equal(response.status, 503);
  assert.equal((await response.json()).error, "voice_not_configured");
});
