import test from "node:test";
import assert from "node:assert/strict";
import {
  handleServiceGateway, IMPLEMENTED_OPS, FAIL_CLOSED_OPS,
} from "../src/service_gateway.js";

// Minimal in-memory D1 fake: pattern-matches only the SQL this gateway
// issues for the paths under test. No real D1 quota is touched.
class FakeDb {
  constructor() {
    this.users = new Map([
      ["u1", { id: "u1", public_id: "91000001", display_name: "A",
        avatar_key: null, coins: 1000, diamonds: 200, vip_level: 6,
        role: "user", profile_setup_required: 0, bio: "", language: "English" }],
      ["u2", { id: "u2", public_id: "91000002", display_name: "B",
        avatar_key: null, coins: 0, diamonds: 0, vip_level: 0,
        role: "user", profile_setup_required: 0, bio: "", language: "English" }],
    ]);
    this.idem = new Map();
    this.tokens = new Map();
    this.familyMembers = [
      { user_id: "u1", family_id: "fam1", role: "owner" },
      { user_id: "u2", family_id: "fam1", role: "member" },
      { user_id: "u3", family_id: "fam1", role: "admin" },
    ];
    this.families = new Map([["fam1", { id: "fam1", level: 1 }]]);
    this.ownerSettings = new Map();
    this.vipPrefs = new Map();
    this.syncVersions = new Map();
    this.offers = new Map();
    this.inventory = [];
    this.purchases = []; // {user_id, status}
    this.guddaOverrides = new Map();
    this.roleWallets = new Map(); // "user:type" -> {balance_coins,status}
    this.tags = []; // {user_id,tag_id,kind,updated_at}
    this.overrides = new Map();
    this.treasury = null; // {balance} | null = row missing
    this.lastChanges = 0;
    this.conversions = new Map();
    this.rooms = new Map();
    this.roomSettings = new Map();
    this.roomMembers = [];
  }
  prepare(sql) {
    const db = this;
    return {
      sql, binds: [],
      bind(...args) { this.binds = args; return this; },
      async first() { return db.exec(this, "first"); },
      async all() { return { results: db.exec(this, "all") || [] }; },
      async run() { return db.exec(this, "run"); },
    };
  }
  async batch(stmts) {
    const out = [];
    for (const s of stmts) out.push(await s.run());
    return out;
  }
  exec(stmt, mode) {
    const sql = stmt.sql.replace(/\s+/g, " ");
    const b = stmt.binds;
    const ok = (changes = 1) => { this.lastChanges = changes; return { meta: { changes } }; };
    if (sql.startsWith("CREATE TABLE")) return ok(0);
    if (sql.startsWith("INSERT INTO diamond_conversions")) {
      const u = this.users.get(b[6]);
      if (!u || u.diamonds < b[7]) return ok(0);
      this.conversions.set(b[0], { user_id: b[1], diamonds: b[2], coins: b[3] });
      return ok();
    }
    if (sql.startsWith("UPDATE users SET diamonds=diamonds-?,coins=coins+?")) {
      const u = this.users.get(b[3]);
      const conv = this.conversions.get(b[5]);
      if (!u || !conv || conv.user_id !== b[6] || u.diamonds < b[4]) return ok(0);
      u.diamonds -= b[0]; u.coins += b[1];
      return ok();
    }
    if (sql.startsWith("INSERT INTO wallet_ledger")
        && sql.includes("diamond_conversions")) {
      const conv = this.conversions.get(b[5]);
      return ok(conv && conv.user_id === b[6] ? 1 : 0);
    }
    if (sql.startsWith("INSERT INTO service_gateway_idempotency")
        && sql.includes("json_object")) {
      if (this.lastChanges !== 1) return ok(0);
      const k = `${b[0]}:${b[1]}`;
      if (this.idem.has(k)) throw new Error("UNIQUE constraint failed");
      const u = this.users.get(b[6]);
      this.idem.set(k, { status: "done", result_json: JSON.stringify({
        conversion_id: b[2], transaction_id: b[3], diamonds: b[4],
        coins: b[5], current_diamonds: u.diamonds,
        current_coins: u.coins, rate: 0.6 }) });
      return ok();
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM service_gateway_idempotency")) {
      const row = this.idem.get(`${b[0]}:${b[1]}`);
      return row ? { ...row } : null;
    }
    if (sql.startsWith("INSERT INTO service_gateway_idempotency")) {
      const k = `${b[0]}:${b[1]}`;
      if (this.idem.has(k)) throw new Error("UNIQUE constraint failed");
      this.idem.set(k, { status: "pending", result_json: null });
      return ok();
    }
    if (sql.startsWith("UPDATE service_gateway_idempotency")) {
      const row = this.idem.get(`${b[2]}:${b[3]}`);
      if (row) { row.status = "done"; row.result_json = b[0]; }
      return ok(row ? 1 : 0);
    }
    if (sql.startsWith("DELETE FROM service_gateway_idempotency")) {
      return ok(this.idem.delete(`${b[0]}:${b[1]}`) ? 1 : 0);
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM gateway_offer_purchases")) {
      const row = this.offers.get(b[1]);
      return row ? { ...row } : null;
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM gateway_user_inventory")) {
      return this.inventory.filter((r) => r.user_id === b[0])
        .map((r) => ({ item_id: r.item_id }));
    }
    if (sql.startsWith("INSERT OR IGNORE INTO gateway_offer_purchases")) {
      const [appId, userId, orderId, key, hash, product, tokens, coins,
        skin, cents, createdAt] = b;
      if (!this.offers.has(userId) && this.users.has(userId)
          && ![...this.offers.values()].some(
            (r) => r.order_id === orderId || r.idempotency_key === key)) {
        this.offers.set(userId, { app_id: appId, user_id: userId,
          order_id: orderId, idempotency_key: key,
          purchase_token_hash: hash, product_id: product,
          game_tokens: tokens, coins, dice_skin_id: skin,
          price_usd_cents: cents, status: "pending",
          created_at: createdAt });
        return ok();
      }
      return ok(0);
    }
    const pendingOffer = (userId, orderId) => {
      const row = this.offers.get(userId);
      return row && row.order_id === orderId && row.status === "pending";
    };
    if (sql.startsWith("UPDATE users SET coins=coins+?")
        && !sql.includes("changes()=1")) {
      const u = this.users.get(b[2]);
      if (!u || !pendingOffer(b[2], b[5])) return ok(0);
      u.coins += b[0];
      return ok();
    }
    if (sql.startsWith("INSERT INTO wallet_ledger")) return ok();
    if (sql.startsWith("INSERT INTO service_game_tokens")) {
      if (!pendingOffer(b[0], b[5])) return ok(0);
      const row = this.tokens.get(b[0]) || { user_id: b[0], game_tokens: 0,
        games_played: 0 };
      row.game_tokens += b[1];
      this.tokens.set(b[0], row);
      return ok();
    }
    if (sql.startsWith("INSERT OR IGNORE INTO gateway_user_inventory")) {
      if (!pendingOffer(b[0], b[6])) return ok(0);
      if (!this.inventory.some((r) => r.user_id === b[0]
          && r.item_kind === b[1] && r.item_id === b[2])) {
        this.inventory.push({ user_id: b[0], item_kind: b[1],
          item_id: b[2], acquired_at: b[3], expires_at: null });
      }
      return ok();
    }
    if (sql.startsWith("UPDATE gateway_offer_purchases")) {
      const row = this.offers.get(b[1]);
      if (!row || row.order_id !== b[2] || row.status !== "pending") {
        return ok(0);
      }
      row.status = "granted";
      return ok();
    }
    if (sql.includes("FROM sqlite_master") && sql.includes("play_purchases")) {
      return { name: "play_purchases" };
    }
    if (sql.includes("FROM play_purchases")) {
      const row = this.purchases.find(
        (r) => r.user_id === b[0] && r.status === "granted");
      return row ? { purchase_token: "tok" } : null;
    }
    if (sql.includes("FROM ludo_gudda_overrides")) {
      return this.guddaOverrides.has(b[0])
        ? { active: this.guddaOverrides.get(b[0]) } : null;
    }
    if (sql.startsWith("INSERT INTO ludo_gudda_overrides")) {
      this.guddaOverrides.set(b[0], b[1]);
      return ok();
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM users WHERE id=?")) {
      const u = this.users.get(b[0]);
      return u ? { ...u } : null;
    }
    if (sql.includes("FROM owner_user_controls")) return null;
    if (sql.includes("FROM service_session_revocations")) {
      return this.revokedHashes && this.revokedHashes.has(b[0])
        ? { x: 1 } : null;
    }
    if (sql.includes("FROM user_auth_identities")) {
      return this.googleIdentities && this.googleIdentities.has(b[0])
        ? { subject: this.googleIdentities.get(b[0]) } : null;
    }
    if (sql.includes("changes()=1") && this.lastChanges !== 1
        && !sql.startsWith("SELECT")) return ok(0);
    if (sql.startsWith("SELECT") && sql.includes("FROM owner_user_tags")) {
      const t = this.tags.filter((x) => x.user_id === b[0] && x.kind === "role_tag")
        .sort((a, c) => c.updated_at - a.updated_at)[0];
      return t ? { tag_id: t.tag_id } : null;
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM owner_user_overrides")) {
      const o = this.overrides.get(b[0]);
      return o ? { ...o } : null;
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM owner_treasury")) {
      return this.treasury ? { balance: this.treasury.balance } : null;
    }
    if (sql.startsWith("UPDATE role_wallets SET balance_coins=0")) {
      const w = this.roleWallets.get(`${b[1]}:${b[2]}`);
      if (!w || w.balance_coins !== b[3]) return ok(0);
      w.balance_coins = 0; return ok();
    }
    if (sql.startsWith("UPDATE owner_treasury SET balance=balance-?")) {
      if (!this.treasury || this.treasury.balance < b[2]
          || !(this.treasury.balance < b[3])) return ok(0);
      this.treasury.balance -= b[0]; return ok();
    }
    if (sql.startsWith("UPDATE users SET coins=coins+?")) {
      const u = this.users.get(b[2]); if (!u) return ok(0);
      u.coins += b[0]; return ok();
    }
    if (sql.startsWith("UPDATE users SET coins=coins-?,")) {
      const u = this.users.get(b[2]);
      if (!u || u.coins < b[3]) return ok(0);
      u.coins -= b[0]; return ok();
    }
    if (sql.startsWith("UPDATE role_wallets SET balance_coins=balance_coins-?")) {
      const w = this.roleWallets.get(`${b[2]}:${b[3]}`);
      if (!w || w.balance_coins < b[4] || w.status !== "active") return ok(0);
      w.balance_coins -= b[0]; return ok();
    }
    if (sql.startsWith("SELECT balance_coins FROM role_wallets")) {
      const w = this.roleWallets.get(`${b[0]}:${b[1]}`);
      return w ? { balance_coins: w.balance_coins } : null;
    }
    if (sql.startsWith("INSERT INTO wallet_ledger")) return ok();
    if (sql.startsWith("UPDATE owner_treasury SET balance=balance+?")) {
      if (!this.treasury || !(this.treasury.balance < b[2])) return ok(0);
      this.treasury.balance += b[0]; return ok();
    }
    if (sql.startsWith("INSERT INTO owner_treasury_ledger")
        || sql.startsWith("INSERT INTO role_wallet_ledger")) return ok();
    if (sql.startsWith("UPDATE users SET role=?")) {
      const u = this.users.get(b[2]);
      if (!u || u.role !== b[3]) return ok(0);
      u.role = b[0]; return ok();
    }
    if (sql.startsWith("INSERT INTO role_wallets")) {
      const k = `${b[0]}:${b[1]}`;
      const credit = sql.includes("excluded.balance_coins") ? b[2] : 0;
      if (!this.roleWallets.has(k)) {
        this.roleWallets.set(k, { balance_coins: credit, status: "active" });
      } else {
        this.roleWallets.get(k).balance_coins += credit;
      }
      return ok();
    }
    if (sql.startsWith("INSERT INTO owner_user_overrides")) {
      this.overrides.set(b[0], { wallet_frozen: b[1], wallet_banned: b[2] });
      return ok();
    }
    if (sql.startsWith("INSERT INTO owner_user_tags")) {
      const t = this.tags.find((x) => x.user_id === b[0] && x.tag_id === b[1]);
      if (t) { t.kind = "role_tag"; t.updated_at = b[4]; }
      else this.tags.push({ user_id: b[0], tag_id: b[1], kind: "role_tag", updated_at: b[4] });
      return ok();
    }
    if (sql.startsWith("DELETE FROM owner_user_tags")) {
      const before = this.tags.length;
      this.tags = this.tags.filter((x) => !(x.user_id === b[0]
        && x.kind === "role_tag"
        && (b[1] ? x.tag_id !== b[1]
          : ["role-coin-seller", "role-merchant"].includes(x.tag_id))));
      return ok(before - this.tags.length);
    }
    if (sql.includes("balance_coins, status FROM role_wallets")) {
      const w = this.roleWallets.get(`${b[0]}:${b[1]}`);
      return w ? { ...w } : null;
    }
    if (sql.includes("FROM role_wallets")) {
      return [...this.roleWallets.entries()]
        .filter(([k]) => k.startsWith(`${b[0]}:`))
        .map(([k, w]) => ({ wallet_type: k.split(":")[1],
          balance: w.balance_coins, status: w.status }));
    }
    if (sql.startsWith("UPDATE users SET coins=coins-?+?")) {
      const u = this.users.get(b[3]);
      if (!u || u.coins < b[4]) return ok(0);
      u.coins = u.coins - b[0] + b[1];
      return ok();
    }
    if (sql.startsWith("UPDATE users SET diamonds=diamonds+?")) {
      const u = this.users.get(b[2]);
      if (u) u.diamonds += b[0];
      return ok(u ? 1 : 0);
    }
    if (sql.startsWith("UPDATE users SET diamonds=diamonds-100")) {
      const u = this.users.get(b[1]);
      if (!u || u.diamonds < 100) return ok(0);
      u.diamonds -= 100;
      return ok();
    }
    if (sql.includes("INSERT OR IGNORE INTO service_game_tokens")) {
      if (!this.tokens.has(b[0])) {
        this.tokens.set(b[0], { user_id: b[0], game_tokens: 0,
          games_played: 0, checkin_last_date: null, checkin_cycle_day: 0 });
      }
      return ok();
    }
    if (sql.includes("FROM service_game_tokens")) {
      const r = this.tokens.get(b[0]);
      return r ? { ...r } : null;
    }
    if (sql.startsWith("UPDATE service_game_tokens SET game_tokens=game_tokens+90")) {
      const r = this.tokens.get(b[1]);
      if (r) r.game_tokens += 90;
      return ok(r ? 1 : 0);
    }
    if (sql.startsWith("INSERT OR IGNORE INTO gift_events")
        || sql.startsWith("INSERT OR IGNORE INTO wallet_ledger")) return ok();
    if (sql.startsWith("SELECT") && sql.includes("FROM family_members WHERE family_id=? AND user_id=?")) {
      const r = this.familyMembers.find(
        (m) => m.family_id === b[0] && m.user_id === b[1]);
      return r ? { ...r } : null;
    }
    if (sql.startsWith("SELECT") && sql.includes("FROM family_members WHERE user_id=?")) {
      const r = this.familyMembers.find((m) => m.user_id === b[0]);
      return r ? { ...r } : null;
    }
    if (sql.includes("SELECT level FROM families")) {
      const f = this.families.get(b[0]);
      return f ? { level: f.level } : null;
    }
    if (sql.startsWith("UPDATE family_members SET role=?")) {
      const [newRole, familyId, target, oldRole, , countRole, cap] = b;
      const r = this.familyMembers.find(
        (m) => m.family_id === familyId && m.user_id === target && m.role === oldRole);
      if (!r) return ok(0);
      const count = this.familyMembers.filter(
        (m) => m.family_id === familyId && m.role === countRole).length;
      if (!(count < cap)) return ok(0);
      r.role = newRole;
      return ok();
    }
    if (sql.startsWith("DELETE FROM family_members")) {
      const i = this.familyMembers.findIndex(
        (m) => m.family_id === b[0] && m.user_id === b[1] && m.role === b[2]);
      if (i < 0) return ok(0);
      this.familyMembers.splice(i, 1);
      return ok();
    }
    if (sql.startsWith("INSERT INTO owner_settings")) {
      this.ownerSettings.set(b[0], b[1]);
      return ok();
    }
    if (sql.startsWith("SELECT value_json FROM owner_settings")) {
      const v = this.ownerSettings.get("feature.room_creation");
      return v === undefined ? null : { value_json: v };
    }
    if (sql.includes("FROM owner_room_controls")) return null;
    if (sql.startsWith("DELETE FROM owner_room_controls")) return ok(0);
    if (sql.startsWith("SELECT * FROM rooms WHERE id=?")) {
      const r = this.rooms.get(b[0]);
      return r ? { ...r } : null;
    }
    if (sql.startsWith("INSERT INTO rooms")) {
      if (this.rooms.has(b[0])) throw new Error("UNIQUE constraint failed");
      this.rooms.set(b[0], { id: b[0], owner_user_id: b[1], name: b[2],
        seat_count: b[3], locked: 0, vip_only: b[4], country_code: b[5],
        created_at: b[6], updated_at: b[7] });
      return ok();
    }
    if (sql.startsWith("UPDATE rooms SET vip_only")) {
      const r = this.rooms.get(b[2]);
      if (!r) return ok(0);
      r.vip_only = b[0]; r.updated_at = b[1];
      return ok();
    }
    if (sql.startsWith("INSERT INTO room_settings")) {
      const cur = this.roomSettings.get(b[0]);
      if (!cur) {
        this.roomSettings.set(b[0], { room_id: b[0], party_mode: b[1],
          room_mode: b[2], updated_at: b[3] });
      } else if (sql.includes("DO UPDATE")) {
        cur.party_mode = b[1]; cur.room_mode = b[2]; cur.updated_at = b[3];
      }
      return ok();
    }
    if (sql.startsWith("SELECT party_mode, room_mode FROM room_settings")) {
      const r = this.roomSettings.get(b[0]);
      return r ? { party_mode: r.party_mode, room_mode: r.room_mode } : null;
    }
    if (sql.startsWith("INSERT OR IGNORE INTO room_members")
        || sql.startsWith("INSERT OR REPLACE INTO room_members")) {
      const cur = this.roomMembers.find(
        (m) => m.room_id === b[0] && m.user_id === b[1]);
      if (!cur) this.roomMembers.push({ room_id: b[0], user_id: b[1],
        seat_index: null, mic_muted: 1, joined_at: b[2], updated_at: b[3] });
      return ok();
    }
    if (sql.startsWith("DELETE FROM room_members WHERE user_id=?")) {
      const before = this.roomMembers.length;
      this.roomMembers = this.roomMembers.filter(
        (m) => !(m.user_id === b[0] && m.room_id !== b[1]));
      return ok(before - this.roomMembers.length);
    }
    if (sql.startsWith("DELETE FROM room_members WHERE room_id=?")) {
      const before = this.roomMembers.length;
      this.roomMembers = this.roomMembers.filter((m) => m.room_id !== b[0]);
      return ok(before - this.roomMembers.length);
    }
    if (sql.startsWith("DELETE FROM rooms")) {
      const r = this.rooms.get(b[0]);
      if (!r || r.owner_user_id !== b[1]) return ok(0);
      this.rooms.delete(b[0]);
      return ok();
    }
    if (sql.startsWith("SELECT user_id, seat_index, mic_muted FROM room_members")) {
      return this.roomMembers.filter((m) => m.room_id === b[0])
        .map((m) => ({ user_id: m.user_id, seat_index: m.seat_index,
          mic_muted: m.mic_muted }));
    }
    if (sql.includes("FROM owner_settings")) {
      return [...this.ownerSettings].map(([key, value_json]) => ({ key, value_json }));
    }
    if (sql.includes("FROM service_vip_preferences")) {
      const v = this.vipPrefs.get(b[0]);
      return v ? { preferences_json: v } : null;
    }
    if (sql.startsWith("INSERT INTO service_vip_preferences")) {
      this.vipPrefs.set(b[0], b[1]);
      return ok();
    }
    if (sql.includes("FROM service_sync_versions")) {
      const v = this.syncVersions.get(b[0]);
      return v === undefined ? null : { version: v };
    }
    if (sql.startsWith("INSERT INTO service_sync_versions")) {
      this.syncVersions.set(b[0], b[1]);
      return ok();
    }

    throw new Error(`unhandled fake SQL: ${sql}`);
  }
}

