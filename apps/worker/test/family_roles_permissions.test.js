// Family roles + permissions (2026-12-06): hierarchy
// leader > manager > admin > member. Owner can set any role; a manager
// can only toggle member <-> admin; admin/member set no roles. Approve
// is leader/manager/admin, reject is leader/manager only. Manager can
// remove member/admin, admin only member. One user = one family.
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
  const secret = "family-roles-test-secret";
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

let publicIdCounter = 7660000;
let familyCounter = 0;
async function makeUser(fx, userId, { coins = 100000, vipLevel = 0, country = "IN" } = {}) {
  const { sqlite } = fx;
  sqlite.prepare("INSERT INTO users(id,display_name,created_at,updated_at) VALUES(?,?,?,?)").run(userId, userId, Date.now(), Date.now());
  publicIdCounter += 1;
  sqlite.prepare("UPDATE users SET vip_level=?, coins=?, country_code=?, public_id=? WHERE id=?").run(vipLevel, coins, country, String(publicIdCounter), userId);
  return { userId, publicId: String(publicIdCounter) };
}

async function createFamily(fx, userId, overrides = {}) {
  familyCounter += 1;
  return fx.request("/api/family/create", {
    method: "POST",
    userId,
    body: {
      user_id: userId,
      name: `FAMILY ${familyCounter}`,
      tag: `FAM${familyCounter}`,
      logo_key: "family-logos/demo-logo.jpg",
      ...overrides,
    },
  });
}

async function makeFamily(fx, leaderId, overrides = {}) {
  await makeUser(fx, leaderId, { coins: 200000000 });
  const created = await createFamily(fx, leaderId, overrides);
  assert.equal(created.status, 201, JSON.stringify(created.body));
  return created.body.family_id;
}

async function familyState(fx, userId) {
  return fx.request(`/api/family?user_id=${encodeURIComponent(userId)}`, {
    method: "GET",
    userId,
  });
}

function setRoleDb(fx, familyId, userId, role) {
  fx.sqlite.prepare(
    "UPDATE family_members SET role=? WHERE family_id=? AND user_id=?",
  ).run(role, familyId, userId);
}

function roleOf(fx, familyId, userId) {
  return fx.sqlite.prepare(
    "SELECT role FROM family_members WHERE family_id=? AND user_id=?",
  ).get(familyId, userId)?.role ?? null;
}

async function joinFamily(fx, userId, familyId) {
  await makeUser(fx, userId, { coins: 1000 });
  return fx.request("/api/family/join-request", {
    method: "POST",
    userId,
    body: { user_id: userId, family_id: familyId },
  });
}

async function setRoleApi(fx, actorId, targetId, body) {
  return fx.request("/api/family/admin", {
    method: "POST",
    userId: actorId,
    body: { user_id: actorId, target_user_id: targetId, ...body },
  });
}

async function resolveApi(fx, actorId, targetId, approve) {
  return fx.request("/api/family/join-request/resolve", {
    method: "POST",
    userId: actorId,
    body: { user_id: actorId, target_user_id: targetId, approve },
  });
}

async function removeApi(fx, actorId, targetId) {
  return fx.request("/api/family/member/remove", {
    method: "POST",
    userId: actorId,
    body: { user_id: actorId, target_user_id: targetId },
  });
}

async function noticeApi(fx, actorId, notice) {
  return fx.request("/api/family/notice", {
    method: "POST",
    userId: actorId,
    body: { user_id: actorId, notice },
  });
}

function setLastSeen(fx, userId, daysAgo) {
  fx.sqlite.prepare(
    "INSERT INTO owner_user_devices(device_key,user_id,last_seen_at) VALUES(?,?,?)",
  ).run(`device-${userId}`, userId, Date.now() - daysAgo * 24 * 60 * 60 * 1000);
}

