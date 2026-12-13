import test from "node:test";
import assert from "node:assert/strict";
import { vipVisualsForLevel } from "../src/index.js";

// No Owner vip_rule row and an empty catalog snapshot: every visual
// must come from the level's own fallback art, or stay null when the
// level has no such art.
const fakeDb = {
  prepare() {
    return {
      bind() {
        return {
          async first() { return null; },
        };
      },
    };
  },
};

test("chat bubble auto-applies from VIP2 without Owner config", async () => {
  assert.equal((await vipVisualsForLevel(fakeDb, 1, [])).chat_box, null);
  for (let level = 2; level <= 18; level++) {
    const visuals = await vipVisualsForLevel(fakeDb, level, []);
    assert.ok(visuals.chat_box?.id, `level ${level} bubble`);
    assert.equal(visuals.chat_box.kind, "bubble");
  }
});

test("banner falls back to scenic art VIP1-4, null above", async () => {
  for (let level = 1; level <= 4; level++) {
    const visuals = await vipVisualsForLevel(fakeDb, level, []);
    assert.equal(visuals.vip_banner?.id, `vip-scenic-${level}`);
    assert.ok(visuals.vip_banner.asset_key.startsWith("profile-banners/"));
  }
  assert.equal((await vipVisualsForLevel(fakeDb, 5, [])).vip_banner, null);
  assert.equal((await vipVisualsForLevel(fakeDb, 18, [])).vip_banner, null);
});

test("mini profile falls back to profile-card art VIP4-18, null below", async () => {
  assert.equal((await vipVisualsForLevel(fakeDb, 3, [])).mini_profile_panel, null);
  for (let level = 4; level <= 18; level++) {
    const visuals = await vipVisualsForLevel(fakeDb, level, []);
    assert.equal(visuals.mini_profile_panel?.id, `vip-profile-card-anim-${level}`);
    assert.ok(visuals.mini_profile_panel.asset_key);
  }
});