function req(body, headers = {}) {
  return new Request("https://worker.example/api/internal/wallet-gateway", {
    method: "POST",
    headers: { "content-type": "application/json",
      "x-service-key": "test-key", "x-app-id": "vybed", ...headers },
    body: JSON.stringify(body),
  });
}
const env = (db) => ({ DB: db, SERVICE_GATEWAY_KEY: "test-key" });

test("fails closed when service key env is unset", async () => {
  const res = await handleServiceGateway(
    req({ op: "get_wallet", user_id: "u1" }), { DB: new FakeDb() });
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, "service_gateway_not_configured");
});

test("rejects wrong service key", async () => {
  const res = await handleServiceGateway(
    req({ op: "get_wallet", user_id: "u1" }, { "x-service-key": "nope" }),
    env(new FakeDb()));
  assert.equal(res.status, 401);
});

test("rejects other app header and body/header app mismatch", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(
    req({ op: "get_wallet", user_id: "u1" }, { "x-app-id": "tinni" }), env(db));
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, "app_mismatch");
  res = await handleServiceGateway(
    req({ op: "get_wallet", app_id: "tinni", user_id: "u1" }), env(db));
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, "app_mismatch");
});

test("unknown op and fail-closed ops", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(req({ op: "nope" }), env(db));
  assert.equal(res.status, 400);
  res = await handleServiceGateway(
    req({ op: "treasury_transfer", to_user_id: "u1", amount: 100,
      wallet_type: "normal", idempotency_key: "k1" }), env(db));
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, "treasury_balance_pending");
  res = await handleServiceGateway(req({ op: "store_purchase", idempotency_key: "k2" }), env(db));
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, "op_not_configured");
});