// Open family (direct join) with leader + one manager + one admin + one member.
// The family is set to Lv.10 (3 managers / 10 admins) so the role-setting
// tests below can appoint via the API without hitting the level limits
// (a fresh Lv.1 family allows 0 managers / 1 admin).
async function makeFamilyWithRoles(fx, leaderId = "r-leader") {
  const familyId = await makeFamily(fx, leaderId, { approval_required: false });
  fx.sqlite.prepare("UPDATE families SET experience=? WHERE id=?").run(FAMILY_LEVEL_EXP[9], familyId);
  for (const userId of ["r-manager", "r-admin", "r-member"]) {
    const joined = await joinFamily(fx, userId, familyId);
    assert.equal(joined.status, 200, JSON.stringify(joined.body));
  }
  setRoleDb(fx, familyId, "r-manager", "manager");
  setRoleDb(fx, familyId, "r-admin", "admin");
  return familyId;
}

test("member list is ordered leader, manager, admin, member", async () => {
  const fx = await fixture();
  const familyId = await makeFamilyWithRoles(fx);
  const state = await familyState(fx, "r-leader");
  assert.equal(state.status, 200, JSON.stringify(state.body));
  const roles = state.body.members.map((m) => `${m.user_id}:${m.role}`);
  assert.deepEqual(roles, [
    "r-leader:leader",
    "r-manager:manager",
    "r-admin:admin",
    "r-member:member",
  ]);
  assert.equal(familyId, state.body.family.id);
});

test("manager sees join requests, plain member does not", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "v-leader");
  await makeUser(fx, "v-manager", { coins: 1000 });
  await makeUser(fx, "v-member", { coins: 1000 });
  // Direct-join family would skip requests: use the approval family,
  // so join them via pending request + leader approve.
  for (const userId of ["v-manager", "v-member"]) {
    const req = await fx.request("/api/family/join-request", {
      method: "POST", userId, body: { user_id: userId, family_id: familyId },
    });
    assert.equal(req.status, 200, JSON.stringify(req.body));
    const ok = await resolveApi(fx, "v-leader", userId, true);
    assert.equal(ok.status, 200, JSON.stringify(ok.body));
  }
  setRoleDb(fx, familyId, "v-manager", "manager");
  await makeUser(fx, "v-waiter", { coins: 1000 });
  const requested = await fx.request("/api/family/join-request", {
    method: "POST", userId: "v-waiter", body: { user_id: "v-waiter", family_id: familyId },
  });
  assert.equal(requested.status, 200, JSON.stringify(requested.body));
  const asManager = await familyState(fx, "v-manager");
  assert.equal(asManager.body.join_requests?.length, 1);
  assert.equal(asManager.body.join_requests[0]?.user_id, "v-waiter");
  const asMember = await familyState(fx, "v-member");
  assert.equal(asMember.body.join_requests?.length, 0);
});

test("approve: leader, manager and admin can approve; member cannot", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "a-leader");
  await makeUser(fx, "a-manager", { coins: 1000 });
  await makeUser(fx, "a-admin", { coins: 1000 });
  await makeUser(fx, "a-member", { coins: 1000 });
  for (const userId of ["a-manager", "a-admin", "a-member"]) {
    const req = await fx.request("/api/family/join-request", {
      method: "POST", userId, body: { user_id: userId, family_id: familyId },
    });
    assert.equal(req.status, 200, JSON.stringify(req.body));
    const ok = await resolveApi(fx, "a-leader", userId, true);
    assert.equal(ok.status, 200, JSON.stringify(ok.body));
  }
  setRoleDb(fx, familyId, "a-manager", "manager");
  setRoleDb(fx, familyId, "a-admin", "admin");
  // Admin approves.
  await makeUser(fx, "a-w1", { coins: 1000 });
  await fx.request("/api/family/join-request", {
    method: "POST", userId: "a-w1", body: { user_id: "a-w1", family_id: familyId },
  });
  const byAdmin = await resolveApi(fx, "a-admin", "a-w1", true);
  assert.equal(byAdmin.status, 200, JSON.stringify(byAdmin.body));
  assert.equal(byAdmin.body.approved, true);
  assert.equal(roleOf(fx, familyId, "a-w1"), "member");
  // Manager approves.
  await makeUser(fx, "a-w2", { coins: 1000 });
  await fx.request("/api/family/join-request", {
    method: "POST", userId: "a-w2", body: { user_id: "a-w2", family_id: familyId },
  });
  const byManager = await resolveApi(fx, "a-manager", "a-w2", true);
  assert.equal(byManager.status, 200, JSON.stringify(byManager.body));
  assert.equal(roleOf(fx, familyId, "a-w2"), "member");
  // Member cannot approve.
  await makeUser(fx, "a-w3", { coins: 1000 });
  await fx.request("/api/family/join-request", {
    method: "POST", userId: "a-w3", body: { user_id: "a-w3", family_id: familyId },
  });
  const byMember = await resolveApi(fx, "a-member", "a-w3", true);
  assert.equal(byMember.status, 400, JSON.stringify(byMember.body));
  assert.equal(byMember.body.error, "family_admin_required");
});

