// Lucky win (Vinay, 2026-11-22): a Lucky gift may win the SENDER a
// multiple of the gift cost in in-app coins. ONE shared chance table for
// ALL Lucky gifts — 0x (no win) 35%, 1x ~50%, up to 1000x = 1 in 15,000.
// Expected return ~2.0x the gift cost. Jackpots are random, never fixed
// to one person. Combo and Lucky Win are SEPARATE: the combo only sets
// the quantity; the win is one roll per gift event, on that event's
// total cost. Lucky 20% rule (Mr. Wrong, 2026-12-09): the receiver gets
// only 20% of a Lucky gift's total cost as diamonds (100 coins -> 20
// diamonds), and only 20% counts toward room ranking, Rocket totals/exp
// and charm. The win itself goes to the sender in full and never
// inflates any total.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import worker from "../src/index.js";
import { LUCKY_WIN_TABLE, rollLuckyWinMultiplier } from "../src/gift_catalog.js";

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

// H5-only catalog (2026-12-07): gifts live in D1 owner_catalog now — seed
// the gifts this file sends, with the same values the old hardcoded list had.
function seedGift(sqlite, { id, name, coin_cost, category, emoji, asset_key = "", svga_key = "", video_key = "", glb_key = "", vip_level = 0 }) {
  sqlite.prepare(
    "INSERT OR IGNORE INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at) VALUES('gift',?,?,1,0,?,'',?,?)"
  ).run(id, name, coin_cost, JSON.stringify({ emoji, category, vip_level, asset_key, video_key, svga_key, glb_key }), Date.now());
}

async function fixture() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"));
  const DB = new D1Mock(sqlite);
  seedGift(sqlite, { id: "rose", name: "Rose", coin_cost: 100, category: "normal", emoji: "🌹", asset_key: "gifts/normal-3d/rose.png", svga_key: "gifts/svga/rose.svga" });
  seedGift(sqlite, { id: "glass-rose", name: "Rose", coin_cost: 30, category: "lucky", emoji: "🌹", asset_key: "gifts/glass/rose.png" });
  const secret = "lucky-win-test-secret";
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

let publicIdCounter = 7670000;
async function makeUser(fx, userId, { coins = 50000000, vipLevel = 0, country = "IN" } = {}) {
  const { sqlite } = fx;
  sqlite.prepare("INSERT INTO users(id,display_name,created_at,updated_at) VALUES(?,?,?,?)").run(userId, userId, Date.now(), Date.now());
  publicIdCounter += 1;
  sqlite.prepare("UPDATE users SET vip_level=?, coins=?, country_code=?, public_id=? WHERE id=?").run(vipLevel, coins, country, String(publicIdCounter), userId);
  return { userId, publicId: String(publicIdCounter) };
}

async function makeRoom(fx, ownerId) {
  const created = await fx.request("/api/rooms", {
    method: "POST",
    userId: ownerId,
    body: { owner_user_id: ownerId, owner_name: ownerId, name: `${ownerId} room`, seat_count: 12 },
  });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  return String(created.body.room_id);
}

async function joinRoom(fx, roomId, userId) {
  const joined = await fx.request(`/api/rooms/${roomId}/join`, { method: "POST", userId, body: { user_id: userId, display_name: userId } });
  assert.equal(joined.status, 200, JSON.stringify(joined.body));
  return joined;
}

async function sendGift(fx, roomId, senderId, receiverId, { giftId = "glass-rose", count } = {}) {
  const body = { sender_user_id: senderId, receiver_user_id: receiverId, gift_id: giftId, room_id: roomId };
  if (count != null) body.count = count;
  return fx.request("/api/gifts/send", { method: "POST", userId: senderId, body });
}

function wallet(fx, userId) {
  return fx.sqlite.prepare("SELECT coins, diamonds FROM users WHERE id=?").get(userId);
}

const MULTIPLIERS = new Set(LUCKY_WIN_TABLE.map((entry) => entry.multiplier));