test("money op requires idempotency_key", async () => {
  const res = await handleServiceGateway(
    req({ op: "game_bet", user_id: "u1", amount: 10 }), env(new FakeDb()));
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, "idempotency_key_required");
});

test("get_wallet returns combined wallet", async () => {
  const res = await handleServiceGateway(
    req({ op: "get_wallet", app_id: "vybed", user_id: "u1" }), env(new FakeDb()));
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.wallet.normal, 1000);
  assert.equal(body.wallet.diamonds, 200);
});

test("gift_send debits once; duplicate replay moves nothing", async () => {
  const db = new FakeDb();
  const payload = { op: "gift_send", app_id: "vybed", idempotency_key: "g1",
    sender_user_id: "u1", room_id: "r1",
    gift: { id: "gift1", count: 1 }, total_cost: 100, sender_debit: 100,
    sender_win_credit: 0,
    receiver_credits: [{ user_id: "u2", diamonds: 20 }],
    event_summaries: [{ id: "ev1", receiver_user_id: "u2", total_cost: 100,
      lucky_multiplier: 0, lucky_win_coins: 0, receiver_diamonds: 20 }],
    ledger_ids: ["wh_1"], created_at: 1 };
  let res = await handleServiceGateway(req(payload), env(db));
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.sender.coins, 900);
  assert.equal(body.receivers[0].diamonds, 20);
  res = await handleServiceGateway(req(payload), env(db));
  body = await res.json();
  assert.equal(body.duplicate, true);
  assert.equal(db.users.get("u1").coins, 900);
  assert.equal(db.users.get("u2").diamonds, 20);
});