test("reject: admin cannot reject, manager and leader can", async () => {
  const fx = await fixture();
  // Approval-required family: members join via request + leader approve.
  const familyId = await makeFamily(fx, "j-leader");
  for (const userId of ["r-manager", "r-admin", "r-member"]) {
    await makeUser(fx, userId, { coins: 1000 });
    await fx.request("/api/family/join-request", {
      method: "POST", userId, body: { user_id: userId, family_id: familyId },
    });
    const ok = await resolveApi(fx, "j-leader", userId, true);
    assert.equal(ok.status, 200, JSON.stringify(ok.body));
  }
  setRoleDb(fx, familyId, "r-manager", "manager");
  setRoleDb(fx, familyId, "r-admin", "admin");
  await makeUser(fx, "j-waiter", { coins: 1000 });
  await fx.request("/api/family/join-request", {
    method: "POST", userId: "j-waiter", body: { user_id: "j-waiter", family_id: familyId },
  });
  // Admin reject is refused and the request stays pending.
  const byAdmin = await resolveApi(fx, "r-admin", "j-waiter", false);
  assert.equal(byAdmin.status, 400, JSON.stringify(byAdmin.body));
  assert.equal(byAdmin.body.error, "family_permission_required");
  const stillThere = await familyState(fx, "j-leader");
  assert.equal(stillThere.body.join_requests?.length, 1);
  // Manager reject works.
  const byManager = await resolveApi(fx, "r-manager", "j-waiter", false);
  assert.equal(byManager.status, 200, JSON.stringify(byManager.body));
  assert.equal(byManager.body.approved, false);
  assert.equal(roleOf(fx, familyId, "j-waiter"), null);
  const gone = await familyState(fx, "j-leader");
  assert.equal(gone.body.join_requests?.length, 0);
});

test("join resolve is scoped to the actor's own family", async () => {
  const fx = await fixture();
  const familyA = await makeFamily(fx, "s-leader-a");
  const familyB = await makeFamily(fx, "s-leader-b", { name: "OTHER FAMILY", tag: "OTHER" });
  await makeUser(fx, "s-waiter", { coins: 1000 });
  await fx.request("/api/family/join-request", {
    method: "POST", userId: "s-waiter", body: { user_id: "s-waiter", family_id: familyB },
  });
  // Leader of A cannot resolve a request made to B.
  const cross = await resolveApi(fx, "s-leader-a", "s-waiter", true);
  assert.equal(cross.status, 400, JSON.stringify(cross.body));
  assert.equal(cross.body.error, "family_join_request_not_found");
  assert.equal(roleOf(fx, familyB, "s-waiter"), null);
});

test("leader can appoint manager and demote manager to member", async () => {
  const fx = await fixture();
  const familyId = await makeFamilyWithRoles(fx, "m-leader");
  const made = await setRoleApi(fx, "m-leader", "r-member", { role: "manager" });
  assert.equal(made.status, 200, JSON.stringify(made.body));
  assert.equal(made.body.role, "manager");
  assert.equal(roleOf(fx, familyId, "r-member"), "manager");
  const demoted = await setRoleApi(fx, "m-leader", "r-member", { role: "member" });
  assert.equal(demoted.status, 200, JSON.stringify(demoted.body));
  assert.equal(roleOf(fx, familyId, "r-member"), "member");
});

