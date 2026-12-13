// Profile current_room presence: the green "Room" chip on a profile
// means the user is in a room RIGHT NOW. A stale room_members row
// (app closed / leave missed, heartbeat older than the presence TTL)
// must return current_room null, and the online count must count
// fresh members only. A fresh heartbeat still shows the room.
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
  const secret = "profile-current-room-presence-test-secret";
  const files = {
    async delete() {},
    async put() { return { ok: true }; },
    async get() { return null; },
  };
  const env = { DB, SESSION_SECRET: secret, FILES: files };
  const request = async (path, { method = "GET", body, userId } = {}) => {
    const headers = new Headers();
    if (body != null) headers.set("content-type", "application/json");
    if (userId) headers.set("authorization", `Bearer ${await sessionToken(userId, secret)}`);
    const response = await worker.fetch(new Request(`https://test.invalid${path}`, { method, headers, body: body == null ? undefined : JSON.stringify(body) }), env);
    return { status: response.status, body: await response.json() };
  };
  return { sqlite, request };
}

let publicIdCounter = 7680000;
function makeUser(fx, userId) {
  fx.sqlite.prepare("INSERT INTO users(id,display_name,created_at,updated_at) VALUES(?,?,?,?)").run(userId, userId, Date.now(), Date.now());
  publicIdCounter += 1;
  fx.sqlite.prepare("UPDATE users SET country_code=?, public_id=? WHERE id=?").run("IN", String(publicIdCounter), userId);
}

async function makeRoomWithMembers(fx) {
  makeUser(fx, "owner");
  makeUser(fx, "member");
  makeUser(fx, "viewer");
  const created = await fx.request("/api/rooms", { method: "POST", userId: "owner", body: { owner_user_id: "owner", owner_name: "owner", name: "owner room", seat_count: 12 } });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  const roomId = String(created.body.room_id);
  const joined = await fx.request(`/api/rooms/${roomId}/join`, { method: "POST", userId: "member", body: { user_id: "member", display_name: "member" } });
  assert.equal(joined.status, 200, JSON.stringify(joined.body));
  return roomId;
}

test("stale member heartbeat => profile current_room is null", async () => {
  const fx = await fixture();
  const roomId = await makeRoomWithMembers(fx);
  // Member closed the app long ago: row remains, heartbeat is stale.
  fx.sqlite.prepare("UPDATE room_members SET updated_at=? WHERE room_id=? AND user_id=?").run(Date.now() - 10 * 60 * 1000, roomId, "member");
  const profile = await fx.request("/api/users/member", { userId: "viewer" });
  assert.equal(profile.status, 200, JSON.stringify(profile.body));
  assert.equal(profile.body.current_room ?? null, null);
});

test("fresh member heartbeat => profile current_room present, online counts fresh only", async () => {
  const fx = await fixture();
  const roomId = await makeRoomWithMembers(fx);
  // Owner heartbeat stale, member fresh: room shows, online = 1.
  fx.sqlite.prepare("UPDATE room_members SET updated_at=? WHERE room_id=? AND user_id=?").run(Date.now() - 10 * 60 * 1000, roomId, "owner");
  fx.sqlite.prepare("UPDATE room_members SET updated_at=? WHERE room_id=? AND user_id=?").run(Date.now(), roomId, "member");
  const profile = await fx.request("/api/users/member", { userId: "viewer" });
  assert.equal(profile.status, 200, JSON.stringify(profile.body));
  assert.ok(profile.body.current_room, JSON.stringify(profile.body));
  assert.equal(String(profile.body.current_room.room_id), roomId);
  assert.equal(Number(profile.body.current_room.online), 1);
});