test("gift_send insufficient coins moves nothing and releases key", async () => {
  const db = new FakeDb();
  const payload = { op: "gift_send", idempotency_key: "g2",
    sender_user_id: "u1", gift: { id: "gift1", count: 1 },
    sender_debit: 5000, sender_win_credit: 0,
    receiver_credits: [{ user_id: "u2", diamonds: 1000 }],
    event_summaries: [], ledger_ids: [] };
  const res = await handleServiceGateway(req(payload), env(db));
  assert.equal(res.status, 409);
  assert.equal(db.users.get("u1").coins, 1000);
  assert.equal(db.idem.size, 0);
});

test("ludo_exchange fixed rate, one way, duplicate-safe", async () => {
  const db = new FakeDb();
  const payload = { op: "ludo_exchange", idempotency_key: "x1", user_id: "u1",
    diamonds_debit: 100, game_tokens_credit: 90, ledger_id: "wh_x" };
  let res = await handleServiceGateway(req(payload), env(db));
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.diamonds, 100);
  assert.equal(body.game_tokens, 90);
  res = await handleServiceGateway(req(payload), env(db));
  body = await res.json();
  assert.equal(body.duplicate, true);
  assert.equal(db.users.get("u1").diamonds, 100);
  // Wrong rate is rejected, never converted at caller rate.
  res = await handleServiceGateway(req({ ...payload,
    idempotency_key: "x2", diamonds_debit: 90, game_tokens_credit: 100 }), env(db));
  assert.equal(res.status, 400);
});

test("op coverage lists are disjoint, exact counts, full contract", () => {
  const impl = new Set(IMPLEMENTED_OPS);
  for (const op of FAIL_CLOSED_OPS) assert.equal(impl.has(op), false, op);
  assert.equal(IMPLEMENTED_OPS.length, 104);
  assert.equal(FAIL_CLOSED_OPS.length, 34);
  assert.equal(impl.size + FAIL_CLOSED_OPS.length, 138);
});

test("tinni-only hierarchy and settlement ops hard-reject on vybed", async () => {
  const db = new FakeDb();
  for (const op of ["hierarchy_portal", "hierarchy_apply",
    "hierarchy_application_respond", "hierarchy_invite",
    "hierarchy_invite_respond", "hierarchy_host_remove",
    "hierarchy_leave", "hierarchy_settlement_recipients"]) {
    const res = await handleServiceGateway(req({ op, user_id: "u1" }), env(db));
    assert.equal(res.status, 400, op);
    assert.equal((await res.json()).error, "hierarchy_tinni_only", op);
  }
  for (const op of ["settle_host_diamonds", "settle_diamond_holds",
    "settle_room_owner_shares", "settle_rocket_launches"]) {
    const res = await handleServiceGateway(
      req({ op, idempotency_key: "s1" }), env(db));
    assert.equal(res.status, 400, op);
    assert.equal((await res.json()).error, "settlement_tinni_only", op);
  }
});

