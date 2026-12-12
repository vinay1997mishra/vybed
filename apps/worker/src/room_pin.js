// Room pin + room list ordering (Mr. Wrong, 2026-12-12).
//
// Pin: the Owner Panel can pin a room to a fixed list position
// (1..100). The pinned room always shows at that number, however many
// users it has; every other room fills the remaining slots in the
// normal order. One room per position — pinning another room to the
// same number auto-unpins the old one. A completely empty room
// (0 users) disappears from the public (Party) list, pinned or
// not; a room with regular users shows even when the owner/admin
// is away. When people return it reappears (a pinned room at its
// pinned number — the pin row itself is kept).
//
// Normal order (unpinned rooms): more gifting + more people on top.
// Score = online + 5 * log10(1 + gift_today), where gift_today is
// today's (IST day) room gift total with the Lucky 20% rule already
// applied by the caller (same total as room gift ranking / Rocket).
// The log keeps coin scale (millions per dollar) from drowning out
// the people count: each 10x of gifting is worth 5 online users.

export const ROOM_PIN_MIN_POSITION = 1;
export const ROOM_PIN_MAX_POSITION = 100;

export function roomOrderScore(online, giftToday) {
  const people = Math.max(0, Number(online ?? 0) || 0);
  const gift = Math.max(0, Number(giftToday ?? 0) || 0);
  return people + 5 * Math.log10(1 + gift);
}

function pinPositionOf(row) {
  const position = Number(row?.pin_position ?? 0);
  return Number.isInteger(position) &&
    position >= ROOM_PIN_MIN_POSITION &&
    position <= ROOM_PIN_MAX_POSITION
    ? position
    : null;
}

// Order room rows for display: pinned rooms sit at their fixed slot,
// the rest fill the gaps by score (gifting + online). Completely
// empty rooms (0 online, pinned or not) are hidden unless
// keepEmptyRoom(row) says otherwise (the viewer's own room stays
// recoverable in My room).
export function orderPinnedRooms(rows, options = {}) {
  const keepEmptyRoom = options.keepEmptyRoom ?? (() => false);
  const visible = (rows ?? []).filter((row) => {
    if (Number(row.online ?? 0) > 0) return true;
    return keepEmptyRoom(row);
  });
  const pinnedByPosition = new Map();
  const rest = [];
  for (const row of visible) {
    const position = pinPositionOf(row);
    if (position != null && !pinnedByPosition.has(position)) {
      pinnedByPosition.set(position, row);
    } else {
      rest.push(row);
    }
  }
  // Stable sort: score desc, then online desc, then gifting desc;
  // the caller's incoming order (updated_at DESC) breaks final ties.
  rest.sort((a, b) => {
    const byScore =
      roomOrderScore(b.online, b.gift_today) -
      roomOrderScore(a.online, a.gift_today);
    if (byScore !== 0) return byScore;
    const byOnline = Number(b.online ?? 0) - Number(a.online ?? 0);
    if (byOnline !== 0) return byOnline;
    return Number(b.gift_today ?? 0) - Number(a.gift_today ?? 0);
  });
  const pinnedQueue = [...pinnedByPosition.entries()]
    .sort((a, b) => a[0] - b[0])
    .map(([, row]) => row);
  const ordered = [];
  let restIndex = 0;
  for (let slot = 1; ordered.length < visible.length; slot += 1) {
    const pinned = pinnedByPosition.get(slot);
    if (pinned) {
      ordered.push(pinned);
      pinnedQueue.splice(pinnedQueue.indexOf(pinned), 1);
    } else if (restIndex < rest.length) {
      ordered.push(rest[restIndex]);
      restIndex += 1;
    } else {
      // Pin number beyond the list length: closest possible spot is
      // the end, in position order.
      ordered.push(pinnedQueue.shift());
    }
  }
  return ordered;
}

const roomPinSchemaPromises = new WeakMap();
export function ensureRoomPinSchema(db) {
  let promise = roomPinSchemaPromises.get(db);
  if (!promise) {
    promise = (async () => {
      await db.prepare(`CREATE TABLE IF NOT EXISTS room_pins (
        room_id TEXT PRIMARY KEY,
        position INTEGER NOT NULL UNIQUE CHECK(position BETWEEN 1 AND 100),
        updated_at INTEGER NOT NULL
      )`).run();
      try {
        // Per-room today-gifting subquery in listRooms rides this
        // index (already in schema.sql; IF NOT EXISTS is a no-op
        // where it exists).
        await db.prepare(
          "CREATE INDEX IF NOT EXISTS idx_gifts_room_time ON gift_events(room_id, created_at, id)"
        ).run();
      } catch (_) {
        // gift_events not created yet on a brand-new database; the
        // index is retried on the next isolate.
      }
    })().catch((error) => {
      roomPinSchemaPromises.delete(db);
      throw error;
    });
    roomPinSchemaPromises.set(db, promise);
  }
  return promise;
}

// Pin (position 1..100) or unpin (position null) a room. Pinning a
// position another room holds auto-unpins that room, in one batch.
export async function setRoomPin(db, roomId, position, ts) {
  await ensureRoomPinSchema(db);
  if (position == null) {
    await db.prepare("DELETE FROM room_pins WHERE room_id = ?").bind(roomId).run();
    return { room_id: roomId, pin_position: null };
  }
  const parsed = Number(position);
  if (
    !Number.isInteger(parsed) ||
    parsed < ROOM_PIN_MIN_POSITION ||
    parsed > ROOM_PIN_MAX_POSITION
  ) {
    const error = new Error("invalid_pin_position");
    error.code = "invalid_pin_position";
    throw error;
  }
  await db.batch([
    db
      .prepare("DELETE FROM room_pins WHERE position = ? AND room_id <> ?")
      .bind(parsed, roomId),
    db
      .prepare(
        `INSERT INTO room_pins(room_id, position, updated_at) VALUES(?, ?, ?)
         ON CONFLICT(room_id) DO UPDATE SET position = excluded.position,
           updated_at = excluded.updated_at`
      )
      .bind(roomId, parsed, ts),
  ]);
  return { room_id: roomId, pin_position: parsed };
}
