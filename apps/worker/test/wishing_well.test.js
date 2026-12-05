import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.js";
import {
  WELL_TASKS,
  WELL_BONUS_PERCENT,
  wellDayKey,
  wellDayStart,
  wellResetAt,
  claimWellBalance,
  claimWellTask,
  getWellStatus,
  personalRechargeToday,
  recordWellGameConsumption,
  recordWellGiftActivity,
  recordWellRoomEntry,
  recordWellRoomShare,
  sampleWellProgress,
} from "../src/wishing_well.js";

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

const TEST_SECRET = "wishing-well-test-secret";

async function fixture() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const DB = new D1Mock(sqlite);
  const env = { DB, SESSION_SECRET: TEST_SECRET };
  const request = async (path, { method = "GET", body, userId } = {}) => {
    const headers = new Headers();
    if (body != null) headers.set("content-type", "application/json");
    if (userId) headers.set("authorization", `Bearer ${await sessionToken(userId, TEST_SECRET)}`);
    const response = await worker.fetch(new Request(`https://test.invalid${path}`, { method, headers, body: body == null ? undefined : JSON.stringify(body) }), env);
    return { status: response.status, body: await response.json() };
  };
  return { sqlite, DB, env, request };
}

function makeUser(sqlite, userId, coins = 0) {
  sqlite.prepare("INSERT INTO users(id,display_name,coins,created_at,updated_at) VALUES(?,?,?,?,?)")
    .run(userId, userId, coins, Date.now(), Date.now());
}

function makeRoom(sqlite, roomId, ownerId) {
  sqlite.prepare("INSERT INTO rooms(id,owner_user_id,name,seat_count,created_at,updated_at) VALUES(?,?,?,?,?,?)")
    .run(roomId, ownerId, roomId, 12, Date.now(), Date.now());
}

function addMember(sqlite, roomId, userId, seatIndex = null, micMuted = 1, ts = Date.now()) {
  sqlite.prepare("INSERT INTO room_members(room_id,user_id,seat_index,mic_muted,joined_at,updated_at) VALUES(?,?,?,?,?,?)")
    .run(roomId, userId, seatIndex, micMuted, ts, ts);
}

// IST midnight 2026-12-05 00:00 IST == 2026-12-04 18:30:00 UTC.
const IST_MIDNIGHT_2026_12_05 = Date.UTC(2026, 11, 4, 18, 30, 0);

test("IST day boundary: just before and just after IST midnight are different days", () => {
  assert.equal(wellDayKey(IST_MIDNIGHT_2026_12_05 - 1000) + 1, wellDayKey(IST_MIDNIGHT_2026_12_05));
  assert.equal(wellDayKey(IST_MIDNIGHT_2026_12_05), wellDayKey(IST_MIDNIGHT_2026_12_05 + 1000));
  assert.equal(wellDayStart(IST_MIDNIGHT_2026_12_05), IST_MIDNIGHT_2026_12_05);
  assert.equal(wellResetAt(IST_MIDNIGHT_2026_12_05 - 1000), IST_MIDNIGHT_2026_12_05);
  assert.equal(wellResetAt(IST_MIDNIGHT_2026_12_05), IST_MIDNIGHT_2026_12_05 + 86400000);
  // 2026-12-05 12:00 IST is the same IST day as that midnight.
  assert.equal(wellDayKey(Date.UTC(2026, 11, 5, 6, 30, 0)), wellDayKey(IST_MIDNIGHT_2026_12_05));
});