test("data_batch aligns results, refuses money and nested batches", async () => {
  const db = new FakeDb();
  const res = await handleServiceGateway(req({ op: "data_batch", requests: [
    { op: "get_wallet", params: { user_id: "u1" } },
    { op: "sync_upsert", params: { entity_key: "profile:u1", version: 1, data: {} } },
    { op: "store_purchase", params: { user_id: "u1" } },
    { op: "game_bet", params: { user_id: "u1", amount: 5 },
      idempotency_key: "b1" },
    { op: "data_batch", params: { requests: [] } },
    { op: "get_wallet", params: { user_id: "u1", app_id: "tinni" } },
  ] }), env(db));
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.results.length, 6);
  assert.equal(body.results[0].ok, true);
  assert.equal(body.results[0].wallet.normal, 1000);
  assert.equal(body.results[1].accepted, true);
  assert.deepEqual(
    [body.results[2].ok, body.results[2].error], [false, "op_not_configured"]);
  assert.deepEqual(
    [body.results[3].ok, body.results[3].error], [false, "money_op_not_batched"]);
  assert.equal(body.results[4].error, "nested_batch_not_allowed");
  assert.equal(body.results[5].error, "app_mismatch");
  assert.equal(db.users.get("u1").coins, 1000); // money item moved nothing
  const big = await handleServiceGateway(req({ op: "data_batch",
    requests: Array.from({ length: 101 }, () => ({ op: "get_wallet" })) }),
    env(db));
  assert.equal(big.status, 400);
});

test("global_banners returns the injected banner feed items", async () => {
  const db = new FakeDb();
  const items = [
    { kind: "rocket", text: "Rocket Lv.2 launched in Room Nine!",
      room_id: "r9", room_name: "Room Nine", rocket_level: 2,
      created_at: 123 },
    { kind: "gift", text: "A sent Gift to B in Room Nine!",
      room_id: "r9", room_name: "Room Nine", created_at: 122 },
  ];
  let feedDb = null;
  const deps = { globalBannerFeed: async (feedDbArg) => {
    feedDb = feedDbArg;
    return { ok: true, items };
  } };
  const res = await handleServiceGateway(
    req({ op: "global_banners", app_id: "vybed" }), env(db), deps);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.deepEqual(body.items, items);
  assert.equal(feedDb, db);
  // Same op inside data_batch (non-money read) aligns its result.
  const batch = await handleServiceGateway(req({ op: "data_batch",
    requests: [{ op: "global_banners", params: {} }] }), env(db), deps);
  assert.equal(batch.status, 200);
  const batchBody = await batch.json();
  assert.equal(batchBody.results[0].ok, true);
  assert.deepEqual(batchBody.results[0].items, items);
  // Without the injected feed it fails closed, never a fake empty feed
  // from a duplicated implementation.
  const bare = await handleServiceGateway(
    req({ op: "global_banners" }), env(db));
  assert.equal(bare.status, 503);
  assert.equal((await bare.json()).error, "op_not_configured");
});

test("family_set_role enforces rank, owner-only manager, level cap", async () => {
  const db = new FakeDb();
  // u2 (member) cannot promote self via rank rule (actor==target allowed
  // by contract mirror, but manager needs owner) -> only_owner_sets_manager
  let res = await handleServiceGateway(req({ op: "family_set_role",
    actor_user_id: "u2", family_id: "fam1", target_user_id: "u2",
    role: "manager" }), env(db));
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, "only_owner_sets_manager");
  // Level 1 cap: admins max 1, u3 already admin -> promoting u2 fails cap.
  res = await handleServiceGateway(req({ op: "family_set_role",
    actor_user_id: "u1", family_id: "fam1", target_user_id: "u2",
    role: "admin" }), env(db));
  assert.equal(res.status, 409);
  assert.equal((await res.json()).error, "family_role_cap_reached");
  // Owner role is never a role-set target.
  res = await handleServiceGateway(req({ op: "family_set_role",
    actor_user_id: "u1", family_id: "fam1", target_user_id: "u2",
    role: "owner" }), env(db));
  assert.equal(res.status, 400);
  // Demote admin -> member works; repeat is duplicate no-op.
  res = await handleServiceGateway(req({ op: "family_set_role",
    actor_user_id: "u1", family_id: "fam1", target_user_id: "u3",
    role: "member" }), env(db));
  assert.equal(res.status, 200);
  assert.equal(db.familyMembers.find((m) => m.user_id === "u3").role, "member");
  res = await handleServiceGateway(req({ op: "family_set_role",
    actor_user_id: "u1", family_id: "fam1", target_user_id: "u3",
    role: "member" }), env(db));
  assert.equal((await res.json()).duplicate, true);
});

test("family_member_remove and family_leave protect the owner", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(req({ op: "family_member_remove",
    actor_user_id: "u3", family_id: "fam1", target_user_id: "u1" }), env(db));
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, "cannot_remove_owner");
  // member cannot remove admin (rank)
  res = await handleServiceGateway(req({ op: "family_member_remove",
    actor_user_id: "u2", family_id: "fam1", target_user_id: "u3" }), env(db));
  assert.equal((await res.json()).error, "insufficient_family_role");
  // owner cannot leave
  res = await handleServiceGateway(req({ op: "family_leave",
    user_id: "u1", family_id: "fam1" }), env(db));
  assert.equal(res.status, 409);
  assert.equal((await res.json()).error, "owner_cannot_leave");
  // member leaves (family resolved from membership when id omitted)
  res = await handleServiceGateway(req({ op: "family_leave",
    user_id: "u2" }), env(db));
  assert.equal(res.status, 200);
  assert.equal(db.familyMembers.some((m) => m.user_id === "u2"), false);
  // leaving again fails, no silent success
  res = await handleServiceGateway(req({ op: "family_leave",
    user_id: "u2" }), env(db));
  assert.equal(res.status, 403);
});

test("owner_settings_set round-trips through owner_settings_get", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(req({ op: "owner_settings_set",
    settings: { banner_text: "hi", limits: { daily: 5 } } }), env(db));
  assert.equal(res.status, 200);
  res = await handleServiceGateway(req({ op: "owner_settings_get" }), env(db));
  const body = await res.json();
  assert.equal(body.settings.banner_text, "hi");
  assert.equal(body.settings.limits.daily, 5);
  res = await handleServiceGateway(req({ op: "owner_settings_set",
    settings: [1, 2] }), env(db));
  assert.equal(res.status, 400);
});

