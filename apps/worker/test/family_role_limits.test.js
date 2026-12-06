// Family role limits by level (Mr. Wrong, 2026-12-06; Lv.1 corrected
// same day: 0 managers / 1 admin). Appointing a manager/admin is
// allowed only while the current count is below the max for the
// family's current level — the row for the highest threshold the level
// has crossed. Demoting to member (or re-setting the same role) is
// never limited.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.js";
import { FAMILY_LEVEL_EXP } from "../src/family_rules.js";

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
  sqlite.exec(`CREATE TABLE IF NOT EXISTS owner_user_devices (
    device_key TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    last_seen_at INTEGER NOT NULL
  )`);
  const DB = new D1Mock(sqlite);
  const secret = "family-role-limits-test-secret";
  const files = {
    deleted: [],
    async delete(key) { this.deleted.push(String(key)); },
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
  return { sqlite, DB, request, files };
}

let publicIdCounter = 7880000;
let familyCounter = 0;
async function makeUser(fx, userId, { coins = 100000, vipLevel = 0, country = "IN" } = {}) {
  const { sqlite } = fx;
  sqlite.prepare("INSERT INTO users(id,display_name,created_at,updated_at) VALUES(?,?,?,?)").run(userId, userId, Date.now(), Date.now());
  publicIdCounter += 1;
  sqlite.prepare("UPDATE users SET vip_level=?, coins=?, country_code=?, public_id=? WHERE id=?").run(vipLevel, coins, country, String(publicIdCounter), userId);
  return { userId, publicId: String(publicIdCounter) };
}

async function makeFamily(fx, leaderId, overrides = {}) {
  await makeUser(fx, leaderId, { coins: 200000000 });
  familyCounter += 1;
  const created = await fx.request("/api/family/create", {
    method: "POST",
    userId: leaderId,
    body: {
      user_id: leaderId,
      name: `FAMILY ${familyCounter}`,
      tag: `FAM${familyCounter}`,
      logo_key: "family-logos/demo-logo.jpg",
      approval_required: false,
      ...overrides,
    },
  });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  return created.body.family_id;
}

// Set the family's EXP directly so its level is exactly `level`
// (FAMILY_LEVEL_EXP[level - 1] is the EXP needed to BE that level).
function setFamilyLevel(fx, familyId, level) {
  fx.sqlite.prepare("UPDATE families SET experience=? WHERE id=?").run(FAMILY_LEVEL_EXP[level - 1], familyId);
}

async function joinFamily(fx, userId, familyId) {
  await makeUser(fx, userId, { coins: 1000 });
  const joined = await fx.request("/api/family/join-request", {
    method: "POST",
    userId,
    body: { user_id: userId, family_id: familyId },
  });
  assert.equal(joined.status, 200, JSON.stringify(joined.body));
}

async function setRoleApi(fx, actorId, targetId, role) {
  return fx.request("/api/family/admin", {
    method: "POST",
    userId: actorId,
    body: { user_id: actorId, target_user_id: targetId, role },
  });
}

function roleOf(fx, familyId, userId) {
  return fx.sqlite.prepare(
    "SELECT role FROM family_members WHERE family_id=? AND user_id=?",
  ).get(familyId, userId)?.role ?? null;
}

// Join `count` members (ids `${prefix}1`..`${prefix}N`) and return them.
async function addMembers(fx, familyId, prefix, count) {
  const ids = [];
  for (let i = 1; i <= count; i += 1) {
    const id = `${prefix}${i}`;
    await joinFamily(fx, id, familyId);
    ids.push(id);
  }
  return ids;
}

async function expectRoleOk(fx, leaderId, familyId, userId, role) {
  const res = await setRoleApi(fx, leaderId, userId, role);
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(roleOf(fx, familyId, userId), role);
}

async function expectRoleLimit(fx, leaderId, familyId, userId, role, error) {
  const res = await setRoleApi(fx, leaderId, userId, role);
  assert.equal(res.status, 400, JSON.stringify(res.body));
  assert.equal(res.body.error, error);
  assert.equal(roleOf(fx, familyId, userId), "member");
}

