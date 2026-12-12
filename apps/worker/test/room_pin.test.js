import test from "node:test";
import assert from "node:assert/strict";
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

import {
  ensureRoomPinSchema,
  orderPinnedRooms,
  roomOrderScore,
  setRoomPin,
} from "../src/room_pin.js";

class D1Mock {
  constructor(database) {
    this.database = database;
  }
  prepare(sql) {
    const database = this.database;
    const makeStatement = (values = []) => ({
      sql,
      values,
      bind(...bound) {
        return makeStatement(bound);
      },
      async run() {
        const result = database.prepare(sql).run(...values);
        return { meta: { changes: Number(result.changes) } };
      },
      async first() {
        return database.prepare(sql).get(...values) ?? null;
      },
      async all() {
        return { results: database.prepare(sql).all(...values) };
      },
    });
    return makeStatement();
  }
  async batch(statements) {
    this.database.exec("BEGIN");
    try {
      for (const item of statements) {
        this.database.prepare(item.sql).run(...item.values);
      }
      this.database.exec("COMMIT");
    } catch (error) {
      this.database.exec("ROLLBACK");
      throw error;
    }
    return statements.map(() => ({ meta: { changes: 1 } }));
  }
}

function makeDb() {
  const sqlite = new DatabaseSync(":memory:");
  sqlite.exec(`
    CREATE TABLE gift_events (
      id TEXT PRIMARY KEY, room_id TEXT, coin_cost INTEGER NOT NULL DEFAULT 0,
      is_lucky INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL DEFAULT 0
    );
  `);
  return { sqlite, db: new D1Mock(sqlite) };
}

const room = (id, online, extra = {}) => ({
  id,
  online,
  gift_today: 0,
  pin_position: null,
  ...extra,
});
const ids = (rows) => rows.map((row) => row.id);

test("pinned room stays at #3 with few or many users", () => {
  const base = [
    room("a", 50),
    room("b", 40),
    room("c", 30),
    room("d", 20),
    room("pin", 1, { pin_position: 3 }),
  ];
  assert.deepEqual(ids(orderPinnedRooms(base)), ["a", "b", "pin", "c", "d"]);
  const busy = base.map((row) =>
    row.id === "pin" ? { ...row, online: 999 } : row
  );
  assert.deepEqual(ids(orderPinnedRooms(busy)), ["a", "b", "pin", "c", "d"]);
});

test("empty pinned room disappears and returns to its number", () => {
  const rows = [
    room("a", 50),
    room("b", 40),
    room("c", 30),
    room("pin", 0, { pin_position: 3 }),
  ];
  assert.deepEqual(ids(orderPinnedRooms(rows)), ["a", "b", "c"]);
  const back = rows.map((row) =>
    row.id === "pin" ? { ...row, online: 2 } : row
  );
  assert.deepEqual(ids(orderPinnedRooms(back)), ["a", "b", "pin", "c"]);
});

test("empty unpinned room disappears and returns when people come", () => {
  const rows = [room("a", 50), room("empty", 0), room("b", 10)];
  assert.deepEqual(ids(orderPinnedRooms(rows)), ["a", "b"]);
  const back = rows.map((row) =>
    row.id === "empty" ? { ...row, online: 20 } : row
  );
  assert.deepEqual(ids(orderPinnedRooms(back)), ["a", "empty", "b"]);
});

test("regular users without owner/admin: room still shows", () => {
  // Correction (Mr. Wrong, 2026-12-12 23:05): owner/admin presence
  // is NOT a condition — only a completely empty room hides.
  const rows = [
    room("a", 50),
    room("users-only", 20),
    room("pin", 5, { pin_position: 2 }),
    room("empty", 0),
    room("b", 10),
  ];
  assert.deepEqual(ids(orderPinnedRooms(rows)), [
    "a",
    "pin",
    "users-only",
    "b",
  ]);
});

test("own empty room can be kept for My room", () => {
  const rows = [
    room("a", 50),
    room("mine", 0, { owner_user_id: "me", pin_position: 2 }),
  ];
  const ordered = orderPinnedRooms(rows, {
    keepEmptyRoom: (row) => row.owner_user_id === "me",
  });
  assert.deepEqual(ids(ordered), ["a", "mine"]);
});

test("more gifting lifts a room above a busier room, pin slot fixed", () => {
  // 2 people + 80M coins gifting today beats 30 people + no gifting.
  const rows = [
    room("busy", 30),
    room("gifting", 2, { gift_today: 80_000_000 }),
    room("mid", 20),
    room("pin", 1, { pin_position: 3 }),
  ];
  assert.ok(roomOrderScore(2, 80_000_000) > roomOrderScore(30, 0));
  assert.deepEqual(ids(orderPinnedRooms(rows)), [
    "gifting",
    "busy",
    "pin",
    "mid",
  ]);
});

test("pin, auto-unpin same position, unpin, validation", async () => {
  const { sqlite, db } = makeDb();
  await ensureRoomPinSchema(db);
  await setRoomPin(db, "room-a", 3, 1000);
  await setRoomPin(db, "room-b", 3, 2000);
  let rows = sqlite
    .prepare("SELECT room_id, position FROM room_pins ORDER BY position")
    .all();
  assert.deepEqual(
    rows.map((row) => [row.room_id, row.position]),
    [["room-b", 3]],
    "new room on same number auto-unpins the old one"
  );
  await setRoomPin(db, "room-b", 5, 3000);
  rows = sqlite.prepare("SELECT room_id, position FROM room_pins").all();
  assert.deepEqual(
    rows.map((row) => [row.room_id, row.position]),
    [["room-b", 5]],
    "re-pinning moves the same room"
  );
  const unpinned = await setRoomPin(db, "room-b", null, 4000);
  assert.equal(unpinned.pin_position, null);
  assert.equal(
    sqlite.prepare("SELECT COUNT(*) AS n FROM room_pins").get().n,
    0
  );
  await assert.rejects(() => setRoomPin(db, "room-a", 0, 5000), {
    code: "invalid_pin_position",
  });
  await assert.rejects(() => setRoomPin(db, "room-a", 101, 5000), {
    code: "invalid_pin_position",
  });
  await assert.rejects(() => setRoomPin(db, "room-a", 2.5, 5000), {
    code: "invalid_pin_position",
  });
});

test("own empty room hides from Party list, stays in Mine", () => {
  // Emulator check (2026-12-12): own 0-online room must not show in
  // the Party list; Mine/My room is where the owner finds it.
  const rows = [
    room("a", 50),
    room("mine", 0, { owner_user_id: "me" }),
    room("mine-pinned", 0, { owner_user_id: "me", pin_position: 2 }),
  ];
  assert.deepEqual(ids(orderPinnedRooms(rows)), ["a"]);
  const appState = readFileSync(
    fileURLToPath(
      new URL("../../mobile/lib/app/app_state.dart", import.meta.url)
    ),
    "utf8"
  );
  const home = readFileSync(
    fileURLToPath(
      new URL("../../mobile/lib/screens/home_shell.dart", import.meta.url)
    ),
    "utf8"
  );
  // Public-list helper hides every empty room, own included.
  assert.ok(appState.includes("rooms.where((room) => room.online > 0)"));
  // Party grid renders through that helper.
  assert.ok(home.includes("orderRoomsForDisplay(\n                      publicRooms,"));
  // Mine reads state.rooms directly (own room still recoverable).
  assert.ok(
    home.includes(
      "final owned = state.rooms\n        .where((room) => room.ownerUserId == state.userId)"
    )
  );
});
