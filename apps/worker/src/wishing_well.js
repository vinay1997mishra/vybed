// Coin Wishing Well (treasure chest) — daily tasks with milestone rewards.
// Modelled on aladdin_lamp.js. Differences from the lamp:
// - The day boundary is IST midnight (UTC+5:30 00:00), not UTC.
// - TWO progress scopes: PERSONAL tasks are keyed by (user_id, day_key) —
//   the viewer's own daily activity; ROOMOWNER tasks are keyed by
//   (room_id, day_key) — the room's daily activity, only the host claims.
// - Each task has MILESTONES (up to 3 tiers), each independently claimable.
// - Balance: 5% of a room gift's coin value accrues to the room owner's
//   unclaimed balance (0.5% for a rebate-category gift); the host claims
//   it via claim-balance, which pays out and resets to 0.

export const WELL_BONUS_PERCENT = 5;
export const WELL_REBATE_BONUS_PERCENT = 0.5;

const IST_OFFSET_MS = 19800000; // UTC+5:30
const DAY_MS = 86400000;

// IST day key: floor((ts + 5:30) / 86400000). Two timestamps on opposite
// sides of an IST midnight always land in different day keys.
export const wellDayKey = (ts = Date.now()) => Math.floor((Number(ts) + IST_OFFSET_MS) / DAY_MS);
// Start of the IST day containing ts, as a UTC-epoch ms timestamp.
export const wellDayStart = (ts = Date.now()) => wellDayKey(ts) * DAY_MS - IST_OFFSET_MS;
// Next IST midnight after ts, as a UTC-epoch ms timestamp.
export const wellResetAt = (ts = Date.now()) => (wellDayKey(ts) + 1) * DAY_MS - IST_OFFSET_MS;

const MINUTE = 60; // time tasks store raw progress in seconds; targets are minutes.

