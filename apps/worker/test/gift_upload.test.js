import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const worker = await readFile(new URL("../src/index.js", import.meta.url), "utf8");
const ownerApi = await readFile(new URL("../src/owner_api.js", import.meta.url), "utf8");

test("H5 gift upload: PUT /api/owner/gift-upload endpoint exists and is owner-only", () => {
  // New endpoint for the H5 Gift Upload page: SVGA + image uploads.
  assert.match(ownerApi, /async function handleGiftUpload\(request, env, db, actor\)/);
  assert.match(ownerApi, /requirePermission\(actor, "gifts\.save"\)/);
  assert.match(ownerApi, /else if \(parts\[2\] === "gift-upload"\) response = await handleGiftUpload\(request, env, db, actor\);/);
});

test("H5 gift upload: SVGA goes to gifts/svga, image to gifts/glass or gifts/normal-3d", () => {
  assert.match(ownerApi, /"gifts\/svga\/" \+ giftId \+ "\.svga"/);
  assert.match(ownerApi, /"gifts\/glass\/" : "gifts\/normal-3d\/"/);
  assert.match(ownerApi, /x-media-kind/);
  assert.match(ownerApi, /application\/octet-stream/);
});

test("H5 gift upload: SVGA magic bytes and 5MB limit are enforced", () => {
  // SVGA files are ZIP archives: PK\x03\x04 magic.
  assert.match(ownerApi, /body\[0\] === 0x50 && body\[1\] === 0x4b && body\[2\] === 0x03 && body\[3\] === 0x04/);
  assert.match(ownerApi, /gift_upload_svga_invalid/);
  assert.match(ownerApi, /gift_upload_max_5mb/);
  assert.match(ownerApi, /gift_upload_image_invalid/);
});

test("H5 gift upload: effectiveGiftCatalog maps svga_key from overrides", () => {
  // Otherwise an H5-uploaded SVGA would never reach the app catalog.
  assert.match(worker, /svga_key: String\(row\.data\?\.svga_key \?\? previous\.svga_key \?\? ""\)/);
});

test("H5 gift upload: no base gifts, so no base svga_key to wipe on edit", () => {
  // H5-only catalog (2026-12-07): baseStoreItems("gift") returns [] — there
  // is no hardcoded base gift whose svga_key an H5 edit could wipe.
  assert.match(ownerApi, /if \(k==="gift"\) \{\n    \/\/ H5-only catalog/);
});

test("H5 gift upload: gift-upload.html is an allowed H5 page key", () => {
  assert.match(worker, /gift-upload\|/);
});

test("H5 gift upload: GET /api/gifts/catalog returns catalog_version", () => {
  assert.match(worker, /async function giftCatalogVersion\(db\)/);
  assert.match(worker, /catalog_version: await giftCatalogVersion\(db\)/);
});