test("manager can only toggle member <-> admin", async () => {
  const fx = await fixture();
  const familyId = await makeFamilyWithRoles(fx, "t-leader");
  // Manager promotes member to admin.
  const promoted = await setRoleApi(fx, "r-manager", "r-member", { role: "admin" });
  assert.equal(promoted.status, 200, JSON.stringify(promoted.body));
  assert.equal(roleOf(fx, familyId, "r-member"), "admin");
  // Manager demotes admin back to member.
  const demoted = await setRoleApi(fx, "r-manager", "r-member", { role: "member" });
  assert.equal(demoted.status, 200, JSON.stringify(demoted.body));
  assert.equal(roleOf(fx, familyId, "r-member"), "member");
  // Manager cannot appoint a manager.
  const makeManager = await setRoleApi(fx, "r-manager", "r-member", { role: "manager" });
  assert.equal(makeManager.status, 400, JSON.stringify(makeManager.body));
  assert.equal(makeManager.body.error, "family_permission_required");
  // Manager cannot touch another manager.
  await joinFamily(fx, "t-manager2", familyId);
  setRoleDb(fx, familyId, "t-manager2", "manager");
  const touchManager = await setRoleApi(fx, "r-manager", "t-manager2", { role: "member" });
  assert.equal(touchManager.status, 400, JSON.stringify(touchManager.body));
  assert.equal(touchManager.body.error, "family_permission_required");
  assert.equal(roleOf(fx, familyId, "t-manager2"), "manager");
  // Manager cannot touch the leader.
  const touchLeader = await setRoleApi(fx, "r-manager", "t-leader", { role: "member" });
  assert.equal(touchLeader.status, 400, JSON.stringify(touchLeader.body));
  assert.equal(touchLeader.body.error, "invalid_family_member");
});

test("admin and member cannot set any role; self-target and bad role fail", async () => {
  const fx = await fixture();
  const familyId = await makeFamilyWithRoles(fx, "p-leader");
  const byAdmin = await setRoleApi(fx, "r-admin", "r-member", { role: "admin" });
  assert.equal(byAdmin.status, 400, JSON.stringify(byAdmin.body));
  assert.equal(byAdmin.body.error, "family_permission_required");
  const byMember = await setRoleApi(fx, "r-member", "r-admin", { role: "member" });
  assert.equal(byMember.status, 400, JSON.stringify(byMember.body));
  assert.equal(byMember.body.error, "family_permission_required");
  // Nobody can set their own role.
  const self = await setRoleApi(fx, "p-leader", "p-leader", { role: "admin" });
  assert.equal(self.status, 400, JSON.stringify(self.body));
  assert.equal(self.body.error, "invalid_family_member");
  assert.equal(roleOf(fx, familyId, "p-leader"), "leader");
  // Unknown role value.
  const bad = await setRoleApi(fx, "p-leader", "r-member", { role: "superadmin" });
  assert.equal(bad.status, 400, JSON.stringify(bad.body));
  assert.equal(bad.body.error, "invalid_family_role");
  assert.equal(roleOf(fx, familyId, "r-member"), "member");
});

test("role set is scoped to the actor's own family", async () => {
  const fx = await fixture();
  const familyA = await makeFamily(fx, "c-leader-a");
  const familyB = await makeFamily(fx, "c-leader-b", { name: "OTHER FAMILY", tag: "OTHER", approval_required: false });
  await joinFamily(fx, "c-member-b", familyB);
  const cross = await setRoleApi(fx, "c-leader-a", "c-member-b", { role: "admin" });
  assert.equal(cross.status, 400, JSON.stringify(cross.body));
  assert.equal(cross.body.error, "invalid_family_member");
  assert.equal(roleOf(fx, familyB, "c-member-b"), "member");
  assert.equal(familyA, familyA);
});

test("old boolean body.admin still works on /api/family/admin", async () => {
  const fx = await fixture();
  const familyId = await makeFamilyWithRoles(fx, "b-leader");
  const made = await setRoleApi(fx, "b-leader", "r-member", { admin: true });
  assert.equal(made.status, 200, JSON.stringify(made.body));
  assert.equal(made.body.role, "admin");
  assert.equal(roleOf(fx, familyId, "r-member"), "admin");
  const removed = await setRoleApi(fx, "b-leader", "r-member", { admin: false });
  assert.equal(removed.status, 200, JSON.stringify(removed.body));
  assert.equal(removed.body.role, "member");
  // body.role wins over body.admin when both are sent.
  const both = await setRoleApi(fx, "b-leader", "r-member", { role: "manager", admin: true });
  assert.equal(both.status, 200, JSON.stringify(both.body));
  assert.equal(both.body.role, "manager");
});

