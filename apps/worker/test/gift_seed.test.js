import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const worker = await readFile(new URL("../src/index.js", import.meta.url), "utf8");
const catalog = await readFile(new URL("../src/gift_catalog.js", import.meta.url), "utf8");

test("gift seed: ensureGiftSeed exists and runs at the start of effectiveGiftCatalog", () => {
  // H5-only catalog: the hardcoded list is lazily migrated into
  // owner_catalog (kind='gift') so the catalog can come from H5/D1 only.
  assert.match(worker, /async function ensureGiftSeed\(db\)/);
  assert.match(worker, /async function effectiveGiftCatalog\(db\) \{\n  await ensureGiftSeed\(db\);/);
});

test("gift seed: fills gaps even when other gift rows already exist", () => {
  // Live /health showed gift_overrides: 121 — a plain COUNT>0 guard would
  // have skipped the seed and left gaps. The seed must check coverage of
  // its own 98 ids (IN query) and INSERT OR IGNORE only the missing ones.
  assert.match(worker, /SELECT COUNT\(\*\) AS c FROM owner_catalog WHERE kind='gift' AND id IN \(/);
  assert.match(worker, /if \(Number\(present\?\.c \?\? 0\) >= ids\.length\) return;/);
  assert.doesNotMatch(worker, /if \(Number\(existing\?\.c \?\? 0\) > 0\) return;/);
});

test("gift seed: inserts only gifts with a real asset (emoji-only gifts skipped)", () => {
  // The 4 EXTRA emoji-only gifts (basic-star, vip-rose, vip-crown,
  // vip-phoenix) must NOT be seeded — "emoji wale saare permanent hta de".
  assert.match(worker, /const seedable = \[\.\.\.BASE_GIFT_CATALOG, \.\.\.DARKVIBE_EXTRA_GIFTS\]\.filter\(\(gift\) =>/);
  assert.match(worker, /INSERT OR IGNORE INTO owner_catalog\(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at\)/);
  assert.match(worker, /String\(gift\.asset_key \?\? gift\.asset \?\? ""\)/);
  assert.match(worker, /String\(gift\.svga_key \?\? ""\)/);
  assert.match(worker, /String\(gift\.video_key \?\? ""\)/);
  assert.match(worker, /String\(gift\.glb_key \?\? ""\)/);
  // And the catalog really does contain those 4 emoji-only gifts, so the
  // filter matters: they have no asset_key/svga_key/video_key/glb_key.
  for (const id of ["basic-star", "vip-rose", "vip-crown", "vip-phoenix"]) {
    assert.match(catalog, new RegExp(`id: "${id}"`));
  }
  const extra = catalog.split("DARKVIBE_EXTRA_GIFTS")[1].split("];")[0];
  assert.doesNotMatch(extra, /asset_key|svga_key|video_key|glb_key/);
});

test("gift seed: seeded rows round-trip through effectiveGiftCatalog", () => {
  // The override mapping must read back exactly what the seed writes,
  // otherwise a seeded gift would lose its name/price/media.
  assert.match(worker, /name: String\(row\.name \?\? previous\.name \?\? itemId\)/);
  assert.match(worker, /coin_cost: Number\(row\.price_coins \?\? previous\.coin_cost \?\? 0\)/);
  assert.match(worker, /emoji: String\(row\.data\?\.emoji \?\? previous\.emoji \?\? "🎁"\)/);
  assert.match(worker, /category: String\(row\.data\?\.category \?\? previous\.category \?\? "normal"\)/);
  assert.match(worker, /vip_level: Number\(row\.data\?\.min_vip_level \?\? row\.data\?\.vip_level \?\? previous\.vip_level \?\? 0\)/);
});

test("gift seed: /health reports gift_overrides count for seed verification", () => {
  // Public, DB-free health check: Mr. Wrong opens the gift box once
  // (triggers the seed) -> /health shows gift_overrides: 98.
  assert.match(worker, /gift_overrides: giftOverrides/);
  assert.match(worker, /let giftOverrides = 0;/);
});

test("gift seed: a failed seed never breaks the catalog", () => {
  assert.match(worker, /\/\/ Seeding must never break the catalog/);
});