test("status returns all 27 tasks with the exact milestone rewards", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const status = await getWellStatus(fx.DB, "room1", "viewer", IST_MIDNIGHT_2026_12_05 + 3600000);
  assert.equal(status.room_id, "room1");
  assert.equal(status.owner_user_id, "host");
  assert.equal(status.is_host, false);
  assert.equal(status.bonus_percent, WELL_BONUS_PERCENT);
  assert.equal(status.balance, 0);
  assert.equal(status.reset_at, IST_MIDNIGHT_2026_12_05 + 86400000);
  assert.equal(status.tasks.length, 27);
  assert.equal(WELL_TASKS.length, 27);
  assert.equal(WELL_TASKS.filter((task) => task.kind === "personal").length, 9);
  assert.equal(WELL_TASKS.filter((task) => task.kind === "roomowner").length, 18);
  const byId = new Map(status.tasks.map((task) => [task.id, task]));
  const expectMilestones = (id, milestones) => {
    const task = byId.get(id);
    assert.ok(task, id);
    assert.deepEqual(task.milestones.map((m) => [m.target, m.reward_coins, m.reached, m.claimed]),
      milestones.map(([target, reward]) => [target, reward, false, false]));
    assert.equal(task.target, milestones[milestones.length - 1][0]);
    assert.equal(task.progress, 0);
    assert.equal(task.completed, false);
    assert.equal(task.claimed, false);
  };
  expectMilestones("personal_game_consumption", [[216000, 4320], [432000, 10800], [10800000, 14400]]);
  expectMilestones("personal_recharge", [[2160000, 43200], [7200000, 86400], [14400000, 144000]]);
  expectMilestones("personal_active_room", [[10, 28800], [30, 72000]]);
  expectMilestones("personal_active_new_room", [[5, 28800], [15, 72000]]);
  expectMilestones("personal_mic_room", [[5, 28800], [15, 72000]]);
  expectMilestones("personal_mic_new_room", [[3, 28800], [6, 72000]]);
  expectMilestones("personal_gifts_users", [[2, 36000], [5, 57600], [10, 108000]]);
  expectMilestones("personal_gifts_new_users", [[1, 36000], [5, 72000], [10, 108000]]);
  expectMilestones("personal_gift_coins", [[432000, 8640], [1440000, 18720], [2880000, 28800]]);
  expectMilestones("owner_active_room", [[10, 46800], [30, 72000]]);
  expectMilestones("owner_on_mic", [[5, 46800], [10, 93600], [20, 144000]]);
  expectMilestones("owner_convene", [[1, 43200]]);
  expectMilestones("owner_activity", [[1, 43200]]);
  expectMilestones("owner_share", [[1, 43200]]);
  expectMilestones("owner_new_users_mic_5m", [[2, 46800], [4, 93600]]);
  expectMilestones("owner_gift_givers", [[2, 46800], [6, 93600]]);
  expectMilestones("owner_new_users_gifts", [[1, 46800], [3, 93600]]);
  expectMilestones("owner_coins_accumulated", [[3600000, 28800], [10800000, 54000], [23400000, 108000]]);
  expectMilestones("owner_new_user_gift_coins", [[1080000, 25200], [3600000, 46800], [7200000, 72000]]);
  expectMilestones("owner_gift_users", [[2, 46800], [6, 93600]]);
  expectMilestones("owner_gift_new_users", [[2, 46800], [6, 93600]]);
  expectMilestones("owner_invited_new_user", [[1, 46800], [3, 93600]]);
  expectMilestones("owner_simultaneous_online", [[5, 46800], [10, 93600]]);
  expectMilestones("owner_new_users_online", [[3, 46800], [6, 93600]]);
  expectMilestones("owner_users_online_15m", [[5, 46800], [10, 93600]]);
  expectMilestones("owner_new_users_online_5m", [[1, 46800], [3, 93600]]);
  expectMilestones("owner_simultaneous_mic", [[2, 46800], [6, 93600]]);
  fx.sqlite.close();
});

test("claim of a reached milestone credits the wallet and cannot be claimed twice", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const ts = IST_MIDNIGHT_2026_12_05 + 3600000;
  await recordWellGameConsumption(fx.DB, "viewer", 216000, ts);
  const first = await claimWellTask(fx.DB, "room1", "viewer", "personal_game_consumption", 0, ts);
  assert.equal(first.task_id, "personal_game_consumption");
  assert.equal(first.milestone_index, 0);
  assert.equal(first.payout_coins, 4320);
  assert.equal(first.coin_balance, 1000 + 4320);
  const ledger = fx.sqlite.prepare(
    "SELECT kind,amount FROM wallet_ledger WHERE user_id=? AND kind='wishing_well_reward'"
  ).get("viewer");
  assert.equal(ledger.amount, 4320);
  await assert.rejects(
    claimWellTask(fx.DB, "room1", "viewer", "personal_game_consumption", 0, ts),
    /well_milestone_already_claimed/,
  );
  // Milestone 1 (432000) is not reached yet, and milestone 0 now shows claimed.
  const status = await getWellStatus(fx.DB, "room1", "viewer", ts);
  const task = status.tasks.find((item) => item.id === "personal_game_consumption");
  assert.equal(task.progress, 216000);
  assert.deepEqual(task.milestones.map((m) => [m.reached, m.claimed]), [[true, true], [false, false], [false, false]]);
  assert.equal(task.claimed, false);
  fx.sqlite.close();
});