test("role limits: Lv.1 family allows 1 admin, no manager; 2nd admin fails", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "d-leader", { approval_required: false });
  // Fresh family is Lv.1: 0 managers / 1 admin.
  for (let i = 1; i <= 3; i++) {
    const joined = await joinFamily(fx, `d-user${i}`, familyId);
    assert.equal(joined.status, 200, JSON.stringify(joined.body));
  }
  // A manager cannot be appointed at Lv.1.
  const manager = await setRoleApi(fx, "d-leader", "d-user1", { role: "manager" });
  assert.equal(manager.status, 400, JSON.stringify(manager.body));
  assert.equal(manager.body.error, "family_manager_limit");
  assert.equal(roleOf(fx, familyId, "d-user1"), "member");
  // The first admin is allowed at Lv.1.
  const first = await setRoleApi(fx, "d-leader", "d-user2", { role: "admin" });
  assert.equal(first.status, 200, JSON.stringify(first.body));
  assert.equal(roleOf(fx, familyId, "d-user2"), "admin");
  // A second admin hits the Lv.1 admin limit.
  const second = await setRoleApi(fx, "d-leader", "d-user3", { role: "admin" });
  assert.equal(second.status, 400, JSON.stringify(second.body));
  assert.equal(second.body.error, "family_admin_limit");
  assert.equal(roleOf(fx, familyId, "d-user3"), "member");
});

test("remove: manager removes member/admin, not manager/leader; admin only member", async () => {
  const fx = await fixture();
  const familyId = await makeFamilyWithRoles(fx, "k-leader");
  await joinFamily(fx, "k-member2", familyId);
  // Manager removes a member.
  const rmMember = await removeApi(fx, "r-manager", "k-member2");
  assert.equal(rmMember.status, 200, JSON.stringify(rmMember.body));
  assert.equal(roleOf(fx, familyId, "k-member2"), null);
  // Manager removes an admin.
  const rmAdmin = await removeApi(fx, "r-manager", "r-admin");
  assert.equal(rmAdmin.status, 200, JSON.stringify(rmAdmin.body));
  assert.equal(roleOf(fx, familyId, "r-admin"), null);
  // Manager cannot remove another manager or the leader.
  await joinFamily(fx, "k-manager2", familyId);
  setRoleDb(fx, familyId, "k-manager2", "manager");
  const rmManager = await removeApi(fx, "r-manager", "k-manager2");
  assert.equal(rmManager.status, 400, JSON.stringify(rmManager.body));
  assert.equal(rmManager.body.error, "family_permission_required");
  const rmLeader = await removeApi(fx, "r-manager", "k-leader");
  assert.equal(rmLeader.status, 400, JSON.stringify(rmLeader.body));
  // Admin removes only a member, never an admin/manager.
  await joinFamily(fx, "k-admin2", familyId);
  setRoleDb(fx, familyId, "k-admin2", "admin");
  const adminRmMember = await removeApi(fx, "k-admin2", "r-member");
  assert.equal(adminRmMember.status, 200, JSON.stringify(adminRmMember.body));
  const adminRmManager = await removeApi(fx, "k-admin2", "k-manager2");
  assert.equal(adminRmManager.status, 400, JSON.stringify(adminRmManager.body));
  assert.equal(adminRmManager.body.error, "family_permission_required");
  // Member removes nobody.
  await joinFamily(fx, "k-member3", familyId);
  const memberRm = await removeApi(fx, "k-member3", "k-admin2");
  assert.equal(memberRm.status, 400, JSON.stringify(memberRm.body));
  assert.equal(memberRm.body.error, "family_permission_required");
  // Leader can remove a manager.
  const leaderRm = await removeApi(fx, "k-leader", "k-manager2");
  assert.equal(leaderRm.status, 200, JSON.stringify(leaderRm.body));
  assert.equal(roleOf(fx, familyId, "k-manager2"), null);
});

