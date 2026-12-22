import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const worker = await readFile(new URL("../src/index.js", import.meta.url), "utf8");
const catalog = await readFile(new URL("../src/gift_catalog.js", import.meta.url), "utf8");
const roomScreen = await readFile(
  new URL("../../mobile/lib/screens/room_screen.dart", import.meta.url),
  "utf8",
);
const pubspec = await readFile(
  new URL("../../mobile/pubspec.yaml", import.meta.url),
  "utf8",
);

test("SVGA gift: Rose SVGA comes from D1 now, not the hardcoded catalog", () => {
  // H5-only catalog (2026-12-07): Rose lives in D1 owner_catalog
  // (seeded), not in gift_catalog.js. The Worker maps svga_key from D1 rows.
  assert.doesNotMatch(catalog, /"id": "rose"/);
  assert.match(worker, /svga_key: String\(row\.data\?\.svga_key \?\? previous\.svga_key \?\? ""\)/);
});

test("SVGA gift: room gift-event feed carries svga_key to every viewer", () => {
  // The feed builds each event from the catalog gift, next to
  // video_key / glb_key, so receivers play the SVGA too.
  assert.match(worker, /svga_key:String\(gift\.svga_key \?\? gift\.svgaKey \?\? ""\)/);
});

test("SVGA gift: app plays SVGA full-screen for any gift with svga_key", () => {
  // All five playback dispatch sites check svga_key first (and exclude
  // dragons) — any gift with an svga_key plays the full-screen SVGA,
  // not just big gifts. Small gifts no longer fall through to the
  // centre-pause-fly effect when they have an svga_key. (3 original
  // sites + 2 parallel batch sites: the first bulk send and the combo
  // press, Mr. Wrong, 2026-12-07 — one SVGA dialog per gift per press,
  // not one per recipient.)
  const sites = roomScreen.match(/svgaKey\.isNotEmpty &&\s+!_isDragonGift\(/g) ?? [];
  // 2026-12-13 perf: bulk + combo share one optimistic helper site (5 -> 4).
  assert.equal(sites.length, 4, `expected 4 SVGA dispatch sites, got ${sites.length}`);
  assert.match(roomScreen, /_playGiftSvga\(/);
  assert.match(roomScreen, /Future<void> _playGiftSvga\(/);
  assert.match(roomScreen, /static const int _bigGiftCoinThreshold = 500000;/);
  assert.match(roomScreen, /bool _isBigGift\(Map<String, dynamic> gift\)/);
});

test("Lucky gift: niche se turant seat DP, hold nahi, 1/4 size, parda nahi", () => {
  // Mr. Wrong final 2026-12-19: Lucky gift send karte hi turant
  // niche se seat DP ki taraf, beech me rukna nahi (hold 0), normal
  // size chaudai karib 1/4, peeche background/yellow parda bilkul
  // nahi permanent remove. Bada Normal centre hold rakhta hai.
  const start = roomScreen.indexOf("Widget _buildSeatGiftImpactEffect(");
  assert.ok(start >= 0);
  const body = roomScreen.slice(start, start + 16000);
  assert.match(body, /final holdEnd = isGoldenTeaCup\s+\? 0\.86\s+: isDragon\s+\? 0\.67\s+: isLuckyGift\s+\? 0\.0\s+: 0\.55;/);
  assert.match(body, /final flight = value < holdEnd/);
  assert.match(body, /MediaQuery\.sizeOf\(context\)\.height \* \.30/);
  assert.match(body, /\(isGoldenTeaCup\s+\? \.86\s+: isDragon\s+\? \.85\s+: isLuckyGift\s+\? \.25\s+: \.62\)/);
  assert.doesNotMatch(roomScreen, /0x66FFD45A/);
});

test("Dragon gift: centre of the screen, wings flapping 2-3s, then to the DP", () => {
  // Vinay, 2026-11-22: the Dragon flies in the MIDDLE of the screen,
  // wings flapping, for 2-3 seconds, then flies to the receiver's DP.
  // It does NOT use the full-screen SVGA dialog.
  // (Golden Dragon was REMOVED from the catalog by Vinay, 2026-11-22,
  // so it is NOT in _dragonGiftIds anymore.)
  assert.match(roomScreen, /bool _isDragonGift\(Map<String, dynamic> gift\)/);
  assert.match(roomScreen, /'fire-dragon',/);
  assert.match(roomScreen, /'cosmic-dragon-palace',/);
  assert.doesNotMatch(roomScreen, /'golden-dragon',/);
  // All 5 dispatch sites exclude dragons from the full-screen dialog
  // (3 original + 2 parallel batch sites, Mr. Wrong, 2026-12-07).
  const dragonExclusions =
    roomScreen.match(/!_isDragonGift\((gift|displayGift)\)/g) ?? [];
  assert.equal(dragonExclusions.length, 4,
    `expected 4 dragon exclusions at the dispatch sites, got ${dragonExclusions.length}`);
  // Centre effect: dragon tween is 3s (2s hold + 1s flight) and the
  // clear timer is 3.2s; the dragon SVGA is BIG and loops so the wings
  // keep flapping while it flies to the DP; the dragon SHRINKS as it
  // flies to the DP (Vinay, 2026-11-22: "chota hoke chala jayega").
  const start = roomScreen.indexOf("Widget _buildSeatGiftImpactEffect(");
  assert.ok(start >= 0);
  const body = roomScreen.slice(start, start + 16000);
  assert.match(body, /milliseconds: isGoldenTeaCup\s+\? _goldenTeaCupShowMs\s+: isDragon\s+\? 3000\s+: isLuckyGift\s+\? 1100\s+: 2200/);
  assert.match(body, /\(isGoldenTeaCup\s+\? \.86\s+: isDragon\s+\? \.85\s+: isLuckyGift\s+\? \.25\s+: \.62\)/);
  assert.match(body, /loops: isDragon,/);
  assert.match(body, /isDragon\s+\? 1\.0 - flight \* 0\.8/);
  assert.match(roomScreen, /milliseconds: goldenTeaCupEffect\s+\? _goldenTeaCupShowMs \+ 200\s+: dragonEffect\s+\? 3400\s+: luckyEffect\s+\? 1300\s+: 2600/);
});

test("Gift jeevant: har gift bada, SVGA har price par", () => {
  // Mr. Wrong, 2026-12-17: chhota gift bhi bada dikhega, 20k gate gaya.
  const start = roomScreen.indexOf("Widget _buildSeatGiftImpactEffect(");
  assert.ok(start >= 0);
  const body = roomScreen.slice(start, start + 16000);
  assert.match(body, /final fullAnimation = svgaKey\.isNotEmpty;/);
  assert.doesNotMatch(body, /giftCost >= 20000/);
});

test("SVGA gift: playback is transparent and respects the Gift Effects toggle", () => {
  const start = roomScreen.indexOf("Future<void> _playGiftSvga(");
  assert.ok(start >= 0);
  const body = roomScreen.slice(start, start + 16000);
  // Transparent dialog: the room shows through behind the gift.
  assert.match(body, /barrierColor: Colors\.transparent/);
  assert.match(body, /backgroundColor: Colors\.transparent/);
  // Gift Effects off => no SVGA animation for this user.
  assert.match(body, /if \(!mounted \|\| !effectsEnabled \|\| !giftEffectsEnabled\) return;/);
  // Plays once, closes when done; falls back to the simple effect.
  assert.match(body, /SVGAEasyPlayer\(/);
  assert.match(body, /loops: false/);
  assert.match(body, /onFinished:/);
  assert.match(body, /_playGiftEffect\(gift, receiverId: receiverId\)/);
  // Dragon flies at the TOP of the screen (Vinay, 2026-11-22:
  // "Screen ke uper udega ye") — SVGA is top-aligned, not centred.
  assert.match(body, /Alignment\.topCenter/);
});

test("SVGA gift: app depends on a Dart-3-compatible SVGA player", () => {
  // svgaplayer_flutter 2.2.0 needs Dart <3.0.0 and cannot be used here
  // (app sdk >=3.12.0). flutter_svga is its active replacement.
  // (The name may appear in a comment explaining this; only a real
  // dependency entry counts.)
  assert.match(pubspec, /flutter_svga: \^0\.0\.14/);
  assert.doesNotMatch(pubspec, /^\s*svgaplayer_flutter:/m);
});