test("Lucky win table: 30 entries, chances sum to ~1, EV ~2.0x", () => {
  assert.equal(LUCKY_WIN_TABLE.length, 30);
  const sum = LUCKY_WIN_TABLE.reduce((total, entry) => total + entry.chance, 0);
  assert.ok(Math.abs(sum - 1) < 1e-6, `chances sum to ${sum}, expected ~1`);
  const ev = LUCKY_WIN_TABLE.reduce((total, entry) => total + entry.multiplier * entry.chance, 0);
  assert.ok(Math.abs(ev - 1.995) < 0.01, `expected return ${ev}x, expected ~1.995x`);
  // Vinay's numbers: no win 35%, 1x ~50%, 1000x = 1 in 15,000.
  const byMultiplier = new Map(LUCKY_WIN_TABLE.map((entry) => [entry.multiplier, entry.chance]));
  assert.equal(byMultiplier.get(0), 0.35);
  assert.ok(Math.abs(byMultiplier.get(1) - 0.5) < 0.001);
  assert.ok(Math.abs(byMultiplier.get(1000) - 1 / 15000) < 1e-6);
  assert.ok(Math.abs(byMultiplier.get(500) - 1 / 10000) < 1e-9);
  assert.ok(Math.abs(byMultiplier.get(750) - 1 / 12500) < 1e-9);
  // Tail is strictly monotonic: a bigger multiplier is never more likely.
  // (The 0x no-win bucket is separate — 1x is likelier than 0x by design:
  // Vinay set no-win 35% and 1x ~50%.)
  for (let i = 2; i < LUCKY_WIN_TABLE.length; i += 1) {
    assert.ok(
      LUCKY_WIN_TABLE[i].chance <= LUCKY_WIN_TABLE[i - 1].chance,
      `${LUCKY_WIN_TABLE[i].multiplier}x (${LUCKY_WIN_TABLE[i].chance}) is likelier than ${LUCKY_WIN_TABLE[i - 1].multiplier}x`,
    );
  }
});

test("rollLuckyWinMultiplier is deterministic for a given roll", () => {
  assert.equal(rollLuckyWinMultiplier(() => 0), 0);
  assert.equal(rollLuckyWinMultiplier(() => 0.34), 0);
  // 0.35 is the exact 0x/1x boundary: the 0x bucket is [0, 0.35).
  assert.equal(rollLuckyWinMultiplier(() => 0.35), 1);
  assert.equal(rollLuckyWinMultiplier(() => 0.5), 1);
  // 0.99995 is past every bucket but the last one (the 1000x bucket
  // starts at 0.999933).
  assert.equal(rollLuckyWinMultiplier(() => 0.99995), 1000);
  // A roll past the table total (chances sum to 0.99999967) still lands
  // on the rarest entry instead of returning undefined.
  assert.equal(rollLuckyWinMultiplier(() => 0.9999999), 1000);
  assert.equal(rollLuckyWinMultiplier(() => 1), 1000);
});

test("a normal (non-Lucky) gift never wins", async () => {
  const fx = await fixture();
  await makeUser(fx, "win-sender", { coins: 100000 });
  await makeUser(fx, "win-receiver", { coins: 0 });
  const roomId = await makeRoom(fx, "win-sender");
  await joinRoom(fx, roomId, "win-sender");
  await joinRoom(fx, roomId, "win-receiver");

  const sent = await sendGift(fx, roomId, "win-sender", "win-receiver", { giftId: "rose" });
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  assert.equal(sent.body.ok, true);
  assert.equal(sent.body.lucky_multiplier, 0);
  assert.equal(sent.body.lucky_win_coins, 0);
  // Sender paid exactly the gift cost; no win credit, no win ledger row.
  assert.equal(wallet(fx, "win-sender").coins, 100000 - Number(sent.body.gift_total_cost));
  assert.equal(
    fx.sqlite.prepare("SELECT COUNT(*) AS n FROM wallet_ledger WHERE user_id=? AND kind='lucky_win'").get("win-sender").n,
    0,
  );
  const event = fx.sqlite.prepare("SELECT lucky_multiplier, lucky_win_coins FROM gift_events WHERE room_id=?").get(roomId);
  assert.equal(event.lucky_multiplier, 0);
  assert.equal(event.lucky_win_coins, 0);
});

