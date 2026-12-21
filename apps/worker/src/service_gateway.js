// Authenticated service gateway: GCloud logic -> this Worker's D1 data.
// Data stays on Cloudflare; this module is the ONLY internal entry point.
// Fail-closed: no service key env => 503 for every op. This Worker serves
// exactly one app; any other app id (header or body) is rejected, so data
// can never cross apps. Money/write ops require an idempotency_key and
// dedupe server-side: a replay returns the ORIGINAL result and moves
// nothing. Treasury ops move the REAL owner_treasury balance only;
// a missing/sentinel row fails closed, never treated as money.

const APP_ID = "vybed";

export const IMPLEMENTED_OPS = Object.freeze([
  // wallet / money
  "get_wallet", "get_history", "set_position",
  "get_treasury", "treasury_transfer", "treasury_withdraw", "sync_user_data", "sync_upsert",
  "gift_send", "game_bet", "game_payouts", "gift_history",
  "event_batch_sync", "diamond_convert", "role_coins_transfer", "role_credential_set",
  "ludo_bet_charge", "ludo_bet_refund", "ludo_settle", "ludo_exchange",
  "ludo_tasks_get", "ludo_task_claim",
  "ludo_gudda_status", "owner_ludo_gudda_set",
  "ludo_offer_purchase", "ludo_offer_status",
  // auth / user / DM
  "auth_google_upsert", "worker_session_mint",
  "auth_refresh_check", "auth_session_revoke",
  "profile_get", "profile_update", "profile_avatar", "profile_visitors",
  "social_stats", "social_list", "social_follow", "social_block",
  "friend_set", "rankings",
  "dm_send", "dm_thread", "dm_inbox", "dm_seen", "dm_mute",
  "dm_delete_conversation", "inbox_official",
  "red_envelope_send", "red_envelope_list", "red_envelope_claim",
  "red_envelope_expire_sweep", "expire_red_envelopes",
  "call_start", "call_respond", "call_charge", "call_end",
  "call_status", "call_incoming", "call_mute",
  "push_device_register", "push_preferences", "push_device_remove",
  // rooms
  "room_snapshot", "room_create", "room_delete", "room_join",
  "room_lock_check",
  "room_follow", "room_blacklist", "room_report", "room_seat_mutate",
  "room_kick", "room_unkick", "gift_catalog_overrides",
  "global_banners",
  // social / commerce / owner (clear-schema subset)
  "cp_ranking", "cp_memories", "family_my", "family_list", "family_get",
  "family_set_role", "family_member_remove", "family_leave",
  "vip_preferences",
  "weekly_status", "weekly_claim",
  "owner_audit_write", "owner_search_users", "owner_search_rooms",
  "owner_settings_get", "owner_settings_set",
  // batch transport (non-money ops only; money stays single-call)
  "data_batch",
  // Tinni-only contract ops: correct behaviour on this VybeD gateway
  // is a hard rejection, never touching VybeD data for Tinni logic.
  "hierarchy_portal", "hierarchy_apply", "hierarchy_application_respond",
  "hierarchy_invite", "hierarchy_invite_respond", "hierarchy_host_remove",
  "hierarchy_leave", "hierarchy_settlement_recipients",
  "settle_host_diamonds", "settle_diamond_holds",
  "settle_room_owner_shares", "settle_rocket_launches",
]);

// Known contract ops deliberately NOT implemented here: contract/schema is
// ambiguous or the amount/rate is undecided, so they fail closed with
// 503 op_not_configured instead of guessing money behaviour.
export const FAIL_CLOSED_OPS = Object.freeze([
  "inbox_activity", "inbox_activity_read",
  "room_themes", "rocket_reward_claim",
  "room_theme_purchase", "lucky_pouch_create", "lucky_pouch_claim",
  "ludo_escrow_retry", "retention_cleanup",
  "cp_request", "cp_respond", "cp_disconnect", "cp_heartbeat", "cp_ring",
  "family_create", "family_join_request", "family_join_resolve",
  "family_notice", "family_checkin", "family_wallet_send",
  "store_catalog", "store_purchase", "store_equip", "store_send",
  "vip_status", "vip_support_ticket",
  "owner_economy_get", "owner_economy_set",
  "owner_banner_list", "owner_banner_save", "owner_banner_delete",
  "owner_notification_send", "owner_staff_list", "owner_staff_save",
]);

const MONEY_OPS = new Set([
  "gift_send", "game_bet", "game_payouts",
  "diamond_convert", "role_coins_transfer",
  "ludo_bet_charge", "ludo_bet_refund", "ludo_settle", "ludo_exchange",
  "ludo_task_claim", "ludo_offer_purchase", "red_envelope_send", "red_envelope_claim",
  "call_start", "call_charge", "room_theme_purchase",
  "lucky_pouch_create", "lucky_pouch_claim", "weekly_claim",
  "treasury_transfer", "treasury_withdraw",
]);
// Write ops that must carry a key even though they move no money.
const IDEM_WRITE_OPS = new Set([...MONEY_OPS, "dm_send", "event_batch_sync"]);

function gwError(code, status) {
  const e = new Error(code);
  e.code = code;
  e.status = status || 400;
  return e;
}
function json(body, status) {
  return new Response(JSON.stringify(body), {
    status: status || 200,
    headers: { "content-type": "application/json" },
  });
}
function reqId(raw, code) {
  const id = String(raw === undefined || raw === null ? "" : raw).trim();
  if (!id || id.length > 200) throw gwError(code || "invalid_id", 400);
  return id;
}
function reqInt(raw, code, min) {
  const n = Number(raw);
  if (!Number.isSafeInteger(n) || n < (min === undefined ? 0 : min)) {
    throw gwError(code || "invalid_amount", 400);
  }
  return n;
}
function optLimit(raw, def, max) {
  const n = Math.floor(Number(raw) || def);
  return Math.min(max, Math.max(1, n));
}
const nowMs = () => Date.now();