test("claim of an unreached milestone fails and unknown tasks fail", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const ts = IST_MIDNIGHT_2026_12_05 + 3600000;
  await assert.rejects(
    claimWellTask(fx.DB, "room1", "viewer", "personal_game_consumption", 0, ts),
    /well_task_incomplete/,
  );
  await assert.rejects(
    claimWellTask(fx.DB, "room1", "viewer", "no_such_task", 0, ts),
    /well_task_not_found/,
  );
  await recordWellGameConsumption(fx.DB, "viewer", 216000, ts);
  await assert.rejects(
    claimWellTask(fx.DB, "room1", "viewer", "personal_game_consumption", 5, ts),
    /well_milestone_not_found/,
  );
  fx.sqlite.close();
});

test("non-host cannot claim a roomowner task; host can", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const ts = IST_MIDNIGHT_2026_12_05 + 3600000;
  await recordWellRoomShare(fx.DB, "room1", "host", ts);
  await assert.rejects(
    claimWellTask(fx.DB, "room1", "viewer", "owner_share", 0, ts),
    /room_owner_required/,
  );
  const reward = await claimWellTask(fx.DB, "room1", "host", "owner_share", 0, ts);
  assert.equal(reward.payout_coins, 43200);
  assert.equal(reward.coin_balance, 1000 + 43200);
  fx.sqlite.close();
});

test("gift adds 5% to the owner's balance and claim-balance pays it out", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "sender", 1000);
  makeUser(fx.sqlite, "receiver", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const ts = IST_MIDNIGHT_2026_12_05 + 3600000;
  await recordWellRoomEntry(fx.DB, "room1", "sender", ts);
  await recordWellRoomEntry(fx.DB, "room1", "receiver", ts);
  await recordWellGiftActivity(fx.DB, "room1", "sender", "receiver", 100000, "normal", ts);
  await recordWellGiftActivity(fx.DB, "room1", "sender", "receiver", 200000, "normal", ts);
  const hostStatus = await getWellStatus(fx.DB, "room1", "host", ts);
  assert.equal(hostStatus.balance, 15000);
  const viewerStatus = await getWellStatus(fx.DB, "room1", "sender", ts);
  assert.equal(viewerStatus.balance, 0);
  // Roomowner gift totals also moved.
  const coinsTask = hostStatus.tasks.find((item) => item.id === "owner_coins_accumulated");
  assert.equal(coinsTask.progress, 300000);
  const giversTask = hostStatus.tasks.find((item) => item.id === "owner_gift_givers");
  assert.equal(giversTask.progress, 1);
  // Non-host cannot claim the balance.
  await assert.rejects(claimWellBalance(fx.DB, "room1", "sender", ts), /room_owner_required/);
  const payout = await claimWellBalance(fx.DB, "room1", "host", ts);
  assert.equal(payout.payout_coins, 15000);
  assert.equal(payout.coin_balance, 1000 + 15000);
  const after = await getWellStatus(fx.DB, "room1", "host", ts);
  assert.equal(after.balance, 0);
  // Second claim pays nothing.
  const again = await claimWellBalance(fx.DB, "room1", "host", ts);
  assert.equal(again.payout_coins, 0);
  const ledger = fx.sqlite.prepare(
    "SELECT kind,amount FROM wallet_ledger WHERE user_id=? AND kind='wishing_well_balance'"
  ).get("host");
  assert.equal(ledger.amount, 15000);
  fx.sqlite.close();
});