test("vip_preferences merges, validates keys and level gates", async () => {
  const db = new FakeDb(); // u1 vip_level 6, u2 vip_level 0
  let res = await handleServiceGateway(req({ op: "vip_preferences",
    user_id: "u1", preferences: { hide_last_online: true } }), env(db));
  assert.equal(res.status, 200);
  assert.deepEqual((await res.json()).preferences, { hide_last_online: true });
  // partial update merges, does not wipe
  res = await handleServiceGateway(req({ op: "vip_preferences",
    user_id: "u1", preferences: { disable_say_hi: false } }), env(db));
  assert.deepEqual((await res.json()).preferences,
    { hide_last_online: true, disable_say_hi: false });
  // level gate: hide_country needs 8 > 6
  res = await handleServiceGateway(req({ op: "vip_preferences",
    user_id: "u1", preferences: { hide_country: true } }), env(db));
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, "preference_level_required");
  // unknown key rejected; stored prefs unchanged by failed writes
  res = await handleServiceGateway(req({ op: "vip_preferences",
    user_id: "u1", preferences: { bogus: true } }), env(db));
  assert.equal(res.status, 400);
  assert.deepEqual(JSON.parse(db.vipPrefs.get("u1")),
    { hide_last_online: true, disable_say_hi: false });
});

test("ludo offer purchase credits once; replay and second order move nothing", async () => {
  const db = new FakeDb();
  const payload = { op: "ludo_offer_purchase", app_id: "vybed",
    idempotency_key: "offer-k1", user_id: "u1", order_id: "GPA.1",
    purchase_token_hash: "h", product_id: "ludo_one_time_offer",
    game_tokens: 3000000, coins: 3000000,
    dice_skin_id: "cow_face_dice", price_usd_cents: 20 };
  let res = await handleServiceGateway(req(payload), env(db));
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.purchased, true);
  assert.equal(body.coins, 1000 + 3000000);
  assert.equal(body.game_tokens, 3000000);
  assert.deepEqual(body.dice_skins, ["cow_face_dice"]);
  // exact replay (same idempotency key): original result, no double credit
  res = await handleServiceGateway(req(payload), env(db));
  body = await res.json();
  assert.equal(body.duplicate, true);
  assert.equal(db.users.get("u1").coins, 1000 + 3000000);
  assert.equal(db.tokens.get("u1").game_tokens, 3000000);
  // new key + new order: one-time already used, nothing credited again
  res = await handleServiceGateway(req({ ...payload,
    idempotency_key: "offer-k2", order_id: "GPA.2" }), env(db));
  body = await res.json();
  assert.equal(body.already_purchased, true);
  assert.equal(db.users.get("u1").coins, 1000 + 3000000);
  assert.equal(db.tokens.get("u1").game_tokens, 3000000);
  // status reflects the single purchase
  res = await handleServiceGateway(
    req({ op: "ludo_offer_status", user_id: "u1" }), env(db));
  body = await res.json();
  assert.equal(body.purchased, true);
  assert.equal(body.selected_dice_skin, "cow_face_dice");
});

test("ludo offer rejects wrong amounts and unknown user, credits nothing", async () => {
  const db = new FakeDb();
  const base = { op: "ludo_offer_purchase", idempotency_key: "offer-bad",
    user_id: "u1", order_id: "GPA.9", game_tokens: 20000, coins: 20000,
    dice_skin_id: "cow_face_dice", price_usd_cents: 20 };
  let res = await handleServiceGateway(req(base), env(db));
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, "invalid_offer_amount");
  assert.equal(db.users.get("u1").coins, 1000);
  res = await handleServiceGateway(req({ ...base, user_id: "ghost",
    game_tokens: 3000000, coins: 3000000,
    idempotency_key: "offer-bad2" }), env(db));
  assert.equal(res.status, 404);
  assert.equal(db.offers.size, 0);
});

test("ludo gudda: granted purchase auto, owner activate/deactivate", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(
    req({ op: "ludo_gudda_status", user_id: "u1" }), env(db));
  let body = await res.json();
  assert.deepEqual(
    { recharged: body.recharged, owner_override: body.owner_override, gudda: body.gudda },
    { recharged: false, owner_override: null, gudda: false });
  db.purchases.push({ user_id: "u1", status: "granted" });
  res = await handleServiceGateway(
    req({ op: "ludo_gudda_status", user_id: "u1" }), env(db));
  body = await res.json();
  assert.equal(body.recharged, true);
  assert.equal(body.gudda, true);
  // Refunded-only purchase gudda nahi deta.
  db.purchases.push({ user_id: "u2", status: "refunded" });
  res = await handleServiceGateway(
    req({ op: "ludo_gudda_status", user_id: "u2" }), env(db));
  body = await res.json();
  assert.equal(body.gudda, false);
  // Owner deactivate recharge wale ko bhi band karta hai.
  res = await handleServiceGateway(req({
    op: "owner_ludo_gudda_set", user_id: "u1", active: false, actor: "owner1",
  }), env(db));
  body = await res.json();
  assert.equal(body.gudda, false);
  assert.equal(body.owner_override, false);
  // Owner activate bina recharge wale ko; balance untouched.
  res = await handleServiceGateway(req({
    op: "owner_ludo_gudda_set", user_id: "u2", active: true, actor: "owner1",
  }), env(db));
  body = await res.json();
  assert.equal(body.gudda, true);
  assert.equal(db.users.get("u2").coins, 0);
  res = await handleServiceGateway(req({
    op: "owner_ludo_gudda_set", user_id: "u2", active: "yes",
  }), env(db));
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, "invalid_active");
});

test("set_position syncs old tag, sweeps old wallet, profile role_tag", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(req({
    op: "set_position", user_id: "u1", position: "coinseller", actor: "owner",
  }), env(db));
  let body = await res.json();
  assert.equal(body.role_tag, "coin-seller");
  assert.equal(db.users.get("u1").role, "coin_seller");
  assert.deepEqual(db.tags.map((t) => t.tag_id), ["role-coin-seller"]);
  res = await handleServiceGateway(req({
    op: "profile_get", viewer_id: "u2", target_id: "u1",
  }), env(db));
  assert.equal((await res.json()).user.role_tag, "coin-seller");
  // Switch: purane seller wallet ke coins Treasury, tag merchant.
  db.roleWallets.get("u1:coin_seller").balance_coins = 5000;
  db.treasury = { balance: 100000 };
  res = await handleServiceGateway(req({
    op: "set_position", user_id: "u1", position: "merchant", actor: "owner",
  }), env(db));
  body = await res.json();
  assert.equal(body.swept_to_treasury, 5000);
  assert.equal(body.treasury_balance, 105000);
  assert.equal(body.wallets.coinseller, 0);
  assert.deepEqual(db.tags.map((t) => t.tag_id), ["role-merchant"]);
  // Replay same position: dobara sweep nahi.
  res = await handleServiceGateway(req({
    op: "set_position", user_id: "u1", position: "merchant",
  }), env(db));
  assert.equal((await res.json()).swept_to_treasury, 0);
  assert.equal(db.treasury.balance, 105000);
});