// Rewards are the scaled values ($1 = 8,000,000 coins here).
export const WELL_TASKS = Object.freeze([
  // PERSONAL (kind 'personal'): the viewer's own daily activity.
  { id: "personal_game_consumption", kind: "personal", title: "Game consumption", icon: "game", action: "game", milestones: [{ target: 216000, reward_coins: 4320 }, { target: 432000, reward_coins: 10800 }, { target: 10800000, reward_coins: 14400 }] },
  { id: "personal_recharge", kind: "personal", title: "Recharge coins", icon: "star", action: "recharge", milestones: [{ target: 2160000, reward_coins: 43200 }, { target: 7200000, reward_coins: 86400 }, { target: 14400000, reward_coins: 144000 }] },
  { id: "personal_active_room", kind: "personal", title: "Active in the room", icon: "home", action: "room", unit: "minutes", milestones: [{ target: 10, reward_coins: 28800 }, { target: 30, reward_coins: 72000 }] },
  { id: "personal_active_new_room", kind: "personal", title: "Active in the new room", icon: "home", action: "room", unit: "minutes", milestones: [{ target: 5, reward_coins: 28800 }, { target: 15, reward_coins: 72000 }] },
  { id: "personal_mic_room", kind: "personal", title: "Use mic in the room", icon: "mic", action: "mic", unit: "minutes", milestones: [{ target: 5, reward_coins: 28800 }, { target: 15, reward_coins: 72000 }] },
  { id: "personal_mic_new_room", kind: "personal", title: "Use mic in the new room", icon: "mic", action: "mic", unit: "minutes", milestones: [{ target: 3, reward_coins: 28800 }, { target: 6, reward_coins: 72000 }] },
  { id: "personal_gifts_users", kind: "personal", title: "Gifts to users", icon: "gift", action: "gift", milestones: [{ target: 2, reward_coins: 36000 }, { target: 5, reward_coins: 57600 }, { target: 10, reward_coins: 108000 }] },
  { id: "personal_gifts_new_users", kind: "personal", title: "Gifts to the new users", icon: "gift", action: "gift", milestones: [{ target: 1, reward_coins: 36000 }, { target: 5, reward_coins: 72000 }, { target: 10, reward_coins: 108000 }] },
  { id: "personal_gift_coins", kind: "personal", title: "Number of gift coins", icon: "gift", action: "gift", milestones: [{ target: 432000, reward_coins: 8640 }, { target: 1440000, reward_coins: 18720 }, { target: 2880000, reward_coins: 28800 }] },
  // ROOMOWNER (kind 'roomowner'): the room's daily activity, host claims.
  { id: "owner_active_room", kind: "roomowner", title: "The roomowner is active in the room", icon: "home", action: "room", unit: "minutes", milestones: [{ target: 10, reward_coins: 46800 }, { target: 30, reward_coins: 72000 }] },
  { id: "owner_on_mic", kind: "roomowner", title: "The roomowner on the mic", icon: "mic", action: "mic", unit: "minutes", milestones: [{ target: 5, reward_coins: 46800 }, { target: 10, reward_coins: 93600 }, { target: 20, reward_coins: 144000 }] },
  { id: "owner_convene", kind: "roomowner", title: "Initiate one convene", icon: "megaphone", action: "convene", milestones: [{ target: 1, reward_coins: 43200 }] },
  { id: "owner_activity", kind: "roomowner", title: "Post 1 room activity", icon: "flag", action: "activity", milestones: [{ target: 1, reward_coins: 43200 }] },
  { id: "owner_share", kind: "roomowner", title: "Share room once", icon: "share", action: "share", milestones: [{ target: 1, reward_coins: 43200 }] },
  { id: "owner_new_users_mic_5m", kind: "roomowner", title: "Number of new users on the mic for 5 min", icon: "mic", action: "mic", milestones: [{ target: 2, reward_coins: 46800 }, { target: 4, reward_coins: 93600 }] },
  { id: "owner_gift_givers", kind: "roomowner", title: "Number of gift giving users in the room", icon: "gift", action: "gift", milestones: [{ target: 2, reward_coins: 46800 }, { target: 6, reward_coins: 93600 }] },
  { id: "owner_new_users_gifts", kind: "roomowner", title: "Number of new users sending gifts", icon: "gift", action: "gift", milestones: [{ target: 1, reward_coins: 46800 }, { target: 3, reward_coins: 93600 }] },
  { id: "owner_coins_accumulated", kind: "roomowner", title: "Number of coins accumulated in the room", icon: "gift", action: "gift", milestones: [{ target: 3600000, reward_coins: 28800 }, { target: 10800000, reward_coins: 54000 }, { target: 23400000, reward_coins: 108000 }] },
  { id: "owner_new_user_gift_coins", kind: "roomowner", title: "Number of coins that new users send gifts in the room", icon: "gift", action: "gift", milestones: [{ target: 1080000, reward_coins: 25200 }, { target: 3600000, reward_coins: 46800 }, { target: 7200000, reward_coins: 72000 }] },
  { id: "owner_gift_users", kind: "roomowner", title: "The roomowner gives a gift to the users", icon: "gift", action: "gift", milestones: [{ target: 2, reward_coins: 46800 }, { target: 6, reward_coins: 93600 }] },
  { id: "owner_gift_new_users", kind: "roomowner", title: "The roomowner gives a gift to the new users", icon: "gift", action: "gift", milestones: [{ target: 2, reward_coins: 46800 }, { target: 6, reward_coins: 93600 }] },
  { id: "owner_invited_new_user", kind: "roomowner", title: "The roomowner successfully invited 1 new user", icon: "people", action: "invite", milestones: [{ target: 1, reward_coins: 46800 }, { target: 3, reward_coins: 93600 }] },
  { id: "owner_simultaneous_online", kind: "roomowner", title: "Number of simultaneous online users in the room", icon: "home", action: "room", milestones: [{ target: 5, reward_coins: 46800 }, { target: 10, reward_coins: 93600 }] },
  { id: "owner_new_users_online", kind: "roomowner", title: "Number of new users online simultaneous in the room", icon: "home", action: "room", milestones: [{ target: 3, reward_coins: 46800 }, { target: 6, reward_coins: 93600 }] },
  { id: "owner_users_online_15m", kind: "roomowner", title: "Number of users online for 15 min", icon: "home", action: "room", milestones: [{ target: 5, reward_coins: 46800 }, { target: 10, reward_coins: 93600 }] },
  { id: "owner_new_users_online_5m", kind: "roomowner", title: "Number of new users online for 5 min", icon: "home", action: "room", milestones: [{ target: 1, reward_coins: 46800 }, { target: 3, reward_coins: 93600 }] },
  { id: "owner_simultaneous_mic", kind: "roomowner", title: "Number of simultaneous mic users in the room", icon: "mic", action: "mic", milestones: [{ target: 2, reward_coins: 46800 }, { target: 6, reward_coins: 93600 }] },
]);