test("a Lucky gift's win is a table multiplier on the total cost, paid to the sender", async () => {
  const fx = await fixture();
  await makeUser(fx, "win-sender", { coins: 100000 });
  await makeUser(fx, "win-receiver", { coins: 0 });
  const roomId = await makeRoom(fx, "win-sender");
  await joinRoom(fx, roomId, "win-sender");
  await joinRoom(fx, roomId, "win-receiver");

  const sent = await sendGift(fx, roomId, "win-sender", "win-receiver", { giftId: "glass-rose" });
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  assert.equal(sent.body.ok, true);
  const multiplier = Number(sent.body.lucky_multiplier);
  const win = Number(sent.body.lucky_win_coins);
  const total = Number(sent.body.gift_total_cost);
  assert.ok(MULTIPLIERS.has(multiplier), `multiplier ${multiplier} is not in the table`);
  assert.equal(win, total * multiplier);
  // Sender paid the total, then won the win back; the receiver gets only
  // 20% of a Lucky gift's total as diamonds (Mr. Wrong, 2026-12-09) —
  // the win does not change what the receiver gets.
  assert.equal(wallet(fx, "win-sender").coins, 100000 - total + win);
  assert.equal(wallet(fx, "win-receiver").diamonds, Math.floor(total / 5));
  // The event records the win, and its coin_cost stays the gift total
  // (the win never inflates the Rocket total or ranking).
  const event = fx.sqlite.prepare("SELECT coin_cost, lucky_multiplier, lucky_win_coins FROM gift_events WHERE room_id=?").get(roomId);
  assert.equal(event.coin_cost, total);
  assert.equal(event.lucky_multiplier, multiplier);
  assert.equal(event.lucky_win_coins, win);
  // The ledger has a lucky_win row exactly when the roll paid out.
  const ledger = fx.sqlite.prepare("SELECT amount FROM wallet_ledger WHERE user_id=? AND kind='lucky_win'").all("win-sender");
  if (win > 0) {
    assert.equal(ledger.length, 1);
    assert.equal(ledger[0].amount, win);
  } else {
    assert.equal(ledger.length, 0);
  }
});

test("a Lucky combo win is on the combo total, not the unit price", async () => {
  const fx = await fixture();
  await makeUser(fx, "win-sender", { coins: 100000 });
  await makeUser(fx, "win-receiver", { coins: 0 });
  const roomId = await makeRoom(fx, "win-sender");
  await joinRoom(fx, roomId, "win-sender");
  await joinRoom(fx, roomId, "win-receiver");

  const sent = await sendGift(fx, roomId, "win-sender", "win-receiver", { giftId: "glass-rose", count: 7 });
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  assert.equal(sent.body.ok, true);
  const multiplier = Number(sent.body.lucky_multiplier);
  const win = Number(sent.body.lucky_win_coins);
  const total = Number(sent.body.gift_total_cost);
  assert.equal(total, Number(sent.body.gift_cost) * 7);
  assert.equal(win, total * multiplier);
  assert.equal(wallet(fx, "win-sender").coins, 100000 - total + win);
  // Lucky combo: the receiver gets 20% of the combo total (7 x 30 = 210
  // coins -> 42 diamonds), not the full total.
  assert.equal(wallet(fx, "win-receiver").diamonds, Math.floor(total / 5));
});

test("the room gift-events feed returns the Lucky win fields", async () => {
  const fx = await fixture();
  await makeUser(fx, "win-sender", { coins: 100000 });
  await makeUser(fx, "win-receiver", { coins: 0 });
  const roomId = await makeRoom(fx, "win-sender");
  await joinRoom(fx, roomId, "win-sender");
  await joinRoom(fx, roomId, "win-receiver");

  const sent = await sendGift(fx, roomId, "win-sender", "win-receiver", { giftId: "glass-rose" });
  assert.equal(sent.body.ok, true);
  const feed = await fx.request(`/api/rooms/${roomId}/gift-events`, { userId: "win-receiver" });
  assert.equal(feed.status, 200, JSON.stringify(feed.body));
  assert.equal(feed.body.events.length, 1);
  assert.equal(feed.body.events[0].lucky_multiplier, Number(sent.body.lucky_multiplier));
  assert.equal(feed.body.events[0].lucky_win_coins, Number(sent.body.lucky_win_coins));
});