test("set_position frozen exception + sentinel treasury fail-closed", async () => {
  const db = new FakeDb();
  db.users.get("u1").role = "merchant";
  db.roleWallets.set("u1:merchant", { balance_coins: 7000, status: "active" });
  db.treasury = { balance: 9e36 }; // sentinel, asal balance nahi
  let res = await handleServiceGateway(req({
    op: "set_position", user_id: "u1", position: "coinseller",
  }), env(db));
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, "treasury_balance_pending");
  assert.equal(db.users.get("u1").role, "merchant"); // kuch nahi badla
  assert.equal(db.roleWallets.get("u1:merchant").balance_coins, 7000);
  // Frozen: sweep nahi, coins purane wallet me atke, tag sync hota hai.
  res = await handleServiceGateway(req({
    op: "set_position", user_id: "u1", position: "coinseller", frozen: true,
  }), env(db));
  const body = await res.json();
  assert.equal(body.swept_to_treasury, 0);
  assert.equal(body.wallets.merchant, 7000);
  assert.equal(body.role_tag, "coin-seller");
  // None: seller/merchant tag hat jata hai.
  res = await handleServiceGateway(req({
    op: "set_position", user_id: "u1", position: "none", frozen: true,
  }), env(db));
  assert.equal((await res.json()).role_tag, null);
  assert.equal(db.tags.length, 0);
});

test("diamond_convert 5=3, mismatch rejected, replay duplicate", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(req({
    op: "diamond_convert", user_id: "u1", diamonds: 5,
    coins_expected: 5, rate: 0.6, idempotency_key: "dc-bad",
  }), env(db));
  assert.equal(res.status, 400);
  assert.equal(db.users.get("u1").diamonds, 200);
  const payload = {
    op: "diamond_convert", user_id: "u1", diamonds: 5,
    coins_expected: 3, rate: 0.6, idempotency_key: "dc-1",
  };
  res = await handleServiceGateway(req(payload), env(db));
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.coins, 3);
  assert.equal(body.current_diamonds, 195);
  assert.equal(body.current_coins, 1003);
  res = await handleServiceGateway(req(payload), env(db));
  body = await res.json();
  assert.equal(body.duplicate, true);
  assert.equal(db.users.get("u1").diamonds, 195);
  assert.equal(db.users.get("u1").coins, 1003);
  res = await handleServiceGateway(req({
    op: "diamond_convert", user_id: "u1", diamonds: 7,
    coins_expected: 4, rate: 0.6, idempotency_key: "dc-7",
  }), env(db));
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, "diamonds_must_be_multiple_of_5");
});

test("role_coins_transfer uses injected orchestration, maps balances", async () => {
  const db = new FakeDb();
  const seen = [];
  const deps = {
    runRoleTransfer: async (args) => {
      seen.push(args);
      if (args.credentialHash.length !== 64) throw new Error("bad hash");
      return {
        ok: true, transfer_id: "t1", sender_role_coin_balance: 9,
        receiver_coin_balance: 1, coins_bonus: 0,
        vip_award: null, invite_dollar_commission: null,
      };
    },
  };
  const payload = {
    op: "role_coins_transfer", sender_user_id: "u1",
    receiver_user_id: "u2", wallet_type: "coin_seller",
    receiver_wallet_type: "normal", coins: 1, credential: "1234",
    idempotency_key: "rt-1",
  };
  // No injection -> fail closed, never a copy of the logic here.
  let res = await handleServiceGateway(req(payload), env(db));
  assert.equal(res.status, 503);
  res = await handleServiceGateway(req(payload), env(db), deps);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.sender_balance, 9);
  assert.equal(body.receiver_balance, 1);
  assert.equal(seen[0].walletType, "coin_seller");
  assert.equal(seen[0].idempotencyKey, "rt-1");
  // Seller -> seller wallet rejected before orchestration.
  res = await handleServiceGateway(req({
    ...payload, receiver_wallet_type: "coin_seller",
    idempotency_key: "rt-2",
  }), env(db), deps);
  assert.equal(res.status, 400);
  assert.equal(seen.length, 1);
});

test("treasury send/withdraw watched: exact delta, replay, net zero", async () => {
  const db = new FakeDb();
  db.treasury = { balance: 100000 };
  let res = await handleServiceGateway(req({ op: "get_treasury" }), env(db));
  assert.equal((await res.json()).treasury.balance, 100000);
  const send = { op: "treasury_transfer", to_user_id: "u1", amount: 100,
    wallet_type: "normal", actor: "owner", idempotency_key: "ts-1" };
  res = await handleServiceGateway(req(send), env(db));
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.treasury_balance, 99900);
  assert.equal(body.wallet_balance, 1100);
  res = await handleServiceGateway(req(send), env(db));
  body = await res.json();
  assert.equal(body.duplicate, true);
  assert.equal(db.treasury.balance, 99900);
  assert.equal(db.users.get("u1").coins, 1100);
  const wd = { op: "treasury_withdraw", from_user_id: "u1", amount: 100,
    wallet_type: "normal", actor: "owner", idempotency_key: "tw-1" };
  res = await handleServiceGateway(req(wd), env(db));
  body = await res.json();
  assert.equal(body.treasury_balance, 100000);
  assert.equal(body.wallet_balance, 1000);
  res = await handleServiceGateway(req(wd), env(db));
  assert.equal((await res.json()).duplicate, true);
  assert.equal(db.treasury.balance, 100000);
  // Insufficient treasury: fail closed, kuch nahi hilta.
  res = await handleServiceGateway(req({ ...send, amount: 200000,
    idempotency_key: "ts-2" }), env(db));
  assert.equal(res.status, 409);
  assert.equal(db.users.get("u1").coins, 1000);
});

test("treasury role wallet send/withdraw + role required", async () => {
  const db = new FakeDb();
  db.treasury = { balance: 50000 };
  let res = await handleServiceGateway(req({
    op: "treasury_transfer", to_user_id: "u1", amount: 100,
    wallet_type: "coinseller", idempotency_key: "tr-0",
  }), env(db));
  assert.equal(res.status, 403); // u1 abhi seller nahi
  db.users.get("u1").role = "coin_seller";
  res = await handleServiceGateway(req({
    op: "treasury_transfer", to_user_id: "u1", amount: 100,
    wallet_type: "coinseller", idempotency_key: "tr-1",
  }), env(db));
  assert.equal(res.status, 200);
  assert.equal((await res.json()).wallet_balance, 100);
  assert.equal(db.treasury.balance, 49900);
  res = await handleServiceGateway(req({
    op: "treasury_withdraw", from_user_id: "u1", amount: 100,
    wallet_type: "coinseller", idempotency_key: "tr-2",
  }), env(db));
  assert.equal((await res.json()).wallet_balance, 0);
  assert.equal(db.treasury.balance, 50000);
});