async function sha256Hex(text) {
  const buf = await crypto.subtle.digest(
    "SHA-256", new TextEncoder().encode(String(text)));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function keyMatches(given, expected) {
  if (!given || !expected) return false;
  const [a, b] = await Promise.all([sha256Hex(given), sha256Hex(expected)]);
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.min(a.length, b.length); i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

const schemaReady = new WeakSet();
async function ensureSchema(db) {
  if (schemaReady.has(db)) return;
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS service_gateway_idempotency (
      op TEXT NOT NULL, idempotency_key TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending', result_json TEXT,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
      PRIMARY KEY (op, idempotency_key))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_game_tokens (
      user_id TEXT PRIMARY KEY, game_tokens INTEGER NOT NULL DEFAULT 0,
      games_played INTEGER NOT NULL DEFAULT 0,
      checkin_last_date TEXT, checkin_cycle_day INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_game_token_claims (
      user_id TEXT NOT NULL, claim_key TEXT NOT NULL,
      amount INTEGER NOT NULL, created_at INTEGER NOT NULL,
      PRIMARY KEY (user_id, claim_key))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_ludo_escrow (
      room_id TEXT NOT NULL, escrow_epoch TEXT NOT NULL,
      user_id TEXT NOT NULL, bet INTEGER NOT NULL,
      state TEXT NOT NULL DEFAULT 'charged', updated_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, escrow_epoch, user_id))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_session_revocations (
      user_id TEXT NOT NULL, token_hash TEXT NOT NULL,
      created_at INTEGER NOT NULL, PRIMARY KEY (user_id, token_hash))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_sync_versions (
      entity_key TEXT PRIMARY KEY, version INTEGER NOT NULL,
      updated_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_vip_preferences (
      user_id TEXT PRIMARY KEY, preferences_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS gateway_offer_purchases (
      app_id TEXT NOT NULL, user_id TEXT NOT NULL, order_id TEXT NOT NULL,
      idempotency_key TEXT NOT NULL, purchase_token_hash TEXT NOT NULL,
      product_id TEXT NOT NULL, game_tokens INTEGER NOT NULL,
      coins INTEGER NOT NULL, dice_skin_id TEXT NOT NULL,
      price_usd_cents INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending', created_at INTEGER NOT NULL,
      PRIMARY KEY (app_id, user_id), UNIQUE (app_id, order_id),
      UNIQUE (app_id, idempotency_key))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS gateway_user_inventory (
      user_id TEXT NOT NULL, item_kind TEXT NOT NULL, item_id TEXT NOT NULL,
      acquired_at INTEGER NOT NULL, expires_at INTEGER,
      PRIMARY KEY (user_id, item_kind, item_id))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS ludo_gudda_overrides (
      user_id TEXT PRIMARY KEY, active INTEGER NOT NULL DEFAULT 0,
      actor TEXT NOT NULL DEFAULT '', updated_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_tags (
      user_id TEXT NOT NULL, tag_id TEXT NOT NULL, name TEXT NOT NULL,
      color TEXT NOT NULL DEFAULT '#FFD54F',
      kind TEXT NOT NULL DEFAULT 'custom',
      designation TEXT NOT NULL DEFAULT '',
      background_color TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
      PRIMARY KEY(user_id,tag_id))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_overrides (
      user_id TEXT PRIMARY KEY,
      invisible_id INTEGER NOT NULL DEFAULT 0,
      locked_room_bypass INTEGER NOT NULL DEFAULT 0,
      wallet_frozen INTEGER NOT NULL DEFAULT 0,
      wallet_banned INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS role_wallets (
      user_id TEXT NOT NULL,
      wallet_type TEXT NOT NULL CHECK(wallet_type IN ('coin_seller','merchant')),
      balance_coins INTEGER NOT NULL DEFAULT 0 CHECK(balance_coins>=0),
      status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','banned')),
      credential_hash TEXT,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
      PRIMARY KEY(user_id,wallet_type))`),
    db.prepare(`CREATE TABLE IF NOT EXISTS role_wallet_ledger (
      id TEXT PRIMARY KEY, user_id TEXT NOT NULL,
      wallet_type TEXT NOT NULL CHECK(wallet_type IN ('coin_seller','merchant')),
      kind TEXT NOT NULL, coin_amount INTEGER NOT NULL DEFAULT 0,
      coin_balance_after INTEGER NOT NULL DEFAULT 0,
      counterparty_user_id TEXT, reference_id TEXT,
      created_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_treasury (
      id TEXT PRIMARY KEY,
      balance INTEGER NOT NULL DEFAULT 0 CHECK (balance >= 0),
      updated_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_treasury_ledger (
      id TEXT PRIMARY KEY, amount INTEGER NOT NULL,
      balance_after INTEGER NOT NULL CHECK (balance_after >= 0),
      kind TEXT NOT NULL, target_user_id TEXT,
      actor_id TEXT NOT NULL, note TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS diamond_conversions (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      diamonds INTEGER NOT NULL CHECK(diamonds>0),
      coins INTEGER NOT NULL CHECK(coins>=0),
      rate REAL NOT NULL,
      created_at INTEGER NOT NULL)`),
    db.prepare(`CREATE TABLE IF NOT EXISTS service_call_billing (
      call_id TEXT PRIMARY KEY, billed_minutes INTEGER NOT NULL DEFAULT 0,
      cost_coins_per_minute INTEGER NOT NULL DEFAULT 0,
      receiver_diamonds_per_minute INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL)`),
  ]);
  schemaReady.add(db);
}

// Exactly-once wrapper: claim the key first (pending), run, store result.
// A completed replay returns the original result; a pending replay means
// the outcome is unknown (crash window) and fails closed 409 instead of
// risking a second money move. A clean failure releases the claim.
async function idempotent(db, op, key, fn) {
  const existing = await db.prepare(
    "SELECT status, result_json FROM service_gateway_idempotency WHERE op=? AND idempotency_key=?")
    .bind(op, key).first();
  if (existing) {
    if (existing.status === "done" && existing.result_json) {
      return { ...JSON.parse(existing.result_json), duplicate: true };
    }
    throw gwError("outcome_unknown", 409);
  }
  const t = nowMs();
  try {
    await db.prepare(
      "INSERT INTO service_gateway_idempotency (op,idempotency_key,status,created_at,updated_at) VALUES (?,?, 'pending',?,?)")
      .bind(op, key, t, t).run();
  } catch (_) {
    // Lost the claim race: treat like a pending replay.
    throw gwError("outcome_unknown", 409);
  }
  try {
    const result = await fn();
    if (result && result.cacheable === false) {
      // Non-final outcome (e.g. ludo charge insufficient): do not consume
      // the key, a retry after top-up must be able to charge.
      await db.prepare(
        "DELETE FROM service_gateway_idempotency WHERE op=? AND idempotency_key=?")
        .bind(op, key).run();
      const { cacheable, ...rest } = result;
      return rest;
    }
    await db.prepare(
      "UPDATE service_gateway_idempotency SET status='done', result_json=?, updated_at=? WHERE op=? AND idempotency_key=?")
      .bind(JSON.stringify(result), nowMs(), op, key).run();
    return result;
  } catch (e) {
    await db.prepare(
      "DELETE FROM service_gateway_idempotency WHERE op=? AND idempotency_key=? AND status='pending'")
      .bind(op, key).run().catch(() => {});
    throw e;
  }
}

async function userRow(db, userId) {
  return db.prepare(
    "SELECT id, public_id, display_name, avatar_key, coins, diamonds, vip_level, role, profile_setup_required, bio, language, country_code, country_name, flag_emoji, gender, date_of_birth, age_change_count, country_change_count, gender_change_count FROM users WHERE id=?")
    .bind(userId).first();
}
async function assertActive(db, userId) {
  const row = await userRow(db, userId);
  if (!row) throw gwError("user_not_found", 404);
  const ctl = await db.prepare(
    "SELECT status FROM owner_user_controls WHERE user_id=?").bind(userId).first()
    .catch(() => null);
  if (ctl && ctl.status === "banned") throw gwError("user_banned", 403);
  if (ctl && ctl.status === "suspended") throw gwError("user_suspended", 403);
  return row;
}
const ROLE_TAG_BY_ROLE = { coin_seller: "coin-seller", merchant: "merchant" };
async function roleTagFor(db, row) {
  if (!row) return null;
  const tag = await db.prepare(
    "SELECT tag_id FROM owner_user_tags WHERE user_id=? AND kind='role_tag' ORDER BY updated_at DESC LIMIT 1")
    .bind(row.id).first().catch(() => null);
  if (tag && tag.tag_id) return String(tag.tag_id).replace(/^role-/, "");
  // Self-heal read: position hai par tag row missing hai to wahi purana
  // tag slug do (coin-seller gold / merchant purple PNG, app side).
  return ROLE_TAG_BY_ROLE[row.role] || null;
}
async function publicUserWithTag(db, row) {
  if (!row) return null;
  return { ...publicUser(row), role_tag: await roleTagFor(db, row) };
}
function publicUser(row) {
  if (!row) return null;
  return {
    user_id: row.id, public_id: row.public_id || null,
    display_name: row.display_name || "", avatar_key: row.avatar_key || null,
    vip_level: Number(row.vip_level || 0), role: row.role || "user",
    profile_setup_required: !!row.profile_setup_required,
    bio: row.bio || "", language: row.language || "English",
    country_code: row.country_code || null, country_name: row.country_name || null,
    flag_emoji: row.flag_emoji || null, gender: row.gender || null,
    role_tag: ROLE_TAG_BY_ROLE[row.role] || null,
  };
}

// set_position (Mr. Wrong, 2026-12-13): kisi ID ko coinseller/merchant
// do to ID par wahi purana TAG dikhna chahiye (coin-seller gold coin
// pill / merchant purple bag pill — build_role_tags.py wale PNG,
// role-coin-seller / role-merchant). Position aur tag hamesha sync:
// ek hi position ek time par (mutually exclusive), purane role wallet
// ke coins Treasury sweep, frozen/banned wallet exception (coins wahi
// atke rehte hain, sweep nahi). Treasury asal balance confirm bina
// (sentinel/missing) sweep wala switch fail-closed 503 — koi paisa
// nahi hilta, position bhi nahi badalti. Replay safe hai: same
// position dobara = swept 0, tag wahi.
const POSITION_ROLE = { coinseller: "coin_seller", merchant: "merchant", none: "user" };
const POSITION_TAG = {
  coinseller: ["role-coin-seller", "Coin Seller"],
  merchant: ["role-merchant", "Merchant"],
};
const TREASURY_SENTINEL_MIN = 9e35;
export async function setUserPosition(db, p) {
  const userId = reqId(p.user_id, "invalid_user");
  const rawPos = String(p.position ?? "").trim().toLowerCase().replace(/[-_]/g, "");
  const position = rawPos === "coinseller" || rawPos === "seller" ? "coinseller"
    : rawPos === "merchant" ? "merchant"
    : rawPos === "none" || rawPos === "user" ? "none" : null;
  if (!position) throw gwError("position_conflict", 400);
  await ensureSchema(db);
  // Minimal columns only: owner-panel schema me users ka subset hota
  // hai, profile columns yahan nahi chahiye.
  const row = await db.prepare(
    "SELECT id, role, coins, diamonds FROM users WHERE id=?")
    .bind(userId).first();
  if (!row) throw gwError("user_not_found", 404);
  const prevRole = String(row.role || "user");
  if (prevRole === "platform_owner") throw gwError("position_conflict", 409);
  const previousPosition = prevRole === "coin_seller" ? "coinseller"
    : prevRole === "merchant" ? "merchant" : "none";
  const newRole = POSITION_ROLE[position];
  const ovr = await db.prepare(
    "SELECT wallet_frozen, wallet_banned FROM owner_user_overrides WHERE user_id=?")
    .bind(userId).first().catch(() => null);
  const ctl = await db.prepare(
    "SELECT status FROM owner_user_controls WHERE user_id=?").bind(userId).first()
    .catch(() => null);
  const frozen = p.frozen !== undefined ? !!p.frozen
    : !!(ovr && Number(ovr.wallet_frozen) === 1);
  const banned = p.banned !== undefined ? !!p.banned
    : !!(ovr && Number(ovr.wallet_banned) === 1)
      || !!(ctl && ctl.status === "banned");
  // Purana role wallet (jo ab hat raha hai) — sweep amount.
  const oldType = (prevRole === "coin_seller" || prevRole === "merchant")
    && prevRole !== newRole ? prevRole : null;
  let swept = 0;
  if (oldType) {
    const w = await db.prepare(
      "SELECT balance_coins, status FROM role_wallets WHERE user_id=? AND wallet_type=?")
      .bind(userId, oldType).first().catch(() => null);
    const bal = Number(w?.balance_coins || 0);
    if (bal > 0 && !frozen && String(w?.status || "active") !== "banned") swept = bal;
  }
  let treasuryBalance = null;
  if (swept > 0) {
    const t = await db.prepare(
      "SELECT balance FROM owner_treasury WHERE id='main'").first().catch(() => null);
    const tb = Number(t?.balance);
    if (!t || !Number.isSafeInteger(tb) || tb < 0 || tb >= TREASURY_SENTINEL_MIN) {
      throw gwError("treasury_balance_pending", 503);
    }
    treasuryBalance = tb + swept;
  }
  const ts = nowMs();
  const actor = String(p.actor || "gateway").slice(0, 100);
  const ref = crypto.randomUUID();
  const stmts = [];
  const gate = () => (stmts.length ? " AND changes()=1" : "");
  if (swept > 0) {
    stmts.push(db.prepare(
      `UPDATE role_wallets SET balance_coins=0, updated_at=?
       WHERE user_id=? AND wallet_type=? AND balance_coins=?`)
      .bind(ts, userId, oldType, swept));
    stmts.push(db.prepare(
      `UPDATE owner_treasury SET balance=balance+?, updated_at=?
       WHERE id='main' AND balance<?${gate()}`)
      .bind(swept, ts, TREASURY_SENTINEL_MIN));
    stmts.push(db.prepare(
      `INSERT INTO owner_treasury_ledger
         (id,amount,balance_after,kind,target_user_id,actor_id,note,created_at)
       SELECT ?,?,(SELECT balance FROM owner_treasury WHERE id='main'),
         'position_sweep',?,?,?,? WHERE changes()=1`)
      .bind(ref, swept, userId, actor, oldType + "->" + position, ts));
    stmts.push(db.prepare(
      `INSERT INTO role_wallet_ledger
         (id,user_id,wallet_type,kind,coin_amount,coin_balance_after,
          counterparty_user_id,reference_id,created_at)
       SELECT ?,?,?,'position_sweep',?,0,NULL,?,? WHERE changes()=1`)
      .bind(crypto.randomUUID(), userId, oldType, -swept, ref, ts));
  }
  stmts.push(db.prepare(
    `UPDATE users SET role=?, updated_at=? WHERE id=? AND role=?${gate()}`)
    .bind(newRole, ts, userId, prevRole));
  if (position !== "none") {
    // Naya role wallet row (balance jo hai wahi; frozen purana wala
    // apni jagah rehta hai, wapas aane par milega).
    stmts.push(db.prepare(
      `INSERT INTO role_wallets
         (user_id,wallet_type,balance_coins,status,credential_hash,created_at,updated_at)
       SELECT ?,?,0,'active',NULL,?,? WHERE changes()=1
       ON CONFLICT(user_id,wallet_type) DO UPDATE SET updated_at=excluded.updated_at`)
      .bind(userId, newRole, ts, ts));
  }
  if (p.frozen !== undefined || p.banned !== undefined) {
    stmts.push(db.prepare(
      `INSERT INTO owner_user_overrides
         (user_id,invisible_id,locked_room_bypass,wallet_frozen,wallet_banned,updated_at)
       SELECT ?,0,0,?,?,? WHERE changes()=1
       ON CONFLICT(user_id) DO UPDATE SET
         wallet_frozen=excluded.wallet_frozen,
         wallet_banned=excluded.wallet_banned,
         updated_at=excluded.updated_at`)
      .bind(userId, frozen ? 1 : 0, banned ? 1 : 0, ts));
  }
  // Tag sync — purana design, ek hi role tag per ID.
  if (position !== "none") {
    const [tagId, tagName] = POSITION_TAG[position];
    stmts.push(db.prepare(
      `INSERT INTO owner_user_tags
         (user_id,tag_id,name,color,kind,designation,background_color,created_at,updated_at)
       SELECT ?,?,?,'#FFD54F','role_tag','','',?,? WHERE changes()=1
       ON CONFLICT(user_id,tag_id) DO UPDATE SET
         name=excluded.name, kind='role_tag', updated_at=excluded.updated_at`)
      .bind(userId, tagId, tagName, ts, ts));
    stmts.push(db.prepare(
      `DELETE FROM owner_user_tags WHERE user_id=? AND kind='role_tag'
         AND tag_id<>? AND changes()=1`).bind(userId, tagId));
  } else {
    stmts.push(db.prepare(
      `DELETE FROM owner_user_tags WHERE user_id=? AND kind='role_tag'
         AND tag_id IN ('role-coin-seller','role-merchant') AND changes()=1`)
      .bind(userId));
  }
  const results = await db.batch(stmts);
  const roleIdx = swept > 0 ? 4 : 0;
  if (Number(results?.[roleIdx]?.meta?.changes ?? 0) !== 1) {
    throw gwError("position_conflict", 409);
  }
  const roles = await db.prepare(
    "SELECT wallet_type, balance_coins AS balance, status FROM role_wallets WHERE user_id=?")
    .bind(userId).all().catch(() => ({ results: [] }));
  const byType = (t) => {
    const r = (roles.results || []).find((x) => x.wallet_type === t);
    return r ? Number(r.balance || 0) : 0;
  };
  if (treasuryBalance === null) {
    const t = await db.prepare(
      "SELECT balance FROM owner_treasury WHERE id='main'").first().catch(() => null);
    const tb = Number(t?.balance);
    treasuryBalance = t && Number.isSafeInteger(tb) && tb >= 0
      && tb < TREASURY_SENTINEL_MIN ? tb : null;
  }
  return {
    position, previous_position: previousPosition, frozen, banned,
    role_tag: position === "coinseller" ? "coin-seller"
      : position === "merchant" ? "merchant" : null,
    swept_to_treasury: swept, treasury_balance: treasuryBalance,
    wallets: { normal: Number(row.coins || 0),
      coinseller: byType("coin_seller"), merchant: byType("merchant") },
    diamonds: Number(row.diamonds || 0),
    history_id: swept > 0 ? ref : null,
  };
}

const HANDLERS = {
  async get_wallet(db, p) {
    const userId = reqId(p.user_id, "invalid_user");
    const row = await userRow(db, userId);
    if (!row) return { wallet: null };
    const roles = await db.prepare(
      "SELECT wallet_type, balance_coins AS balance, status FROM role_wallets WHERE user_id=?")
      .bind(userId).all().catch(() => ({ results: [] }));
    const roleRows = roles.results || [];
    const byType = (t) => {
      const r = roleRows.find((x) => x.wallet_type === t);
      return r ? Number(r.balance || 0) : 0;
    };
    const ctl = await db.prepare(
      "SELECT status FROM owner_user_controls WHERE user_id=?").bind(userId).first()
      .catch(() => null);
    const ovr = await db.prepare(
      "SELECT wallet_frozen, wallet_banned FROM owner_user_overrides WHERE user_id=?")
      .bind(userId).first().catch(() => null);
    return { wallet: {
      user_id: row.id, normal: Number(row.coins || 0),
      coinseller: byType("coin_seller"), merchant: byType("merchant"),
      diamonds: Number(row.diamonds || 0),
      position: row.role === "coin_seller" ? "coinseller"
        : row.role === "merchant" ? "merchant" : "none",
      role_tag: await roleTagFor(db, row),
      frozen: !!(ovr && Number(ovr.wallet_frozen) === 1),
      banned: !!(ctl && ctl.status === "banned")
        || !!(ovr && Number(ovr.wallet_banned) === 1),
      orphan: false, updated_at: nowMs(),
      role_wallets: roleRows.map((r) => ({
        wallet_type: r.wallet_type, balance: Number(r.balance || 0),
        status: r.status || "active" })),
    } };
  },


  async get_history(db, p) {
    const userId = reqId(p.user_id, "invalid_user");
    const limit = optLimit(p.limit, 50, 200);
    const cursor = p.cursor ? reqInt(p.cursor, "invalid_cursor") : null;
    const page = await db.prepare(
      `SELECT id, kind, amount, balance_after, reference_id, created_at
       FROM wallet_ledger WHERE user_id=? ${cursor ? "AND created_at<?" : ""}
       ORDER BY created_at DESC LIMIT ?`)
      .bind(...(cursor ? [userId, cursor, limit] : [userId, limit])).all();
    const totals = await db.prepare(
      `SELECT COUNT(*) AS count,
        COALESCE(SUM(CASE WHEN amount>0 THEN amount ELSE 0 END),0) AS total_sent,
        COALESCE(SUM(CASE WHEN amount<0 THEN -amount ELSE 0 END),0) AS total_withdrawn
       FROM wallet_ledger WHERE user_id=?`).bind(userId).first();
    const rows = page.results || [];
    return { history: rows, total: Number(totals?.count || 0),
      total_sent: Number(totals?.total_sent || 0),
      total_withdrawn: Number(totals?.total_withdrawn || 0),
      count: Number(totals?.count || 0),
      next_cursor: rows.length === limit ? rows[rows.length - 1].created_at : null };
  },

  async sync_user_data(db, p) {
    const userId = reqId(p.user_id, "invalid_user");
    const fields = p.fields || {};
    // Balance/diamond fields are rejected by contract: money write-throughs.
    for (const k of Object.keys(fields)) {
      if (["coins", "diamonds", "balance", "game_tokens"].includes(k)) {
        throw gwError("balance_field_rejected", 400);
      }
    }
    const allowed = ["display_name", "bio", "language", "avatar_key",
      "country_code", "country_name", "flag_emoji", "gender"];
    const sets = [], vals = [];
    for (const k of allowed) {
      if (fields[k] !== undefined) { sets.push(`${k}=?`); vals.push(String(fields[k]).slice(0, 500)); }
    }
    if (sets.length) {
      await db.prepare(`UPDATE users SET ${sets.join(",")}, updated_at=? WHERE id=?`)
        .bind(...vals, nowMs(), userId).run();
    }
    return { version: Number(p.version || 0) };
  },

  async sync_upsert(db, p) {
    const entityKey = reqId(p.entity_key, "invalid_entity");
    const version = reqInt(p.version, "invalid_version");
    const cur = await db.prepare(
      "SELECT version FROM service_sync_versions WHERE entity_key=?")
      .bind(entityKey).first();
    if (cur && version <= Number(cur.version)) {
      return { accepted: false, reason: "stale_version", version: Number(cur.version) };
    }
    const data = p.data || {};
    const stmts = [db.prepare(
      `INSERT INTO service_sync_versions (entity_key,version,updated_at) VALUES (?,?,?)
       ON CONFLICT(entity_key) DO UPDATE SET version=excluded.version, updated_at=excluded.updated_at`)
      .bind(entityKey, version, nowMs())];
    // Only known non-money profile entities apply to user rows.
    const m = /^profile:(.+)$/.exec(entityKey);
    if (m) {
      const sets = [], vals = [];
      for (const k of ["bio", "language", "display_name"]) {
        if (data[k] !== undefined) { sets.push(`${k}=?`); vals.push(String(data[k]).slice(0, 500)); }
      }
      if (sets.length) {
        stmts.push(db.prepare(`UPDATE users SET ${sets.join(",")}, updated_at=? WHERE id=?`)
          .bind(...vals, nowMs(), m[1]));
      }
    }
    await db.batch(stmts);
    return { accepted: true, version };
  },

  async gift_send(db, p) {
    const senderId = reqId(p.sender_user_id, "invalid_sender");
    const debit = reqInt(p.sender_debit, "invalid_amount", 1);
    const win = reqInt(p.sender_win_credit || 0, "invalid_amount");
    const credits = Array.isArray(p.receiver_credits) ? p.receiver_credits : [];
    if (!credits.length) throw gwError("invalid_receiver", 400);
    const sender = await assertActive(db, senderId);
    if (Number(sender.coins) < debit) throw gwError("insufficient_coins", 409);
    for (const c of credits) {
      reqId(c.user_id, "invalid_receiver");
      reqInt(c.diamonds, "invalid_amount");
      if (!(await userRow(db, c.user_id))) throw gwError("receiver_not_found", 404);
    }
    const t = Number(p.created_at) || nowMs();
    const stmts = [db.prepare(
      "UPDATE users SET coins=coins-?+?, updated_at=? WHERE id=? AND coins>=?")
      .bind(debit, win, t, senderId, debit)];
    for (const c of credits) {
      stmts.push(db.prepare(
        "UPDATE users SET diamonds=diamonds+?, updated_at=? WHERE id=?")
        .bind(Number(c.diamonds), t, c.user_id));
    }
    const summaries = Array.isArray(p.event_summaries) ? p.event_summaries : [];
    summaries.forEach((ev, i) => {
      stmts.push(db.prepare(
        `INSERT OR IGNORE INTO gift_events
         (id,room_id,sender_user_id,receiver_user_id,gift_id,coin_cost,count,
          lucky_multiplier,lucky_win_coins,is_lucky,created_at)
         VALUES (?,?,?,?,?,?,?,?,?,?,?)`)
        .bind(String(ev.id), p.room_id || null, senderId, String(ev.receiver_user_id),
          String(p.gift?.id || ""), Math.max(1, Number(ev.total_cost) || 1),
          Math.max(1, Number(p.gift?.count) || 1),
          Number(ev.lucky_multiplier || 0), Number(ev.lucky_win_coins || 0),
          Number(ev.lucky_multiplier || 0) > 0 ? 1 : 0, t));
      const ledgerId = (p.ledger_ids || [])[i];
      if (ledgerId) {
        stmts.push(db.prepare(
          `INSERT OR IGNORE INTO wallet_ledger
           (id,user_id,kind,amount,balance_after,reference_id,created_at)
           VALUES (?,?,?,?,?,?,?)`)
          .bind(String(ledgerId), senderId, "gift_send", -debit,
            Number(sender.coins) - debit + win, String(ev.id), t));
      }
    });
    const results = await db.batch(stmts);
    if (!results[0]?.meta?.changes) throw gwError("insufficient_coins", 409);
    const after = await userRow(db, senderId);
    const receivers = [];
    for (const c of credits) {
      const r = await userRow(db, c.user_id);
      receivers.push({ user_id: c.user_id, diamonds: Number(r?.diamonds || 0) });
    }
    return { sender: { user_id: senderId, coins: Number(after.coins),
      diamonds: Number(after.diamonds) }, receivers, event_summaries: summaries };
  },

  async game_bet(db, p) {
    const userId = reqId(p.user_id, "invalid_user");
    const amount = reqInt(p.amount, "invalid_amount", 1);
    const user = await assertActive(db, userId);
    if (Number(user.coins) < amount) throw gwError("insufficient_coins", 409);
    const t = nowMs();
    const results = await db.batch([
      db.prepare("UPDATE users SET coins=coins-?, updated_at=? WHERE id=? AND coins>=?")
        .bind(amount, t, userId, amount),
      db.prepare(`INSERT OR IGNORE INTO wallet_ledger
        (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
        .bind(String(p.ledger_id || `gb_${p.idempotency_key}`), userId, "game_bet",
          -amount, Number(user.coins) - amount, String(p.bet_id || p.round_id || ""), t),
    ]);
    if (!results[0]?.meta?.changes) throw gwError("insufficient_coins", 409);
    return { coins: Number(user.coins) - amount };
  },

  async game_payouts(db, p) {
    const payouts = Array.isArray(p.payouts) ? p.payouts : [];
    const t = nowMs();
    const stmts = [], balances = [];
    for (const pay of payouts) {
      const userId = reqId(pay.user_id, "invalid_user");
      const amount = reqInt(pay.amount, "invalid_amount");
      const user = await userRow(db, userId);
      if (!user) throw gwError("user_not_found", 404);
      stmts.push(db.prepare("UPDATE users SET coins=coins+?, updated_at=? WHERE id=?")
        .bind(amount, t, userId));
      stmts.push(db.prepare(`INSERT OR IGNORE INTO wallet_ledger
        (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
        .bind(String(pay.ledger_id || `gp_${p.idempotency_key}_${userId}`), userId,
          "game_payout", amount, Number(user.coins) + amount,
          String(p.round_id || ""), t));
      balances.push({ user_id: userId, coins: Number(user.coins) + amount });
    }
    if (stmts.length) await db.batch(stmts);
    return { balances };
  },

  async gift_history(db, p) {
    const userId = reqId(p.user_id, "invalid_user");
    const limit = optLimit(p.limit, 50, 200);
    const col = p.direction === "received" ? "receiver_user_id" : "sender_user_id";
    const page = await db.prepare(
      `SELECT id, room_id, sender_user_id, receiver_user_id, gift_id,
        coin_cost, count, lucky_multiplier, lucky_win_coins, is_lucky, created_at
       FROM gift_events WHERE ${col}=? ORDER BY created_at DESC LIMIT ?`)
      .bind(userId, limit).all();
    return { gifts: page.results || [] };
  },

  async event_batch_sync(db, p) {
    const events = Array.isArray(p.events) ? p.events : [];
    const stmts = [];
    for (const ev of events) {
      if (!ev || ev.kind !== "gift_event") continue;
      stmts.push(db.prepare(
        `INSERT OR IGNORE INTO gift_events
         (id,room_id,sender_user_id,receiver_user_id,gift_id,coin_cost,count,
          lucky_multiplier,lucky_win_coins,is_lucky,created_at)
         VALUES (?,?,?,?,?,?,?,?,?,?,?)`)
        .bind(String(ev.id), ev.room_id || null, String(ev.sender_user_id),
          String(ev.receiver_user_id), String(ev.gift_id || ""),
          Math.max(1, Number(ev.total_cost) || 1), Math.max(1, Number(ev.count) || 1),
          Number(ev.lucky_multiplier || 0), Number(ev.lucky_win_coins || 0),
          ev.is_lucky ? 1 : 0, Number(ev.created_at) || nowMs()));
    }
    if (stmts.length) await db.batch(stmts);
    return { synced: stmts.length };
  },
};

async function tokenRow(db, userId) {
  await db.prepare(
    "INSERT OR IGNORE INTO service_game_tokens (user_id, updated_at) VALUES (?,?)")
    .bind(userId, nowMs()).run();
  return db.prepare(
    "SELECT user_id, game_tokens, games_played, checkin_last_date, checkin_cycle_day FROM service_game_tokens WHERE user_id=?")
    .bind(userId).first();
}

HANDLERS.ludo_bet_charge = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const roomId = reqId(p.room_id, "invalid_room");
  const bet = reqInt(p.bet, "invalid_amount", 1);
  const epoch = String(p.escrow_epoch ?? "");
  try { await assertActive(db, userId); }
  catch (e) { return { charged: false, reason: e.code, cacheable: false }; }
  const row = await tokenRow(db, userId);
  if (Number(row.game_tokens) < bet) {
    return { charged: false, reason: "insufficient_tokens", cacheable: false };
  }
  const t = nowMs();
  const results = await db.batch([
    db.prepare("UPDATE service_game_tokens SET game_tokens=game_tokens-?, updated_at=? WHERE user_id=? AND game_tokens>=?")
      .bind(bet, t, userId, bet),
    db.prepare(`INSERT OR IGNORE INTO service_ludo_escrow
      (room_id,escrow_epoch,user_id,bet,state,updated_at) VALUES (?,?,?,?,'charged',?)`)
      .bind(roomId, epoch, userId, bet, t),
  ]);
  if (!results[0]?.meta?.changes) {
    return { charged: false, reason: "insufficient_tokens", cacheable: false };
  }
  return { charged: true, game_tokens: Number(row.game_tokens) - bet };
};

HANDLERS.ludo_bet_refund = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const roomId = reqId(p.room_id, "invalid_room");
  const bet = reqInt(p.bet, "invalid_amount", 1);
  const epoch = String(p.escrow_epoch ?? "");
  const esc = await db.prepare(
    "SELECT state FROM service_ludo_escrow WHERE room_id=? AND escrow_epoch=? AND user_id=?")
    .bind(roomId, epoch, userId).first();
  if (!esc || esc.state !== "charged") {
    return { refunded: false, reason: "not_paid", cacheable: false };
  }
  const row = await tokenRow(db, userId);
  const t = nowMs();
  await db.batch([
    db.prepare("UPDATE service_game_tokens SET game_tokens=game_tokens+?, updated_at=? WHERE user_id=?")
      .bind(bet, t, userId),
    db.prepare("UPDATE service_ludo_escrow SET state='refunded', updated_at=? WHERE room_id=? AND escrow_epoch=? AND user_id=?")
      .bind(t, roomId, epoch, userId),
  ]);
  return { refunded: true, game_tokens: Number(row.game_tokens) + bet };
};

HANDLERS.ludo_settle = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const epoch = String(p.escrow_epoch ?? "");
  const pot = reqInt(p.pot || 0, "invalid_amount");
  const winnerId = p.winner_user_id ? reqId(p.winner_user_id, "invalid_user") : null;
  const players = [...new Set((p.player_user_ids || []).map(String).filter(Boolean))];
  const t = nowMs();
  const stmts = [];
  for (const uid of players) {
    stmts.push(db.prepare(
      "INSERT OR IGNORE INTO service_game_tokens (user_id, updated_at) VALUES (?,?)")
      .bind(uid, t));
    stmts.push(db.prepare(
      "UPDATE service_game_tokens SET games_played=games_played+1, updated_at=? WHERE user_id=?")
      .bind(t, uid));
  }
  if (winnerId && pot > 0) {
    stmts.push(db.prepare(
      "INSERT OR IGNORE INTO service_game_tokens (user_id, updated_at) VALUES (?,?)")
      .bind(winnerId, t));
    stmts.push(db.prepare(
      "UPDATE service_game_tokens SET game_tokens=game_tokens+?, updated_at=? WHERE user_id=?")
      .bind(pot, t, winnerId));
  }
  stmts.push(db.prepare(
    "UPDATE service_ludo_escrow SET state='settled', updated_at=? WHERE room_id=? AND escrow_epoch=? AND state='charged'")
    .bind(t, roomId, epoch));
  await db.batch(stmts);
  const row = winnerId ? await tokenRow(db, winnerId) : null;
  return { game_tokens: row ? Number(row.game_tokens) : 0 };
};

HANDLERS.ludo_exchange = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  // One way only, fixed rate: 100 diamonds -> 90 game tokens.
  if (Number(p.diamonds_debit) !== 100 || Number(p.game_tokens_credit) !== 90) {
    throw gwError("invalid_exchange_rate", 400);
  }
  const user = await assertActive(db, userId);
  if (Number(user.diamonds) < 100) throw gwError("insufficient_diamonds", 409);
  const row = await tokenRow(db, userId);
  const t = nowMs();
  const results = await db.batch([
    db.prepare("UPDATE users SET diamonds=diamonds-100, updated_at=? WHERE id=? AND diamonds>=100")
      .bind(t, userId),
    db.prepare("UPDATE service_game_tokens SET game_tokens=game_tokens+90, updated_at=? WHERE user_id=?")
      .bind(t, userId),
    db.prepare(`INSERT OR IGNORE INTO wallet_ledger
      (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
      .bind(String(p.ledger_id || `lx_${p.idempotency_key}`), userId,
        "ludo_exchange", -100, Number(user.diamonds) - 100, "game_tokens", t),
  ]);
  if (!results[0]?.meta?.changes) throw gwError("insufficient_diamonds", 409);
  return { diamonds: Number(user.diamonds) - 100,
    game_tokens: Number(row.game_tokens) + 90 };
};

// diamond_convert + role_coins_transfer (2026-12-13, Task G).
// Same money rules as the direct Worker routes, one place:
// - diamond_convert: multiple of 5, 60% (5 = 3), Worker recomputes
//   and rejects a mismatched coins_expected. Legs + conversion row
//   + ledger + idempotency record commit in ONE D1 batch (the
//   direct route's gated-batch pattern); a replay returns the
//   stored result and moves nothing. Self-idempotent: the generic
//   claim wrapper is bypassed for these two ops (see entry).
// - role_coins_transfer: coin_seller -> normal, merchant ->
//   normal/coin_seller. The whole orchestration (credential hash
//   verify, PIN throttle, atomic legs, transfer idempotency, VIP
//   EXP + invite commission extras) is the direct route's
//   runRoleTransfer, injected via deps from index.js — never a
//   copy here. Without injection it fails closed.
async function assertWalletUsable(db, userId) {
  const row = await assertActive(db, userId);
  const ovr = await db.prepare(
    "SELECT wallet_frozen, wallet_banned FROM owner_user_overrides WHERE user_id=?")
    .bind(userId).first().catch(() => null);
  if (ovr && Number(ovr.wallet_banned) === 1) {
    throw gwError("wallet_banned", 403);
  }
  if (ovr && Number(ovr.wallet_frozen) === 1) {
    throw gwError("wallet_frozen", 403);
  }
  return row;
}

HANDLERS.diamond_convert = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const key = reqId(p.idempotency_key, "idempotency_key_required");
  const diamonds = reqInt(p.diamonds, "invalid_diamond_amount", 1);
  if (diamonds % 5 !== 0) {
    throw gwError("diamonds_must_be_multiple_of_5", 400);
  }
  const coins = (diamonds / 5) * 3;
  if (Number(p.coins_expected) !== coins) {
    throw gwError("invalid_diamond_amount", 400);
  }
  const scopedKey = userId + ":" + key;
  const existing = await db.prepare(
    "SELECT status, result_json FROM service_gateway_idempotency WHERE op=? AND idempotency_key=?")
    .bind("diamond_convert", scopedKey).first();
  if (existing && existing.status === "done" && existing.result_json) {
    return { ...JSON.parse(existing.result_json), duplicate: true };
  }
  if (existing) throw gwError("outcome_unknown", 409);
  const user = await assertWalletUsable(db, userId);
  if (Number(user.diamonds) < diamonds) {
    throw gwError("insufficient_diamonds", 409);
  }
  const conversionId = crypto.randomUUID();
  const ts = nowMs();
  const rate = 0.6;
  try {
    await db.batch([
      db.prepare(
        `INSERT INTO diamond_conversions(id,user_id,diamonds,coins,rate,created_at)
         SELECT ?,?,?,?,?,?
          WHERE EXISTS(SELECT 1 FROM users WHERE id=? AND diamonds>=?)`)
        .bind(conversionId, userId, diamonds, coins, rate, ts,
          userId, diamonds),
      db.prepare(
        `UPDATE users SET diamonds=diamonds-?,coins=coins+?,updated_at=?
          WHERE id=? AND diamonds>=?
            AND EXISTS(SELECT 1 FROM diamond_conversions WHERE id=? AND user_id=?)`)
        .bind(diamonds, coins, ts, userId, diamonds,
          conversionId, userId),
      db.prepare(
        `INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at)
         SELECT ?,u.id,'diamond_conversion',?,u.coins,?,?
           FROM users u WHERE u.id=?
            AND EXISTS(SELECT 1 FROM diamond_conversions WHERE id=? AND user_id=?)`)
        .bind(crypto.randomUUID(), coins, conversionId, ts,
          userId, conversionId, userId),
      // Idempotency record rides the same batch, gated on the
      // ledger leg: insufficient diamonds => no record, no legs.
      db.prepare(
        `INSERT INTO service_gateway_idempotency
           (op,idempotency_key,status,result_json,created_at,updated_at)
         SELECT ?,?,'done',
           json_object('conversion_id',?,'transaction_id',?,
             'diamonds',?,'coins',?,
             'current_diamonds',(SELECT diamonds FROM users WHERE id=?),
             'current_coins',(SELECT coins FROM users WHERE id=?),
             'rate',0.6),
           ?,? WHERE changes()=1`)
        .bind("diamond_convert", scopedKey, conversionId, conversionId,
          diamonds, coins, userId, userId, ts, ts),
    ]);
  } catch (e) {
    // Concurrent same-key race: the batch rolled back whole; the
    // winner's stored result is the answer.
    const winner = await db.prepare(
      "SELECT status, result_json FROM service_gateway_idempotency WHERE op=? AND idempotency_key=?")
      .bind("diamond_convert", scopedKey).first().catch(() => null);
    if (winner && winner.status === "done" && winner.result_json) {
      return { ...JSON.parse(winner.result_json), duplicate: true };
    }
    throw e;
  }
  const done = await db.prepare(
    "SELECT status, result_json FROM service_gateway_idempotency WHERE op=? AND idempotency_key=?")
    .bind("diamond_convert", scopedKey).first();
  if (!done || !done.result_json) {
    throw gwError("insufficient_diamonds", 409);
  }
  return { ...JSON.parse(done.result_json), duplicate: false };
};

HANDLERS.role_coins_transfer = async (db, p, deps) => {
  if (!deps || typeof deps.runRoleTransfer !== "function") {
    throw gwError("op_not_configured", 503);
  }
  const senderId = reqId(p.sender_user_id || p.user_id, "invalid_sender");
  const receiverId = reqId(p.receiver_user_id, "invalid_receiver");
  if (receiverId === senderId) throw gwError("invalid_receiver", 400);
  const walletType = String(p.wallet_type || "").trim().toLowerCase();
  if (walletType !== "coin_seller" && walletType !== "merchant") {
    throw gwError("invalid_wallet_type", 400);
  }
  const receiverWalletType = String(
    p.receiver_wallet_type || "normal").trim().toLowerCase();
  if (receiverWalletType !== "normal"
    && receiverWalletType !== "coin_seller") {
    throw gwError("invalid_receiver_wallet_type", 400);
  }
  if (walletType === "coin_seller" && receiverWalletType !== "normal") {
    throw gwError("invalid_receiver_wallet_type", 400);
  }
  const coins = reqInt(p.coins, "invalid_coin_amount", 1);
  const credential = String(p.credential ?? p.pin ?? "");
  if (!credential || credential.length > 64) {
    throw gwError("wallet_credential_required", 403);
  }
  const key = reqId(p.idempotency_key, "idempotency_key_required");
  await assertWalletUsable(db, senderId);
  await assertWalletUsable(db, receiverId);
  // Same hash the direct route computes; the stored hash is
  // verified inside runRoleTransfer/transferRoleCoins.
  const credentialHash = await sha256Hex(
    String(deps.sessionSecret ?? "") + "|" + senderId + "|"
    + walletType + "|" + credential);
  let out;
  try {
    out = await deps.runRoleTransfer({
      senderId, receiverId, walletType, receiverWalletType,
      credentialHash, amount: coins, idempotencyKey: key, ts: nowMs(),
    });
  } catch (e) {
    const code = String(e?.message ?? e);
    const status = code === "duplicate_transfer_in_progress" ? 409
      : ["invalid_wallet_credential", "wallet_credential_not_set",
        "pin_locked", "wallet_credential_locked",
        "role_wallet_banned"].includes(code) ? 403
      : code === "insufficient_role_wallet_coins" ? 409
      : code === "receiver_not_found" || code === "user_not_found" ? 404
      : code.endsWith("_role_required") ? 403 : 400;
    throw gwError(code, status);
  }
  const { ok, ...rest } = out || {};
  return {
    ...rest,
    duplicate: !!out.duplicate,
    wallet_type: walletType,
    receiver_wallet_type: receiverWalletType,
    coins,
    sender_balance: Number(out.sender_role_coin_balance ?? 0),
    receiver_balance: Number(
      out.receiver_coin_balance ?? out.receiver_role_coin_balance ?? 0),
    coins_bonus: Number(out.coins_bonus || 0),
  };
};



// role_credential_set (2026-12-13): GCloud route for the app's
// POST /api/wallet/role-credential. Same rules/hash as the direct
// Worker route: seller PIN 4 digits, merchant 6-32 chars, changing
// an existing credential requires the old one. Hash only stored.
HANDLERS.role_credential_set = async (db, p, deps) => {
  const userId = reqId(p.user_id, "invalid_user");
  const walletType = String(p.wallet_type || "").trim().toLowerCase();
  if (walletType !== "coin_seller" && walletType !== "merchant") {
    throw gwError("invalid_wallet_type", 400);
  }
  const credential = String(p.credential ?? "");
  const valid = walletType === "coin_seller"
    ? /^\d{4}$/.test(credential)
    : credential.length >= 6 && credential.length <= 32;
  if (!valid) {
    throw gwError(walletType === "coin_seller"
      ? "coin_seller_pin_must_be_4_digits" : "merchant_credential_invalid", 400);
  }
  await ensureSchema(db);
  const user = await assertWalletUsable(db, userId);
  if (String(user.role) !== walletType
      && String(user.role) !== "platform_owner") {
    throw gwError(walletType + "_role_required", 403);
  }
  const secret = String(deps?.sessionSecret ?? "");
  const w = await db.prepare(
    "SELECT credential_hash, status FROM role_wallets WHERE user_id=? AND wallet_type=?")
    .bind(userId, walletType).first().catch(() => null);
  if (w && String(w.status || "active") === "banned") {
    throw gwError("role_wallet_banned", 403);
  }
  if (w?.credential_hash) {
    const oldCredential = String(p.old_credential ?? "");
    if (!oldCredential) throw gwError("old_credential_required", 403);
    const oldHash = await sha256Hex(
      secret + "|" + userId + "|" + walletType + "|" + oldCredential);
    if (oldHash !== String(w.credential_hash)) {
      throw gwError("invalid_wallet_credential", 403);
    }
  }
  const hash = await sha256Hex(
    secret + "|" + userId + "|" + walletType + "|" + credential);
  const ts = nowMs();
  await db.prepare(
    `INSERT INTO role_wallets
       (user_id,wallet_type,balance_coins,status,credential_hash,
        created_at,updated_at) VALUES (?,?,0,'active',?,?,?)
     ON CONFLICT(user_id,wallet_type) DO UPDATE SET
       credential_hash=excluded.credential_hash,
       updated_at=excluded.updated_at`)
    .bind(userId, walletType, hash, ts, ts).run();
  return { wallet_type: walletType, credential_set: true };
};

// Treasury (owner wallet) ops (2026-12-13): Mr. Wrong order —
// owner wallet se asal coins ID par bhejo. Same tables/ledger as
// the Owner Panel treasury send (owner_api.js), one place: debit
// owner_treasury + credit the chosen wallet (normal / coin_seller /
// merchant) + both ledger rows in ONE gated batch. Insufficient
// treasury or wallet balance fails closed 409, nothing moves.
// Idempotency: generic claim wrapper (MONEY_OPS). A missing or
// sentinel treasury row is never money -> 503.
const TREASURY_WALLET = { normal: null, coinseller: "coin_seller",
  coin_seller: "coin_seller", merchant: "merchant" };
async function treasuryRow(db) {
  const t = await db.prepare(
    "SELECT balance, updated_at FROM owner_treasury WHERE id='main'")
    .first().catch(() => null);
  const bal = Number(t?.balance);
  if (!t || !Number.isSafeInteger(bal) || bal < 0
      || bal >= TREASURY_SENTINEL_MIN) {
    throw gwError("treasury_balance_pending", 503);
  }
  return { balance: bal, updated_at: t.updated_at ?? null };
}
HANDLERS.get_treasury = async (db) => {
  await ensureSchema(db);
  return { treasury: await treasuryRow(db) };
};
async function treasuryMove(db, p, direction) {
  const userId = reqId(direction === "send" ? p.to_user_id : p.from_user_id,
    "invalid_user");
  const amount = reqInt(p.amount, "invalid_amount", 1);
  const rawType = String(p.wallet_type || "normal").trim().toLowerCase();
  if (!(rawType in TREASURY_WALLET)) throw gwError("invalid_wallet_type", 400);
  const roleType = TREASURY_WALLET[rawType];
  await ensureSchema(db);
  const user = await assertWalletUsable(db, userId);
  if (roleType && String(user.role) !== roleType
      && String(user.role) !== "platform_owner") {
    throw gwError(roleType + "_role_required", 403);
  }
  await treasuryRow(db);
  const ts = nowMs();
  const actor = String(p.actor || "gateway").slice(0, 100);
  const ref = crypto.randomUUID();
  const sign = direction === "send" ? 1 : -1;
  const stmts = [];
  if (direction === "send") {
    stmts.push(db.prepare(
      `UPDATE owner_treasury SET balance=balance-?, updated_at=?
       WHERE id='main' AND balance>=? AND balance<?`)
      .bind(amount, ts, amount, TREASURY_SENTINEL_MIN));
  } else if (roleType) {
    stmts.push(db.prepare(
      `UPDATE role_wallets SET balance_coins=balance_coins-?, updated_at=?
       WHERE user_id=? AND wallet_type=? AND balance_coins>=?
         AND status='active'`)
      .bind(amount, ts, userId, roleType, amount));
  } else {
    stmts.push(db.prepare(
      `UPDATE users SET coins=coins-?, updated_at=?
       WHERE id=? AND coins>=?`).bind(amount, ts, userId, amount));
  }
  if (direction === "send" && roleType) {
    stmts.push(db.prepare(
      `INSERT INTO role_wallets
         (user_id,wallet_type,balance_coins,status,credential_hash,
          created_at,updated_at)
       SELECT ?,?,?,'active',NULL,?,? WHERE changes()=1
       ON CONFLICT(user_id,wallet_type) DO UPDATE SET
         balance_coins=role_wallets.balance_coins+excluded.balance_coins,
         updated_at=excluded.updated_at`)
      .bind(userId, roleType, amount, ts, ts));
  } else if (direction === "send") {
    stmts.push(db.prepare(
      `UPDATE users SET coins=coins+?, updated_at=?
       WHERE id=? AND changes()=1`).bind(amount, ts, userId));
  } else {
    stmts.push(db.prepare(
      `UPDATE owner_treasury SET balance=balance+?, updated_at=?
       WHERE id='main' AND balance<? AND changes()=1`)
      .bind(amount, ts, TREASURY_SENTINEL_MIN));
  }
  stmts.push(db.prepare(
    `INSERT INTO owner_treasury_ledger
       (id,amount,balance_after,kind,target_user_id,actor_id,note,created_at)
     SELECT ?,?,(SELECT balance FROM owner_treasury WHERE id='main'),
       ?,?,?,?,? WHERE changes()=1`)
    .bind(ref, -sign * amount,
      direction === "send" ? "send_to_user" : "withdraw_from_user",
      userId, actor, rawType, ts));
  if (roleType) {
    stmts.push(db.prepare(
      `INSERT INTO role_wallet_ledger
         (id,user_id,wallet_type,kind,coin_amount,coin_balance_after,
          counterparty_user_id,reference_id,created_at)
       SELECT ?,?,?,?,?,(SELECT balance_coins FROM role_wallets
         WHERE user_id=? AND wallet_type=?),NULL,?,? WHERE changes()=1`)
      .bind(crypto.randomUUID(), userId, roleType,
        direction === "send" ? "treasury_received" : "treasury_withdrawn",
        sign * amount, userId, roleType, ref, ts));
  } else {
    stmts.push(db.prepare(
      `INSERT INTO wallet_ledger
         (id,user_id,kind,amount,balance_after,reference_id,created_at)
       SELECT ?,u.id,'owner_treasury',?,u.coins,?,? FROM users u
       WHERE u.id=? AND changes()=1`)
      .bind(crypto.randomUUID(), sign * amount, ref, ts, userId));
  }
  const results = await db.batch(stmts);
  if (Number(results?.[0]?.meta?.changes ?? 0) !== 1) {
    throw gwError(direction === "send"
      ? "insufficient_treasury_balance" : "insufficient_wallet_balance", 409);
  }
  const after = await userRow(db, userId);
  let walletBalance = Number(after?.coins || 0);
  if (roleType) {
    const w = await db.prepare(
      "SELECT balance_coins FROM role_wallets WHERE user_id=? AND wallet_type=?")
      .bind(userId, roleType).first();
    walletBalance = Number(w?.balance_coins || 0);
  }
  return { treasury_balance: (await treasuryRow(db)).balance,
    wallet_balance: walletBalance,
    diamonds: Number(after?.diamonds || 0), history_id: ref };
}
HANDLERS.treasury_transfer = (db, p) => treasuryMove(db, p, "send");
HANDLERS.treasury_withdraw = (db, p) => treasuryMove(db, p, "withdraw");

// Ludo tasks: rewards decided by Mr. Wrong (tasks.js catalog). Recharge
// tasks have no verified recharge data here, so they stay unclaimable;
// soon tasks have no decided reward. Check-in cycle Day1-7 fixed below.
const LUDO_TASKS = Object.freeze([
  { id: "ludo_play_5", kind: "game", target: 5, reward_tokens: 20000 },
  { id: "ludo_play_10", kind: "game", target: 10, reward_tokens: 50000 },
  { id: "daily_checkin", kind: "checkin", target: 1 },
  { id: "game_soon_1", kind: "game", soon: true },
  { id: "game_soon_2", kind: "game", soon: true },
  { id: "game_soon_3", kind: "game", soon: true },
  { id: "game_soon_4", kind: "game", soon: true },
  { id: "game_soon_5", kind: "game", soon: true },
  { id: "recharge_1", kind: "recharge", target: 1, reward_tokens: 1000000 },
  { id: "recharge_5", kind: "recharge", target: 1, reward_tokens: 10000000 },
]);
const CHECKIN_WEEK = [25000, 30000, 40000, 50000, 75000, 90000, 200000];
function utcDateStr(ms) { return new Date(ms).toISOString().slice(0, 10); }

HANDLERS.ludo_tasks_get = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const row = await tokenRow(db, userId);
  const claims = await db.prepare(
    "SELECT claim_key FROM service_game_token_claims WHERE user_id=?")
    .bind(userId).all();
  const claimed = new Set((claims.results || []).map((r) => r.claim_key));
  const today = utcDateStr(nowMs());
  const checkedToday = row.checkin_last_date === today;
  const yesterday = utcDateStr(nowMs() - 86400000);
  const cycleDay = checkedToday ? Number(row.checkin_cycle_day || 1)
    : (row.checkin_last_date === yesterday
      ? (Number(row.checkin_cycle_day || 1) >= 7 ? 1 : Number(row.checkin_cycle_day) + 1)
      : 1);
  const tasks = LUDO_TASKS.map((def) => {
    if (def.soon) return { id: def.id, kind: def.kind, soon: true };
    if (def.kind === "checkin") {
      return { id: def.id, kind: def.kind, target: 1,
        progress: checkedToday ? 1 : 0, completed: checkedToday,
        claimed: checkedToday, cycle_day: cycleDay,
        reward_tokens: CHECKIN_WEEK[cycleDay - 1] };
    }
    if (def.kind === "recharge") {
      return { id: def.id, kind: def.kind, target: def.target, progress: 0,
        completed: false, claimed: false, reward_tokens: def.reward_tokens };
    }
    const progress = Math.min(Number(row.games_played || 0), def.target);
    return { id: def.id, kind: def.kind, target: def.target, progress,
      completed: progress >= def.target, claimed: claimed.has(def.id),
      reward_tokens: def.reward_tokens };
  });
  return { game_tokens: Number(row.game_tokens), games_played: Number(row.games_played), tasks };
};

HANDLERS.ludo_task_claim = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const taskId = reqId(p.task_id, "invalid_task");
  const def = LUDO_TASKS.find((t) => t.id === taskId);
  if (!def || def.soon) throw gwError("task_not_configured", 503);
  if (def.kind === "recharge") throw gwError("recharge_not_verified", 503);
  const row = await tokenRow(db, userId);
  const t = nowMs();
  if (def.kind === "checkin") {
    const today = utcDateStr(t);
    if (row.checkin_last_date === today) {
      return { claimed: true, duplicate: true, game_tokens: Number(row.game_tokens) };
    }
    const yesterday = utcDateStr(t - 86400000);
    const cycleDay = row.checkin_last_date === yesterday
      ? (Number(row.checkin_cycle_day || 1) >= 7 ? 1 : Number(row.checkin_cycle_day) + 1) : 1;
    const reward = CHECKIN_WEEK[cycleDay - 1];
    await db.batch([
      db.prepare(`INSERT OR IGNORE INTO service_game_token_claims
        (user_id,claim_key,amount,created_at) VALUES (?,?,?,?)`)
        .bind(userId, `daily_checkin:${today}`, reward, t),
      db.prepare(`UPDATE service_game_tokens SET game_tokens=game_tokens+?,
        checkin_last_date=?, checkin_cycle_day=?, updated_at=? WHERE user_id=?`)
        .bind(reward, today, cycleDay, t, userId),
    ]);
    return { claimed: true, reward_tokens: reward, cycle_day: cycleDay,
      game_tokens: Number(row.game_tokens) + reward };
  }
  if (Number(row.games_played || 0) < def.target) {
    throw gwError("task_not_completed", 409);
  }
  const results = await db.batch([
    db.prepare(`INSERT OR IGNORE INTO service_game_token_claims
      (user_id,claim_key,amount,created_at) VALUES (?,?,?,?)`)
      .bind(userId, def.id, def.reward_tokens, t),
  ]);
  if (!results[0]?.meta?.changes) {
    return { claimed: true, duplicate: true, game_tokens: Number(row.game_tokens) };
  }
  await db.prepare(
    "UPDATE service_game_tokens SET game_tokens=game_tokens+?, updated_at=? WHERE user_id=?")
    .bind(def.reward_tokens, t, userId).run();
  return { claimed: true, reward_tokens: def.reward_tokens,
    game_tokens: Number(row.game_tokens) + def.reward_tokens };
};

// Ludo gudda (Mr. Wrong 2026-12-12): recharge auto + owner
// activate. Asal recharge record = play_purchases status
// 'granted' (refunded gudda nahi deta). Owner override D1 me
// permanent; deactivate recharge wale ko bhi band karta hai
// (owner final control). Balance kabhi nahi chhuta.
async function guddaStatus(db, userId) {
  const table = await db.prepare(
    "SELECT name FROM sqlite_master WHERE type='table' AND name='play_purchases'")
    .first();
  const purchase = table ? await db.prepare(
    "SELECT purchase_token FROM play_purchases WHERE user_id=? AND status='granted' LIMIT 1")
    .bind(userId).first() : null;
  const row = await db.prepare(
    "SELECT active FROM ludo_gudda_overrides WHERE user_id=? LIMIT 1")
    .bind(userId).first();
  const recharged = !!purchase;
  const ownerOverride = row ? Number(row.active) === 1 : null;
  return {
    user_id: userId, recharged, owner_override: ownerOverride,
    gudda: ownerOverride === false ? false
      : ownerOverride === true ? true : recharged,
  };
}

HANDLERS.ludo_gudda_status = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  return guddaStatus(db, userId);
};

HANDLERS.owner_ludo_gudda_set = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  if (typeof p.active !== "boolean") throw gwError("invalid_active", 400);
  const user = await db.prepare("SELECT id FROM users WHERE id=? LIMIT 1")
    .bind(userId).first();
  if (!user) throw gwError("invalid_user", 404);
  await db.prepare(
    `INSERT INTO ludo_gudda_overrides (user_id, active, actor, updated_at)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(user_id) DO UPDATE SET
       active=excluded.active, actor=excluded.actor,
       updated_at=excluded.updated_at`)
    .bind(userId, p.active ? 1 : 0, String(p.actor || "").slice(0, 100), nowMs())
    .run();
  return guddaStatus(db, userId);
};

// auth_google_upsert (2026-12-13, VybeD GCloud front-door): GCloud
// Google id_token verify karke subject/email/name bhejta hai; user
// row + identity link wahi googleUpsertUser banata hai jo Worker
// login route chalata hai (index.js se injected — ek hi jagah).
// Bina injection fail-closed, kabhi aadha login nahi.
HANDLERS.auth_google_upsert = async (db, p, deps) => {
  if (!deps || typeof deps.googleUpsert !== "function") {
    throw gwError("op_not_configured", 503);
  }
  const subject = reqId(p.google_sub, "invalid_google_subject");
  const out = await deps.googleUpsert({
    sub: subject,
    email: String(p.email || ""),
    name: String(p.name || ""),
    picture: p.picture || null,
  });
  const user = out && out.user ? out.user : null;
  if (!user || !(user.id || user.user_id)) {
    throw gwError("google_session_storage_failed", 503);
  }
  return {
    user: { ...user, user_id: String(user.user_id || user.id) },
    is_new_user: Boolean(out.isNewGoogleAccount),
  };
};

// worker_session_mint (2026-12-13 token bridge): GCloud front door
// pehle apna JWT verify karta hai (app=vybed hi — dusre app ka
// token wahi reject), phir service-key gateway se is verified
// user ke liye Worker session mint karke proxied request par
// lagata hai. Mint se pehle wahi checks: GCloud logout ka token
// hash revoked na ho, user maujood + banned/suspended na ho,
// google identity is user se linked ho. Sab fail ek hi 401
// unauthorized — koi hint nahi. Minted token server se bahar
// kabhi nahi jata (front door use header me lagata hai).
HANDLERS.worker_session_mint = async (db, p, deps) => {
  if (!deps || typeof deps.mintWorkerSession !== "function"
      || !deps.sessionSecret) {
    throw gwError("op_not_configured", 503);
  }
  const userId = String(p.user_id || "").trim();
  const tokenHash = String(p.token_hash || "").trim().toLowerCase();
  if (!userId || userId.length > 100
      || !/^[a-f0-9]{64}$/.test(tokenHash)) {
    throw gwError("unauthorized", 401);
  }
  const revoked = await db.prepare(
    "SELECT 1 AS x FROM service_session_revocations WHERE token_hash=? LIMIT 1")
    .bind(tokenHash).first().catch(() => null);
  if (revoked) throw gwError("unauthorized", 401);
  let row;
  try {
    row = await assertActive(db, userId);
  } catch (_) {
    throw gwError("unauthorized", 401);
  }
  const identity = await db.prepare(
    "SELECT subject FROM user_auth_identities WHERE provider='google' AND user_id=? LIMIT 1")
    .bind(userId).first().catch(() => null);
  if (!identity && !userId.startsWith("g_")) {
    throw gwError("unauthorized", 401);
  }
  const token = await deps.mintWorkerSession(
    userId, row.display_name || userId);
  if (!token) throw gwError("unauthorized", 401);
  return {
    token: String(token),
    expires_at: Date.now() + 7 * 24 * 60 * 60 * 1000,
  };
};

HANDLERS.auth_refresh_check = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const identity = await db.prepare(
    "SELECT user_id FROM user_auth_identities WHERE provider='google' AND user_id=?")
    .bind(userId).first().catch(() => null);
  const row = await assertActive(db, userId);
  if (!identity && !String(userId).startsWith("g_")) {
    throw gwError("unauthorized", 401);
  }
  return { user: await publicUserWithTag(db, row) };
};
HANDLERS.auth_session_revoke = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const hash = reqId(p.token_hash, "invalid_token");
  await db.prepare(`INSERT OR IGNORE INTO service_session_revocations
    (user_id,token_hash,created_at) VALUES (?,?,?)`).bind(userId, hash, nowMs()).run();
  return { revoked: true };
};
HANDLERS.set_position = async (db, p) => setUserPosition(db, p);
HANDLERS.profile_get = async (db, p) => {
  const target = reqId(p.target_id, "invalid_user");
  let row = await userRow(db, target);
  if (!row) {
    row = await db.prepare(
      "SELECT id, public_id, display_name, avatar_key, coins, diamonds, vip_level, role, profile_setup_required, bio, language, country_code, country_name, flag_emoji, gender FROM users WHERE public_id=?")
      .bind(target).first();
  }
  return { user: await publicUserWithTag(db, row) };
};
HANDLERS.profile_update = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const fields = p.fields || {};
  const row = await assertActive(db, userId);
  const sets = [], vals = [];
  const limited = [
    ["date_of_birth", "age_change_count", "age_change_limit_reached"],
    ["country_code", "country_change_count", "country_change_limit_reached"],
    ["gender", "gender_change_count", "gender_change_limit_reached"],
  ];
  for (const [field, counter, code] of limited) {
    if (fields[field] !== undefined && String(fields[field]) !== String(row[field] ?? "")) {
      if (Number(row[counter] || 0) >= 3) throw gwError(code, 409);
      sets.push(`${field}=?`, `${counter}=${counter}+1`);
      vals.push(String(fields[field]).slice(0, 100));
    }
  }
  for (const k of ["display_name", "country_name", "flag_emoji", "bio", "language"]) {
    if (fields[k] !== undefined) { sets.push(`${k}=?`); vals.push(String(fields[k]).slice(0, 500)); }
  }
  if (sets.length) {
    await db.prepare(`UPDATE users SET ${sets.join(",")}, updated_at=? WHERE id=?`)
      .bind(...vals, nowMs(), userId).run();
  }
  const after = await userRow(db, userId);
  return { user: await publicUserWithTag(db, after), change_limits: {
    age: Number(after.age_change_count || 0),
    country: Number(after.country_change_count || 0),
    gender: Number(after.gender_change_count || 0) } };
};
HANDLERS.profile_avatar = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const key = reqId(p.avatar_key, "invalid_avatar");
  const row = await assertActive(db, userId);
  await db.prepare("UPDATE users SET avatar_key=?, updated_at=? WHERE id=?")
    .bind(key, nowMs(), userId).run();
  return { avatar_key: key, old_avatar_key: row.avatar_key || null };
};
HANDLERS.profile_visitors = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const limit = optLimit(p.limit, 50, 200);
  const page = await db.prepare(
    "SELECT * FROM profile_visitors WHERE user_id=? ORDER BY visited_at DESC LIMIT ?")
    .bind(userId, limit).all().catch(() => ({ results: [] }));
  return { visitors: page.results || [] };
};
HANDLERS.social_stats = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const row = await db.prepare(
    `SELECT
      (SELECT COUNT(*) FROM user_follows WHERE target_id=?) AS followers,
      (SELECT COUNT(*) FROM user_follows WHERE follower_id=?) AS following,
      (SELECT COUNT(*) FROM user_follows f WHERE f.follower_id=?
        AND EXISTS (SELECT 1 FROM user_follows b
          WHERE b.follower_id=f.target_id AND b.target_id=?)) AS friends`)
    .bind(userId, userId, userId, userId).first();
  return { stats: { followers: Number(row?.followers || 0),
    following: Number(row?.following || 0), friends: Number(row?.friends || 0) } };
};
HANDLERS.social_list = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const limit = optLimit(p.limit, 50, 200);
  const kind = String(p.kind || "");
  let sql, binds;
  if (kind === "followers") {
    sql = "SELECT follower_id AS user_id FROM user_follows WHERE target_id=? LIMIT ?";
    binds = [userId, limit];
  } else if (kind === "following") {
    sql = "SELECT target_id AS user_id FROM user_follows WHERE follower_id=? LIMIT ?";
    binds = [userId, limit];
  } else if (kind === "friends") {
    sql = `SELECT f.target_id AS user_id FROM user_follows f WHERE f.follower_id=?
      AND EXISTS (SELECT 1 FROM user_follows b WHERE b.follower_id=f.target_id AND b.target_id=?) LIMIT ?`;
    binds = [userId, userId, limit];
  } else if (kind === "blocked") {
    sql = "SELECT blocked_user_id AS user_id FROM user_blocks WHERE user_id=? LIMIT ?";
    binds = [userId, limit];
  } else throw gwError("invalid_kind", 400);
  const page = await db.prepare(sql).bind(...binds).all().catch(() => ({ results: [] }));
  return { items: page.results || [] };
};
async function blockedEither(db, a, b) {
  const row = await db.prepare(
    `SELECT 1 AS x FROM user_blocks
     WHERE (user_id=? AND blocked_user_id=?) OR (user_id=? AND blocked_user_id=?) LIMIT 1`)
    .bind(a, b, b, a).first().catch(() => null);
  return !!row;
}
async function friendState(db, a, b) {
  const row = await db.prepare(
    `SELECT
      EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) AS following,
      EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) AS followed_by`)
    .bind(a, b, b, a).first();
  const following = !!Number(row?.following || 0);
  return { following, friend: following && !!Number(row?.followed_by || 0) };
}
HANDLERS.social_follow = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const target = reqId(p.target_user_id, "invalid_user");
  if (p.follow !== false && await blockedEither(db, userId, target)) {
    throw gwError("blocked_user", 403);
  }
  if (p.follow === false) {
    await db.prepare("DELETE FROM user_follows WHERE follower_id=? AND target_id=?")
      .bind(userId, target).run();
  } else {
    await db.prepare(
      "INSERT OR IGNORE INTO user_follows (follower_id,target_id,created_at) VALUES (?,?,?)")
      .bind(userId, target, nowMs()).run();
  }
  return friendState(db, userId, target);
};
HANDLERS.social_block = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const target = reqId(p.target_user_id, "invalid_user");
  if (p.blocked === false) {
    await db.prepare("DELETE FROM user_blocks WHERE user_id=? AND blocked_user_id=?")
      .bind(userId, target).run();
    return { blocked: false };
  }
  await db.batch([
    db.prepare("INSERT OR IGNORE INTO user_blocks (user_id,blocked_user_id,created_at) VALUES (?,?,?)")
      .bind(userId, target, nowMs()),
    db.prepare(`DELETE FROM user_follows WHERE (follower_id=? AND target_id=?)
      OR (follower_id=? AND target_id=?)`).bind(userId, target, target, userId),
  ]);
  return { blocked: true };
};
HANDLERS.friend_set = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const friend = reqId(p.friend_user_id, "invalid_user");
  // VybeD rule: add = follow one way; friend when mutual.
  if (p.add === false) {
    await db.prepare("DELETE FROM user_follows WHERE follower_id=? AND target_id=?")
      .bind(userId, friend).run();
  } else {
    if (await blockedEither(db, userId, friend)) throw gwError("blocked_user", 403);
    await db.prepare(
      "INSERT OR IGNORE INTO user_follows (follower_id,target_id,created_at) VALUES (?,?,?)")
      .bind(userId, friend, nowMs()).run();
  }
  return friendState(db, userId, friend);
};
HANDLERS.rankings = async (db, p) => {
  const limit = optLimit(p.limit, 50, 200);
  const periodMs = { day: 86400000, week: 7 * 86400000, month: 30 * 86400000 }[p.period]
    || 86400000;
  const since = nowMs() - periodMs;
  const col = p.kind === "charm" ? "receiver_user_id" : "sender_user_id";
  const page = await db.prepare(
    `SELECT ${col} AS user_id, SUM(coin_cost) AS score FROM gift_events
     WHERE created_at>=? GROUP BY ${col} ORDER BY score DESC LIMIT ?`)
    .bind(since, limit).all();
  return { ranking: page.results || [] };
};