test("Lucky 20% rule (Mr. Wrong, 2026-12-09): receiver gets 20% diamonds, sender still pays 100%", async () => {
  const fx = await fixture();
  await makeUser(fx, "rule-sender", { coins: 100000 });
  await makeUser(fx, "rule-receiver", { coins: 0 });
  const roomId = await makeRoom(fx, "rule-sender");
  await joinRoom(fx, roomId, "rule-sender");
  await joinRoom(fx, roomId, "rule-receiver");

  // 100 coins of Lucky gift: example from the order — receiver gets 20.
  const sent = await sendGift(fx, roomId, "rule-sender", "rule-receiver", { giftId: "glass-rose" });
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  const total = Number(sent.body.gift_total_cost);
  const win = Number(sent.body.lucky_win_coins);
  assert.equal(total, 30);
  // Sender paid the full 100% (30), then won the win back in full.
  assert.equal(wallet(fx, "rule-sender").coins, 100000 - total + win);
  // Receiver got only 20% (6 diamonds), never the win.
  assert.equal(wallet(fx, "rule-receiver").diamonds, 6);
  const event = fx.sqlite.prepare("SELECT coin_cost, is_lucky FROM gift_events WHERE room_id=?").get(roomId);
  assert.equal(event.coin_cost, total);
  assert.equal(event.is_lucky, 1);
});

test("Lucky 20% rule: room ranking, rocket totals and diamonds history count only 20% for Lucky gifts", async () => {
  const fx = await fixture();
  await makeUser(fx, "rank-sender-lucky", { coins: 100000 });
  await makeUser(fx, "rank-sender-normal", { coins: 100000 });
  await makeUser(fx, "rank-receiver", { coins: 0 });
  const roomId = await makeRoom(fx, "rank-sender-lucky");
  await joinRoom(fx, roomId, "rank-sender-lucky");
  await joinRoom(fx, roomId, "rank-sender-normal");
  await joinRoom(fx, roomId, "rank-receiver");

  const lucky = await sendGift(fx, roomId, "rank-sender-lucky", "rank-receiver", { giftId: "glass-rose" });
  assert.equal(lucky.status, 200, JSON.stringify(lucky.body));
  assert.equal(Number(lucky.body.gift_total_cost), 30);
  const normal = await sendGift(fx, roomId, "rank-sender-normal", "rank-receiver", { giftId: "rose" });
  assert.equal(normal.status, 200, JSON.stringify(normal.body));
  assert.equal(Number(normal.body.gift_total_cost), 100);

  // Receiver diamonds: 6 (Lucky 20%) + 100 (normal 100%) = 106.
  assert.equal(wallet(fx, "rank-receiver").diamonds, 106);
  // Diamonds history shows what was actually received: 6 for Lucky.
  const diamonds = await fx.request("/api/wallet/diamonds/history?user_id=rank-receiver", { userId: "rank-receiver" });
  assert.equal(diamonds.status, 200, JSON.stringify(diamonds.body));
  assert.equal(diamonds.body.current_diamonds, 106);
  const byGift = new Map(diamonds.body.gifts.map((row) => [row.gift_id, row.diamonds]));
  assert.equal(byGift.get("glass-rose"), 6);
  assert.equal(byGift.get("rose"), 100);

  // Room ranking (lifetime + daily, the same totals the Rocket runs
  // on): Lucky 30 counts as 6, normal 100 counts as 100.
  const ranking = await fx.request(`/api/rooms/${roomId}/gift-ranking?period=lifetime`, { userId: "rank-sender-lucky" });
  assert.equal(ranking.status, 200, JSON.stringify(ranking.body));
  assert.equal(ranking.body.lifetime_total, 106);
  assert.equal(ranking.body.daily_total, 106);
  assert.deepEqual(
    ranking.body.ranking.map((row) => [row.user_id, row.sent_coins]),
    [["rank-sender-normal", 100], ["rank-sender-lucky", 6]],
  );

  // The gift-events feed carries is_lucky so the app's seat-heart
  // charm counter can count 20% for the Lucky gift.
  const feed = await fx.request(`/api/rooms/${roomId}/gift-events`, { userId: "rank-receiver" });
  assert.equal(feed.status, 200, JSON.stringify(feed.body));
  assert.equal(feed.body.events.length, 2);
  const feedByGift = new Map(feed.body.events.map((row) => [row.gift_id, row.is_lucky]));
  assert.equal(feedByGift.get("glass-rose"), true);
  assert.equal(feedByGift.get("rose"), false);
});