test("role_credential_set validates PIN and role", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(req({
    op: "role_credential_set", user_id: "u1",
    wallet_type: "coin_seller", credential: "1234",
  }), env(db));
  assert.equal(res.status, 403);
  db.users.get("u1").role = "coin_seller";
  res = await handleServiceGateway(req({
    op: "role_credential_set", user_id: "u1",
    wallet_type: "coin_seller", credential: "12",
  }), env(db));
  assert.equal(res.status, 400);
  res = await handleServiceGateway(req({
    op: "role_credential_set", user_id: "u1",
    wallet_type: "coin_seller", credential: "1234",
  }), env(db));
  assert.equal(res.status, 200);
  assert.equal((await res.json()).credential_set, true);
});

test("auth_google_upsert uses injected login logic, fail-closed without", async () => {
  const db = new FakeDb();
  let res = await handleServiceGateway(
    req({ op: "auth_google_upsert", google_sub: "sub1" }), env(db));
  assert.equal(res.status, 503);
  assert.equal((await res.json()).error, "op_not_configured");
  const deps = {
    googleUpsert: async (claims) => {
      assert.equal(claims.sub, "sub1");
      return { user: { id: "g_sub1", display_name: "G" },
        userId: "g_sub1", isNewGoogleAccount: true };
    },
  };
  res = await handleServiceGateway(
    req({ op: "auth_google_upsert", google_sub: "sub1",
      email: "g@example.com", name: "G" }), env(db), deps);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.user.user_id, "g_sub1");
  assert.equal(body.is_new_user, true);
});

test("worker_session_mint checks revoked, identity, user", async () => {
  const db = new FakeDb();
  db.googleIdentities = new Map([["u1", "sub1"]]);
  db.revokedHashes = new Set();
  const hash = "a".repeat(64);
  const deps = { mintWorkerSession: async (userId) => "tok-" + userId };
  const mintEnv = { ...env(db), SESSION_SECRET: "test-secret" };
  const call = (body) => handleServiceGateway(
    req({ op: "worker_session_mint", ...body }), mintEnv, deps);
  let res = await call({ user_id: "u1", token_hash: hash });
  assert.equal(res.status, 200);
  assert.equal((await res.json()).token, "tok-u1");
  // revoked GCloud token hash -> 401, no hint
  db.revokedHashes.add(hash);
  res = await call({ user_id: "u1", token_hash: hash });
  assert.equal(res.status, 401);
  assert.equal((await res.json()).error, "unauthorized");
  db.revokedHashes.clear();
  // no google identity linked -> 401
  res = await call({ user_id: "u2", token_hash: hash });
  assert.equal(res.status, 401);
  // unknown user -> 401
  res = await call({ user_id: "nope", token_hash: hash });
  assert.equal(res.status, 401);
  // bad hash shape -> 401
  res = await call({ user_id: "u1", token_hash: "xyz" });
  assert.equal(res.status, 401);
  // no injection -> fail-closed 503
  res = await handleServiceGateway(
    req({ op: "worker_session_mint", user_id: "u1", token_hash: hash }),
    mintEnv);
  assert.equal(res.status, 503);
});

test("room_create bina room_id: owner public ID hi room ID (GCloud shape)", async () => {
  const db = new FakeDb();
  db.users.get("u1").country_code = "IN";
  const call = (body) => handleServiceGateway(
    req({ op: "room_create", ...body }), env(db));
  // GCloud rooms.createRoom bilkul aisa bhejta hai — room_id nahi.
  let res = await call({ owner_id: "u1", name: "Mera Room", seat_count: 12,
    party_mode: "Event hosting mode", room_mode: "game", vip_only: 0 });
  assert.equal(res.status, 200);
  let body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.room_id, "91000001");
  assert.equal(body.display_id, "91000001");
  assert.equal(body.existing, false);
  assert.equal(body.party_mode, "Event hosting mode");
  assert.equal(body.room_mode, "game");
  assert.equal(db.rooms.get("91000001").country_code, "IN");
  assert.equal(db.roomSettings.get("91000001").room_mode, "game");
  assert.equal(db.roomMembers.some(
    (m) => m.room_id === "91000001" && m.user_id === "u1"), true);
  assert.equal(body.snapshot.room.id, "91000001");
  // Dobara create = wahi room, duplicate nahi.
  res = await call({ owner_id: "u1", name: "Dusra Naam", seat_count: 8 });
  assert.equal(res.status, 200);
  body = await res.json();
  assert.equal(body.existing, true);
  assert.equal(body.room_id, "91000001");
  assert.equal(body.name, "Mera Room");
  assert.equal(db.rooms.size, 1);
  // Dusra user usi ID par room nahi le sakta.
  db.users.get("u2").country_code = "IN";
  res = await call({ owner_id: "u2", room_id: "91000001", name: "Chori" });
  assert.equal(res.status, 409);
  assert.equal((await res.json()).error, "room_id_taken");
  // Country na ho to saaf error, room nahi banta.
  db.users.get("u2").country_code = "";
  res = await call({ owner_id: "u2", name: "Bina Country" });
  assert.equal(res.status, 409);
  assert.equal((await res.json()).error, "country_required_for_room");
  assert.equal(db.rooms.has("91000002"), false);
});

test("room_join exits other rooms only after gates pass", async () => {
  const db = new FakeDb();
  db.rooms.set("roomA", { id: "roomA", owner_user_id: "u2", locked: 0 });
  db.rooms.set("roomB", { id: "roomB", owner_user_id: "u2", locked: 0 });
  db.roomMembers.push(
    { room_id: "roomA", user_id: "u1", seat_index: 3, mic_muted: 0 },
    { room_id: "roomA", user_id: "u2", seat_index: 0, mic_muted: 0 },
  );
  // Failed entry (room missing): purana room bilkul safe.
  let res = await handleServiceGateway(
    req({ op: "room_join", room_id: "nope", user_id: "u1" }), env(db));
  assert.equal(res.status, 404);
  assert.equal(db.roomMembers.some(
    (m) => m.room_id === "roomA" && m.user_id === "u1"), true);
  // Safal entry: dusre room ki row gayab, naye room me row hai,
  // dusre user ki row untouched.
  res = await handleServiceGateway(
    req({ op: "room_join", room_id: "roomB", user_id: "u1" }), env(db));
  assert.equal(res.status, 200);
  assert.equal(db.roomMembers.some(
    (m) => m.room_id === "roomA" && m.user_id === "u1"), false);
  assert.equal(db.roomMembers.some(
    (m) => m.room_id === "roomB" && m.user_id === "u1"), true);
  assert.equal(db.roomMembers.some(
    (m) => m.room_id === "roomA" && m.user_id === "u2"), true);
});