HANDLERS.dm_send = async (db, p) => {
  const sender = reqId(p.sender_user_id, "invalid_sender");
  const receiver = reqId(p.receiver_user_id, "invalid_receiver");
  const messageId = reqId(p.message_id, "invalid_message");
  await assertActive(db, sender);
  if (!(await userRow(db, receiver))) throw gwError("receiver_not_found", 404);
  if (await blockedEither(db, sender, receiver)) throw gwError("blocked_user", 403);
  const state = await friendState(db, sender, receiver);
  if (!state.friend) throw gwError("friends_required", 403);
  const t = nowMs();
  const stmts = [db.prepare(
    `INSERT OR IGNORE INTO direct_messages
     (id,sender_user_id,receiver_user_id,kind,text,created_at)
     VALUES (?,?,?,?,?,?)`)
    .bind(messageId, sender, receiver, p.image_key ? "image" : "text",
      String(p.text || "").slice(0, 4000), t)];
  if (p.image_key) {
    stmts.push(db.prepare(
      "INSERT OR IGNORE INTO direct_message_images (message_id,image_key,created_at) VALUES (?,?,?)")
      .bind(messageId, String(p.image_key), t));
  }
  await db.batch(stmts);
  const muted = await db.prepare(
    "SELECT 1 AS x FROM user_message_muted_users WHERE user_id=? AND muted_user_id=?")
    .bind(receiver, sender).first().catch(() => null);
  const devices = await db.prepare(
    "SELECT token, platform FROM push_devices WHERE user_id=? AND enabled=1")
    .bind(receiver).all().catch(() => ({ results: [] }));
  const pref = await db.prepare(
    "SELECT message_enabled FROM push_preferences WHERE user_id=?")
    .bind(receiver).first().catch(() => null);
  return { message_id: messageId, created_at: t,
    receiver_muted_sender: !!muted,
    push: { message_enabled: pref ? !!pref.message_enabled : true,
      devices: devices.results || [] } };
};
HANDLERS.dm_thread = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const other = reqId(p.other_user_id, "invalid_user");
  const limit = optLimit(p.limit, 100, 500);
  await db.prepare(
    `UPDATE direct_messages SET read_at=? WHERE receiver_user_id=?
     AND sender_user_id=? AND read_at IS NULL`).bind(nowMs(), userId, other).run();
  const page = await db.prepare(
    `SELECT id, sender_user_id, receiver_user_id, kind, text, created_at, read_at
     FROM direct_messages
     WHERE (sender_user_id=? AND receiver_user_id=?)
        OR (sender_user_id=? AND receiver_user_id=?)
     ORDER BY created_at DESC LIMIT ?`)
    .bind(userId, other, other, userId, limit).all();
  return { messages: (page.results || []).reverse() };
};
HANDLERS.dm_inbox = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const limit = optLimit(p.limit, 100, 200);
  const page = await db.prepare(
    `SELECT m.id, m.text AS preview, m.created_at,
       CASE WHEN m.sender_user_id=? THEN m.receiver_user_id ELSE m.sender_user_id END AS other_user_id,
       (SELECT COUNT(*) FROM direct_messages u WHERE u.receiver_user_id=?
         AND u.sender_user_id=CASE WHEN m.sender_user_id=? THEN m.receiver_user_id ELSE m.sender_user_id END
         AND u.read_at IS NULL) AS unread
     FROM direct_messages m
     WHERE m.sender_user_id=? OR m.receiver_user_id=?
     ORDER BY m.created_at DESC LIMIT ?`)
    .bind(userId, userId, userId, userId, userId, limit).all();
  return { inbox: page.results || [] };
};
HANDLERS.dm_seen = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const other = reqId(p.other_user_id, "invalid_user");
  const t = nowMs();
  const res = await db.prepare(
    `UPDATE direct_messages SET read_at=? WHERE receiver_user_id=?
     AND sender_user_id=? AND read_at IS NULL`).bind(t, userId, other).run();
  return { seen_at: t, updated: Number(res?.meta?.changes || 0) };
};
HANDLERS.dm_mute = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const mutedId = reqId(p.muted_user_id, "invalid_user");
  if (p.muted === false) {
    await db.prepare("DELETE FROM user_message_muted_users WHERE user_id=? AND muted_user_id=?")
      .bind(userId, mutedId).run();
    return { muted: false };
  }
  await db.prepare(
    "INSERT OR IGNORE INTO user_message_muted_users (user_id,muted_user_id,created_at) VALUES (?,?,?)")
    .bind(userId, mutedId, nowMs()).run();
  return { muted: true };
};
HANDLERS.dm_delete_conversation = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const other = reqId(p.other_user_id, "invalid_user");
  const res = await db.prepare(
    `DELETE FROM direct_messages
     WHERE (sender_user_id=? AND receiver_user_id=?)
        OR (sender_user_id=? AND receiver_user_id=?)`)
    .bind(userId, other, other, userId).run();
  return { deleted: Number(res?.meta?.changes || 0) };
};
HANDLERS.inbox_official = async (db) => {
  const page = await db.prepare(
    "SELECT id, title, body, created_at FROM official_notices ORDER BY created_at DESC LIMIT 100")
    .all().catch(() => ({ results: [] }));
  return { notices: page.results || [] };
};