test("Lv.1: 1 admin OK, 2nd admin fails; manager fails", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "l1-leader");
  const members = await addMembers(fx, familyId, "l1-user", 3);
  // Lv.1 allows 0 managers.
  await expectRoleLimit(fx, "l1-leader", familyId, members[0], "manager", "family_manager_limit");
  // Lv.1 allows exactly 1 admin.
  await expectRoleOk(fx, "l1-leader", familyId, members[1], "admin");
  await expectRoleLimit(fx, "l1-leader", familyId, members[2], "admin", "family_admin_limit");
});

test("Lv.2: 1 manager OK, 2nd fails; 3 admins OK, 4th fails", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "l2-leader");
  setFamilyLevel(fx, familyId, 2);
  const members = await addMembers(fx, familyId, "l2-user", 6);
  await expectRoleOk(fx, "l2-leader", familyId, members[0], "manager");
  await expectRoleLimit(fx, "l2-leader", familyId, members[1], "manager", "family_manager_limit");
  for (const userId of members.slice(2, 5)) {
    await expectRoleOk(fx, "l2-leader", familyId, userId, "admin");
  }
  await expectRoleLimit(fx, "l2-leader", familyId, members[5], "admin", "family_admin_limit");
});

test("Lv.7 uses the Lv.5 row: 2 managers OK, 3rd fails", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "l7-leader");
  setFamilyLevel(fx, familyId, 7);
  const members = await addMembers(fx, familyId, "l7-user", 3);
  await expectRoleOk(fx, "l7-leader", familyId, members[0], "manager");
  await expectRoleOk(fx, "l7-leader", familyId, members[1], "manager");
  await expectRoleLimit(fx, "l7-leader", familyId, members[2], "manager", "family_manager_limit");
});

test("Lv.12 uses the Lv.10 row: 3 managers / 10 admins OK, 4th / 11th fail", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "l12-leader");
  setFamilyLevel(fx, familyId, 12);
  const members = await addMembers(fx, familyId, "l12-user", 15);
  for (const userId of members.slice(0, 3)) {
    await expectRoleOk(fx, "l12-leader", familyId, userId, "manager");
  }
  await expectRoleLimit(fx, "l12-leader", familyId, members[3], "manager", "family_manager_limit");
  for (const userId of members.slice(4, 14)) {
    await expectRoleOk(fx, "l12-leader", familyId, userId, "admin");
  }
  await expectRoleLimit(fx, "l12-leader", familyId, members[14], "admin", "family_admin_limit");
});

test("demoting to member and re-setting the same role never hit the limit", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "ld-leader");
  setFamilyLevel(fx, familyId, 2);
  const members = await addMembers(fx, familyId, "ld-user", 2);
  // Lv.2 allows exactly 1 manager: appoint him, then demote him.
  await expectRoleOk(fx, "ld-leader", familyId, members[0], "manager");
  const demoted = await setRoleApi(fx, "ld-leader", members[0], "member");
  assert.equal(demoted.status, 200, JSON.stringify(demoted.body));
  assert.equal(roleOf(fx, familyId, members[0]), "member");
  // The freed slot can be used again.
  await expectRoleOk(fx, "ld-leader", familyId, members[1], "manager");
  // Re-setting the same role on the same user skips the limit check
  // even though the manager slot is now full.
  const same = await setRoleApi(fx, "ld-leader", members[1], "manager");
  assert.equal(same.status, 200, JSON.stringify(same.body));
  assert.equal(roleOf(fx, familyId, members[1]), "manager");
  // Same for admin at the Lv.1 limit of 1.
  const fx1 = await fixture();
  const family1 = await makeFamily(fx1, "ld1-leader");
  const one = await addMembers(fx1, family1, "ld1-user", 1);
  await expectRoleOk(fx1, "ld1-leader", family1, one[0], "admin");
  const sameAdmin = await setRoleApi(fx1, "ld1-leader", one[0], "admin");
  assert.equal(sameAdmin.status, 200, JSON.stringify(sameAdmin.body));
  assert.equal(roleOf(fx1, family1, one[0]), "admin");
});

test("Lv.50: 10 managers and 30 admins all fit", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "l50-leader");
  setFamilyLevel(fx, familyId, 50);
  const members = await addMembers(fx, familyId, "l50-user", 40);
  for (const userId of members.slice(0, 10)) {
    await expectRoleOk(fx, "l50-leader", familyId, userId, "manager");
  }
  for (const userId of members.slice(10, 40)) {
    await expectRoleOk(fx, "l50-leader", familyId, userId, "admin");
  }
});