test("rebate-category gift accrues 0.5% instead of 5%", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "sender", 1000);
  makeUser(fx.sqlite, "receiver", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const ts = IST_MIDNIGHT_2026_12_05 + 3600000;
  await recordWellGiftActivity(fx.DB, "room1", "sender", "receiver", 100000, "rebate", ts);
  const status = await getWellStatus(fx.DB, "room1", "host", ts);
  assert.equal(status.balance, 500);
  fx.sqlite.close();
});

test("recharge progress comes from the day's Play purchase ledger rows", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const ts = IST_MIDNIGHT_2026_12_05 + 3600000;
  // Yesterday's IST purchase must not count; today's does.
  fx.sqlite.prepare(
    "INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES(?,?,?,?,?,?,?)"
  ).run("led-old", "viewer", "play_purchase", 8000000, 8000000, "tok-old", IST_MIDNIGHT_2026_12_05 - 1000);
  fx.sqlite.prepare(
    "INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES(?,?,?,?,?,?,?)"
  ).run("led-new", "viewer", "play_purchase", 2160000, 2160000, "tok-new", ts);
  assert.equal(await personalRechargeToday(fx.DB, "viewer", ts), 2160000);
  const status = await getWellStatus(fx.DB, "room1", "viewer", ts);
  const task = status.tasks.find((item) => item.id === "personal_recharge");
  assert.equal(task.progress, 2160000);
  assert.equal(task.milestones[0].reached, true);
  const reward = await claimWellTask(fx.DB, "room1", "viewer", "personal_recharge", 0, ts);
  assert.equal(reward.payout_coins, 43200);
  fx.sqlite.close();
});

test("mic sampling credits active/mic minutes in IST-day units", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const t0 = IST_MIDNIGHT_2026_12_05 + 3600000;
  await recordWellRoomEntry(fx.DB, "room1", "host", t0);
  await recordWellRoomEntry(fx.DB, "room1", "viewer", t0);
  addMember(fx.sqlite, "room1", "host", 0, 0, t0);
  addMember(fx.sqlite, "room1", "viewer", 1, 0, t0);
  await sampleWellProgress(fx.DB, "room1", t0); // seeds the clock, credits nothing
  await sampleWellProgress(fx.DB, "room1", t0 + 600000); // 10 minutes later
  const status = await getWellStatus(fx.DB, "room1", "viewer", t0 + 600000);
  const active = status.tasks.find((item) => item.id === "personal_active_room");
  assert.equal(active.progress, 10);
  assert.equal(active.milestones[0].reached, true);
  const mic = status.tasks.find((item) => item.id === "personal_mic_room");
  assert.equal(mic.progress, 10);
  // Both entered today, so both count as "new" in this room.
  const activeNew = status.tasks.find((item) => item.id === "personal_active_new_room");
  assert.equal(activeNew.progress, 10);
  const ownerActive = status.tasks.find((item) => item.id === "owner_active_room");
  assert.equal(ownerActive.progress, 10);
  const ownerMic = status.tasks.find((item) => item.id === "owner_on_mic");
  assert.equal(ownerMic.progress, 10);
  const simultaneous = status.tasks.find((item) => item.id === "owner_simultaneous_online");
  assert.equal(simultaneous.progress, 2);
  fx.sqlite.close();
});

