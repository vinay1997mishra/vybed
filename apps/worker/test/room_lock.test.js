// Room lock (Mr. Wrong, 2026-12-13): lock karte hi automatic 4-digit
// password banta hai, owner ko dikhta hai, dusra user wahi dale tabhi
// enter karega. Bina password fail, galat password fail, sahi
// 4-digit pass, unlock par bina password pass — direct join aur
// GCloud gateway (room_lock_check + room_join) dono raste par.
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
  const secret = "room-lock-test-secret";
  const files = {
    async delete() {},
    async put() { return { ok: true }; },
    async get() { return null; },
  };
  const env = { DB, SESSION_SECRET: secret, FILES: files, SERVICE_GATEWAY_KEY: "room-lock-gateway-key" };
  const request = async (path, { method = "GET", body, userId, headers: extra } = {}) => {
    const headers = new Headers(extra || {});
    if (body != null) headers.set("content-type", "application/json");
    if (userId) headers.set("authorization", `Bearer ${await sessionToken(userId, secret)}`);
    const response = await worker.fetch(new Request(`https://test.invalid${path}`, { method, headers, body: body == null ? undefined : JSON.stringify(body) }), env);
    return { status: response.status, body: await response.json() };
  };
  const gateway = (op, params) => request("/api/internal/wallet-gateway", {
    method: "POST",
    headers: { "x-service-key": "room-lock-gateway-key", "x-app-id": "vybed" },
    body: { op, app_id: "vybed", ...params },
  });
  return { sqlite, DB, request, gateway };
}

let publicIdCounter = 8660000;
async function makeUser(fx, userId) {
  fx.sqlite.prepare("INSERT INTO users(id,display_name,created_at,updated_at) VALUES(?,?,?,?)")
    .run(userId, userId, Date.now(), Date.now());
  publicIdCounter += 1;
  fx.sqlite.prepare("UPDATE users SET country_code='IN', public_id=? WHERE id=?")
    .run(String(publicIdCounter), userId);
}

async function makeRoom(fx, ownerId) {
  const created = await fx.request("/api/rooms", {
    method: "POST", userId: ownerId,
    body: { owner_user_id: ownerId, owner_name: ownerId, name: `${ownerId} room`, seat_count: 12 },
  });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  return String(created.body.room_id);
}

function setLocked(fx, roomId, ownerId, locked) {
  return fx.request(`/api/rooms/${roomId}/settings`, {
    method: "POST", userId: ownerId,
    body: { user_id: ownerId, name: `${ownerId} room`, seat_count: 12, locked },
  });
}

function join(fx, roomId, userId, password) {
  return fx.request(`/api/rooms/${roomId}/join`, {
    method: "POST", userId,
    body: { user_id: userId, display_name: userId, ...(password ? { password } : {}) },
  });
}

test("lock par 4-digit password, dusra user bina/galat fail, sahi pass, unlock pass", async () => {
  const fx = await fixture();
  await makeUser(fx, "owner");
  await makeUser(fx, "guest");
  await makeUser(fx, "guest2");
  const roomId = await makeRoom(fx, "owner");

  const locked = await setLocked(fx, roomId, "owner", true);
  assert.equal(locked.status, 200, JSON.stringify(locked.body));
  const code = locked.body.settings.lock_code;
  assert.match(code, /^\d{4}$/, `lock_code 4-digit hona chahiye: ${code}`);

  // Owner ko settings me wahi code dikhega, guest ko nahi.
  const ownerSettings = await fx.request(`/api/rooms/${roomId}/settings`, { userId: "owner" });
  assert.equal(ownerSettings.body.settings.lock_code, code);

  const noPassword = await join(fx, roomId, "guest");
  assert.equal(noPassword.status, 403, JSON.stringify(noPassword.body));
  assert.equal(noPassword.body.error, "room_password_required");

  const wrong = code === "0000" ? "1111" : "0000";
  const wrongPassword = await join(fx, roomId, "guest", wrong);
  assert.equal(wrongPassword.status, 403, JSON.stringify(wrongPassword.body));
  assert.equal(wrongPassword.body.error, "room_password_invalid");

  const right = await join(fx, roomId, "guest", code);
  assert.equal(right.status, 200, JSON.stringify(right.body));
  assert.equal(right.body.ok, true);

  // Gateway raste par bhi wahi rule (GCloud joinRoom room_lock_check).
  const gwNo = await fx.gateway("room_lock_check", { room_id: roomId, user_id: "guest2" });
  assert.equal(gwNo.status, 403, JSON.stringify(gwNo.body));
  assert.equal(gwNo.body.error, "room_password_required");
  const gwWrong = await fx.gateway("room_join", { room_id: roomId, user_id: "guest2", password: wrong });
  assert.equal(gwWrong.status, 403, JSON.stringify(gwWrong.body));
  assert.equal(gwWrong.body.error, "room_password_invalid");
  const gwRight = await fx.gateway("room_join", { room_id: roomId, user_id: "guest2", password: code });
  assert.equal(gwRight.status, 200, JSON.stringify(gwRight.body));

  // Unlock: bina password enter.
  const unlocked = await setLocked(fx, roomId, "owner", false);
  assert.equal(unlocked.status, 200, JSON.stringify(unlocked.body));
  await makeUser(fx, "guest3");
  const afterUnlock = await join(fx, roomId, "guest3");
  assert.equal(afterUnlock.status, 200, JSON.stringify(afterUnlock.body));
  const gwUnlock = await fx.gateway("room_lock_check", { room_id: roomId, user_id: "guest3" });
  assert.equal(gwUnlock.status, 200, JSON.stringify(gwUnlock.body));
  assert.equal(gwUnlock.body.locked, false);
});
