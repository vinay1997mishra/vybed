// Family Lucky Wheel — level-scaled prizes (Mr. Wrong, 2026-12-06).
// The wheel prizes grow with the family's level, so the win banner shows
// the same amount the wheel displayed. Base segments are unchanged;
// the level factor below is the only multiplier.
import test from "node:test";
import assert from "node:assert/strict";
import {
  FAMILY_LUCKY_WHEEL_SEGMENTS,
  familyLuckyWheelRoll,
  familyLuckyWheelSegmentsForLevel,
  familyLuckyWheelTopPrize,
  familyWheelLevelFactor,
} from "../src/family_rules.js";

const BASE = [34830, 43538, 58050, 72563, 87075, 108845, 145125, 217688];
const WEIGHTS = [30, 25, 18, 12, 7, 4, 2.5, 1.5];

test("wheel level factor: 3 / 4.5 / 6 / 7.5 / 9 / 12 by tier", () => {
  // Tier boundaries (inclusive).
  assert.equal(familyWheelLevelFactor(1), 3);
  assert.equal(familyWheelLevelFactor(9), 3);
  assert.equal(familyWheelLevelFactor(10), 4.5);
  assert.equal(familyWheelLevelFactor(16), 4.5);
  assert.equal(familyWheelLevelFactor(19), 4.5);
  assert.equal(familyWheelLevelFactor(20), 6);
  assert.equal(familyWheelLevelFactor(25), 6);
  assert.equal(familyWheelLevelFactor(29), 6);
  assert.equal(familyWheelLevelFactor(30), 7.5);
  assert.equal(familyWheelLevelFactor(35), 7.5);
  assert.equal(familyWheelLevelFactor(39), 7.5);
  assert.equal(familyWheelLevelFactor(40), 9);
  assert.equal(familyWheelLevelFactor(45), 9);
  assert.equal(familyWheelLevelFactor(49), 9);
  assert.equal(familyWheelLevelFactor(50), 12);
  // Clamped: below 1 -> Lv.1 tier, above 50 -> Lv.50 tier.
  assert.equal(familyWheelLevelFactor(0), 3);
  assert.equal(familyWheelLevelFactor(99), 12);
  // No level -> no scaling (base segments, legacy callers).
  assert.equal(familyWheelLevelFactor(null), 1);
  assert.equal(familyWheelLevelFactor(undefined), 1);
});

test("wheel segments scale per tier, weights unchanged", () => {
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel(1).map((s) => s.coins),
    [104490, 130614, 174150, 217689, 261225, 326535, 435375, 653064],
  );
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel(16).map((s) => s.coins),
    [156735, 195921, 261225, 326534, 391838, 489803, 653063, 979596],
  );
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel(25).map((s) => s.coins),
    [208980, 261228, 348300, 435378, 522450, 653070, 870750, 1306128],
  );
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel(35).map((s) => s.coins),
    [261225, 326535, 435375, 544223, 653063, 816338, 1088438, 1632660],
  );
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel(45).map((s) => s.coins),
    [313470, 391842, 522450, 653067, 783675, 979605, 1306125, 1959192],
  );
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel(50).map((s) => s.coins),
    [417960, 522456, 696600, 870756, 1044900, 1306140, 1741500, 2612256],
  );
  // Weights never change, and the base table is untouched.
  for (const level of [1, 16, 25, 35, 45, 50]) {
    assert.deepEqual(
      familyLuckyWheelSegmentsForLevel(level).map((s) => s.weight),
      WEIGHTS,
    );
  }
  assert.deepEqual(
    FAMILY_LUCKY_WHEEL_SEGMENTS.map((s) => s.coins),
    BASE,
  );
  // No level -> the base segments.
  assert.deepEqual(
    familyLuckyWheelSegmentsForLevel().map((s) => s.coins),
    BASE,
  );
});

test("wheel top prize per tier (Lv.16 top = 979596)", () => {
  assert.equal(familyLuckyWheelTopPrize(), 217688);
  assert.equal(familyLuckyWheelTopPrize(1), 653064);
  assert.equal(familyLuckyWheelTopPrize(16), 979596);
  assert.equal(familyLuckyWheelTopPrize(25), 1306128);
  assert.equal(familyLuckyWheelTopPrize(35), 1632660);
  assert.equal(familyLuckyWheelTopPrize(45), 1959192);
  assert.equal(familyLuckyWheelTopPrize(50), 2612256);
});

test("wheel roll pays the level-scaled segment (seeded)", () => {
  // First segment, every tier.
  assert.equal(familyLuckyWheelRoll(() => 0, 1).coins, 104490);
  assert.equal(familyLuckyWheelRoll(() => 0, 16).coins, 156735);
  assert.equal(familyLuckyWheelRoll(() => 0, 50).coins, 417960);
  // Top segment, every tier.
  assert.equal(familyLuckyWheelRoll(() => 0.999, 1).coins, 653064);
  assert.equal(familyLuckyWheelRoll(() => 0.999, 16).coins, 979596);
  assert.equal(familyLuckyWheelRoll(() => 0.999, 50).coins, 2612256);
  // Middle segment (0.6 -> third): base 58050, Lv.1 -> 174150.
  assert.equal(familyLuckyWheelRoll(() => 0.6, 1).coins, 174150);
  assert.equal(familyLuckyWheelRoll(() => 0.6, 35).coins, 435375);
  // No level -> the base roll, as before.
  assert.equal(familyLuckyWheelRoll(() => 0).coins, 34830);
  assert.equal(familyLuckyWheelRoll(() => 0.999).coins, 217688);
});