// Mr. Wrong, 2026-12-06: "Mic on nhi hoga to active kaise honge" —
// "Active in room" needs seat + mic ON. A muted seat-sitter and a
// seat-less listener get ZERO active minutes (but still count as online).
test("muted seat-sitter and seat-less listener get no active minutes", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "talker", 1000);
  makeUser(fx.sqlite, "muted", 1000);
  makeUser(fx.sqlite, "listener", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const t0 = IST_MIDNIGHT_2026_12_05 + 3600000;
  await recordWellRoomEntry(fx.DB, "room1", "host", t0);
  await recordWellRoomEntry(fx.DB, "room1", "talker", t0);
  await recordWellRoomEntry(fx.DB, "room1", "muted", t0);
  await recordWellRoomEntry(fx.DB, "room1", "listener", t0);
  addMember(fx.sqlite, "room1", "host", 0, 0, t0); // seat + mic on
  addMember(fx.sqlite, "room1", "talker", 1, 0, t0); // seat + mic on
  addMember(fx.sqlite, "room1", "muted", 2, 1, t0); // seat + mic MUTED
  addMember(fx.sqlite, "room1", "listener", null, 1, t0); // no seat
  await sampleWellProgress(fx.DB, "room1", t0); // seeds the clock
  await sampleWellProgress(fx.DB, "room1", t0 + 600000); // 10 minutes later
  const talker = await getWellStatus(fx.DB, "room1", "talker", t0 + 600000);
  assert.equal(talker.tasks.find((i) => i.id === "personal_active_room").progress, 10);
  const muted = await getWellStatus(fx.DB, "room1", "muted", t0 + 600000);
  assert.equal(muted.tasks.find((i) => i.id === "personal_active_room").progress, 0);
  assert.equal(muted.tasks.find((i) => i.id === "personal_mic_room").progress, 0);
  const listener = await getWellStatus(fx.DB, "room1", "listener", t0 + 600000);
  assert.equal(listener.tasks.find((i) => i.id === "personal_active_room").progress, 0);
  // ...but all four still count as online (room presence, not mic).
  const hostStatus = await getWellStatus(fx.DB, "room1", "host", t0 + 600000);
  assert.equal(hostStatus.tasks.find((i) => i.id === "owner_simultaneous_online").progress, 4);
  fx.sqlite.close();
});

test("HTTP endpoints: status, claim and claim-balance", async () => {
  const fx = await fixture();
  makeUser(fx.sqlite, "host", 1000);
  makeUser(fx.sqlite, "viewer", 1000);
  makeRoom(fx.sqlite, "room1", "host");
  const status = await fx.request("/api/rooms/room1/wishing-well?user_id=viewer", { userId: "viewer" });
  assert.equal(status.status, 200);
  assert.equal(status.body.ok, true);
  assert.equal(status.body.tasks.length, 27);
  assert.equal(status.body.bonus_percent, 5);
  assert.equal(status.body.is_host, false);
  assert.equal(typeof status.body.day_key, "number");
  assert.equal(typeof status.body.reset_at, "number");

  // Unreached claim fails over HTTP (thrown errors surface as 400).
  const bad = await fx.request("/api/rooms/room1/wishing-well/claim",
    { method: "POST", userId: "viewer", body: { user_id: "viewer", task_id: "personal_game_consumption", milestone_index: 0 } });
  assert.equal(bad.status, 400);
  assert.equal(bad.body.ok, false);
  assert.equal(bad.body.error, "well_task_incomplete");

  // Reach it via the module, then claim over HTTP.
  await recordWellGameConsumption(fx.DB, "viewer", 216000, Date.now());
  const good = await fx.request("/api/rooms/room1/wishing-well/claim",
    { method: "POST", userId: "viewer", body: { user_id: "viewer", task_id: "personal_game_consumption", milestone_index: 0 } });
  assert.equal(good.status, 200);
  assert.equal(good.body.ok, true);
  assert.equal(good.body.payout_coins, 4320);
  assert.equal(good.body.coin_balance, 1000 + 4320);

  // Balance claim over HTTP: empty balance pays 0; non-host is rejected.
  const empty = await fx.request("/api/rooms/room1/wishing-well/claim-balance",
    { method: "POST", userId: "host", body: { user_id: "host" } });
  assert.equal(empty.status, 200);
  assert.equal(empty.body.payout_coins, 0);
  await recordWellGiftActivity(fx.DB, "room1", "viewer", "host", 100000, "normal", Date.now());
  const denied = await fx.request("/api/rooms/room1/wishing-well/claim-balance",
    { method: "POST", userId: "viewer", body: { user_id: "viewer" } });
  assert.equal(denied.status, 400);
  assert.equal(denied.body.error, "room_owner_required");
  const paid = await fx.request("/api/rooms/room1/wishing-well/claim-balance",
    { method: "POST", userId: "host", body: { user_id: "host" } });
  assert.equal(paid.status, 200);
  assert.equal(paid.body.payout_coins, 5000);
  fx.sqlite.close();
});
