// Retest-3 fix, 2026-12-10: the empty-room chat wipe must run at most
// once per 60s per isolate, even though refreshRoomPresence is called
// on every 3s room-state poll. The wipe costs 4 D1 statements per
// call; unthrottled it was ~9+ statements/sec of pure cleanup load
// under game screens, and that aggregate pressure is what the
// platform answers with bare 503s.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { DatabaseSync } from 'node:sqlite';

const source = readFileSync(new URL('../src/index.js', import.meta.url), 'utf8');
// Slice starts at imageTablesSchemaPromises (not the game-test slice's
// FRUIT_PARTY_ROUND_MS): refreshRoomPresence is defined before the
// game code, and wipeChatOfEmptyRooms needs ensureImageTables.
const core = source
  .slice(
    source.indexOf('const imageTablesSchemaPromises'),
    source.indexOf('let cachedFcmAccessToken'),
  )
  // The slice holds one top-level `export` (LUDO_PLAYER_COUNTS);
  // runInNewContext cannot parse module syntax, so drop the keyword
  // (test-only transform; the export itself is untouched in source).
  .replace(/^export /gm, '');

class D1 {
  constructor(sqlite) { this.sqlite = sqlite; }

  prepare(sql) {
    const sqlite = this.sqlite;
    const statement = (args = []) => ({
      bind: (...values) => statement(values),
      run: async () => sqlite.prepare(sql).run(...args),
      first: async () => sqlite.prepare(sql).get(...args),
      all: async () => ({ results: sqlite.prepare(sql).all(...args) }),
    });
    return statement();
  }

  async batch(statements) {
    this.sqlite.exec('BEGIN');
    try {
      const result = [];
      for (const statement of statements) result.push(await statement.run());
      this.sqlite.exec('COMMIT');
      return result;
    } catch (error) {
      this.sqlite.exec('ROLLBACK');
      throw error;
    }
  }
}

test('refreshRoomPresence wipes empty-room chat at most once per 60s', async () => {
  const sqlite = new DatabaseSync(':memory:');
  sqlite.exec(readFileSync(new URL('../schema.sql', import.meta.url), 'utf8'));
  const db = new D1(sqlite);
  let mockNow = 1000000;
  let sequence = 0;
  const api = runInNewContext(
    core + '\n({refreshRoomPresence, ROOM_PRESENCE_TTL_MS});',
    {
      crypto: {
        getRandomValues: (values) => {
          values[0] = 0;
          return values;
        },
      },
      now: () => mockNow,
      id: () => `test-${sequence++}`,
    },
  );

  assert.equal(api.ROOM_PRESENCE_TTL_MS, 30000);

  // Count the wipe's message DELETEs (the expensive part: each one
  // scans rooms/room_members). The wipe also touches images + clears,
  // but the message DELETE is the canary for "the wipe ran".
  let messageDeletes = 0;
  const origPrepare = db.prepare.bind(db);
  db.prepare = (sql) => {
    if (String(sql).includes('DELETE FROM room_messages')) messageDeletes++;
    return origPrepare(sql);
  };

  // An empty room with a message: the wipe must delete it on the
  // first call.
  sqlite.prepare(
    "INSERT INTO users(id,display_name,coins,created_at,updated_at) VALUES('owner-1','Owner',0,0,0)"
  ).run();
  sqlite.prepare(
    "INSERT INTO rooms(id,owner_user_id,name,seat_count,created_at,updated_at) VALUES('room-1','owner-1','Room',8,0,0)"
  ).run();
  sqlite.prepare(
    "INSERT INTO room_messages(id,room_id,user_id,text,created_at) VALUES('msg-1','room-1','owner-1','hello',0)"
  ).run();

  const cutoff = await api.refreshRoomPresence(db, mockNow, null);
  assert.equal(cutoff, mockNow - 30000);
  assert.equal(messageDeletes, 1);
  assert.equal(
    sqlite.prepare("SELECT COUNT(*) AS n FROM room_messages").get().n,
    0,
  );

  // A second poll 3s later (the real poll interval) must NOT re-run
  // the wipe.
  mockNow += 3000;
  await api.refreshRoomPresence(db, mockNow, null);
  assert.equal(messageDeletes, 1);

  // After 60s the wipe runs again (a new empty room's chat is wiped).
  sqlite.prepare(
    "INSERT INTO room_messages(id,room_id,user_id,text,created_at) VALUES('msg-2','room-1','owner-1','hello again',0)"
  ).run();
  mockNow += 61000;
  await api.refreshRoomPresence(db, mockNow, null);
  assert.equal(messageDeletes, 2);
  assert.equal(
    sqlite.prepare("SELECT COUNT(*) AS n FROM room_messages").get().n,
    0,
  );
  sqlite.close();
});