HANDLERS.red_envelope_send = async (db, p) => {
  const sender = reqId(p.sender_user_id, "invalid_sender");
  const receiver = reqId(p.receiver_user_id, "invalid_receiver");
  const envelopeId = reqId(p.envelope_id, "invalid_envelope");
  const amount = reqInt(p.amount, "invalid_amount", 1);
  const user = await assertActive(db, sender);
  if (p.require_vip_level && Number(user.vip_level || 0) < Number(p.require_vip_level)) {
    throw gwError("vip6_required_for_red_envelope", 403);
  }
  if (!(await userRow(db, receiver))) throw gwError("receiver_not_found", 404);
  if (await blockedEither(db, sender, receiver)) throw gwError("blocked_user", 403);
  if (Number(user.coins) < amount) throw gwError("insufficient_coins", 409);
  const t = nowMs();
  const expires = Number(p.expires_at) || (t + 86400000);
  const results = await db.batch([
    db.prepare("UPDATE users SET coins=coins-?, updated_at=? WHERE id=? AND coins>=?")
      .bind(amount, t, sender, amount),
    db.prepare(`INSERT OR IGNORE INTO inbox_red_envelopes
      (id,sender_user_id,receiver_user_id,amount,status,created_at,expires_at)
      VALUES (?,?,?,?,'open',?,?)`)
      .bind(envelopeId, sender, receiver, amount, t, expires),
    db.prepare(`INSERT OR IGNORE INTO wallet_ledger
      (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
      .bind(`re_${envelopeId}`, sender, "red_envelope_send", -amount,
        Number(user.coins) - amount, envelopeId, t),
  ]);
  if (!results[0]?.meta?.changes) throw gwError("insufficient_coins", 409);
  return { envelope_id: envelopeId, expires_at: expires,
    sender_coins: Number(user.coins) - amount };
};
HANDLERS.red_envelope_list = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const other = reqId(p.other_user_id, "invalid_user");
  const page = await db.prepare(
    `SELECT id, sender_user_id, receiver_user_id,
       CASE WHEN receiver_user_id=? AND status='open' THEN NULL ELSE amount END AS amount,
       status, created_at, expires_at, claimed_at
     FROM inbox_red_envelopes
     WHERE (sender_user_id=? AND receiver_user_id=?)
        OR (sender_user_id=? AND receiver_user_id=?)
     ORDER BY created_at DESC LIMIT 200`)
    .bind(userId, userId, other, other, userId).all();
  return { envelopes: page.results || [] };
};
HANDLERS.red_envelope_claim = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const envelopeId = reqId(p.envelope_id, "invalid_envelope");
  const env = await db.prepare(
    "SELECT * FROM inbox_red_envelopes WHERE id=?").bind(envelopeId).first();
  const t = nowMs();
  if (!env || env.receiver_user_id !== userId || env.status !== "open"
      || Number(env.expires_at) <= t) {
    throw gwError("envelope_expired_claimed_or_not_for_you", 409);
  }
  const user = await assertActive(db, userId);
  const results = await db.batch([
    db.prepare(`UPDATE inbox_red_envelopes SET status='claimed', claimed_at=?
      WHERE id=? AND status='open' AND receiver_user_id=?`)
      .bind(t, envelopeId, userId),
    db.prepare("UPDATE users SET coins=coins+?, updated_at=? WHERE id=?")
      .bind(Number(env.amount), t, userId),
    db.prepare(`INSERT OR IGNORE INTO wallet_ledger
      (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
      .bind(`rec_${envelopeId}`, userId, "red_envelope_claim",
        Number(env.amount), Number(user.coins) + Number(env.amount), envelopeId, t),
  ]);
  if (!results[0]?.meta?.changes) {
    throw gwError("envelope_expired_claimed_or_not_for_you", 409);
  }
  return { amount: Number(env.amount), coins: Number(user.coins) + Number(env.amount) };
};
async function expireEnvelopes(db, p) {
  const t = Number(p.now || p.as_of) || nowMs();
  const limit = optLimit(p.limit, 500, 500);
  const page = await db.prepare(
    `SELECT id, sender_user_id, amount FROM inbox_red_envelopes
     WHERE status='open' AND expires_at<=? ORDER BY expires_at ASC LIMIT ?`)
    .bind(t, limit).all();
  const rows = page.results || [];
  if (!rows.length) return { expired: 0, refunded_coins: 0 };
  const stmts = [];
  let refunded = 0;
  for (const env of rows) {
    refunded += Number(env.amount);
    stmts.push(db.prepare(
      "UPDATE inbox_red_envelopes SET status='expired' WHERE id=? AND status='open'")
      .bind(env.id));
    stmts.push(db.prepare("UPDATE users SET coins=coins+?, updated_at=? WHERE id=?")
      .bind(Number(env.amount), t, env.sender_user_id));
    stmts.push(db.prepare(`INSERT OR IGNORE INTO wallet_ledger
      (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
      .bind(`rex_${env.id}`, env.sender_user_id, "red_envelope_refund",
        Number(env.amount), 0, env.id, t));
  }
  await db.batch(stmts);
  return { expired: rows.length, refunded_coins: refunded };
}
HANDLERS.red_envelope_expire_sweep = expireEnvelopes;
HANDLERS.expire_red_envelopes = expireEnvelopes;

HANDLERS.call_start = async (db, p) => {
  const caller = reqId(p.caller_user_id, "invalid_caller");
  // VybeD has no random call route: receiver must be explicit.
  if (!p.receiver_user_id) throw gwError("random_call_not_configured", 503);
  const receiver = reqId(p.receiver_user_id, "invalid_receiver");
  const callId = reqId(p.call_id, "invalid_call");
  const cost = reqInt(p.cost_coins_per_minute, "invalid_amount", 1);
  const user = await assertActive(db, caller);
  if (!(await userRow(db, receiver))) throw gwError("receiver_not_found", 404);
  if (await blockedEither(db, caller, receiver)) throw gwError("blocked_user", 403);
  const state = await friendState(db, caller, receiver);
  if (!state.friend) throw gwError("friends_required", 403);
  if (Number(user.coins) < cost) {
    const e = gwError("insufficient_coins", 409);
    e.required_coins = cost;
    throw e;
  }
  const busy = await db.prepare(
    `SELECT id FROM direct_calls WHERE state IN ('ringing','active')
     AND (caller_user_id IN (?,?) OR receiver_user_id IN (?,?)) LIMIT 1`)
    .bind(caller, receiver, caller, receiver).first();
  if (busy) throw gwError("user_busy", 409);
  const t = nowMs();
  await db.batch([
    db.prepare(`INSERT OR IGNORE INTO direct_calls
      (id,caller_user_id,receiver_user_id,state,created_at,updated_at)
      VALUES (?,?,?,'ringing',?,?)`).bind(callId, caller, receiver, t, t),
    db.prepare(`INSERT OR IGNORE INTO service_call_billing
      (call_id,billed_minutes,cost_coins_per_minute,receiver_diamonds_per_minute,updated_at)
      VALUES (?,0,?,?,?)`)
      .bind(callId, cost, 0, t), // VybeD receiver earning rate is 0.
  ]);
  const devices = await db.prepare(
    "SELECT token, platform FROM push_devices WHERE user_id=? AND enabled=1")
    .bind(receiver).all().catch(() => ({ results: [] }));
  return { call: { id: callId, caller_user_id: caller,
      receiver_user_id: receiver, state: "ringing", created_at: t },
    push: { devices: devices.results || [] } };
};
async function callRow(db, callId) {
  return db.prepare("SELECT * FROM direct_calls WHERE id=?").bind(callId).first();
}
HANDLERS.call_respond = async (db, p) => {
  const callId = reqId(p.call_id, "invalid_call");
  const userId = reqId(p.user_id, "invalid_user");
  const call = await callRow(db, callId);
  if (!call) throw gwError("call_not_found", 404);
  if (call.receiver_user_id !== userId || call.state !== "ringing") {
    throw gwError("call_not_ringing", 409);
  }
  const t = nowMs();
  const state = p.accept ? "active" : "ended";
  await db.prepare(
    "UPDATE direct_calls SET state=?, answered_at=?, ended_at=?, updated_at=? WHERE id=?")
    .bind(state, p.accept ? t : null, p.accept ? null : t, t, callId).run();
  return { call: { ...call, state, answered_at: p.accept ? t : null } };
};
HANDLERS.call_charge = async (db, p) => {
  const callId = reqId(p.call_id, "invalid_call");
  const due = reqInt(p.due_minutes, "invalid_minutes");
  const call = await callRow(db, callId);
  if (!call) throw gwError("call_not_found", 404);
  const billing = await db.prepare(
    "SELECT * FROM service_call_billing WHERE call_id=?").bind(callId).first();
  const cost = Number(p.cost_coins_per_minute
    || billing?.cost_coins_per_minute || 0);
  if (!cost) throw gwError("call_rate_not_configured", 503);
  const billed = Number(billing?.billed_minutes || 0);
  const target = Math.max(billed, due);
  const want = target - billed;
  if (want <= 0) {
    return { call, billed_minutes: billed, caller_cost_coins: 0,
      receiver_reward_diamonds: 0, ended_insufficient: false };
  }
  const caller = await assertActive(db, call.caller_user_id);
  const affordable = Math.floor(Number(caller.coins) / cost);
  const minutes = Math.min(want, affordable);
  const charge = minutes * cost;
  const t = Number(p.now) || nowMs();
  const endedInsufficient = minutes < want;
  const stmts = [
    db.prepare(`INSERT INTO service_call_billing
      (call_id,billed_minutes,cost_coins_per_minute,receiver_diamonds_per_minute,updated_at)
      VALUES (?,?,?,?,?)
      ON CONFLICT(call_id) DO UPDATE SET billed_minutes=excluded.billed_minutes,
        updated_at=excluded.updated_at`)
      .bind(callId, billed + minutes, cost, 0, t),
  ];
  if (charge > 0) {
    stmts.push(db.prepare(
      "UPDATE users SET coins=coins-?, updated_at=? WHERE id=? AND coins>=?")
      .bind(charge, t, call.caller_user_id, charge));
    stmts.push(db.prepare(`INSERT OR IGNORE INTO wallet_ledger
      (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES (?,?,?,?,?,?,?)`)
      .bind(`call_${callId}_${billed + minutes}`, call.caller_user_id,
        "call_charge", -charge, Number(caller.coins) - charge, callId, t));
  }
  if (endedInsufficient) {
    stmts.push(db.prepare(
      "UPDATE direct_calls SET state='ended', ended_at=?, updated_at=? WHERE id=?")
      .bind(t, t, callId));
  }
  await db.batch(stmts);
  return { call: { ...call, state: endedInsufficient ? "ended" : call.state },
    billed_minutes: billed + minutes, caller_cost_coins: charge,
    receiver_reward_diamonds: 0, ended_insufficient: endedInsufficient };
};
HANDLERS.call_end = async (db, p) => {
  const callId = reqId(p.call_id, "invalid_call");
  const userId = reqId(p.user_id, "invalid_user");
  const call = await callRow(db, callId);
  if (!call) throw gwError("call_not_found", 404);
  if (call.caller_user_id !== userId && call.receiver_user_id !== userId) {
    throw gwError("not_call_participant", 403);
  }
  const t = nowMs();
  await db.prepare(
    `UPDATE direct_calls SET state='ended', ended_at=?, updated_at=?
     WHERE id=? AND state IN ('ringing','active')`).bind(t, t, callId).run();
  return { call: { ...call, state: "ended", ended_at: t } };
};
HANDLERS.call_status = async (db, p) => {
  const callId = reqId(p.call_id, "invalid_call");
  const userId = reqId(p.user_id, "invalid_user");
  const call = await callRow(db, callId);
  if (!call) throw gwError("call_not_found", 404);
  if (call.caller_user_id !== userId && call.receiver_user_id !== userId) {
    throw gwError("not_call_participant", 403);
  }
  return { call };
};
HANDLERS.call_incoming = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const call = await db.prepare(
    `SELECT * FROM direct_calls WHERE receiver_user_id=? AND state='ringing'
     ORDER BY created_at DESC LIMIT 1`).bind(userId).first();
  return { call: call || null };
};
HANDLERS.call_mute = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const mutedId = reqId(p.muted_user_id, "invalid_user");
  if (p.muted === false) {
    await db.prepare("DELETE FROM user_call_muted_users WHERE user_id=? AND muted_user_id=?")
      .bind(userId, mutedId).run();
    return { muted: false };
  }
  await db.prepare(
    "INSERT OR IGNORE INTO user_call_muted_users (user_id,muted_user_id,created_at) VALUES (?,?,?)")
    .bind(userId, mutedId, nowMs()).run();
  return { muted: true };
};
HANDLERS.push_device_register = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const token = reqId(p.token, "invalid_token");
  await db.prepare(`INSERT INTO push_devices (token,user_id,platform,enabled,updated_at)
    VALUES (?,?,?,?,?)
    ON CONFLICT(token) DO UPDATE SET user_id=excluded.user_id,
      platform=excluded.platform, enabled=excluded.enabled, updated_at=excluded.updated_at`)
    .bind(token, userId, String(p.platform || "android"),
      p.enabled === false ? 0 : 1, nowMs()).run();
  return { registered: true };
};
HANDLERS.push_preferences = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const enabled = p.message_enabled === false ? 0 : 1;
  await db.prepare(`INSERT INTO push_preferences (user_id,message_enabled,updated_at)
    VALUES (?,?,?)
    ON CONFLICT(user_id) DO UPDATE SET message_enabled=excluded.message_enabled,
      updated_at=excluded.updated_at`).bind(userId, enabled, nowMs()).run();
  return { message_enabled: !!enabled };
};
HANDLERS.push_device_remove = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const token = reqId(p.token, "invalid_token");
  const res = await db.prepare(
    "DELETE FROM push_devices WHERE token=? AND user_id=?").bind(token, userId).run();
  return { removed: Number(res?.meta?.changes || 0) };
};

async function roomRow(db, roomId) {
  return db.prepare("SELECT * FROM rooms WHERE id=?").bind(roomId).first();
}
async function roomRole(db, room, userId) {
  if (!room) return null;
  if (room.owner_user_id === userId) return "owner";
  const admin = await db.prepare(
    "SELECT 1 AS x FROM room_admins WHERE room_id=? AND user_id=?")
    .bind(room.id, userId).first().catch(() => null);
  if (admin) return "admin";
  const member = await db.prepare(
    "SELECT 1 AS x FROM room_members WHERE room_id=? AND user_id=?")
    .bind(room.id, userId).first();
  return member ? "member" : null;
}
async function requireModerator(db, roomId, actorId) {
  const room = await roomRow(db, roomId);
  if (!room) throw gwError("room_not_found", 404);
  const role = await roomRole(db, room, actorId);
  if (role !== "owner" && role !== "admin") throw gwError("not_room_moderator", 403);
  return { room, role };
}
HANDLERS.room_snapshot = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const room = await roomRow(db, roomId);
  if (!room) throw gwError("room_not_found", 404);
  const [members, seats, kicks, followers] = await Promise.all([
    db.prepare("SELECT user_id, seat_index, mic_muted FROM room_members WHERE room_id=?")
      .bind(roomId).all(),
    db.prepare("SELECT seat_index, locked, room_muted FROM room_seat_controls WHERE room_id=?")
      .bind(roomId).all().catch(() => ({ results: [] })),
    db.prepare("SELECT user_id, expires_at, permanent, kicked_by FROM room_kick_events WHERE room_id=?")
      .bind(roomId).all().catch(() => ({ results: [] })),
    db.prepare("SELECT COUNT(*) AS c FROM room_followers WHERE room_id=?")
      .bind(roomId).first().catch(() => ({ c: 0 })),
  ]);
  const memberRows = members.results || [];
  const seatControls = new Map((seats.results || []).map((s) => [Number(s.seat_index), s]));
  const seatCount = Number(room.seat_count || 12);
  const seatList = Array.from({ length: seatCount }, (_, i) => {
    const occupant = memberRows.find((m) => Number(m.seat_index) === i);
    const ctl = seatControls.get(i);
    return { seat_index: i, locked: !!(ctl && ctl.locked),
      user_id: occupant ? occupant.user_id : null,
      muted: occupant ? !!occupant.mic_muted : !!(ctl && ctl.room_muted) };
  });
  return { snapshot: {
    room: { id: room.id, owner_id: room.owner_user_id, name: room.name,
      avatar_key: room.avatar_key || null, theme_id: room.theme_id || "dark",
      seat_count: seatCount, mic_mode: room.mic_mode || "free",
      locked: Number(room.locked ?? 0) === 1, settings: {} },
    members: memberRows.map((m) => ({ user_id: m.user_id,
      role: m.user_id === room.owner_user_id ? "owner" : "member",
      seat_index: m.seat_index, mic_muted: !!m.mic_muted, chat_banned_until: null })),
    seats: seatList, blacklist: [], kicks: kicks.results || [],
    owned_theme_ids: [], followers_count: Number(followers?.c || 0),
  } };
};
/* Room ID = owner ka permanent public ID (direct POST /api/rooms
   wala hi rule). GCloud rooms.createRoom room_id bhejta hi nahi —
   pehle ye handler room_id mangta tha, isliye GCloud se har room
   create invalid_room par fail hota tha (2026-12-14 emulator check:
   photo+naam ke baad sheet band, room nahi bana). Public ID na ho
   to wahi 8-digit sequence se allocate karo jo index.js use karta
   hai; owner-set 1-9 digit ID jaisa hai waisa rahega. */
async function gatewayPublicId(db, owner) {
  const current = String(owner.public_id ?? "").trim();
  if (/^\d{1,9}$/.test(current) && Number(current) >= 1) return current;
  await db.prepare(`CREATE TABLE IF NOT EXISTS public_id_sequence_8digit (
    id TEXT PRIMARY KEY,
    next_value INTEGER NOT NULL CHECK(next_value BETWEEN 10000001 AND 100000000)
  )`).run();
  await db.prepare(
    "INSERT OR IGNORE INTO public_id_sequence_8digit(id,next_value) VALUES('main',10000001)"
  ).run();
  for (let attempt = 0; attempt < 1000; attempt += 1) {
    const allocated = await db.prepare(
      "UPDATE public_id_sequence_8digit SET next_value=next_value+1 WHERE id='main' AND next_value<=99999999 RETURNING next_value-1 AS value"
    ).first();
    const value = Number(allocated?.value ?? 0);
    if (!Number.isSafeInteger(value) || value < 10000001 || value > 99999999) {
      throw gwError("room_id_unavailable", 503);
    }
    const candidate = String(value);
    const owned = await db.prepare(
      "SELECT id FROM users WHERE public_id=? AND id<>? LIMIT 1"
    ).bind(candidate, owner.id).first();
    if (owned) continue;
    try {
      const update = await db.prepare(
        `UPDATE users SET public_id=?,updated_at=? WHERE id=?
          AND (public_id IS NULL OR public_id=''
            OR LENGTH(public_id) NOT BETWEEN 1 AND 9
            OR public_id GLOB '*[^0-9]*'
            OR CAST(public_id AS INTEGER)<1)`
      ).bind(candidate, nowMs(), owner.id).run();
      if (Number(update.meta?.changes ?? 0) === 1) return candidate;
      const latest = await db.prepare(
        "SELECT public_id FROM users WHERE id=? LIMIT 1"
      ).bind(owner.id).first();
      const latestId = String(latest?.public_id ?? "").trim();
      if (/^\d{1,9}$/.test(latestId) && Number(latestId) >= 1) return latestId;
    } catch (error) {
      if (String(error?.message ?? error).toLowerCase().includes("unique")) continue;
      throw error;
    }
  }
  throw gwError("room_id_unavailable", 503);
}
HANDLERS.room_create = async (db, p) => {
  const ownerId = reqId(p.owner_id || p.owner_user_id || p.user_id, "invalid_user");
  const owner = await assertActive(db, ownerId);
  const name = String(p.name ?? "").trim().slice(0, 80);
  if (!name) throw gwError("owner_and_name_required", 400);
  const seatCount = p.seat_count === undefined ? 12 : Number(p.seat_count);
  if (!Number.isSafeInteger(seatCount) || seatCount < 8 || seatCount > 42) {
    throw gwError("invalid_seat_count", 400);
  }
  const partyMode = String(p.party_mode ?? "").trim() === "Event hosting mode"
    ? "Event hosting mode" : "Friends-making Party";
  const roomMode = String(p.room_mode ?? "voice").trim().toLowerCase();
  if (!new Set(["voice", "game", "live"]).has(roomMode)) {
    throw gwError("invalid_create_room_mode", 400);
  }
  const vipOnlyProvided =
    p.vip_only === 0 || p.vip_only === 1 || p.vip_only === 5 ||
    p.vip_only === true || p.vip_only === false;
  if (p.vip_only !== undefined && !vipOnlyProvided) {
    throw gwError("invalid_vip_only", 400);
  }
  const vipOnlyLevel =
    p.vip_only === 5 ? 5 : p.vip_only === 1 || p.vip_only === true ? 1 : 0;
  if (vipOnlyLevel > 0 && Number(owner.vip_level || 0) < 10) {
    throw gwError("vip_only_requires_vip10", 403);
  }
  const setting = await db.prepare(
    "SELECT value_json FROM owner_settings WHERE key='feature.room_creation' LIMIT 1"
  ).first().catch(() => null);
  try {
    if (setting && JSON.parse(setting.value_json || "{}").enabled === false) {
      throw gwError("room_creation_disabled", 403);
    }
  } catch (error) {
    if (error && error.code === "room_creation_disabled") throw error;
  }
  const ownerCountry = String(owner.country_code ?? "").trim().toUpperCase();
  if (!ownerCountry) throw gwError("country_required_for_room", 409);
  const roomId = (p.room_id || p.id)
    ? reqId(p.room_id || p.id, "invalid_room")
    : await gatewayPublicId(db, owner);
  const controlRow = await db.prepare(
    "SELECT banned FROM owner_room_controls WHERE room_id=?"
  ).bind(roomId).first().catch(() => null);
  if (Number(controlRow?.banned ?? 0) === 1) {
    throw gwError("room_banned", 403);
  }
  const t = nowMs();
  const settingsInsert = db.prepare(
    `INSERT INTO room_settings (room_id, announcement, theme_id, group_pk_enabled, welcome_image_key, party_mode, room_mode, seat_theme_id, lock_password_hash, updated_at)
     VALUES (?, '', 'official', 0, '', ?, ?, 'royal-gold', '', ?)
     ON CONFLICT(room_id) DO NOTHING`
  ).bind(roomId, partyMode, roomMode, t);
  const memberInsert = db.prepare(
    "INSERT OR IGNORE INTO room_members (room_id, user_id, seat_index, mic_muted, joined_at, updated_at) VALUES (?, ?, NULL, 1, ?, ?)"
  ).bind(roomId, ownerId, t, t);
  const existing = await roomRow(db, roomId);
  if (existing) {
    if (String(existing.owner_user_id ?? "") !== ownerId) {
      throw gwError("room_id_taken", 409);
    }
    // Apna room dobara create = idempotent "open my room" (direct
    // route jaisa); settings/member row missing ho to self-heal.
    const stmts = [settingsInsert, memberInsert];
    if (vipOnlyProvided) {
      stmts.unshift(db.prepare(
        "UPDATE rooms SET vip_only=?,updated_at=? WHERE id=?"
      ).bind(vipOnlyLevel, t, roomId));
    }
    await db.batch(stmts);
    const settings = await db.prepare(
      "SELECT party_mode, room_mode FROM room_settings WHERE room_id=? LIMIT 1"
    ).bind(roomId).first().catch(() => null);
    const snap = await HANDLERS.room_snapshot(db, { room_id: roomId });
    return { ...snap, ok: true, existing: true, room_id: roomId,
      display_id: String(owner.public_id ?? "").trim() || roomId,
      name: String(existing.name ?? name),
      seat_count: Number(existing.seat_count ?? seatCount),
      party_mode: String(settings?.party_mode ?? partyMode),
      room_mode: String(settings?.room_mode ?? roomMode),
      vip_only: vipOnlyProvided ? vipOnlyLevel : Number(existing.vip_only ?? 0),
      online: 0 };
  }
  await db.prepare("DELETE FROM owner_room_controls WHERE room_id=?")
    .bind(roomId).run().catch(() => {});
  try {
    await db.batch([
      db.prepare("DELETE FROM room_members WHERE user_id=?").bind(ownerId),
      db.prepare(
        "INSERT INTO rooms (id, owner_user_id, name, seat_count, locked, vip_only, country_code, created_at, updated_at) VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?)"
      ).bind(roomId, ownerId, name, seatCount, vipOnlyLevel, ownerCountry, t, t),
      db.prepare(
        `INSERT INTO room_settings (room_id, announcement, theme_id, group_pk_enabled, welcome_image_key, party_mode, room_mode, seat_theme_id, lock_password_hash, updated_at)
         VALUES (?, '', 'official', 0, '', ?, ?, 'royal-gold', '', ?)
         ON CONFLICT(room_id) DO UPDATE SET party_mode = excluded.party_mode, room_mode = excluded.room_mode, updated_at = excluded.updated_at`
      ).bind(roomId, partyMode, roomMode, t),
      db.prepare(
        "INSERT OR REPLACE INTO room_members (room_id, user_id, seat_index, mic_muted, joined_at, updated_at) VALUES (?, ?, NULL, 1, ?, ?)"
      ).bind(roomId, ownerId, t, t),
    ]);
  } catch (error) {
    console.error("Room creation storage failed", {
      ownerId, roomId, seatCount, roomMode,
      error: String(error?.message ?? error),
    });
    throw gwError("room_create_storage_failed", 503);
  }
  const snap = await HANDLERS.room_snapshot(db, { room_id: roomId });
  return { ...snap, ok: true, existing: false, room_id: roomId,
    display_id: String(owner.public_id ?? "").trim() || roomId,
    name, seat_count: seatCount, party_mode: partyMode,
    room_mode: roomMode, vip_only: vipOnlyLevel, online: 1 };
};
HANDLERS.room_delete = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const actor = reqId(p.actor_id, "invalid_user");
  const room = await roomRow(db, roomId);
  if (!room) throw gwError("room_not_found", 404);
  if (room.owner_user_id !== actor) throw gwError("only_room_owner", 403);
  await db.batch([
    db.prepare("DELETE FROM room_members WHERE room_id=?").bind(roomId),
    db.prepare("DELETE FROM rooms WHERE id=? AND owner_user_id=?").bind(roomId, actor),
  ]);
  return { deleted: true };
};
/* Room lock (Mr. Wrong, 2026-12-13): locked room me dusra user sirf
   sahi 4-digit password se enter karega — GCloud joinRoom pehle
   room_lock_check bulata hai, aur room_join khud bhi dobara check
   karta hai (race me lock lag jaye tab bhi bypass nahi). Owner aur
   locked_room_bypass override wala hamesha enter karega, direct
   Worker join jaisa hi rule. Unlock room par koi password nahi. */
async function assertRoomLockOpen(db, room, userId, passwordRaw) {
  if (Number(room.locked ?? 0) !== 1) return { locked: false };
  if (room.owner_user_id === userId) return { locked: true, owner: true };
  const override = await db.prepare(
    "SELECT locked_room_bypass FROM owner_user_overrides WHERE user_id=?")
    .bind(userId).first().catch(() => null);
  if (Number(override?.locked_room_bypass ?? 0) === 1) {
    return { locked: true, bypass: true };
  }
  const settings = await db.prepare(
    "SELECT COALESCE(lock_password_hash,'') AS lock_password_hash FROM room_settings WHERE room_id=?")
    .bind(room.id).first().catch(() => null);
  const expectedHash = String(settings?.lock_password_hash ?? "");
  if (!expectedHash) throw gwError("room_locked", 403);
  const password = String(passwordRaw ?? "").trim().slice(0, 64);
  if (!password) throw gwError("room_password_required", 403);
  if ((await sha256Hex(password)) !== expectedHash) {
    throw gwError("room_password_invalid", 403);
  }
  return { locked: true };
}
HANDLERS.room_lock_check = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const userId = reqId(p.user_id, "invalid_user");
  const room = await roomRow(db, roomId);
  if (!room) throw gwError("room_not_found", 404);
  const out = await assertRoomLockOpen(db, room, userId, p.password);
  return { allowed: true, locked: out.locked };
};
HANDLERS.room_join = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const userId = reqId(p.user_id, "invalid_user");
  const room = await roomRow(db, roomId);
  if (!room) throw gwError("room_not_found", 404);
  await assertActive(db, userId);
  await assertRoomLockOpen(db, room, userId, p.password);
  const kick = await db.prepare(
    `SELECT expires_at, permanent FROM room_kick_events WHERE room_id=? AND user_id=?
     ORDER BY created_at DESC LIMIT 1`).bind(roomId, userId).first()
    .catch(() => null);
  if (kick && (kick.permanent || Number(kick.expires_at) > nowMs())) {
    throw gwError("room_kicked", 403);
  }
  const t = nowMs();
  // Ek ID ek hi room me (Mr. Wrong, 2026-12-21): saare gate
  // (active/lock/kick) pass hone ke BAAD, insert se pehle dusre
  // rooms ki membership row delete — ek hi batch me, taaki entry
  // fail ho to purana room bilkul safe rahe aur safal entry par
  // purani seat/presence kahin bachi na rahe. Direct Worker join
  // jaisa hi rule.
  await db.batch([
    db.prepare("DELETE FROM room_members WHERE user_id=? AND room_id<>?")
      .bind(userId, roomId),
    db.prepare(`INSERT OR IGNORE INTO room_members
      (room_id,user_id,seat_index,mic_muted,joined_at,updated_at)
      VALUES (?,?,NULL,1,?,?)`).bind(roomId, userId, t, t),
  ]);
  return { joined: true };
};
HANDLERS.room_follow = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const userId = reqId(p.user_id, "invalid_user");
  if (p.follow === false) {
    await db.prepare("DELETE FROM room_followers WHERE room_id=? AND user_id=?")
      .bind(roomId, userId).run();
    return { following: false };
  }
  await db.prepare(
    "INSERT OR IGNORE INTO room_followers (room_id,user_id,created_at) VALUES (?,?,?)")
    .bind(roomId, userId, nowMs()).run().catch(async () => {
      await db.prepare(
        "INSERT OR IGNORE INTO room_followers (room_id,user_id) VALUES (?,?)")
        .bind(roomId, userId).run();
    });
  return { following: true };
};
HANDLERS.room_blacklist = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const actor = reqId(p.actor_id, "invalid_user");
  const target = reqId(p.target_user_id, "invalid_user");
  const { room } = await requireModerator(db, roomId, actor);
  if (room.owner_user_id === target) throw gwError("cannot_blacklist_owner", 403);
  if (p.blocked === false) {
    await db.prepare("DELETE FROM room_bans WHERE room_id=? AND user_id=?")
      .bind(roomId, target).run().catch(() => {});
    return { blocked: false };
  }
  await db.batch([
    db.prepare("INSERT OR IGNORE INTO room_bans (room_id,user_id,created_at) VALUES (?,?,?)")
      .bind(roomId, target, nowMs()),
    db.prepare("DELETE FROM room_members WHERE room_id=? AND user_id=?")
      .bind(roomId, target),
  ]).catch(async () => {
    await db.prepare("DELETE FROM room_members WHERE room_id=? AND user_id=?")
      .bind(roomId, target).run();
  });
  return { blocked: true };
};
HANDLERS.room_report = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const userId = reqId(p.user_id, "invalid_user");
  const reason = String(p.reason || "").slice(0, 500);
  if (!reason) throw gwError("report_reason_required", 400);
  await db.prepare(
    "INSERT INTO room_reports (room_id,user_id,reason,created_at) VALUES (?,?,?,?)")
    .bind(roomId, userId, reason, nowMs()).run()
    .catch(() => { throw gwError("room_report_not_configured", 503); });
  return { reported: true };
};
HANDLERS.room_kick = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const actor = reqId(p.actor_id, "invalid_user");
  const target = reqId(p.target_user_id || p.user_id, "invalid_user");
  await requireModerator(db, roomId, actor);
  const t = nowMs();
  const permanent = p.duration === "permanent" || p.permanent === true;
  const ms = { "2h": 7200000, "24h": 86400000, "7d": 604800000 }[p.duration]
    || Number(p.duration_ms) || 7200000;
  await db.batch([
    db.prepare(`INSERT INTO room_kick_events
      (room_id,user_id,kicked_by,expires_at,permanent,created_at) VALUES (?,?,?,?,?,?)`)
      .bind(roomId, target, actor, permanent ? null : t + ms, permanent ? 1 : 0, t),
    db.prepare("DELETE FROM room_members WHERE room_id=? AND user_id=?")
      .bind(roomId, target),
  ]).catch(() => { throw gwError("room_kick_not_configured", 503); });
  return { kicked: true, permanent, expires_at: permanent ? null : t + ms };
};
HANDLERS.room_unkick = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const actor = reqId(p.actor_id, "invalid_user");
  const target = reqId(p.target_user_id || p.user_id, "invalid_user");
  await requireModerator(db, roomId, actor);
  await db.prepare("DELETE FROM room_kick_events WHERE room_id=? AND user_id=?")
    .bind(roomId, target).run().catch(() => {});
  return { unkicked: true };
};
HANDLERS.room_seat_mutate = async (db, p) => {
  const roomId = reqId(p.room_id, "invalid_room");
  const actor = reqId(p.actor_id, "invalid_user");
  const action = String(p.action || "");
  const room = await roomRow(db, roomId);
  if (!room) throw gwError("room_not_found", 404);
  const t = nowMs();
  if (action === "take") {
    const seat = reqInt(p.seat_index, "invalid_seat_index");
    if (seat >= Number(room.seat_count)) throw gwError("invalid_seat_index", 400);
    const ctl = await db.prepare(
      "SELECT locked FROM room_seat_controls WHERE room_id=? AND seat_index=?")
      .bind(roomId, seat).first().catch(() => null);
    const role = await roomRole(db, room, actor);
    if (ctl && ctl.locked && role !== "owner" && role !== "admin") {
      throw gwError("seat_locked", 409);
    }
    const occupant = await db.prepare(
      "SELECT user_id FROM room_members WHERE room_id=? AND seat_index=?")
      .bind(roomId, seat).first();
    if (occupant && occupant.user_id !== actor) throw gwError("seat_occupied", 409);
    await db.batch([
      db.prepare(`INSERT OR IGNORE INTO room_members
        (room_id,user_id,seat_index,mic_muted,joined_at,updated_at) VALUES (?,?,?,1,?,?)`)
        .bind(roomId, actor, seat, t, t),
      db.prepare("UPDATE room_members SET seat_index=?, updated_at=? WHERE room_id=? AND user_id=?")
        .bind(seat, t, roomId, actor),
    ]);
    return { ok: true, action, seat_index: seat };
  }
  if (action === "leave" || action === "seat_down") {
    const target = action === "seat_down" ? reqId(p.target_user_id || p.user_id, "invalid_user") : actor;
    if (action === "seat_down") await requireModerator(db, roomId, actor);
    await db.prepare(
      "UPDATE room_members SET seat_index=NULL, mic_muted=1, updated_at=? WHERE room_id=? AND user_id=?")
      .bind(t, roomId, target).run();
    return { ok: true, action };
  }
  if (action === "lock" || action === "unlock") {
    await requireModerator(db, roomId, actor);
    const seat = reqInt(p.seat_index, "invalid_seat_index");
    await db.prepare(`INSERT INTO room_seat_controls (room_id,seat_index,locked,room_muted,updated_at)
      VALUES (?,?,?,0,?)
      ON CONFLICT(room_id,seat_index) DO UPDATE SET locked=excluded.locked, updated_at=excluded.updated_at`)
      .bind(roomId, seat, action === "lock" ? 1 : 0, t).run();
    return { ok: true, action, seat_index: seat, locked: action === "lock" };
  }
  if (action === "mute") {
    await requireModerator(db, roomId, actor);
    const target = reqId(p.target_user_id || p.user_id, "invalid_user");
    await db.prepare(
      "UPDATE room_members SET mic_muted=?, updated_at=? WHERE room_id=? AND user_id=?")
      .bind(p.muted === false ? 0 : 1, t, roomId, target).run();
    return { ok: true, action, muted: p.muted !== false };
  }
  if (action === "chat_ban") {
    await requireModerator(db, roomId, actor);
    const target = reqId(p.target_user_id || p.user_id, "invalid_user");
    await db.prepare(`INSERT OR IGNORE INTO room_chat_bans
      (room_id,user_id,banned_by,created_at) VALUES (?,?,?,?)`)
      .bind(roomId, target, actor, t).run();
    return { ok: true, action };
  }
  if (action === "seat_count") {
    if (room.owner_user_id !== actor) throw gwError("only_room_owner", 403);
    const count = reqInt(p.seat_count, "invalid_seat_count", 8);
    if (count > 42) throw gwError("invalid_seat_count", 400);
    await db.prepare("UPDATE rooms SET seat_count=?, updated_at=? WHERE id=?")
      .bind(count, t, roomId).run();
    return { ok: true, action, seat_count: count };
  }
  // request/invite/resolve/mic_mode contracts are not pinned down here.
  throw gwError("seat_action_not_configured", 503);
};
HANDLERS.gift_catalog_overrides = async (db) => {
  const page = await db.prepare(
    `SELECT id, name, asset_key, coin_cost FROM custom_gifts
     WHERE status='approved' ORDER BY updated_at DESC LIMIT 500`)
    .all().catch(() => ({ results: [] }));
  return { custom_gifts: page.results || [], price_overrides: {}, disabled_ids: [] };
};
HANDLERS.room_theme_purchase = async (db, p) => {
  // Theme catalog/price authority is not pinned to a D1 table here, so a
  // price from the caller must never debit. Fail closed.
  throw gwError("room_theme_catalog_not_configured", 503);
};
HANDLERS.lucky_pouch_create = async (db, p) => {
  throw gwError("lucky_pouch_not_configured", 503);
};
HANDLERS.lucky_pouch_claim = async (db, p) => {
  throw gwError("lucky_pouch_not_configured", 503);
};

HANDLERS.cp_ranking = async (db, p) => {
  const limit = optLimit(p.limit, 50, 200);
  const page = await db.prepare(
    "SELECT * FROM cp_relationships ORDER BY updated_at DESC LIMIT ?")
    .bind(limit).all().catch(() => ({ results: [] }));
  return { ranking: page.results || [] };
};
HANDLERS.cp_memories = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const limit = optLimit(p.limit, 50, 200);
  const page = await db.prepare(
    "SELECT * FROM cp_memories WHERE user_id=? ORDER BY created_at DESC LIMIT ?")
    .bind(userId, limit).all().catch(() => ({ results: [] }));
  return { memories: page.results || [], next_cursor: null };
};
HANDLERS.family_my = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const row = await db.prepare(
    `SELECT f.*, m.role FROM family_members m JOIN families f ON f.id=m.family_id
     WHERE m.user_id=? LIMIT 1`).bind(userId).first()
    .catch(() => null);
  if (!row) return { family: null, role: null };
  const { role, ...family } = row;
  return { family, role };
};
HANDLERS.family_list = async (db, p) => {
  const limit = optLimit(p.limit, 50, 200);
  const page = await db.prepare("SELECT * FROM families LIMIT ?")
    .bind(limit).all().catch(() => ({ results: [] }));
  return { families: page.results || [], next_cursor: null };
};
HANDLERS.family_get = async (db, p) => {
  const familyId = reqId(p.family_id, "invalid_family");
  const family = await db.prepare("SELECT * FROM families WHERE id=?")
    .bind(familyId).first().catch(() => null);
  if (!family) throw gwError("family_not_found", 404);
  const members = await db.prepare(
    "SELECT user_id, role FROM family_members WHERE family_id=? LIMIT 500")
    .bind(familyId).all().catch(() => ({ results: [] }));
  return { family: { ...family, member_count: (members.results || []).length },
    members: members.results || [] };
};
const WEEKLY_REWARDS = [1000000, 700000, 1000000, 1200000, 1000000, 1400000, 2000000];
HANDLERS.weekly_status = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const row = await db.prepare(
    "SELECT streak_day, last_claim_epoch_day FROM weekly_signin_state WHERE user_id=?")
    .bind(userId).first().catch(() => null);
  const todayEpoch = Math.floor(nowMs() / 86400000);
  const claimedToday = !!row && Number(row.last_claim_epoch_day) === todayEpoch;
  return { streak_day: Number(row?.streak_day || 0),
    last_claim_date: row && Number(row.last_claim_epoch_day) >= 0
      ? utcDateStr(Number(row.last_claim_epoch_day) * 86400000) : null,
    claimed_today: claimedToday, today: utcDateStr(nowMs()) };
};
HANDLERS.weekly_claim = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const day = reqInt(p.day, "invalid_day", 1);
  if (day > 7) throw gwError("invalid_day", 400);
  // Amount comes from the fixed per-app table, never the caller.
  const amount = WEEKLY_REWARDS[day - 1];
  if (p.amount !== undefined && Number(p.amount) !== amount) {
    throw gwError("weekly_amount_mismatch", 400);
  }
  const user = await assertActive(db, userId);
  const todayEpoch = Math.floor(nowMs() / 86400000);
  const t = nowMs();
  const results = await db.batch([
    db.prepare(`INSERT OR IGNORE INTO weekly_signin_claims
      (user_id,claim_epoch_day,day_number,reward,claim_key,created_at)
      VALUES (?,?,?,?,?,?)`)
      .bind(userId, todayEpoch, day, amount, String(p.idempotency_key), t),
  ]).catch(() => { throw gwError("weekly_not_configured", 503); });
  if (!results[0]?.meta?.changes) {
    return { duplicate: true, amount, balance: Number(user.coins) };
  }
  await db.batch([
    db.prepare("UPDATE users SET coins=coins+?, updated_at=? WHERE id=?")
      .bind(amount, t, userId),
    db.prepare(`INSERT INTO weekly_signin_state
      (user_id,streak_day,last_claim_epoch_day,updated_at) VALUES (?,?,?,?)
      ON CONFLICT(user_id) DO UPDATE SET streak_day=excluded.streak_day,
        last_claim_epoch_day=excluded.last_claim_epoch_day, updated_at=excluded.updated_at`)
      .bind(userId, day, todayEpoch, t),
  ]);
  return { amount, balance: Number(user.coins) + amount };
};
HANDLERS.owner_audit_write = async (db, p) => {
  await db.prepare(
    "INSERT INTO owner_audit (actor_id,action,target,detail,created_at) VALUES (?,?,?,?,?)")
    .bind(String(p.actor || ""), String(p.action || ""), String(p.target || ""),
      JSON.stringify(p.detail || {}).slice(0, 2000), Number(p.at) || nowMs()).run()
    .catch(() => { throw gwError("owner_audit_not_configured", 503); });
  return { written: true };
};
HANDLERS.owner_search_users = async (db, p) => {
  const q = `%${String(p.query || "").slice(0, 100)}%`;
  const limit = optLimit(p.limit, 50, 200);
  // current_room: latest room_members room (Room Speaker presence,
  // 2026-12-13) so the GCloud listen-token can resolve where the
  // user currently is; null when the user is in no room.
  const page = await db.prepare(
    `SELECT id, public_id, display_name, avatar_key, coins, diamonds, vip_level, role,
            (SELECT m.room_id FROM room_members m
              WHERE m.user_id = users.id
              ORDER BY m.updated_at DESC LIMIT 1) AS current_room
     FROM users WHERE id LIKE ? OR public_id LIKE ? OR display_name LIKE ? LIMIT ?`)
    .bind(q, q, q, limit).all();
  return { users: page.results || [] };
};
HANDLERS.owner_search_rooms = async (db, p) => {
  const q = `%${String(p.query || "").slice(0, 100)}%`;
  const limit = optLimit(p.limit, 50, 200);
  const page = await db.prepare(
    "SELECT id, owner_user_id, name, seat_count FROM rooms WHERE id LIKE ? OR name LIKE ? LIMIT ?")
    .bind(q, q, limit).all();
  return { rooms: page.results || [] };
};
HANDLERS.owner_settings_get = async (db) => {
  const page = await db.prepare("SELECT key, value_json FROM owner_settings LIMIT 200")
    .all().catch(() => ({ results: [] }));
  const settings = {};
  for (const row of page.results || []) {
    try { settings[row.key] = JSON.parse(row.value_json); }
    catch (_) { settings[row.key] = row.value_json; }
  }
  return { settings };
};

// ---- Family role ops: family_members(user_id,family_id,role) is the
// schema family_my/family_get already assume; rank + level-cap rules
// are contract-defined (socialCommerceOwner FAMILY_ROLE_CAPS/RANK),
// re-checked here atomically because GCloud checks are fast-path only.
const FAMILY_ROLE_RANK = { owner: 4, manager: 3, admin: 2, member: 1 };
const FAMILY_ROLE_CAPS = [
  [1, 0, 1], [2, 1, 3], [5, 2, 5], [10, 3, 10], [15, 3, 12],
  [20, 4, 14], [30, 5, 18], [40, 5, 21], [50, 10, 30],
];
function familyRoleCap(level, role) {
  const lv = Math.max(1, Math.min(50, Math.floor(Number(level || 1)) || 1));
  let caps = FAMILY_ROLE_CAPS[0];
  for (const anchor of FAMILY_ROLE_CAPS) if (lv >= anchor[0]) caps = anchor;
  return role === "manager" ? caps[1] : caps[2];
}
async function familyMemberRow(db, familyId, userId) {
  return db.prepare(
    "SELECT user_id, family_id, role FROM family_members WHERE family_id=? AND user_id=?")
    .bind(familyId, userId).first().catch(() => null);
}
HANDLERS.family_set_role = async (db, p) => {
  const actor = reqId(p.actor_user_id, "invalid_user");
  const familyId = reqId(p.family_id, "invalid_family");
  const target = reqId(p.target_user_id, "invalid_user");
  const newRole = String(p.role || "").toLowerCase();
  if (!["manager", "admin", "member"].includes(newRole)) {
    throw gwError("invalid_role", 400); // ownership transfer is not a role set
  }
  const [actorRow, targetRow] = await Promise.all([
    familyMemberRow(db, familyId, actor), familyMemberRow(db, familyId, target)]);
  if (!actorRow) throw gwError("not_family_member", 403);
  if (!targetRow) throw gwError("target_not_in_family", 404);
  if (targetRow.role === "owner") throw gwError("cannot_change_owner_role", 403);
  if (FAMILY_ROLE_RANK[actorRow.role] <= FAMILY_ROLE_RANK[targetRow.role]
      && actor !== target) throw gwError("insufficient_family_role", 403);
  if (newRole === "manager" && actorRow.role !== "owner") {
    throw gwError("only_owner_sets_manager", 403);
  }
  if (targetRow.role === newRole) return { role: newRole, duplicate: true };
  // Cap enforced inside the UPDATE itself so concurrent promotions
  // cannot both pass a stale count. Unknown/absent level column
  // falls back to level 1 caps (strictest, safe direction).
  let cap = Number.MAX_SAFE_INTEGER;
  if (newRole === "manager" || newRole === "admin") {
    const fam = await db.prepare("SELECT level FROM families WHERE id=?")
      .bind(familyId).first().catch(() => null);
    cap = familyRoleCap(fam?.level, newRole);
  }
  const res = await db.prepare(
    `UPDATE family_members SET role=?
     WHERE family_id=? AND user_id=? AND role=?
       AND (SELECT COUNT(*) FROM family_members WHERE family_id=? AND role=?) < ?`)
    .bind(newRole, familyId, target, targetRow.role, familyId, newRole, cap).run();
  if (!res?.meta?.changes) throw gwError("family_role_cap_reached", 409);
  return { role: newRole };
};
HANDLERS.family_member_remove = async (db, p) => {
  const actor = reqId(p.actor_user_id, "invalid_user");
  const familyId = reqId(p.family_id, "invalid_family");
  const target = reqId(p.target_user_id, "invalid_user");
  const [actorRow, targetRow] = await Promise.all([
    familyMemberRow(db, familyId, actor), familyMemberRow(db, familyId, target)]);
  if (!actorRow || !targetRow) throw gwError("not_family_member", 403);
  if (targetRow.role === "owner") throw gwError("cannot_remove_owner", 403);
  if (FAMILY_ROLE_RANK[actorRow.role] <= FAMILY_ROLE_RANK[targetRow.role]) {
    throw gwError("insufficient_family_role", 403);
  }
  const res = await db.prepare(
    "DELETE FROM family_members WHERE family_id=? AND user_id=? AND role=?")
    .bind(familyId, target, targetRow.role).run();
  if (!res?.meta?.changes) throw gwError("not_family_member", 403);
  return { removed_user_id: target };
};
HANDLERS.family_leave = async (db, p) => {
  const userId = reqId(p.user_id || p.actor_user_id, "invalid_user");
  let familyId = String(p.family_id || "").trim();
  let row;
  if (familyId) {
    row = await familyMemberRow(db, familyId, userId);
  } else {
    row = await db.prepare(
      "SELECT user_id, family_id, role FROM family_members WHERE user_id=? LIMIT 1")
      .bind(userId).first().catch(() => null);
    familyId = row?.family_id || "";
  }
  if (!row) throw gwError("not_family_member", 403);
  // Owner leaving would orphan the family; ownership transfer /
  // dissolve semantics are not contract-defined, so fail safe.
  if (row.role === "owner") throw gwError("owner_cannot_leave", 409);
  const res = await db.prepare(
    "DELETE FROM family_members WHERE family_id=? AND user_id=? AND role=?")
    .bind(familyId, userId, row.role).run();
  if (!res?.meta?.changes) throw gwError("not_family_member", 403);
  return { left: true, family_id: familyId };
};

// VIP preferences: keys + enabling level gates are contract-defined
// (socialCommerceOwner VIP_PREF_LEVEL); level comes from the assumed
// users.vip_level. Stored gateway-side so vip_status can read the
// same row once its exp/items schema is known. Partial updates merge.
const VIP_PREF_LEVEL = Object.freeze({
  hide_last_online: 2, hide_country: 8, disable_say_hi: 8,
  hide_charm: 10, hide_visitors: 11, anonymous_ranking: 11,
  invisible_entry: 14, privacy_protection: 15, anonymous_everywhere: 18,
});
HANDLERS.vip_preferences = async (db, p) => {
  const userId = reqId(p.user_id, "invalid_user");
  const prefs = p.preferences;
  if (!prefs || typeof prefs !== "object" || Array.isArray(prefs)) {
    throw gwError("invalid_preferences", 400);
  }
  const user = await assertActive(db, userId);
  const clean = {};
  for (const [k, v] of Object.entries(prefs)) {
    const needed = VIP_PREF_LEVEL[k];
    if (needed === undefined) throw gwError("unknown_preference", 400);
    if (v && Number(user.vip_level || 0) < needed) {
      throw gwError("preference_level_required", 403);
    }
    clean[k] = !!v;
  }
  const existing = await db.prepare(
    "SELECT preferences_json FROM service_vip_preferences WHERE user_id=?")
    .bind(userId).first();
  let merged = {};
  try { merged = JSON.parse(existing?.preferences_json || "{}"); } catch (_) {}
  merged = { ...merged, ...clean };
  await db.prepare(
    `INSERT INTO service_vip_preferences (user_id,preferences_json,updated_at)
     VALUES (?,?,?)
     ON CONFLICT(user_id) DO UPDATE SET preferences_json=excluded.preferences_json,
       updated_at=excluded.updated_at`)
    .bind(userId, JSON.stringify(merged), nowMs()).run();
  return { preferences: merged };
};

// Symmetric with owner_settings_get's assumed owner_settings
// (key,value_json) table. If the real table needs more columns the
// insert fails and this stays an honest 503, writing nothing.
HANDLERS.owner_settings_set = async (db, p) => {
  const settings = p.settings;
  if (!settings || typeof settings !== "object" || Array.isArray(settings)) {
    throw gwError("invalid_settings", 400);
  }
  const entries = Object.entries(settings);
  if (entries.length > 100) throw gwError("invalid_settings", 400);
  const stmts = entries.map(([k, v]) => {
    const key = reqId(k, "invalid_settings");
    const valueJson = JSON.stringify(v === undefined ? null : v);
    if (valueJson.length > 10000) throw gwError("invalid_settings", 400);
    return db.prepare(
      `INSERT INTO owner_settings (key,value_json) VALUES (?,?)
       ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json`)
      .bind(key, valueJson);
  });
  if (stmts.length) {
    await db.batch(stmts).catch(() => {
      throw gwError("owner_settings_not_configured", 503);
    });
  }
  return { settings: Object.fromEntries(entries) };
};


// One Time Offer (amounts final per app; re-checked here, never trusted
// from the caller): game tokens + cow-face dice skin + coins, one time
// per user. Credits land in the SAME tables the rest of this gateway
// uses (service_game_tokens / users.coins / wallet_ledger) in ONE D1
// batch, guarded by the pending purchase row this batch inserted, so a
// duplicate/retry credits nothing twice.
const OFFER = Object.freeze({ game_tokens: 3000000, coins: 3000000,
  dice_skin_id: "cow_face_dice", price_usd_cents: 20 });
const DICE_SKIN_KIND = "ludo_dice_skin";
async function offerDiceSkins(db, userId, now) {
  const rows = await db.prepare(
    `SELECT item_id FROM gateway_user_inventory
      WHERE user_id=? AND item_kind=? AND (expires_at IS NULL OR expires_at>?)
      ORDER BY acquired_at ASC`).bind(userId, DICE_SKIN_KIND, now).all();
  return (rows.results || []).map((r) => String(r.item_id));
}
async function offerBalances(db, userId) {
  const user = await db.prepare("SELECT coins FROM users WHERE id=? LIMIT 1")
    .bind(userId).first();
  const tokens = await db.prepare(
    "SELECT game_tokens FROM service_game_tokens WHERE user_id=? LIMIT 1")
    .bind(userId).first();
  return { coins: Math.max(0, Number(user ? user.coins : 0)),
    game_tokens: Math.max(0, Number(tokens ? tokens.game_tokens : 0)) };
}
async function offerResult(db, row, duplicate, now) {
  const balances = await offerBalances(db, row.user_id);
  return { duplicate: Boolean(duplicate), purchased: true,
    order_id: String(row.order_id),
    game_tokens_credited: Number(row.game_tokens),
    coins_credited: Number(row.coins),
    dice_skin_id: String(row.dice_skin_id),
    coins: balances.coins, game_tokens: balances.game_tokens,
    dice_skins: await offerDiceSkins(db, row.user_id, now) };
}
HANDLERS.ludo_offer_purchase = async (db, p) => {
  const now = nowMs();
  const userId = reqId(p.user_id, "invalid_user");
  await assertActive(db, userId); // banned/suspended/unknown: no credit
  const key = reqId(p.idempotency_key, "idempotency_key_required");
  const orderId = reqId(p.order_id, "invalid_order");
  if (Number(p.game_tokens) !== OFFER.game_tokens
      || Number(p.coins) !== OFFER.coins
      || String(p.dice_skin_id || "") !== OFFER.dice_skin_id
      || Number(p.price_usd_cents) !== OFFER.price_usd_cents) {
    throw gwError("invalid_offer_amount", 400);
  }
  const existing = await db.prepare(
    "SELECT * FROM gateway_offer_purchases WHERE app_id=? AND user_id=? LIMIT 1")
    .bind(APP_ID, userId).first();
  if (existing && existing.status === "granted") {
    const result = await offerResult(db, existing, true, now);
    if (String(existing.order_id) !== orderId
        && String(existing.idempotency_key) !== key) {
      result.already_purchased = true;
    }
    return result;
  }
  const guard = `EXISTS (SELECT 1 FROM gateway_offer_purchases
    WHERE app_id=? AND user_id=? AND order_id=? AND status='pending')`;
  const g = [APP_ID, userId, orderId];
  await db.batch([
    db.prepare(`INSERT OR IGNORE INTO gateway_offer_purchases
        (app_id,user_id,order_id,idempotency_key,purchase_token_hash,
         product_id,game_tokens,coins,dice_skin_id,price_usd_cents,
         status,created_at)
      SELECT ?,?,?,?,?,?,?,?,?,?,'pending',?
       WHERE EXISTS (SELECT 1 FROM users WHERE id=?)`)
      .bind(APP_ID, userId, orderId, key,
        String(p.purchase_token_hash || ""), String(p.product_id || ""),
        OFFER.game_tokens, OFFER.coins, OFFER.dice_skin_id,
        OFFER.price_usd_cents, now, userId),
    db.prepare(`UPDATE users SET coins=coins+?, updated_at=?
       WHERE id=? AND ${guard}`).bind(OFFER.coins, now, userId, ...g),
    db.prepare(`INSERT INTO wallet_ledger
        (id,user_id,kind,amount,balance_after,reference_id,created_at)
      SELECT ?,u.id,'ludo_one_time_offer',?,u.coins,?,?
        FROM users u WHERE u.id=? AND ${guard}`)
      .bind(String(p.ledger_id || ("offer-" + orderId)), OFFER.coins,
        "gw:ludo_offer_purchase:" + orderId, now, userId, ...g),
    db.prepare(`INSERT INTO service_game_tokens
        (user_id,game_tokens,games_played,updated_at)
      SELECT ?,?,0,? WHERE ${guard}
      ON CONFLICT(user_id) DO UPDATE SET
        game_tokens=game_tokens+excluded.game_tokens,
        updated_at=excluded.updated_at`)
      .bind(userId, OFFER.game_tokens, now, ...g),
    db.prepare(`INSERT OR IGNORE INTO gateway_user_inventory
        (user_id,item_kind,item_id,acquired_at,expires_at)
      SELECT ?,?,?,?,NULL WHERE ${guard}`)
      .bind(userId, DICE_SKIN_KIND, OFFER.dice_skin_id, now, ...g),
    db.prepare(`UPDATE gateway_offer_purchases SET status='granted'
       WHERE app_id=? AND user_id=? AND order_id=? AND status='pending'`)
      .bind(APP_ID, userId, orderId),
  ]);
  const row = await db.prepare(
    "SELECT * FROM gateway_offer_purchases WHERE app_id=? AND user_id=? LIMIT 1")
    .bind(APP_ID, userId).first();
  if (!row) throw gwError("user_not_found", 404);
  if (String(row.order_id) === orderId
      || String(row.idempotency_key) === key) {
    return offerResult(db, row, Boolean(existing), now);
  }
  const other = await offerResult(db, row, true, now);
  other.already_purchased = true;
  return other;
};
HANDLERS.ludo_offer_status = async (db, p) => {
  const now = nowMs();
  const userId = reqId(p.user_id, "invalid_user");
  const user = await db.prepare("SELECT id FROM users WHERE id=? LIMIT 1")
    .bind(userId).first();
  if (!user) throw gwError("user_not_found", 404);
  const row = await db.prepare(
    "SELECT * FROM gateway_offer_purchases WHERE app_id=? AND user_id=? LIMIT 1")
    .bind(APP_ID, userId).first();
  const skins = await offerDiceSkins(db, userId, now);
  const balances = await offerBalances(db, userId);
  return { purchased: Boolean(row && row.status === "granted"),
    order_id: row ? String(row.order_id) : null, dice_skins: skins,
    selected_dice_skin: skins.includes(OFFER.dice_skin_id)
      ? OFFER.dice_skin_id : (skins[0] || null),
    coins: balances.coins, game_tokens: balances.game_tokens };
};

// Tinni-only ops (agency/BD/host hierarchy + Tinni settlements):
// GCloud logic rejects these for vybed before transport; this
// gateway rejects them too so Tinni money/state can never be
// settled against VybeD D1 even if misrouted.
for (const op of [
  "hierarchy_portal", "hierarchy_apply", "hierarchy_application_respond",
  "hierarchy_invite", "hierarchy_invite_respond", "hierarchy_host_remove",
  "hierarchy_leave", "hierarchy_settlement_recipients",
]) {
  HANDLERS[op] = async () => { throw gwError("hierarchy_tinni_only", 400); };
}
for (const op of [
  "settle_host_diamonds", "settle_diamond_holds",
  "settle_room_owner_shares", "settle_rocket_launches",
]) {
  HANDLERS[op] = async () => { throw gwError("settlement_tinni_only", 400); };
}

// global_banners: the cross-room top-banner feed (rocket / big gift /
// lucky / game win). The feed itself lives in index.js
// (globalBannerFeed, shared with GET /api/banners/global) and is
// injected by the caller — importing it here would be circular
// (index.js imports this gateway) and copying it would duplicate
// the thresholds/text. Without injection it fails closed.
HANDLERS.global_banners = async (db, p, deps) => {
  if (!deps || typeof deps.globalBannerFeed !== "function") {
    throw gwError("op_not_configured", 503);
  }
  const feed = await deps.globalBannerFeed(db);
  return { items: Array.isArray(feed?.items) ? feed.items : [] };
};

// data_batch: ONE transport call carrying many NON-money ops
// (sync_upsert flushes, reads). Results align 1:1 with requests;
// a failing item returns its own {ok:false,error} and does not
// roll back siblings, which is exactly why money ops are refused
// here — money write-through ack semantics stay single-call.
HANDLERS.data_batch = async (db, p, deps) => {
  const requests = Array.isArray(p.requests) ? p.requests : null;
  if (!requests || requests.length > 100) throw gwError("invalid_batch", 400);
  const results = [];
  for (const r of requests) {
    const op = String((r && r.op) || "");
    try {
      if (op === "data_batch") throw gwError("nested_batch_not_allowed", 400);
      if (FAIL_CLOSED_OPS.includes(op)) {
        const treasury = op.startsWith("treasury") || op === "get_treasury";
        throw gwError(treasury ? "treasury_balance_pending" : "op_not_configured", 503);
      }
      const handler = HANDLERS[op];
      if (!handler) throw gwError("invalid_gateway_op", 400);
      if (MONEY_OPS.has(op) || op === "set_position") throw gwError("money_op_not_batched", 400);
      const params = { ...((r && r.params) || {}) };
      if (params.app_id !== undefined
          && String(params.app_id).trim().toLowerCase() !== APP_ID) {
        throw gwError("app_mismatch", 403);
      }
      const idemKey = String((r && r.idempotency_key)
        || params.idempotency_key || "").trim();
      if (IDEM_WRITE_OPS.has(op) && !idemKey) {
        throw gwError("idempotency_key_required", 400);
      }
      if (idemKey) params.idempotency_key = idemKey;
      const out = idemKey && IDEM_WRITE_OPS.has(op)
        ? await idempotent(db, op, idemKey, () => handler(db, params, deps))
        : await handler(db, params, deps);
      results.push({ ok: true, ...out });
    } catch (e) {
      results.push({ ok: false, error: e.code || "gateway_error",
        status: e.status || 500 });
    }
  }
  return { results };
};

const EXPLICIT_503 = new Set([
]);

export async function handleServiceGateway(request, env, deps = {}) {
  const url = new URL(request.url);
  if (url.pathname !== "/api/internal/wallet-gateway"
      && url.pathname !== "/api/internal/data-gateway") {
    return null; // not ours; caller continues routing
  }
  if (request.method !== "POST") {
    return json({ ok: false, error: "method_not_allowed" }, 405);
  }
  const expectedKey = env.SERVICE_GATEWAY_KEY || env.WALLET_GATEWAY_SERVICE_KEY || "";
  if (!expectedKey) {
    return json({ ok: false, error: "service_gateway_not_configured" }, 503);
  }
  const givenKey = request.headers.get("x-service-key") || "";
  if (!(await keyMatches(givenKey, expectedKey))) {
    return json({ ok: false, error: "unauthorized" }, 401);
  }
  const headerApp = String(request.headers.get("x-app-id") || "").trim().toLowerCase();
  if (headerApp !== APP_ID) {
    return json({ ok: false, error: "app_mismatch" }, 403);
  }
  let body;
  try { body = await request.json(); }
  catch (_) { return json({ ok: false, error: "invalid_json" }, 400); }
  const bodyApp = body.app_id || body.app;
  if (bodyApp !== undefined && String(bodyApp).trim().toLowerCase() !== headerApp) {
    return json({ ok: false, error: "app_mismatch" }, 403);
  }
  const op = String(body.op || "");
  if (FAIL_CLOSED_OPS.includes(op) || EXPLICIT_503.has(op)) {
    const treasury = op.startsWith("treasury") || op === "get_treasury";
    return json({ ok: false,
      error: treasury ? "treasury_balance_pending" : "op_not_configured" }, 503);
  }
  const handler = HANDLERS[op];
  if (!handler) return json({ ok: false, error: "invalid_gateway_op" }, 400);
  if (!env.DB) return json({ ok: false, error: "database_not_bound" }, 503);
  const idemKey = String(body.idempotency_key || "").trim();
  if (IDEM_WRITE_OPS.has(op) && !idemKey) {
    return json({ ok: false, error: "idempotency_key_required" }, 400);
  }
  try {
    await ensureSchema(env.DB);
    const fullDeps = { ...deps, sessionSecret: env.SESSION_SECRET ?? "" };
    // diamond_convert / role_coins_transfer carry their own atomic
    // idempotency (legs + record in one batch / the transfer claim
    // table); the generic pending-claim wrapper would only add a
    // crash window on top, so they run direct.
    const selfIdempotent = op === "diamond_convert"
      || op === "role_coins_transfer";
    const result = idemKey && IDEM_WRITE_OPS.has(op) && !selfIdempotent
      ? await idempotent(env.DB, op, idemKey,
        () => handler(env.DB, body, fullDeps))
      : await handler(env.DB, body, fullDeps);
    return json({ ok: true, ...result });
  } catch (e) {
    return json({ ok: false, error: e.code || "gateway_error",
      ...(e.required_coins ? { required_coins: e.required_coins } : {}) },
      e.status || 500);
  }
}
