import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const worker = await readFile(new URL("../src/index.js", import.meta.url), "utf8");
const catalog = await readFile(new URL("../src/gift_catalog.js", import.meta.url), "utf8");
const ownerApi = await readFile(new URL("../src/owner_api.js", import.meta.url), "utf8");
const backendApi = await readFile(
  new URL("../../mobile/lib/infra/backend_api.dart", import.meta.url),
  "utf8",
);

// H5-only gift catalog (2026-12-07): the hardcoded gift list was permanently
// removed. Gifts come from D1 owner_catalog (kind='gift') only, managed via
// the H5 gift upload page. The one-time seed (PR #271/#272) already ran and
// put the 98 asset gifts into D1; the seed code itself is gone too.

test("h5-only catalog: no hardcoded gift list anywhere in the Worker", () => {
  assert.doesNotMatch(worker, /BASE_GIFT_CATALOG/);
  assert.doesNotMatch(worker, /DARKVIBE_EXTRA_GIFTS/);
  assert.doesNotMatch(worker, /ensureGiftSeed/);
  assert.doesNotMatch(worker, /giftById/);
  assert.doesNotMatch(catalog, /BASE_GIFT_CATALOG/);
  assert.doesNotMatch(catalog, /DARKVIBE_EXTRA_GIFTS/);
  assert.doesNotMatch(catalog, /"id": "rose"/);
  assert.doesNotMatch(ownerApi, /BASE_GIFT_CATALOG/);
  assert.doesNotMatch(ownerApi, /DARKVIBE_EXTRA_GIFTS/);
});

test("h5-only catalog: effectiveGiftCatalog builds from D1 overrides only", () => {
  assert.match(worker, /async function effectiveGiftCatalog\(db\) \{/);
  assert.doesNotMatch(worker, /await ensureGiftSeed\(db\);/);
  // Empty starting map: nothing hardcoded seeds the catalog anymore.
  assert.match(worker, /const map = new Map\(\);/);
  assert.match(worker, /for \(const row of await ownerStoreOverrides\(db\)\) \{/);
});

test("h5-only catalog: owner panel has no base gifts to lose media from", () => {
  // baseStoreItems("gift") returns [] — there is no hardcoded base gift
  // whose svga_key an H5 edit could wipe.
  assert.match(ownerApi, /if \(k==="gift"\) \{\n    \/\/ H5-only catalog/);
  assert.match(ownerApi, /return \[\];/);
});

test("h5-only catalog: app has no hardcoded gift fallback", () => {
  assert.doesNotMatch(backendApi, /_featuredRoomGifts/);
  assert.match(backendApi, /return const <Map<String, dynamic>>\[\];/);
  // Last-good server list is still kept as the offline fallback.
  assert.match(backendApi, /_lastGoodCatalog/);
});

test("h5-only catalog: Lucky win table is kept (game logic, not a gift list)", () => {
  assert.match(catalog, /LUCKY_WIN_TABLE/);
  assert.match(catalog, /export function rollLuckyWinMultiplier/);
  assert.match(worker, /rollLuckyWinMultiplier/);
});

test("h5-only catalog: /health still reports the D1 gift count", () => {
  assert.match(worker, /gift_overrides: giftOverrides/);
});