const TASKS = new Map(WELL_TASKS.map((task) => [task.id, task]));
const finalTargetRaw = (task) => {
  const last = task.milestones[task.milestones.length - 1];
  return task.unit === "minutes" ? last.target * MINUTE : last.target;
};
// Progress as the client sees it: minutes for time tasks, raw otherwise.
const displayProgress = (task, raw) =>
  task.unit === "minutes" ? Math.floor(Math.max(0, Number(raw ?? 0)) / MINUTE) : Math.max(0, Number(raw ?? 0));

export async function ensureWellSchema(db) {
  // Per-database check (not just the module flag): the worker is long-lived
  // with one D1 binding, but tests reuse this module across fresh in-memory
  // databases, where the flag would wrongly skip table creation.
  const existing = await db.prepare(
    "SELECT 1 AS yes FROM sqlite_master WHERE type='table' AND name='well_task_progress' LIMIT 1"
  ).first();
  if (existing) return;
  await db.batch([
    db.prepare("CREATE TABLE IF NOT EXISTS well_task_progress (scope TEXT NOT NULL, scope_id TEXT NOT NULL, day_key INTEGER NOT NULL, task_id TEXT NOT NULL, progress INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL, PRIMARY KEY (scope, scope_id, day_key, task_id))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_milestone_claims (scope TEXT NOT NULL, scope_id TEXT NOT NULL, day_key INTEGER NOT NULL, task_id TEXT NOT NULL, milestone_index INTEGER NOT NULL, claimed_at INTEGER NOT NULL, PRIMARY KEY (scope, scope_id, day_key, task_id, milestone_index))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_daily_uniques (room_id TEXT NOT NULL, day_key INTEGER NOT NULL, uniq_scope TEXT NOT NULL, user_id TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (room_id, day_key, uniq_scope, user_id))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_personal_uniques (user_id TEXT NOT NULL, day_key INTEGER NOT NULL, uniq_scope TEXT NOT NULL, other_user_id TEXT NOT NULL, created_at INTEGER NOT NULL, PRIMARY KEY (user_id, day_key, uniq_scope, other_user_id))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_room_user_first_seen (room_id TEXT NOT NULL, user_id TEXT NOT NULL, first_seen_at INTEGER NOT NULL, PRIMARY KEY (room_id, user_id))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_room_user_days (room_id TEXT NOT NULL, user_id TEXT NOT NULL, day_key INTEGER NOT NULL, first_entered_at INTEGER NOT NULL, PRIMARY KEY (room_id, user_id, day_key))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_room_user_seconds (room_id TEXT NOT NULL, user_id TEXT NOT NULL, day_key INTEGER NOT NULL, active_seconds INTEGER NOT NULL DEFAULT 0, mic_seconds INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL, PRIMARY KEY (room_id, user_id, day_key))"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_room_balance (room_id TEXT PRIMARY KEY, balance INTEGER NOT NULL DEFAULT 0, updated_at INTEGER NOT NULL)"),
    db.prepare("CREATE TABLE IF NOT EXISTS well_room_clock (room_id TEXT NOT NULL, day_key INTEGER NOT NULL, last_sample_at INTEGER NOT NULL, PRIMARY KEY (room_id, day_key))"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_well_progress_scope_day ON well_task_progress(scope, scope_id, day_key)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_well_user_seconds_room_day ON well_room_user_seconds(room_id, day_key)"),
  ]);
}

async function ownerOf(db, roomId) {
  const row = await db.prepare("SELECT owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
  return row?.owner_user_id ? String(row.owner_user_id) : "";
}

// Statement builders so the hot sampling path can batch many upserts
// into a few D1 round trips instead of one per member per task
// (a room of 20 members was ~100 sequential round trips per status
// read / claim — that was the tasks-loading and claim-button delay).
function incrementStatement(db, scope, scopeId, taskId, amount, ts = Date.now()) {
  const task = TASKS.get(taskId);
  const delta = Math.max(0, Math.floor(Number(amount) || 0));
  if (!task || !delta) return null;
  const cap = finalTargetRaw(task);
  const day = wellDayKey(ts);
  return db.prepare(
    "INSERT INTO well_task_progress (scope,scope_id,day_key,task_id,progress,updated_at) VALUES (?,?,?,?,?,?) " +
    "ON CONFLICT(scope,scope_id,day_key,task_id) DO UPDATE SET progress=MIN(?,well_task_progress.progress+excluded.progress),updated_at=excluded.updated_at"
  ).bind(scope, scopeId, day, taskId, Math.min(cap, delta), ts, cap);
}

async function increment(db, scope, scopeId, taskId, amount, ts = Date.now()) {
  const stmt = incrementStatement(db, scope, scopeId, taskId, amount, ts);
  if (stmt) await stmt.run();
}

// Run statements in small D1 batches (one round trip per chunk) so a
// full room stays far under the per-batch statement limit.
async function runBatched(db, statements) {
  for (let i = 0; i < statements.length; i += 50) {
    const chunk = statements.slice(i, i + 50);
    if (chunk.length) await db.batch(chunk);
  }
}

// Peak semantics (simultaneous-online / simultaneous-mic): progress is the
// highest value seen today, never a sum.
function setMaxStatement(db, scope, scopeId, taskId, value, ts = Date.now()) {
  const task = TASKS.get(taskId);
  const next = Math.max(0, Math.floor(Number(value) || 0));
  if (!task || !next) return null;
  const cap = finalTargetRaw(task);
  const day = wellDayKey(ts);
  return db.prepare(
    "INSERT INTO well_task_progress (scope,scope_id,day_key,task_id,progress,updated_at) VALUES (?,?,?,?,?,?) " +
    "ON CONFLICT(scope,scope_id,day_key,task_id) DO UPDATE SET progress=MIN(?,MAX(well_task_progress.progress,excluded.progress)),updated_at=excluded.updated_at"
  ).bind(scope, scopeId, day, taskId, Math.min(cap, next), ts, cap);
}

async function setMax(db, scope, scopeId, taskId, value, ts = Date.now()) {
  const stmt = setMaxStatement(db, scope, scopeId, taskId, value, ts);
  if (stmt) await stmt.run();
}

async function uniqueRoom(db, roomId, uniqScope, taskIds, userId, ts = Date.now()) {
  const result = await db.prepare(
    "INSERT OR IGNORE INTO well_daily_uniques (room_id,day_key,uniq_scope,user_id,created_at) VALUES (?,?,?,?,?)"
  ).bind(roomId, wellDayKey(ts), uniqScope, userId, ts).run();
  if (Number(result?.meta?.changes ?? 0) <= 0) return false;
  for (const taskId of taskIds) await increment(db, "room", roomId, taskId, 1, ts);
  return true;
}

async function uniquePersonal(db, userId, uniqScope, taskIds, otherUserId, ts = Date.now()) {
  const result = await db.prepare(
    "INSERT OR IGNORE INTO well_personal_uniques (user_id,day_key,uniq_scope,other_user_id,created_at) VALUES (?,?,?,?,?)"
  ).bind(userId, wellDayKey(ts), uniqScope, otherUserId, ts).run();
  if (Number(result?.meta?.changes ?? 0) <= 0) return false;
  for (const taskId of taskIds) await increment(db, "personal", userId, taskId, 1, ts);
  return true;
}

async function markFirstSeen(db, roomId, userId, ts) {
  const result = await db.prepare(
    "INSERT OR IGNORE INTO well_room_user_first_seen (room_id,user_id,first_seen_at) VALUES (?,?,?)"
  ).bind(roomId, userId, ts).run();
  if (Number(result?.meta?.changes ?? 0) > 0) return true;
  return isNewToday(db, roomId, userId, ts);
}

// "New user" (same pattern as the lamp): first seen in this room during
// today's IST day.
async function isNewToday(db, roomId, userId, ts) {
  const row = await db.prepare(
    "SELECT first_seen_at FROM well_room_user_first_seen WHERE room_id=? AND user_id=?"
  ).bind(roomId, userId).first();
  const first = Number(row?.first_seen_at ?? 0);
  return first >= wellDayStart(ts) && first < wellResetAt(ts);
}

// --- Progress recording (called from the same hook sites as the lamp) ---

export async function recordWellRoomEntry(db, roomId, userId, ts = Date.now()) {
  await ensureWellSchema(db);
  const ownerId = await ownerOf(db, roomId);
  if (!ownerId || !userId) return;
  await markFirstSeen(db, roomId, userId, ts);
  await db.prepare(
    "INSERT OR IGNORE INTO well_room_user_days (room_id,user_id,day_key,first_entered_at) VALUES (?,?,?,?)"
  ).bind(roomId, userId, wellDayKey(ts), ts).run();
}

export async function recordWellGameConsumption(db, userId, amount, ts = Date.now()) {
  await ensureWellSchema(db);
  if (!userId) return;
  await increment(db, "personal", userId, "personal_game_consumption", amount, ts);
}

export async function recordWellRoomShare(db, roomId, userId, ts = Date.now()) {
  await ensureWellSchema(db);
  if (await ownerOf(db, roomId) !== userId) throw new Error("room_owner_required");
  await increment(db, "room", roomId, "owner_share", 1, ts);
}

export async function recordWellMicInviteAccepted(db, roomId, userId, ts = Date.now()) {
  await ensureWellSchema(db);
  if (!userId) return;
  if (await isNewToday(db, roomId, userId, ts)) {
    await uniqueRoom(db, roomId, "well_invited_new_user", ["owner_invited_new_user"], userId, ts);
  }
}

export async function recordWellGiftActivity(db, roomId, senderId, receiverId, coinAmount, giftCategory = "", ts = Date.now()) {
  await ensureWellSchema(db);
  const amount = Math.max(0, Math.floor(Number(coinAmount) || 0));
  if (!senderId || !amount) return;
  // Personal scope: the sender's own daily activity (room or DM gift).
  if (receiverId) {
    await uniquePersonal(db, senderId, "gift_receiver", ["personal_gifts_users"], receiverId, ts);
    if (roomId && await isNewToday(db, roomId, receiverId, ts)) {
      await uniquePersonal(db, senderId, "gift_new_receiver", ["personal_gifts_new_users"], receiverId, ts);
    }
  }
  await increment(db, "personal", senderId, "personal_gift_coins", amount, ts);
  if (!roomId) return;
  const ownerId = await ownerOf(db, roomId);
  if (!ownerId) return;
  // Balance: 5% of the gift's coin value to the room owner (0.5% for a
  // rebate-category gift). No rebate-category gift exists in the catalog
  // today, so this is 5% in practice; the branch is future-proofing.
  const percent = giftCategory === "rebate" ? WELL_REBATE_BONUS_PERCENT : WELL_BONUS_PERCENT;
  const share = Math.floor(amount * percent / 100);
  if (share > 0) {
    await db.prepare(
      "INSERT INTO well_room_balance (room_id,balance,updated_at) VALUES (?,?,?) " +
      "ON CONFLICT(room_id) DO UPDATE SET balance=well_room_balance.balance+excluded.balance,updated_at=excluded.updated_at"
    ).bind(roomId, share, ts).run();
  }
  // Room scope: the room's daily activity.
  await uniqueRoom(db, roomId, "room_gifter", ["owner_gift_givers"], senderId, ts);
  const senderIsNew = await isNewToday(db, roomId, senderId, ts);
  if (senderIsNew) {
    await uniqueRoom(db, roomId, "new_room_gifter", ["owner_new_users_gifts"], senderId, ts);
  }
  await increment(db, "room", roomId, "owner_coins_accumulated", amount, ts);
  if (senderIsNew) {
    await increment(db, "room", roomId, "owner_new_user_gift_coins", amount, ts);
  }
  if (senderId === ownerId && receiverId) {
    await uniqueRoom(db, roomId, "owner_gift_receiver", ["owner_gift_users"], receiverId, ts);
    if (await isNewToday(db, roomId, receiverId, ts)) {
      await uniqueRoom(db, roomId, "owner_gift_new_receiver", ["owner_gift_new_users"], receiverId, ts);
    }
  }
}

// Time sampling, same approach as the lamp: the elapsed seconds since the
// last sample are credited to everyone present (active) and everyone on an
// unmuted mic (mic). Called from the same sites as sampleLampMicProgress.
export async function sampleWellProgress(db, roomId, ts = Date.now()) {
  await ensureWellSchema(db);
  const ownerId = await ownerOf(db, roomId);
  if (!ownerId) return;
  const day = wellDayKey(ts);
  const clock = await db.prepare(
    "SELECT last_sample_at FROM well_room_clock WHERE room_id=? AND day_key=?"
  ).bind(roomId, day).first();
  if (!clock) {
    await db.prepare("INSERT INTO well_room_clock (room_id,day_key,last_sample_at) VALUES (?,?,?)")
      .bind(roomId, day, ts).run();
    return;
  }
  const previous = Math.max(wellDayStart(ts), Number(clock.last_sample_at ?? ts));
  const seconds = Math.max(0, Math.floor((ts - previous) / 1000));
  await db.prepare("UPDATE well_room_clock SET last_sample_at=? WHERE room_id=? AND day_key=?")
    .bind(ts, roomId, day).run();
  if (!seconds) return;
  const rows = await db.prepare(
    "SELECT user_id, seat_index, mic_muted FROM room_members WHERE room_id=?"
  ).bind(roomId).all();
  const members = rows.results ?? [];
  if (members.length === 0) return;
  const micUsers = members.filter((row) => row.seat_index != null && Number(row.mic_muted ?? 1) === 0);
  const micIds = new Set(micUsers.map((row) => String(row.user_id)));
  // One lookup for every member's first-seen time (was one SELECT per
  // member per sample): "new today" is computed in memory below.
  const firstSeenRows = await db.prepare(
    "SELECT user_id, first_seen_at FROM well_room_user_first_seen WHERE room_id=?"
  ).bind(roomId).all();
  const firstSeen = new Map((firstSeenRows.results ?? []).map((row) => [String(row.user_id), Number(row.first_seen_at ?? 0)]));
  const dayStart = wellDayStart(ts);
  const dayEnd = wellResetAt(ts);
  const isNewTodayLocal = (userId) => {
    const first = firstSeen.get(String(userId)) ?? 0;
    return first >= dayStart && first < dayEnd;
  };
  // All per-member writes go out in a few D1 batches (one round trip per
  // chunk) instead of one sequential round trip per member per task.
  const stmts = [];
  const pushIncrement = (scope, scopeId, taskId, amount) => {
    const stmt = incrementStatement(db, scope, scopeId, taskId, amount, ts);
    if (stmt) stmts.push(stmt);
  };
  for (const member of members) {
    const userId = String(member.user_id);
    const onMic = micIds.has(userId);
    stmts.push(db.prepare(
      "INSERT INTO well_room_user_seconds (room_id,user_id,day_key,active_seconds,mic_seconds,updated_at) VALUES (?,?,?,?,?,?) " +
      "ON CONFLICT(room_id,user_id,day_key) DO UPDATE SET active_seconds=well_room_user_seconds.active_seconds+excluded.active_seconds,mic_seconds=well_room_user_seconds.mic_seconds+excluded.mic_seconds,updated_at=excluded.updated_at"
    ).bind(roomId, userId, day, seconds, onMic ? seconds : 0, ts));
    // Personal time tasks (the member's own daily activity).
    // "Active in room" = on a seat AND mic on (Mr. Wrong, 2026-12-06:
    // "Mic on nhi hoga to active kaise honge") — sitting muted or just
    // listening in the room does NOT count as active.
    if (onMic) pushIncrement("personal", userId, "personal_active_room", seconds);
    if (onMic) pushIncrement("personal", userId, "personal_mic_room", seconds);
    if (isNewTodayLocal(userId)) {
      if (onMic) pushIncrement("personal", userId, "personal_active_new_room", seconds);
      if (onMic) pushIncrement("personal", userId, "personal_mic_new_room", seconds);
    }
  }
  // Roomowner time tasks. Owner "active in the room" also needs mic on.
  const ownerPresent = members.some((row) => String(row.user_id) === ownerId);
  if (ownerPresent) {
    if (micIds.has(ownerId)) pushIncrement("room", roomId, "owner_active_room", seconds);
    if (micIds.has(ownerId)) pushIncrement("room", roomId, "owner_on_mic", seconds);
  }
  await runBatched(db, stmts);
  // Derived room counts, from each member's accumulated seconds today.
  const secondsRows = await db.prepare(
    "SELECT user_id, active_seconds, mic_seconds FROM well_room_user_seconds WHERE room_id=? AND day_key=?"
  ).bind(roomId, day).all();
  let online15m = 0;
  let newOnline5m = 0;
  let newMic5m = 0;
  let newOnline = 0;
  for (const row of secondsRows.results ?? []) {
    const userId = String(row.user_id);
    const isNew = userId !== ownerId && isNewTodayLocal(userId);
    if (Number(row.active_seconds ?? 0) >= 15 * MINUTE) online15m += 1;
    if (isNew) {
      newOnline += 1;
      if (Number(row.active_seconds ?? 0) >= 5 * MINUTE) newOnline5m += 1;
      if (Number(row.mic_seconds ?? 0) >= 5 * MINUTE) newMic5m += 1;
    }
  }
  const peakStmts = [];
  for (const [taskId, value] of [
    ["owner_simultaneous_online", members.length],
    ["owner_simultaneous_mic", micUsers.length],
    ["owner_new_users_online", newOnline],
    ["owner_users_online_15m", online15m],
    ["owner_new_users_online_5m", newOnline5m],
    ["owner_new_users_mic_5m", newMic5m],
  ]) {
    const stmt = setMaxStatement(db, "room", roomId, taskId, value, ts);
    if (stmt) peakStmts.push(stmt);
  }
  await runBatched(db, peakStmts);
}

// --- Recharge (computed, not recorded) ---
// The day's recharge is read from wallet_ledger kind='play_purchase'
// (Google Play coin purchases credited today, IST day). Bonus coins
// (kind='play_purchase_bonus') and peer transfers are not counted.
export async function personalRechargeToday(db, userId, ts = Date.now()) {
  await ensureWellSchema(db);
  const row = await db.prepare(
    "SELECT COALESCE(SUM(amount),0) AS total FROM wallet_ledger WHERE user_id=? AND kind='play_purchase' AND created_at>=? AND created_at<?"
  ).bind(userId, wellDayStart(ts), wellResetAt(ts)).first();
  return Math.max(0, Number(row?.total ?? 0));
}

// --- Status / claims ---

async function taskProgressMap(db, scope, scopeId, day) {
  const rows = await db.prepare(
    "SELECT task_id,progress FROM well_task_progress WHERE scope=? AND scope_id=? AND day_key=?"
  ).bind(scope, scopeId, day).all();
  return new Map((rows.results ?? []).map((row) => [String(row.task_id), Number(row.progress ?? 0)]));
}

async function taskClaimsMap(db, scope, scopeId, day) {
  const rows = await db.prepare(
    "SELECT task_id,milestone_index FROM well_milestone_claims WHERE scope=? AND scope_id=? AND day_key=?"
  ).bind(scope, scopeId, day).all();
  const map = new Map();
  for (const row of rows.results ?? []) {
    const key = String(row.task_id);
    if (!map.has(key)) map.set(key, new Set());
    map.get(key).add(Number(row.milestone_index));
  }
  return map;
}

function taskView(task, rawProgress, claimedSet) {
  const progress = displayProgress(task, rawProgress);
  const finalTarget = task.milestones[task.milestones.length - 1].target;
  const milestones = task.milestones.map((milestone, index) => ({
    ...milestone,
    reached: progress >= milestone.target,
    claimed: claimedSet.has(index),
  }));
  return {
    id: task.id,
    kind: task.kind,
    title: task.title,
    icon: task.icon,
    action: task.action,
    progress,
    target: finalTarget,
    completed: progress >= finalTarget,
    // claimed = every milestone claimed.
    claimed: milestones.every((milestone) => milestone.claimed),
    milestones,
  };
}

export async function getWellStatus(db, roomId, viewerId, ts = Date.now()) {
  await ensureWellSchema(db);
  await sampleWellProgress(db, roomId, ts);
  const ownerId = await ownerOf(db, roomId);
  if (!ownerId) throw new Error("room_not_found");
  const day = wellDayKey(ts);
  const personalProgress = await taskProgressMap(db, "personal", viewerId, day);
  const roomProgress = await taskProgressMap(db, "room", roomId, day);
  const personalClaims = await taskClaimsMap(db, "personal", viewerId, day);
  const roomClaims = await taskClaimsMap(db, "room", roomId, day);
  const recharge = await personalRechargeToday(db, viewerId, ts);
  const isHost = viewerId === ownerId;
  let balance = 0;
  if (isHost) {
    const row = await db.prepare("SELECT balance FROM well_room_balance WHERE room_id=?").bind(roomId).first();
    balance = Math.max(0, Number(row?.balance ?? 0));
  }
  return {
    room_id: roomId,
    owner_user_id: ownerId,
    is_host: isHost,
    bonus_percent: WELL_BONUS_PERCENT,
    day_key: day,
    reset_at: wellResetAt(ts),
    balance,
    tasks: WELL_TASKS.map((task) => {
      if (task.kind === "personal") {
        const raw = task.id === "personal_recharge" ? recharge : (personalProgress.get(task.id) ?? 0);
        return taskView(task, raw, personalClaims.get(task.id) ?? new Set());
      }
      return taskView(task, roomProgress.get(task.id) ?? 0, roomClaims.get(task.id) ?? new Set());
    }),
  };
}

async function creditWellReward(db, userId, payout, kind, referenceId, ts) {
  const user = await db.prepare("SELECT coins FROM users WHERE id=?").bind(userId).first();
  if (!user) throw new Error("user_not_found");
  // Relative credit (same pattern as claimLampTask): the ledger balance
  // is read inside the batch (post-credit), so a concurrent credit to
  // the same user cannot overwrite and lose coins.
  await db.batch([
    db.prepare("UPDATE users SET coins=coins+?,updated_at=? WHERE id=?").bind(payout, ts, userId),
    db.prepare("INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) SELECT ?,u.id,?,?,u.coins,?,? FROM users u WHERE u.id=? AND changes()=1")
      .bind(crypto.randomUUID(), kind, payout, referenceId, ts, userId),
  ]);
  const afterRow = await db.prepare("SELECT coins FROM users WHERE id=?").bind(userId).first();
  return Number(afterRow?.coins ?? 0);
}

export async function claimWellTask(db, roomId, userId, taskId, milestoneIndex, ts = Date.now()) {
  await ensureWellSchema(db);
  await sampleWellProgress(db, roomId, ts);
  const task = TASKS.get(String(taskId));
  if (!task) throw new Error("well_task_not_found");
  if (task.kind === "roomowner" && await ownerOf(db, roomId) !== userId) throw new Error("room_owner_required");
  const index = Number(milestoneIndex);
  const milestone = task.milestones[index];
  if (!milestone) throw new Error("well_milestone_not_found");
  const day = wellDayKey(ts);
  const scope = task.kind === "personal" ? "personal" : "room";
  const scopeId = task.kind === "personal" ? userId : roomId;
  let raw;
  if (task.id === "personal_recharge") {
    raw = await personalRechargeToday(db, userId, ts);
  } else {
    const row = await db.prepare(
      "SELECT progress FROM well_task_progress WHERE scope=? AND scope_id=? AND day_key=? AND task_id=?"
    ).bind(scope, scopeId, day, task.id).first();
    raw = Number(row?.progress ?? 0);
  }
  if (displayProgress(task, raw) < milestone.target) throw new Error("well_task_incomplete");
  // Claim lock: exactly one INSERT wins per (scope, day, task, milestone).
  const locked = await db.prepare(
    "INSERT OR IGNORE INTO well_milestone_claims (scope,scope_id,day_key,task_id,milestone_index,claimed_at) VALUES (?,?,?,?,?,?)"
  ).bind(scope, scopeId, day, task.id, index, ts).run();
  if (Number(locked?.meta?.changes ?? 0) <= 0) throw new Error("well_milestone_already_claimed");

  const payout = milestone.reward_coins;
  try {
    const coinBalance = await creditWellReward(db, userId, payout, "wishing_well_reward", `${roomId}:${day}:${task.id}:${index}`, ts);
    return { task_id: task.id, milestone_index: index, payout_coins: payout, coin_balance: coinBalance };
  } catch (error) {
    await db.prepare(
      "DELETE FROM well_milestone_claims WHERE scope=? AND scope_id=? AND day_key=? AND task_id=? AND milestone_index=? AND claimed_at=?"
    ).bind(scope, scopeId, day, task.id, index, ts).run();
    throw error;
  }
}

export async function claimWellBalance(db, roomId, userId, ts = Date.now()) {
  await ensureWellSchema(db);
  if (await ownerOf(db, roomId) !== userId) throw new Error("room_owner_required");
  const day = wellDayKey(ts);
  const row = await db.prepare("SELECT balance FROM well_room_balance WHERE room_id=?").bind(roomId).first();
  const payout = Math.max(0, Number(row?.balance ?? 0));
  const user = await db.prepare("SELECT coins FROM users WHERE id=?").bind(userId).first();
  if (!user) throw new Error("user_not_found");
  const currentBalance = Number(user.coins ?? 0);
  if (payout <= 0) return { payout_coins: 0, coin_balance: currentBalance };
  // CAS reset: only the claim that flips the stored balance to 0 pays out.
  const reset = await db.prepare(
    "UPDATE well_room_balance SET balance=0,updated_at=? WHERE room_id=? AND balance=?"
  ).bind(ts, roomId, payout).run();
  if (Number(reset?.meta?.changes ?? 0) <= 0) {
    const fresh = await db.prepare("SELECT balance FROM well_room_balance WHERE room_id=?").bind(roomId).first();
    if (Math.max(0, Number(fresh?.balance ?? 0)) <= 0) return { payout_coins: 0, coin_balance: currentBalance };
    throw new Error("well_balance_claim_conflict");
  }
  try {
    const coinBalance = await creditWellReward(db, userId, payout, "wishing_well_balance", `${roomId}:${day}:balance`, ts);
    return { payout_coins: payout, coin_balance: coinBalance };
  } catch (error) {
    // Roll the balance back so the host can claim again.
    await db.prepare(
      "UPDATE well_room_balance SET balance=balance+?,updated_at=? WHERE room_id=?"
    ).bind(payout, Date.now(), roomId).run();
    throw error;
  }
}
