import { VEHICLE_ENTRY_CATALOG } from "./vehicle_entry_animals.js";

const readyDatabases = new WeakSet();

// Bubble and final frame artwork catalogs stay in parity with the mobile Store UI.
export const COSMETIC_CATALOG = [

  { id: "frame_golden_crown", kind: "frame", name: "Royal Crown", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 18, animation_type: "crown_shine", animation_ms: 2000 },
  { id: "frame_pink_heart", kind: "frame", name: "Love Heart", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 8, animation_type: "heart_pulse", animation_ms: 2000 },
  { id: "frame_blue_butterfly", kind: "frame", name: "Angel Wings", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 8, animation_type: "butterfly_wings", animation_ms: 2000 },
  { id: "frame_red_rose", kind: "frame", name: "Dark Rose", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 10, animation_type: "butterfly_wings", animation_ms: 2000 },
  { id: "frame_purple_star", kind: "frame", name: "Galaxy Star", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 10, animation_type: "petal_sparkle", animation_ms: 2000 },
  { id: "frame_golden_flower", kind: "frame", name: "Dragon Flame", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 12, animation_type: "ember_sparkle", animation_ms: 2000 },
  { id: "frame_pink_blossom", kind: "frame", name: "Ice Crystal", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 12, animation_type: "crystal_twinkle", animation_ms: 2000 },
  { id: "frame_blue_angel_crown", kind: "frame", name: "Ocean Pearl", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 14, animation_type: "crown_shine", animation_ms: 2000 },
  { id: "frame_red_black_royal_wings", kind: "frame", name: "Golden Dragon", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 16, animation_type: "wing_shimmer", animation_ms: 2000 },
  { id: "frame_purple_butterfly", kind: "frame", name: "Butterfly Dream", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 14, animation_type: "butterfly_wings", animation_ms: 2000 },
  { id: "frame_blue_magic_butterfly", kind: "frame", name: "Blue Magic Butterfly", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 10, animation_type: "butterfly_wings_flight", animation_ms: 2000 },
  { id: "frame_golden_butterfly_queen", kind: "frame", name: "Golden Butterfly", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 12, animation_type: "butterfly_wings_flight", animation_ms: 2000 },
  { id: "frame_purple_dream_butterfly", kind: "frame", name: "Purple Dream", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 14, animation_type: "butterfly_wings_flight", animation_ms: 2000 },
  { id: "frame_royal_love", kind: "frame", name: "Nature Flower", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 16, animation_type: "heart_pulse", animation_ms: 2000 },
  { id: "frame_green_nature", kind: "frame", name: "Phoenix Fire", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 8, animation_type: "ember_sparkle", animation_ms: 2000 },
  { id: "frame_neon_butterfly", kind: "frame", name: "Neon Butterfly", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 14, animation_type: "butterfly_wings_flight", animation_ms: 2000 },
  { id: "frame_crystal_aurora", kind: "frame", name: "Crystal Aurora", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 15, animation_type: "aurora_orbit", animation_ms: 2000 },
  { id: "frame_neon_comet", kind: "frame", name: "Neon Comet", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 16, animation_type: "comet_trail", animation_ms: 2000 },
  { id: "frame_rose_galaxy", kind: "frame", name: "Rose Galaxy", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 17, animation_type: "rose_orbit", animation_ms: 2000 },
  { id: "frame_solar_empress", kind: "frame", name: "Solar Empress", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 18, animation_type: "crown_radiance", animation_ms: 2000 },
  { id: "frame_emerald_dragon", kind: "frame", name: "Emerald Dragon", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 18, animation_type: "dragon_wings", animation_ms: 2000 },

  // Rocket-chest frames are inventory-only rewards. Their artwork aliases are
  // resolved by VipAnimatedFrame; the Worker grants them only after a chest claim.
  { id: "rocket_frame_aurora", kind: "frame", name: "Rocket Aurora", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 10, animation_type: "butterfly_wings_flight", animation_ms: 2000, reward_only: true },
  { id: "rocket_frame_neon_wings", kind: "frame", name: "Rocket Neon Wings", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 12, animation_type: "butterfly_wings_flight", animation_ms: 2000, reward_only: true },
  { id: "rocket_frame_golden_comet", kind: "frame", name: "Rocket Golden Comet", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 16, animation_type: "butterfly_wings_flight", animation_ms: 2000, reward_only: true },
  { id: "rocket_frame_purple_nova", kind: "frame", name: "Rocket Purple Nova", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 18, animation_type: "butterfly_wings_flight", animation_ms: 2000, reward_only: true },

  // Vehicle entries are the 14 animals (VIP5-18, tier 1-14) from
  // vehicle_entry_animals.js — the single authoritative vehicle set.
  // The old 7-car list (Starlight Coupe, Royal Chariot, Phoenix GT,
  // King of VIP, Neon Comet GT, Dragon Royal Chariot, Celestial
  // Phoenix) was superseded by Vinay on 2026-11-18. Members with an
  // old car equipped keep it as their active_vehicle_id; with no
  // video_key it falls back to the CustomPaint effect as before.
  ...VEHICLE_ENTRY_CATALOG,

  { id: "profile-card-royal-gold", kind: "profile_card", name: "Royal Gold Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "profile-card-pink-heart", kind: "profile_card", name: "Pink Heart Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "profile-card-crystal-star", kind: "profile_card", name: "Crystal Star Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 3 },
  { id: "profile-card-vip-queen", kind: "profile_card", name: "Queen Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 8 },
  { id: "profile-card-family-leader", kind: "profile_card", name: "Family Leader Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 10 },
  { id: "profile-card-birthday", kind: "profile_card", name: "Birthday Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "profile-card-winner", kind: "profile_card", name: "Winner Card", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 5 },

  { id: "ring-heart", kind: "ring", name: "Heart Ring", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "ring-crystal", kind: "ring", name: "Crystal Ring", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 3 },
  { id: "ring-royal", kind: "ring", name: "Royal Ring", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 8 },

  { id: "profile-bg-night", kind: "profile_background", name: "Night Royal", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "profile-bg-heart", kind: "profile_background", name: "Heart Glow", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 3 },
  { id: "profile-bg-diamond", kind: "profile_background", name: "Diamond Hall", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 8 },

  { id: "entry-golden-sports-car", kind: "entry", name: "Golden Sports Car", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "entry-angel-wings", kind: "entry", name: "Angel Wings", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 4 },
  { id: "entry-rose-love-castle", kind: "entry", name: "Rose Love Castle", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 6 },
  { id: "entry-royal-lion", kind: "entry", name: "Royal Lion", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 8 },
  { id: "entry-luxury-yacht", kind: "entry", name: "Luxury Yacht", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 10 },
  { id: "entry-princess-castle", kind: "entry", name: "Princess Castle", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 12 },
  { id: "entry-phoenix-fire", kind: "entry", name: "Phoenix Fire", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 14 },
  { id: "entry-diamond-ice", kind: "entry", name: "Diamond Ice", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 16 },
  { id: "entry-rocket-star", kind: "entry", name: "Rocket Star", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 17 },
  { id: "entry-winner-trophy", kind: "entry", name: "Winner Trophy", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 18 },

  { id: "bubble-gold", kind: "bubble", name: "Golden Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 1 },
  { id: "bubble-heart", kind: "bubble", name: "Heart Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 2 },
  { id: "bubble-king", kind: "bubble", name: "King Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 10 },
  { id: "bubble-dream", kind: "bubble", name: "Dream Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 4 },
  { id: "bubble-nature", kind: "bubble", name: "Nature Bubble", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 5 },
  { id: "bubble-dragon", kind: "bubble", name: "Dragon Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 8 },
  { id: "bubble-ice", kind: "bubble", name: "Ice Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 6 },
  { id: "bubble-sakura", kind: "bubble", name: "Sakura Bubble", price_coins: 0, min_vip_level: 0, duration_days: 30, tier: 5 },

  // Room themes (B5 fix, 2026-12-09): the Store "Room Theme" category
  // filters this catalog for kind 'theme' — with zero theme rows it was
  // empty. Same ids/names/prices as the in-room theme list
  // (_roomThemeStoreItems in room_screen.dart) so Store and room share
  // one theme identity. Official is first and free (Mr. Wrong,
  // 2026-12-06); paid themes last 7 days, like the in-room purchase.
  { id: "official", kind: "theme", name: "VybeD", price_coins: 0, min_vip_level: 0, duration_days: 0, tier: 1, sort_order: 1, description: "Welcome to the VybeD Family • Where Voices Connect • Meet New Friends — black dragon, red eyes, purple-gold." },
  { id: "halloween", kind: "theme", name: "Halloween", price_coins: 15000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 2 },
  { id: "star-girl", kind: "theme", name: "Star Girl", price_coins: 12000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 3 },
  { id: "knight-errant", kind: "theme", name: "Knight-errant", price_coins: 9000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 4 },
  { id: "voyage", kind: "theme", name: "Voyage sailing ship", price_coins: 6000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 5 },
  { id: "throne", kind: "theme", name: "Throne", price_coins: 3000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 6 },
  { id: "mystic-camel", kind: "theme", name: "Mystic Camel Trail", price_coins: 12000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 7 },
  { id: "giftbox", kind: "theme", name: "Giftbox Celebration", price_coins: 30000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 8 },
  { id: "heartbeat", kind: "theme", name: "Heartbeat Birthday", price_coins: 30000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 9 },
  { id: "blossom", kind: "theme", name: "Blossom Shore", price_coins: 3000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 10 },
  { id: "misty", kind: "theme", name: "Misty Tropic Lagoon", price_coins: 3000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 11 },
  { id: "oriental", kind: "theme", name: "Oriental Vintage Courtyard", price_coins: 6000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 12 },
  { id: "sapphire", kind: "theme", name: "Sapphire Noble Hall", price_coins: 6000000, min_vip_level: 0, duration_days: 7, tier: 1, sort_order: 13 },

// VybeD VIP 1-18 dedicated entrance nameplates and full profile cards.
];

const legacyKinds = new Set(["frame", "vehicle"]);

// Default VIP chat bubble (privilege from VIP2): when the Owner has
// not configured a chat_box for the level and the user has no equipped
// bubble, the level band's bubble shows automatically — same fallback
// pattern as the animal frame/entry/vehicle. asset_key stays empty so
// the app paints the restyled VipChatBubble for the style id.
const VIP_BUBBLE_BY_LEVEL = [
  null, null,
  "bubble-heart", "bubble-heart", "bubble-dream",
  "bubble-sakura", "bubble-ice", "bubble-nature",
  "bubble-dragon", "bubble-dragon",
  "bubble-king", "bubble-king", "bubble-king", "bubble-king",
  "bubble-king", "bubble-king", "bubble-king", "bubble-king",
  "bubble-king",
];

export function bubbleVisualForVipLevel(level) {
  const vipLevel = Number(level) || 0;
  if (vipLevel < 2 || vipLevel > 18) return null;
  const id = VIP_BUBBLE_BY_LEVEL[vipLevel];
  const item = COSMETIC_CATALOG.find((entry) => entry.id === id && entry.kind === "bubble");
  if (!item) return null;
  return {
    id: item.id, kind: "bubble", name: item.name,
    asset_key: "", video_key: "", glb_key: "",
    media_type: "", animation_type: "", animation_ms: 0,
  };
}

export async function ensureCosmeticsSchema(db) {
  if (readyDatabases.has(db)) return;
  await db.prepare(`CREATE TABLE IF NOT EXISTS user_cosmetics (
    user_id TEXT NOT NULL,
    item_id TEXT NOT NULL,
    kind TEXT NOT NULL CHECK (kind IN ('frame','vehicle')),
    acquired_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    active INTEGER NOT NULL DEFAULT 0 CHECK (active IN (0,1)),
    PRIMARY KEY (user_id, item_id),
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare("CREATE INDEX IF NOT EXISTS idx_user_cosmetics_active ON user_cosmetics(user_id, kind, active, expires_at)").run();

  // Non-legacy Tinni-style props live in a separate table so existing
  // installations keep their original frame/vehicle CHECK constraint safely.
  await db.prepare(`CREATE TABLE IF NOT EXISTS user_props (
    user_id TEXT NOT NULL,
    item_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    acquired_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    active INTEGER NOT NULL DEFAULT 0 CHECK (active IN (0,1)),
    PRIMARY KEY (user_id, item_id),
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare("CREATE INDEX IF NOT EXISTS idx_user_props_active ON user_props(user_id, kind, active, expires_at)").run();
  readyDatabases.add(db);
}

export function cosmeticUsesLegacyTable(kind) {
  return legacyKinds.has(String(kind));
}

export function cosmeticTableForKind(kind) {
  return cosmeticUsesLegacyTable(kind) ? "user_cosmetics" : "user_props";
}

export async function ownedCosmetics(db, userId, ts = Date.now()) {
  await ensureCosmeticsSchema(db);
  const legacy = await db.prepare(
    "SELECT item_id,kind,acquired_at,expires_at,active FROM user_cosmetics WHERE user_id=? AND expires_at>? ORDER BY acquired_at DESC"
  ).bind(userId, ts).all();
  const props = await db.prepare(
    "SELECT item_id,kind,acquired_at,expires_at,active FROM user_props WHERE user_id=? AND expires_at>? ORDER BY acquired_at DESC"
  ).bind(userId, ts).all();
  return [...(legacy.results ?? []), ...(props.results ?? [])]
    .sort((a,b)=>Number(b.acquired_at??0)-Number(a.acquired_at??0));
}