test("notice: manager can update it, member cannot", async () => {
  const fx = await fixture();
  await makeFamilyWithRoles(fx, "n-leader");
  const byManager = await noticeApi(fx, "r-manager", "Hello family");
  assert.equal(byManager.status, 200, JSON.stringify(byManager.body));
  assert.equal(byManager.body.notice, "Hello family");
  const byMember = await noticeApi(fx, "r-member", "Hacked notice");
  assert.equal(byMember.status, 400, JSON.stringify(byMember.body));
  assert.equal(byMember.body.error, "family_admin_required");
});

test("one-family rule blocks a second join and a second request", async () => {
  const fx = await fixture();
  const familyA = await makeFamily(fx, "o-leader-a", { approval_required: false });
  const familyB = await makeFamily(fx, "o-leader-b", { name: "OTHER FAMILY", tag: "OTHER", approval_required: false });
  const familyC = await makeFamily(fx, "o-leader-c", { name: "THIRD FAMILY", tag: "THIRD" });
  await joinFamily(fx, "o-user", familyA);
  // Direct join to a second family is blocked.
  const direct = await fx.request("/api/family/join-request", {
    method: "POST", userId: "o-user", body: { user_id: "o-user", family_id: familyB },
  });
  assert.equal(direct.status, 400, JSON.stringify(direct.body));
  assert.equal(direct.body.error, "already_in_family");
  // A join request to a second family is blocked too.
  const requested = await fx.request("/api/family/join-request", {
    method: "POST", userId: "o-user", body: { user_id: "o-user", family_id: familyC },
  });
  assert.equal(requested.status, 400, JSON.stringify(requested.body));
  assert.equal(requested.body.error, "already_in_family");
  // After leaving the first family, joining the second works.
  const left = await fx.request("/api/family/leave", {
    method: "POST", userId: "o-user", body: { user_id: "o-user" },
  });
  assert.equal(left.status, 200, JSON.stringify(left.body));
  const joined = await fx.request("/api/family/join-request", {
    method: "POST", userId: "o-user", body: { user_id: "o-user", family_id: familyB },
  });
  assert.equal(joined.status, 200, JSON.stringify(joined.body));
  assert.equal(joined.body.joined, true);
  assert.equal(roleOf(fx, familyB, "o-user"), "member");
});

test("approving a request fails if the target joined another family meanwhile", async () => {
  const fx = await fixture();
  const familyA = await makeFamily(fx, "w-leader-a");
  const familyB = await makeFamily(fx, "w-leader-b", { name: "OTHER FAMILY", tag: "OTHER", approval_required: false });
  await makeUser(fx, "w-waiter", { coins: 1000 });
  await fx.request("/api/family/join-request", {
    method: "POST", userId: "w-waiter", body: { user_id: "w-waiter", family_id: familyA },
  });
  // The waiter joins family B directly while the A request is pending.
  const joinedB = await fx.request("/api/family/join-request", {
    method: "POST", userId: "w-waiter", body: { user_id: "w-waiter", family_id: familyB },
  });
  assert.equal(joinedB.status, 200, JSON.stringify(joinedB.body));
  const approve = await resolveApi(fx, "w-leader-a", "w-waiter", true);
  assert.equal(approve.status, 400, JSON.stringify(approve.body));
  assert.equal(approve.body.error, "already_in_family");
  assert.equal(roleOf(fx, familyB, "w-waiter"), "member");
});

test("inactive leader transfers to the manager first, not the admin", async () => {
  const fx = await fixture();
  const familyId = await makeFamily(fx, "g-leader", { approval_required: false });
  // Admin joins before the manager: the manager must still win.
  await joinFamily(fx, "g-admin", familyId);
  await joinFamily(fx, "g-manager", familyId);
  await joinFamily(fx, "g-member", familyId);
  setRoleDb(fx, familyId, "g-admin", "admin");
  setRoleDb(fx, familyId, "g-manager", "manager");
  setLastSeen(fx, "g-leader", 16);
  setLastSeen(fx, "g-manager", 1);
  const state = await familyState(fx, "g-manager");
  assert.equal(state.status, 200, JSON.stringify(state.body));
  assert.equal(state.body.family?.leader_user_id, "g-manager");
  assert.equal(state.body.family?.my_role, "leader");
  assert.equal(roleOf(fx, familyId, "g-leader"), "member");
  assert.equal(roleOf(fx, familyId, "g-admin"), "admin");
});
