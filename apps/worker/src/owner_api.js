import { normalizeRole } from "./role_policy.js";
import { ensureSupportSchema } from "./support_store.js";
import { adjustRoleWallet, ensureRoleWallet, roleWalletDetail } from "./role_wallets.js";
import { setUserPosition } from "./service_gateway.js";
import { COSMETIC_CATALOG } from "./cosmetics.js";
import { BASE_UNIQUE_ID_CATALOG } from "./unique_id_store.js";
import { VIP_LEVELS } from "./vip_policy.js";
import { ensureVipSchema, getVipStatus, createVipGrant } from "./vip_store.js";
import { deleteRoomRows } from "./room_cleanup.js";
import { ensureRoomPinSchema, setRoomPin } from "./room_pin.js";
import { feedbackListForOwner, crashListForOwner } from "./tinni_social.js";

const corsHeaders = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET,POST,PUT,DELETE,OPTIONS",
  "access-control-allow-headers": "authorization,content-type,x-file-key,x-gift-id,x-theme-id,x-banner-id,x-asset-id,x-asset-kind",
};

const json = (data, init = {}) =>
  new Response(JSON.stringify(data), {
    ...init,
    headers: {
      "content-type": "application/json; charset=utf-8",
      ...corsHeaders,
      ...(init.headers ?? {}),
    },
  });

const now = () => Date.now();
const id = () => crypto.randomUUID();
const encoder = new TextEncoder();
// The main owner's Gmail fingerprint lives in the Worker secret
// OWNER_GMAIL_SHA256 (sha256 of the Gmail), not in source (audit A9,
// 2026-11-20). Owner Google login 403s until the secret is set.
let schemaReady = false;

function bearerToken(request) {
  const value = String(request.headers.get("authorization") ?? "");
  return value.startsWith("Bearer ") ? value.slice(7).trim() : "";
}

async function bodyJson(request) {
  const value = await request.json();
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("invalid_json");
  return value;
}

async function sha256Hex(value) {
  const bytes = await crypto.subtle.digest("SHA-256", encoder.encode(String(value)));
  return [...new Uint8Array(bytes)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function base64UrlBytes(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

// Same HS256 minting as the main worker's LiveKit token path
// (index.js signJwt), kept local so owner_api stays self-contained.
async function signLiveKitJwt(secret, payload) {
  const head = base64UrlBytes(encoder.encode(JSON.stringify({ alg: "HS256", typ: "JWT" })));
  const body = base64UrlBytes(encoder.encode(JSON.stringify(payload)));
  const input = head + "." + body;
  const key = await crypto.subtle.importKey(
    "raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(input));
  return input + "." + base64UrlBytes(new Uint8Array(signature));
}

function randomHex(byteLength = 24) {
  const bytes = crypto.getRandomValues(new Uint8Array(byteLength));
  return [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

function hexBytes(value) {
  const clean = String(value ?? "").trim();
  if (!clean || clean.length % 2 !== 0 || !/^[0-9a-f]+$/i.test(clean)) {
    throw new Error("invalid_hex");
  }
  const bytes = new Uint8Array(clean.length / 2);
  for (let index = 0; index < bytes.length; index += 1) {
    bytes[index] = Number.parseInt(clean.slice(index * 2, index * 2 + 2), 16);
  }
  return bytes;
}

async function deriveStaffPasswordHash(password, saltHex, iterations = 120000) {
  const secret = String(password ?? "");
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "PBKDF2" },
    false,
    ["deriveBits"],
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: "PBKDF2",
      hash: "SHA-256",
      salt: hexBytes(saltHex),
      iterations,
    },
    key,
    256,
  );
  return [...new Uint8Array(bits)]
    .map((byte) => byte.toString(16).padStart(2, "0"))
    .join("");
}

function normalizeStaffEmail(value) {
  const raw = String(value ?? "").trim().toLowerCase();
  if (!raw) return "";
  const normalized = raw.endsWith("@googlemail.com")
    ? raw.slice(0, -"@googlemail.com".length) + "@gmail.com"
    : raw;
  return /^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@gmail\.com$/.test(normalized)
    ? normalized
    : "";
}

function validateStaffPassword(value) {
  const password = String(value ?? "");
  return password.length >= 8 && password.length <= 128;
}

async function issueStaffSession(db, staffId) {
  const token = "dvxs_" + randomHex(32);
  const tokenHash = await sha256Hex(token);
  const createdAt = now();
  const expiresAt = createdAt + 7 * 24 * 60 * 60 * 1000;
  await db.prepare(
    "INSERT INTO owner_staff_sessions(token_hash,staff_id,created_at,expires_at,last_used_at) VALUES(?,?,?,?,?)"
  ).bind(tokenHash, staffId, createdAt, expiresAt, createdAt).run();
  return { token, expires_at: expiresAt };
}

async function issueOwnerGoogleSession(db) {
  const token = "dvxo_" + randomHex(32);
  const tokenHash = await sha256Hex(token);
  const createdAt = now();
  const expiresAt = createdAt + 7 * 24 * 60 * 60 * 1000;
  await db.prepare(
    "INSERT INTO owner_login_sessions(token_hash,created_at,expires_at,last_used_at) VALUES(?,?,?,?)"
  ).bind(tokenHash, createdAt, expiresAt, createdAt).run();
  return { token, expires_at: expiresAt };
}

async function verifyOwnerGoogleIdToken(idToken, expectedAudience) {
  const audience = String(expectedAudience ?? "").trim();
  if (!audience) throw new Error("google_auth_not_configured");
  const token = String(idToken ?? "").trim();
  if (!token) throw new Error("google_id_token_required");

  const response = await fetch(
    "https://oauth2.googleapis.com/tokeninfo?id_token=" + encodeURIComponent(token),
    { headers: { accept: "application/json" } },
  );
  if (!response.ok) throw new Error("invalid_google_token");
  const claims = await response.json();
  if (String(claims.aud ?? "") !== audience) throw new Error("invalid_google_audience");
  const issuer = String(claims.iss ?? "");
  if (issuer !== "accounts.google.com" && issuer !== "https://accounts.google.com") {
    throw new Error("invalid_google_issuer");
  }
  const verified = claims.email_verified === true || String(claims.email_verified ?? "") === "true";
  if (!claims.email || !verified) throw new Error("google_email_not_verified");
  return claims;
}

async function loginMainOwnerWithGoogle(db, env, body) {
  let claims;
  try {
    claims = await verifyOwnerGoogleIdToken(body.id_token, env.GOOGLE_WEB_CLIENT_ID);
  } catch (error) {
    const code = String(error?.message ?? error);
    const status = code === "google_auth_not_configured" ? 503 : 401;
    return json({ ok: false, error: code }, { status });
  }

  const email = normalizeStaffEmail(claims.email);
  const emailHash = email ? await sha256Hex(email) : "";
  const ownerGmailHash = String(env.OWNER_GMAIL_SHA256 ?? "").trim();
  if (!email || !ownerGmailHash || emailHash !== ownerGmailHash) {
    return json({ ok: false, error: "owner_google_account_not_authorized" }, { status: 403 });
  }

  await db.prepare("DELETE FROM owner_login_sessions WHERE expires_at<=?").bind(now()).run();
  const session = await issueOwnerGoogleSession(db);
  return json({
    ok: true,
    token: session.token,
    expires_at: session.expires_at,
    actor: {
      type: "owner",
      id: "owner",
      name: "Platform Owner",
      role: "owner",
      permissions: ["*"],
    },
  });
}

function safeParse(value, fallback) {
  try {
    const parsed = JSON.parse(String(value ?? ""));
    return parsed == null ? fallback : parsed;
  } catch (_) {
    return fallback;
  }
}

function clampInt(value, min, max, fallback = min) {
  const parsed = Number(value);
  if (!Number.isFinite(parsed)) return fallback;
  return Math.max(min, Math.min(max, Math.trunc(parsed)));
}

// Vinay, 2026-11-22: staff NEVER send coins. users.wallet.adjust,
// users.role_wallet.adjust and treasury.send are owner-only on purpose
// and are deliberately NOT in this set — so the owner cannot grant them
// to staff, and any legacy grant is filtered out at session load
// (authenticate keeps only set members), which also hides the coin-send
// controls in the staff panel (the panel hides everything ungranted).
const STAFF_ASSIGNABLE_PERMISSIONS = new Set([
  "dashboard.view",
  "users.search","users.detail","users.name.edit","users.role.edit","users.vip.edit","users.public_id.change",
  "users.moderation","users.role_wallet.ban",
  "users.override.invisible","users.override.lock_bypass","users.wallet.ban","users.wallet.freeze","users.device.ban",
  "treasury.view",
  "economy.view","economy.coin_rate.edit",
  "messaging.view","messaging.send.selected","messaging.send.all",
  "tags.view","tags.apply","tags.remove",
  "rooms.view","rooms.edit","rooms.lock","rooms.ban","rooms.live","rooms.media","rooms.theme",
  "themes.global.view","themes.global.save","themes.global.remove",
  "roles.view","roles.save","roles.delete",
  "banners.view","banners.save","banners.delete",
  "games.view","games.configure",
  "policies.view","policies.save","policies.delete",
  "pricing.view","pricing.save","pricing.delete",
  "vip.view","vip.save","vip.reset",
  "gifts.view","gifts.save","gifts.remove",
  "assets.view","assets.save","assets.remove",
  "store.view","store.save","store.remove",
  "catalog.view","catalog.save","catalog.remove",
  "settings.view","settings.feature.voice","settings.feature.gifts","settings.feature.games",
  "settings.feature.messages","settings.feature.room_creation","settings.feature.aladdin_lamp",
  "settings.feature.red_pocket","settings.feature.friends_call","settings.feature.visitors","settings.maintenance",
  "announcements.view","announcements.save","announcements.delete",
  "support.view","support.reply","support.close",
  "feedback.view",
  "staff.view","staff.create","staff.permissions.edit","staff.toggle","staff.delete",
  "audit.view","audit.export"
]);

const PERMISSION_ALIASES = {
  "dashboard.view":["dashboard"],
  "users.search":["users.read"],
  "users.detail":["users.read"],
  "users.name.edit":["users.write"],
  "users.role.edit":["users.write"],
  "users.vip.edit":["users.write"],
  "users.public_id.change":["users.write"],
  "users.moderation":["users.moderate","users.write"],
  "users.wallet.adjust":["wallet.write"],
  "users.role_wallet.adjust":["wallet.write"],
  "users.role_wallet.ban":["wallet.write"],
  "users.override.invisible":["users.override"],
  "users.override.lock_bypass":["users.override"],
  "users.wallet.ban":["users.override"],
  "users.wallet.freeze":["users.override","wallet.freeze"],
  "users.device.ban":["users.device"],
  "treasury.view":["treasury.read"],
  "treasury.send":["treasury.write"],
  "economy.view":["economy.read"],
  "economy.coin_rate.edit":["economy.write"],
  "messaging.view":["messaging.read"],
  "messaging.send.selected":["messaging.write"],
  "messaging.send.all":["messaging.write"],
  "tags.view":["messaging.read"],
  "tags.apply":["tags.write"],
  "tags.remove":["tags.write"],
  "rooms.view":["rooms.read"],
  "rooms.edit":["rooms.write"],
  "rooms.lock":["rooms.write"],
  "rooms.ban":["rooms.write"],
  "rooms.live":["rooms.live"],
  "rooms.media":["rooms.media"],
  "rooms.theme":["rooms.theme"],
  "themes.global.view":["catalog.read"],
  "themes.global.save":["catalog.write"],
  "themes.global.remove":["catalog.write"],
  "roles.view":["roles.read"],
  "roles.save":["roles.write"],
  "roles.delete":["roles.write"],
  "banners.view":["banners.read"],
  "banners.save":["banners.write"],
  "banners.delete":["banners.write"],
  "games.view":["games.read"],
  "games.configure":["games.write"],
  "policies.view":["policies.read"],
  "policies.save":["policies.write"],
  "policies.delete":["policies.write"],
  "pricing.view":["policies.read"],
  "pricing.save":["policies.write"],
  "pricing.delete":["policies.write"],
  "vip.view":["catalog.read"],
  "vip.save":["catalog.write"],
  "vip.reset":["catalog.write"],
  "gifts.view":["catalog.read"],
  "gifts.save":["catalog.write"],
  "gifts.remove":["catalog.write"],
  "assets.view":["catalog.read"],
  "assets.save":["catalog.write"],
  "assets.remove":["catalog.write"],
  "store.view":["catalog.read"],
  "store.save":["catalog.write"],
  "store.remove":["catalog.write"],
  "catalog.view":["catalog.read"],
  "catalog.save":["catalog.write"],
  "catalog.remove":["catalog.write"],
  "settings.view":["settings.read"],
  "settings.feature.voice":["settings.write"],
  "settings.feature.gifts":["settings.write"],
  "settings.feature.games":["settings.write"],
  "settings.feature.messages":["settings.write"],
  "settings.feature.room_creation":["settings.write"],
  "settings.feature.aladdin_lamp":["settings.write"],
  "settings.feature.red_pocket":["settings.write"],
  "settings.feature.friends_call":["settings.write"],
  "settings.feature.visitors":["settings.write"],
  "settings.maintenance":["settings.write"],
  "announcements.view":["announcements.read"],
  "announcements.save":["announcements.write"],
  "announcements.delete":["announcements.write"],
  "support.view":["support.read"],
  "support.reply":["support.write"],
  "support.close":["support.write"],
  "feedback.view":["feedback.read"],
  "staff.view":["staff.read"],
  "staff.create":["staff.write"],
  "staff.permissions.edit":["staff.write"],
  "staff.toggle":["staff.write"],
  "staff.delete":["staff.write"],
  "audit.view":["audit.read"],
  "audit.export":["audit.read"]
};

function permissionAliases(permission){
  return PERMISSION_ALIASES[permission] ?? [];
}

function can(actor, permission) {
  if (!actor) return false;
  if (actor.type === "owner" || actor.permissions.includes("*")) return true;
  if (actor.permissions.includes(permission)) return true;
  return permissionAliases(permission).some((legacy) => actor.permissions.includes(legacy));
}

function requirePermission(actor, permission) {
  if (!can(actor, permission)) {
    const error = new Error("forbidden");
    error.status = 403;
    throw error;
  }
}

function sanitizeStaffPermissions(actor, input) {
  const requested = Array.isArray(input) ? [...new Set(input.map(String))] : [];
  const invalid = requested.filter((permission) => !STAFF_ASSIGNABLE_PERMISSIONS.has(permission));
  if (invalid.length) {
    const error = new Error("invalid_staff_permission");
    error.status = 400;
    throw error;
  }
  if (actor.type !== "owner") {
    const elevated = requested.filter((permission) => !can(actor, permission));
    if (elevated.length) {
      const error = new Error("cannot_grant_unowned_permission");
      error.status = 403;
      throw error;
    }
  }
  return requested;
}

async function ownerVipRule(db,level){
  const base=VIP_LEVELS[Number(level)-1] ?? null;
  if(!base)return null;
  try{
    const row=await db.prepare(
      "SELECT name,enabled,json_data FROM owner_catalog WHERE kind='vip_rule' AND id=? LIMIT 1"
    ).bind(String(level)).first();
    if(!row)return {...base,enabled:true,name:"VIP "+level};
    const data=safeParse(row.json_data,{});
    const days=Number(data.validity_days ?? base.days);
    return {
      ...base,
      enabled:Number(row.enabled ?? 1)!==0,
      name:String(row.name ?? ("VIP "+level)),
      days:Number.isSafeInteger(days)&&days>=1&&days<=3650?days:base.days,
    };
  }catch(error){
    if(String(error?.message ?? error).includes("no such table"))return {...base,enabled:true,name:"VIP "+level};
    throw error;
  }
}

async function ensureOwnerSchema(db) {
  if (schemaReady) return;
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      public_id TEXT,
      display_name TEXT NOT NULL DEFAULT '',
      avatar_key TEXT,
      role TEXT NOT NULL DEFAULT 'user' CHECK (role IN ('user','room_owner','room_admin','moderator','coin_seller','merchant','platform_owner')),
      coins INTEGER NOT NULL DEFAULT 0 CHECK (coins >= 0),
      diamonds INTEGER NOT NULL DEFAULT 0 CHECK (diamonds >= 0),
      vip_level INTEGER NOT NULL DEFAULT 0 CHECK (vip_level >= 0),
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS rooms (
      id TEXT PRIMARY KEY,
      owner_user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      seat_count INTEGER NOT NULL DEFAULT 12 CHECK (seat_count BETWEEN 8 AND 42),
      locked INTEGER NOT NULL DEFAULT 0 CHECK (locked IN (0,1)),
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (owner_user_id) REFERENCES users(id)
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS room_members (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      seat_index INTEGER,
      mic_muted INTEGER NOT NULL DEFAULT 1 CHECK (mic_muted IN (0,1)),
      joined_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS room_messages (
      id TEXT PRIMARY KEY,
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      text TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS direct_messages (
      id TEXT PRIMARY KEY,
      sender_user_id TEXT NOT NULL,
      receiver_user_id TEXT NOT NULL,
      text TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      read_at INTEGER,
      FOREIGN KEY (sender_user_id) REFERENCES users(id) ON DELETE CASCADE,
      FOREIGN KEY (receiver_user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS direct_message_images (
      message_id TEXT PRIMARY KEY,
      image_key TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (message_id) REFERENCES direct_messages(id) ON DELETE CASCADE
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_dm_sender_time ON direct_messages(sender_user_id, created_at DESC)"),

    db.prepare(`CREATE TABLE IF NOT EXISTS wallet_ledger (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      amount INTEGER NOT NULL,
      balance_after INTEGER NOT NULL,
      reference_id TEXT,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS gift_events (
      id TEXT PRIMARY KEY,
      room_id TEXT,
      sender_user_id TEXT NOT NULL,
      receiver_user_id TEXT NOT NULL,
      gift_id TEXT NOT NULL,
      coin_cost INTEGER NOT NULL CHECK (coin_cost > 0),
      count INTEGER NOT NULL DEFAULT 1 CHECK (count > 0),
      lucky_multiplier INTEGER NOT NULL DEFAULT 0,
      lucky_win_coins INTEGER NOT NULL DEFAULT 0,
      idempotency_key TEXT,
      created_at INTEGER NOT NULL,
      FOREIGN KEY (sender_user_id) REFERENCES users(id) ON DELETE CASCADE,
      FOREIGN KEY (receiver_user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS game_bets (
      id TEXT PRIMARY KEY,
      game_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      stake INTEGER NOT NULL CHECK (stake > 0),
      result TEXT NOT NULL,
      payout INTEGER NOT NULL DEFAULT 0 CHECK (payout >= 0),
      created_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_rooms_owner ON rooms(owner_user_id)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_room_members_room ON room_members(room_id)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_room_messages_room_time ON room_messages(room_id, created_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_dm_receiver_time ON direct_messages(receiver_user_id, created_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_wallet_user_time ON wallet_ledger(user_id, created_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_gifts_receiver_time ON gift_events(receiver_user_id, created_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_game_bets_user_time ON game_bets(user_id, created_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_public_id_history (
      user_id TEXT NOT NULL,
      public_id TEXT NOT NULL,
      changed_at INTEGER NOT NULL,
      changed_by TEXT NOT NULL,
      PRIMARY KEY (user_id, public_id)
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_old_public_id ON owner_public_id_history(public_id)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_controls (
      user_id TEXT PRIMARY KEY,
      status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','suspended','banned')),
      muted_until INTEGER,
      banned_until INTEGER,
      note TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_settings (
      key TEXT PRIMARY KEY,
      value_json TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_price_overrides (
      user_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      item_id TEXT NOT NULL DEFAULT '*',
      price_coins INTEGER,
      free INTEGER NOT NULL DEFAULT 0 CHECK(free IN (0,1)),
      duration_days INTEGER,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY(user_id,kind,item_id)
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_user_price_override_kind ON owner_user_price_overrides(kind,user_id,updated_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_catalog (
      kind TEXT NOT NULL,
      id TEXT NOT NULL,
      name TEXT NOT NULL,
      enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0,1)),
      sort_order INTEGER NOT NULL DEFAULT 0,
      price_coins INTEGER NOT NULL DEFAULT 0 CHECK (price_coins >= 0),
      country TEXT NOT NULL DEFAULT '',
      json_data TEXT NOT NULL DEFAULT '{}',
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (kind, id)
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_staff (
      id TEXT PRIMARY KEY,
      display_name TEXT NOT NULL,
      role TEXT NOT NULL CHECK (role IN ('super_admin','admin','manager','moderator')),
      token_hash TEXT NOT NULL UNIQUE,
      email TEXT NOT NULL DEFAULT '',
      password_salt TEXT NOT NULL DEFAULT '',
      password_hash TEXT NOT NULL DEFAULT '',
      password_iterations INTEGER NOT NULL DEFAULT 120000,
      permissions_json TEXT NOT NULL DEFAULT '[]',
      enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0,1)),
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      last_used_at INTEGER,
      token_expires_at INTEGER
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_staff_login_attempts (
      email TEXT PRIMARY KEY,
      attempts INTEGER NOT NULL DEFAULT 0,
      locked_until INTEGER,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_staff_sessions (
      token_hash TEXT PRIMARY KEY,
      staff_id TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL,
      last_used_at INTEGER NOT NULL,
      FOREIGN KEY (staff_id) REFERENCES owner_staff(id) ON DELETE CASCADE
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_staff_sessions_staff ON owner_staff_sessions(staff_id,expires_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_login_sessions (
      token_hash TEXT PRIMARY KEY,
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL,
      last_used_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_audit (
      id TEXT PRIMARY KEY,
      actor_type TEXT NOT NULL,
      actor_id TEXT NOT NULL,
      action TEXT NOT NULL,
      target_type TEXT NOT NULL,
      target_id TEXT NOT NULL,
      summary TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_announcements (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      enabled INTEGER NOT NULL DEFAULT 1 CHECK (enabled IN (0,1)),
      starts_at INTEGER,
      ends_at INTEGER,
      country TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_treasury (
      id TEXT PRIMARY KEY,
      balance INTEGER NOT NULL DEFAULT 0 CHECK (balance >= 0),
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_treasury_ledger (
      id TEXT PRIMARY KEY,
      amount INTEGER NOT NULL,
      balance_after INTEGER NOT NULL CHECK (balance_after >= 0),
      kind TEXT NOT NULL,
      target_user_id TEXT,
      actor_id TEXT NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_treasury_ledger_time ON owner_treasury_ledger(created_at DESC)"),
    // Treasury send idempotency (Wallet audit H1, 2026-11-22): a
    // double-click / retry of a treasury send used to pay the user
    // twice. The owner panel sends one key per click; a retry with
    // the same key returns the stored result instead of a second send.
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_treasury_idempotency (
      idempotency_key TEXT PRIMARY KEY,
      actor_id TEXT NOT NULL,
      target_user_id TEXT NOT NULL,
      amount INTEGER NOT NULL,
      result_json TEXT,
      created_at INTEGER NOT NULL
    )`),
    db.prepare("INSERT OR IGNORE INTO owner_treasury (id, balance, updated_at) VALUES ('main', 0, ?)").bind(now()),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_catalog_kind ON owner_catalog(kind, sort_order, updated_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_audit_time ON owner_audit(created_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_announcements_time ON owner_announcements(updated_at DESC)"),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.voice', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.gifts', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.games', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.messages', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.room_creation', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.aladdin_lamp', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.red_pocket', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.friends_call', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('feature.visitors', '{\"enabled\":true}', ?)").bind(now()),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_notifications (
      id TEXT PRIMARY KEY,
      kind TEXT NOT NULL DEFAULT 'platform',
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      user_id TEXT,
      read_at INTEGER,
      created_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_notifications_time ON owner_notifications(created_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_overrides (
      user_id TEXT PRIMARY KEY,
      invisible_id INTEGER NOT NULL DEFAULT 0 CHECK(invisible_id IN (0,1)),
      locked_room_bypass INTEGER NOT NULL DEFAULT 0 CHECK(locked_room_bypass IN (0,1)),
      wallet_frozen INTEGER NOT NULL DEFAULT 0 CHECK(wallet_frozen IN (0,1)),
      wallet_banned INTEGER NOT NULL DEFAULT 0 CHECK(wallet_banned IN (0,1)),
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_room_controls (
      room_id TEXT PRIMARY KEY,
      banned INTEGER NOT NULL DEFAULT 0 CHECK(banned IN (0,1)),
      note TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_device_bans (
      device_key TEXT PRIMARY KEY,
      user_id TEXT,
      banned INTEGER NOT NULL DEFAULT 1 CHECK(banned IN (0,1)),
      note TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_device_bans_user ON owner_device_bans(user_id,updated_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_devices (
      device_key TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      last_seen_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_user_devices_user ON owner_user_devices(user_id,last_seen_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_tags (
      user_id TEXT NOT NULL,
      tag_id TEXT NOT NULL,
      name TEXT NOT NULL,
      color TEXT NOT NULL DEFAULT '#FFD54F',
      kind TEXT NOT NULL DEFAULT 'custom',
      designation TEXT NOT NULL DEFAULT '',
      background_color TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY(user_id,tag_id)
    )`),
    // Role tags only (Vinay, 2026-11-23): the old custom / V Official
    // text tags are gone — the Owner Panel assigns one of the six
    // role-tag images per ID. Drop any pre-existing non-role-tag rows.
    db.prepare("DELETE FROM owner_user_tags WHERE kind <> 'role_tag'"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_user_tags_kind ON owner_user_tags(kind,designation,updated_at DESC)"),
    db.prepare(`CREATE TRIGGER IF NOT EXISTS owner_wallet_freeze_guard
      BEFORE UPDATE OF coins ON users
      WHEN NEW.coins < OLD.coins
       AND EXISTS(
         SELECT 1 FROM owner_user_overrides o
          WHERE o.user_id=OLD.id AND o.wallet_frozen=1
       )
      BEGIN
        SELECT RAISE(ABORT,'wallet_frozen');
      END`),
    db.prepare(`CREATE TABLE IF NOT EXISTS room_images (
      room_id TEXT PRIMARY KEY,
      image_key TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS room_settings (
      room_id TEXT PRIMARY KEY,
      announcement TEXT NOT NULL DEFAULT '',
      theme_id TEXT NOT NULL DEFAULT 'dark',
      group_pk_enabled INTEGER NOT NULL DEFAULT 0,
      welcome_image_key TEXT NOT NULL DEFAULT '',
      party_mode TEXT NOT NULL DEFAULT 'Friends-making Party',
      room_mode TEXT NOT NULL DEFAULT 'voice',
      seat_theme_id TEXT NOT NULL DEFAULT 'royal-gold',
      mic_mode TEXT NOT NULL DEFAULT 'free',
      public_screen_enabled INTEGER NOT NULL DEFAULT 1,
      lock_password_hash TEXT NOT NULL DEFAULT '',
      lock_password_code TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS room_custom_themes (
      id TEXT PRIMARY KEY,
      room_id TEXT NOT NULL,
      owner_user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      asset_key TEXT NOT NULL,
      price_coins INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      expires_at INTEGER
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS push_devices (
      token TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      device_key TEXT NOT NULL DEFAULT '',
      platform TEXT NOT NULL DEFAULT 'android',
      enabled INTEGER NOT NULL DEFAULT 1,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_push_devices_owner_user ON push_devices(user_id,updated_at DESC)"),
    db.prepare(`INSERT OR IGNORE INTO users
      (id,public_id,display_name,role,coins,diamonds,vip_level,created_at,updated_at)
      VALUES('darkvibex_official',NULL,'VybeD Official','platform_owner',0,0,0,?,?)`).bind(now(),now()),
    db.prepare("INSERT OR IGNORE INTO owner_settings (key, value_json, updated_at) VALUES ('maintenance', '{\"enabled\":false,\"message\":\"\"}', ?)").bind(now()),
  ]);
  try {
    const staffInfo = await db.prepare("PRAGMA table_info(owner_staff)").all();
    const staffColumns = new Set((staffInfo.results ?? []).map((row) => String(row.name ?? "")));
    const staffAdditions = [
      ["email", "TEXT NOT NULL DEFAULT ''"],
      ["password_salt", "TEXT NOT NULL DEFAULT ''"],
      ["password_hash", "TEXT NOT NULL DEFAULT ''"],
      ["password_iterations", "INTEGER NOT NULL DEFAULT 120000"],
      ["token_expires_at", "INTEGER"],
    ];
    for (const [name, definition] of staffAdditions) {
      if (!staffColumns.has(name)) {
        await db.prepare(`ALTER TABLE owner_staff ADD COLUMN ${name} ${definition}`).run();
      }
    }
    // Legacy one-time staff tokens (audit A2, 2026-11-20): staff created
    // before password login have no password, so their legacy token gets
    // 7 days from this migration, then only password login works. Staff
    // with a password set get no grace — the legacy token is dead for
    // them at once. New staff rows never use the legacy path: their
    // token_hash is a random value nobody knows (createStaff below).
    await db.prepare(
      "UPDATE owner_staff SET token_expires_at=? WHERE token_expires_at IS NULL AND password_hash=''"
    ).bind(now() + 7 * 24 * 60 * 60 * 1000).run();
    await db.prepare("CREATE UNIQUE INDEX IF NOT EXISTS idx_owner_staff_email ON owner_staff(email) WHERE email <> ''").run();
  } catch (_) {}
  try {
    const overrideInfo=await db.prepare("PRAGMA table_info(owner_user_overrides)").all();
    const overrideColumns=new Set((overrideInfo.results ?? []).map(row=>String(row.name ?? "")));
    if(!overrideColumns.has("wallet_banned")){
      await db.prepare("ALTER TABLE owner_user_overrides ADD COLUMN wallet_banned INTEGER NOT NULL DEFAULT 0").run();
    }
  } catch (_) {}
  await db.prepare(`CREATE TRIGGER IF NOT EXISTS owner_wallet_ban_guard
    BEFORE UPDATE OF coins, diamonds ON users
    WHEN (NEW.coins <> OLD.coins OR NEW.diamonds <> OLD.diamonds)
     AND EXISTS(
       SELECT 1 FROM owner_user_overrides o
        WHERE o.user_id=OLD.id AND o.wallet_banned=1
     )
    BEGIN
      SELECT RAISE(ABORT,'wallet_banned');
    END`).run();
  try {
    const pushInfo = await db.prepare("PRAGMA table_info(push_devices)").all();
    const pushColumns = new Set((pushInfo.results ?? []).map((row) => String(row.name ?? "")));
    if (!pushColumns.has("device_key")) {
      await db.prepare("ALTER TABLE push_devices ADD COLUMN device_key TEXT NOT NULL DEFAULT ''").run();
    }
  } catch (_) {}
  try {
    const roomSettingsInfo = await db.prepare("PRAGMA table_info(room_settings)").all();
    const roomSettingsColumns = new Set((roomSettingsInfo.results ?? []).map((row) => String(row.name ?? "")));
    const roomSettingsAdditions = [
      ["announcement", "TEXT NOT NULL DEFAULT ''"],
      ["theme_id", "TEXT NOT NULL DEFAULT 'dark'"],
      ["group_pk_enabled", "INTEGER NOT NULL DEFAULT 0"],
      ["welcome_image_key", "TEXT NOT NULL DEFAULT ''"],
      ["party_mode", "TEXT NOT NULL DEFAULT 'Friends-making Party'"],
      ["room_mode", "TEXT NOT NULL DEFAULT 'voice'"],
      ["seat_theme_id", "TEXT NOT NULL DEFAULT 'royal-gold'"],
      ["mic_mode", "TEXT NOT NULL DEFAULT 'free'"],
      ["public_screen_enabled", "INTEGER NOT NULL DEFAULT 1"],
      ["lock_password_hash", "TEXT NOT NULL DEFAULT ''"],
      ["lock_password_code", "TEXT NOT NULL DEFAULT ''"],
      ["updated_at", "INTEGER NOT NULL DEFAULT 0"],
    ];
    for (const [name, definition] of roomSettingsAdditions) {
      if (!roomSettingsColumns.has(name)) {
        await db.prepare(`ALTER TABLE room_settings ADD COLUMN ${name} ${definition}`).run();
      }
    }
  } catch (_) {}
  const userInfo = await db.prepare("PRAGMA table_info(users)").all();
  const userColumns = new Set((userInfo.results ?? []).map((row) => String(row.name ?? "")));
  if (!userColumns.has("public_id")) {
    await db.prepare("ALTER TABLE users ADD COLUMN public_id TEXT").run();
  }
  await db.prepare("CREATE UNIQUE INDEX IF NOT EXISTS idx_owner_users_public_id ON users(public_id) WHERE public_id IS NOT NULL AND public_id <> ''").run();
  schemaReady = true;
}

async function authenticate(request, env, db) {
  const supplied = bearerToken(request);
  if (!supplied) return null;

  const ownerToken = String(env.OWNER_ADMIN_TOKEN ?? "").trim();
  if (ownerToken && supplied === ownerToken) {
    return { type: "owner", id: "owner", name: "Platform Owner", role: "owner", permissions: ["*"] };
  }

  const hash = await sha256Hex(supplied);
  const ownerSession = await db.prepare(
    "SELECT token_hash FROM owner_login_sessions WHERE token_hash=? AND expires_at>? LIMIT 1"
  ).bind(hash, now()).first();
  if (ownerSession) {
    await db.prepare("UPDATE owner_login_sessions SET last_used_at=? WHERE token_hash=?")
      .bind(now(), hash).run();
    return { type: "owner", id: "owner", name: "Platform Owner", role: "owner", permissions: ["*"] };
  }

  const session = await db.prepare(
    `SELECT s.staff_id, st.display_name, st.role, st.permissions_json
       FROM owner_staff_sessions s
       JOIN owner_staff st ON st.id=s.staff_id
      WHERE s.token_hash=? AND s.expires_at>? AND st.enabled=1
      LIMIT 1`
  ).bind(hash, now()).first();
  if (session) {
    const explicit = safeParse(session.permissions_json, []);
    const permissions = Array.isArray(explicit) ? explicit.map(String).filter((permission) => STAFF_ASSIGNABLE_PERMISSIONS.has(permission) || permission === "*") : [];
    const ts = now();
    await db.batch([
      db.prepare("UPDATE owner_staff_sessions SET last_used_at=? WHERE token_hash=?").bind(ts, hash),
      db.prepare("UPDATE owner_staff SET last_used_at=?,updated_at=? WHERE id=?").bind(ts, ts, session.staff_id),
    ]);
    return {
      type: "staff",
      id: session.staff_id,
      name: session.display_name,
      role: session.role,
      permissions,
    };
  }

  // Legacy one-time staff tokens continue to work for panels created before
  // Gmail/password login was enabled — but only inside a 7-day grace window
  // set at migration (audit A2, 2026-11-20): a leaked legacy token must not
  // work forever. New staff panels do not expose such a token, and their
  // token_expires_at stays NULL, so this path never accepts them.
  const staff = await db.prepare(
    "SELECT id, display_name, role, permissions_json FROM owner_staff WHERE token_hash = ? AND enabled = 1 AND token_expires_at IS NOT NULL AND token_expires_at > ? LIMIT 1"
  ).bind(hash, now()).first();
  if (!staff) return null;

  const explicit = safeParse(staff.permissions_json, []);
  const permissions = Array.isArray(explicit)
    ? explicit.map(String).filter((permission) => STAFF_ASSIGNABLE_PERMISSIONS.has(permission) || permission === "*")
    : [];
  await db.prepare("UPDATE owner_staff SET last_used_at = ?, updated_at = ? WHERE id = ?")
    .bind(now(), now(), staff.id).run();
  return { type: "staff", id: staff.id, name: staff.display_name, role: staff.role, permissions };
}

// Staff password login throttling (audit A3, 2026-11-20): 5 wrong attempts
// lock the email for 15 minutes. Attempts are counted per email — including
// unknown emails, so a failed login never reveals whether the account exists.
const MAX_STAFF_LOGIN_ATTEMPTS = 5;
const STAFF_LOGIN_LOCK_MS = 15 * 60 * 1000;

async function recordStaffLoginFailure(db, email) {
  const ts = now();
  const row = await db.prepare(
    "SELECT attempts FROM owner_staff_login_attempts WHERE email=?"
  ).bind(email).first();
  const attempts = Number(row?.attempts ?? 0) + 1;
  const lockedUntil = attempts >= MAX_STAFF_LOGIN_ATTEMPTS ? ts + STAFF_LOGIN_LOCK_MS : null;
  await db.prepare(
    `INSERT INTO owner_staff_login_attempts(email,attempts,locked_until,updated_at) VALUES(?,?,?,?)
     ON CONFLICT(email) DO UPDATE SET attempts=excluded.attempts,locked_until=excluded.locked_until,updated_at=excluded.updated_at`
  ).bind(email, attempts, lockedUntil, ts).run();
}

async function loginStaffWithPassword(db, body) {
  const email = normalizeStaffEmail(body.email);
  const password = String(body.password ?? "");
  if (!email || !password) {
    return json({ ok: false, error: "invalid_email_or_password" }, { status: 401 });
  }
  const attempt = await db.prepare(
    "SELECT attempts,locked_until FROM owner_staff_login_attempts WHERE email=?"
  ).bind(email).first();
  if (attempt && Number(attempt.locked_until ?? 0) > now()) {
    return json({
      ok: false,
      error: "too_many_attempts",
      retry_after_seconds: Math.ceil((Number(attempt.locked_until) - now()) / 1000),
    }, { status: 429 });
  }
  if (attempt && Number(attempt.locked_until ?? 0) > 0 && Number(attempt.locked_until) <= now()) {
    // Lock expired: a fresh window starts instead of re-locking on one miss.
    await db.prepare("DELETE FROM owner_staff_login_attempts WHERE email=?").bind(email).run();
  }
  const fail = async () => {
    await recordStaffLoginFailure(db, email);
    return json({ ok: false, error: "invalid_email_or_password" }, { status: 401 });
  };
  const staff = await db.prepare(
    `SELECT id,display_name,role,permissions_json,password_salt,password_hash,password_iterations,enabled
       FROM owner_staff
      WHERE email=? LIMIT 1`
  ).bind(email).first();
  if (!staff || Number(staff.enabled) !== 1 || !staff.password_salt || !staff.password_hash) {
    return fail();
  }
  const iterations = Math.max(10000, Number(staff.password_iterations ?? 120000));
  const derived = await deriveStaffPasswordHash(password, String(staff.password_salt), iterations);
  if (derived !== String(staff.password_hash)) {
    return fail();
  }
  await db.prepare("DELETE FROM owner_staff_login_attempts WHERE email=?").bind(email).run();
  await db.prepare("DELETE FROM owner_staff_sessions WHERE expires_at<=?").bind(now()).run();
  const session = await issueStaffSession(db, staff.id);
  const explicit = safeParse(staff.permissions_json, []);
  const permissions = Array.isArray(explicit)
    ? explicit.map(String).filter((permission) => STAFF_ASSIGNABLE_PERMISSIONS.has(permission))
    : [];
  await db.prepare("UPDATE owner_staff SET last_used_at=?,updated_at=? WHERE id=?")
    .bind(now(), now(), staff.id).run();
  return json({
    ok: true,
    token: session.token,
    expires_at: session.expires_at,
    actor: {
      type: "staff",
      id: staff.id,
      name: staff.display_name,
      role: staff.role,
      permissions,
    },
  });
}

async function audit(db, actor, action, targetType, targetId, summary = "") {
  await db.prepare(
    "INSERT INTO owner_audit (id, actor_type, actor_id, action, target_type, target_id, summary, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"
  ).bind(id(), actor.type, actor.id, action, targetType, String(targetId ?? ""), String(summary ?? "").slice(0, 300), now()).run();
}

// Idempotency for wallet adjust + treasury add/deduct (2026-12-13):
// same table/pattern as treasury send — panel sends one key per
// click, a replay returns the stored result with duplicate:true
// instead of deducting/crediting twice. Keys are namespaced by the
// caller so different actions never collide.
async function claimIdempotency(db, key, actorId, targetId, amount, ts) {
  if (!key) return null;
  const prior = await db.prepare(
    "SELECT result_json,created_at FROM owner_treasury_idempotency WHERE idempotency_key=?"
  ).bind(key).first();
  if (prior?.result_json) {
    try { return { duplicate: true, ...JSON.parse(String(prior.result_json)) }; } catch (_) {}
  }
  if (prior && ts - Number(prior.created_at ?? 0) < 60000) {
    return { inProgress: true };
  }
  await db.prepare(
    "INSERT OR REPLACE INTO owner_treasury_idempotency(idempotency_key,actor_id,target_user_id,amount,created_at) VALUES(?,?,?,?,?)"
  ).bind(key, actorId, targetId, amount, ts).run();
  return null;
}
async function completeIdempotency(db, key, response) {
  if (!key) return;
  await db.prepare(
    "UPDATE owner_treasury_idempotency SET result_json=? WHERE idempotency_key=?"
  ).bind(JSON.stringify(response), key).run();
}
async function releaseIdempotency(db, key) {
  if (!key) return;
  await db.prepare("DELETE FROM owner_treasury_idempotency WHERE idempotency_key=?").bind(key).run();
}

async function getUserDetails(db, userId) {
  const user = await db.prepare(
    `SELECT u.id, u.public_id, u.display_name, u.role, u.coins, u.diamonds, u.vip_level, u.avatar_key, u.created_at, u.updated_at,
            COALESCE(c.status, 'active') AS status, c.muted_until, c.banned_until, COALESCE(c.note, '') AS moderation_note
       FROM users u
       LEFT JOIN owner_user_controls c ON c.user_id = u.id
      WHERE u.id = ?`
  ).bind(userId).first();
  if (!user) return null;
  const ledger = await db.prepare(
    "SELECT id, kind, amount, balance_after, reference_id, created_at FROM wallet_ledger WHERE user_id = ? ORDER BY created_at DESC LIMIT 25"
  ).bind(userId).all();
  const room = await db.prepare(
    `SELECT m.room_id, m.seat_index, m.mic_muted, m.joined_at, m.updated_at, r.name AS room_name
       FROM room_members m LEFT JOIN rooms r ON r.id = m.room_id
      WHERE m.user_id = ? ORDER BY m.updated_at DESC LIMIT 1`
  ).bind(userId).first();
  const role_wallets = {};
  if (user.role === "coin_seller" || user.role === "merchant") {
    try {
      role_wallets[user.role] = await roleWalletDetail(db,userId,user.role,25,now());
    } catch (_) {}
  }
  const oldIds = await db.prepare(
    "SELECT public_id, changed_at, changed_by FROM owner_public_id_history WHERE user_id = ? ORDER BY changed_at DESC LIMIT 25"
  ).bind(userId).all();
  const overrides = await db.prepare(
    "SELECT invisible_id,locked_room_bypass,wallet_frozen,wallet_banned,updated_at FROM owner_user_overrides WHERE user_id=?"
  ).bind(userId).first();
  const devices = await db.prepare(
    `SELECT d.device_key,
            COALESCE(
              (SELECT p.token FROM push_devices p
                WHERE p.user_id=d.user_id
                  AND (p.device_key=d.device_key OR p.token=d.device_key)
                ORDER BY p.updated_at DESC LIMIT 1),
              ''
            ) AS token,
            COALESCE(
              (SELECT p.platform FROM push_devices p
                WHERE p.user_id=d.user_id
                  AND (p.device_key=d.device_key OR p.token=d.device_key)
                ORDER BY p.updated_at DESC LIMIT 1),
              'android'
            ) AS platform,
            COALESCE(
              (SELECT p.enabled FROM push_devices p
                WHERE p.user_id=d.user_id
                  AND (p.device_key=d.device_key OR p.token=d.device_key)
                ORDER BY p.updated_at DESC LIMIT 1),
              1
            ) AS enabled,
            d.last_seen_at AS updated_at,
            COALESCE(b.banned,0) AS banned,
            COALESCE(b.note,'') AS ban_note
       FROM owner_user_devices d
       LEFT JOIN owner_device_bans b ON b.device_key=d.device_key
      WHERE d.user_id=?
      ORDER BY d.last_seen_at DESC LIMIT 20`
  ).bind(userId).all();
  const tags = await db.prepare(
    "SELECT tag_id,name,color,kind,designation,background_color,updated_at FROM owner_user_tags WHERE user_id=? ORDER BY updated_at DESC"
  ).bind(userId).all();

  const [giftStats,gameStats,purchaseStats,recentGames,recentGifts,coinRateRow] = await Promise.all([
    db.prepare(
      `SELECT
          COALESCE(SUM(CASE WHEN sender_user_id=? THEN coin_cost ELSE 0 END),0) AS sent_coins,
          COALESCE(SUM(CASE WHEN receiver_user_id=? THEN coin_cost ELSE 0 END),0) AS received_coins,
          COALESCE(SUM(CASE WHEN sender_user_id=? THEN 1 ELSE 0 END),0) AS sent_count,
          COALESCE(SUM(CASE WHEN receiver_user_id=? THEN 1 ELSE 0 END),0) AS received_count
         FROM gift_events
        WHERE sender_user_id=? OR receiver_user_id=?`
    ).bind(userId,userId,userId,userId,userId,userId).first(),
    db.prepare(
      `SELECT COUNT(*) AS bet_count,COALESCE(SUM(stake),0) AS wagered,
              COALESCE(SUM(payout),0) AS payout,COALESCE(SUM(stake-payout),0) AS house_result
         FROM game_bets WHERE user_id=?`
    ).bind(userId).first(),
    db.prepare(
      `SELECT COUNT(*) AS purchase_count,
              COALESCE(SUM(CASE WHEN amount<0 THEN -amount ELSE 0 END),0) AS purchase_coins
         FROM wallet_ledger
        WHERE user_id=? AND (kind LIKE '%purchase%' OR kind LIKE '%buy%')`
    ).bind(userId).first(),
    db.prepare(
      "SELECT game_id,stake,result,payout,created_at FROM game_bets WHERE user_id=? ORDER BY created_at DESC LIMIT 10"
    ).bind(userId).all(),
    db.prepare(
      `SELECT CASE WHEN sender_user_id=? THEN 'sent' ELSE 'received' END AS direction,
              room_id,sender_user_id,receiver_user_id,gift_id,coin_cost,created_at
         FROM gift_events
        WHERE sender_user_id=? OR receiver_user_id=?
        ORDER BY created_at DESC LIMIT 10`
    ).bind(userId,userId,userId).all(),
    db.prepare("SELECT value_json,updated_at FROM owner_settings WHERE key='economy.coin_rate'").first(),
  ]);
  const coinRateConfig=safeParse(coinRateRow?.value_json,{coins_per_usd:8000000});
  const coinsPerUsd=Math.max(1,Number(coinRateConfig?.coins_per_usd ?? 8000000)||8000000);
  const currentRoom=room ?? null;
  const joinedAt=Number(currentRoom?.joined_at ?? 0);
  const investigation={
    coin_rate_coins_per_usd:coinsPerUsd,
    wallet_usd:Number(user.coins ?? 0)/coinsPerUsd,
    diamonds:Number(user.diamonds ?? 0),
    room_id:currentRoom?.room_id ?? null,
    room_name:currentRoom?.room_name ?? null,
    room_joined_at:joinedAt||null,
    online_duration_ms:joinedAt>0?Math.max(0,now()-joinedAt):0,
    sent_gift_coins:Number(giftStats?.sent_coins ?? 0),
    received_gift_coins:Number(giftStats?.received_coins ?? 0),
    sent_gift_count:Number(giftStats?.sent_count ?? 0),
    received_gift_count:Number(giftStats?.received_count ?? 0),
    purchase_count:Number(purchaseStats?.purchase_count ?? 0),
    purchase_coins:Number(purchaseStats?.purchase_coins ?? 0),
    game_bet_count:Number(gameStats?.bet_count ?? 0),
    game_wagered:Number(gameStats?.wagered ?? 0),
    game_payout:Number(gameStats?.payout ?? 0),
    game_house_result:Number(gameStats?.house_result ?? 0),
    recent_games:recentGames.results ?? [],
    recent_gifts:recentGifts.results ?? [],
  };
  return {
    ...user,
    wallet_ledger: ledger.results ?? [],
    role_wallets,
    old_public_ids: oldIds.results ?? [],
    current_room: room ?? null,
    investigation,
    owner_overrides: overrides ?? {invisible_id:0,locked_room_bypass:0,wallet_frozen:0,wallet_banned:0},
    devices: devices.results ?? [],
    tags: tags.results ?? [],
  };
}

async function listRooms(db, query = "") {
  await ensureRoomPinSchema(db);
  const q = String(query ?? "").trim();
  const pattern = `%${q}%`;
  const result = await db.prepare(
    `SELECT r.id, r.name, r.owner_user_id, r.seat_count, r.locked, r.created_at, r.updated_at,
            COALESCE(rc.banned,0) AS banned,
            rp.position AS pin_position,
            COALESCE(u.display_name, '') AS owner_name,
            (SELECT COUNT(*) FROM room_members m WHERE m.room_id = r.id) AS online
       FROM rooms r
       LEFT JOIN users u ON u.id = r.owner_user_id
       LEFT JOIN owner_room_controls rc ON rc.room_id=r.id
       LEFT JOIN room_pins rp ON rp.room_id=r.id
      WHERE (? = '' OR r.id LIKE ? OR r.name LIKE ? OR r.owner_user_id LIKE ? OR u.display_name LIKE ?)
      ORDER BY r.updated_at DESC LIMIT 200`
  ).bind(q, pattern, pattern, pattern, pattern).all();
  return result.results ?? [];
}

async function handleOverview(db, actor) {
  requirePermission(actor, "dashboard.view");
  const auditPromise=actor.type==="owner"
    ? db.prepare("SELECT actor_type, actor_id, action, target_type, target_id, summary, created_at FROM owner_audit ORDER BY created_at DESC LIMIT 12").all()
    : db.prepare("SELECT actor_type, actor_id, action, target_type, target_id, summary, created_at FROM owner_audit WHERE actor_type='staff' AND actor_id=? ORDER BY created_at DESC LIMIT 12").bind(actor.id).all();
  const [users, rooms, online, coins, diamonds, banned, gifts, bets, roomRows, auditRows] = await Promise.all([
    db.prepare("SELECT COUNT(*) AS value FROM users").first(),
    db.prepare("SELECT COUNT(*) AS value FROM rooms").first(),
    db.prepare("SELECT COUNT(*) AS value FROM room_members").first(),
    db.prepare("SELECT COALESCE(SUM(coins),0) AS value FROM users").first(),
    db.prepare("SELECT COALESCE(SUM(diamonds),0) AS value FROM users").first(),
    db.prepare("SELECT COUNT(*) AS value FROM owner_user_controls WHERE status = 'banned'").first(),
    db.prepare("SELECT COUNT(*) AS value FROM gift_events").first(),
    db.prepare("SELECT COUNT(*) AS value FROM game_bets").first(),
    listRooms(db),
    auditPromise,
  ]);
  const treasury = await db.prepare("SELECT balance FROM owner_treasury WHERE id = 'main'").first();
  return json({
    ok: true,
    actor: { type:actor.type, id: actor.id, name: actor.name, role: actor.role, permissions: actor.permissions },
    stats: {
      users: Number(users?.value ?? 0), rooms: Number(rooms?.value ?? 0), online: Number(online?.value ?? 0),
      coins: Number(coins?.value ?? 0), diamonds: Number(diamonds?.value ?? 0), banned: Number(banned?.value ?? 0),
      gifts: Number(gifts?.value ?? 0), bets: Number(bets?.value ?? 0),
      treasury: Number(treasury?.balance ?? 0),
    },
    rooms: roomRows.slice(0, 30),
    audit: auditRows.results ?? [],
  });
}


async function ownerMessageTableExists(db, name) {
  const row=await db.prepare(
    "SELECT name FROM sqlite_master WHERE type='table' AND name=? LIMIT 1"
  ).bind(name).first();
  return Boolean(row);
}

async function ownerUserMessageInspection(db, actor, userId, url) {
  if(actor.type!=="owner"){
    return json({ok:false,error:"owner_only_message_inspection"},{status:403});
  }
  const user=await db.prepare(
    "SELECT id,public_id,display_name,avatar_key FROM users WHERE id=? LIMIT 1"
  ).bind(userId).first();
  if(!user) return json({ok:false,error:"not_found"},{status:404});

  const hasMessages=await ownerMessageTableExists(db,"direct_messages");
  if(!hasMessages){
    await audit(db,actor,"owner_message_inbox_view","user",userId,"message table empty");
    return json({ok:true,user,conversations:[],messages:[],red_envelopes:[]});
  }

  const otherId=String(url.searchParams.get("other_user_id") ?? "").trim().slice(0,120);
  const limit=clampInt(url.searchParams.get("limit"),1,1000,500);

  if(!otherId){
    const rows=await db.prepare(
      `SELECT m.id,m.sender_user_id,m.receiver_user_id,m.text,m.created_at,m.read_at,
              i.image_key,
              s.public_id AS sender_public_id,s.display_name AS sender_name,s.avatar_key AS sender_avatar_key,
              r.public_id AS receiver_public_id,r.display_name AS receiver_name,r.avatar_key AS receiver_avatar_key
         FROM direct_messages m
         LEFT JOIN direct_message_images i ON i.message_id=m.id
         LEFT JOIN users s ON s.id=m.sender_user_id
         LEFT JOIN users r ON r.id=m.receiver_user_id
        WHERE m.sender_user_id=? OR m.receiver_user_id=?
        ORDER BY m.created_at DESC
        LIMIT 1000`
    ).bind(userId,userId).all();

    const byOther=new Map();
    for(const row of rows.results ?? []){
      const sent=String(row.sender_user_id)===userId;
      const other=sent?String(row.receiver_user_id):String(row.sender_user_id);
      if(!other) continue;
      let entry=byOther.get(other);
      if(!entry){
        entry={
          other_user_id:other,
          other_public_id:sent?row.receiver_public_id:row.sender_public_id,
          other_name:sent?row.receiver_name:row.sender_name,
          other_avatar_key:sent?row.receiver_avatar_key:row.sender_avatar_key,
          last_message_id:row.id,
          preview:String(row.text ?? "") || (row.image_key ? "📷 Photo" : ""),
          image_key:row.image_key ?? null,
          created_at:Number(row.created_at ?? 0),
          message_count:0,
          unread_for_user:0,
        };
        byOther.set(other,entry);
      }
      entry.message_count+=1;
      if(String(row.receiver_user_id)===userId && row.read_at==null) entry.unread_for_user+=1;
    }
    const conversations=[...byOther.values()].sort((a,b)=>b.created_at-a.created_at);
    await audit(db,actor,"owner_message_inbox_view","user",userId,`conversations=${conversations.length}`);
    return json({ok:true,user,conversations});
  }

  const other=await db.prepare(
    "SELECT id,public_id,display_name,avatar_key FROM users WHERE id=? LIMIT 1"
  ).bind(otherId).first();
  if(!other) return json({ok:false,error:"other_user_not_found"},{status:404});

  const rows=await db.prepare(
    `SELECT m.id,m.sender_user_id,m.receiver_user_id,m.text,m.created_at,m.read_at,
            i.image_key,
            s.public_id AS sender_public_id,s.display_name AS sender_name,s.avatar_key AS sender_avatar_key,
            r.public_id AS receiver_public_id,r.display_name AS receiver_name,r.avatar_key AS receiver_avatar_key
       FROM direct_messages m
       LEFT JOIN direct_message_images i ON i.message_id=m.id
       LEFT JOIN users s ON s.id=m.sender_user_id
       LEFT JOIN users r ON r.id=m.receiver_user_id
      WHERE (m.sender_user_id=? AND m.receiver_user_id=?)
         OR (m.sender_user_id=? AND m.receiver_user_id=?)
      ORDER BY m.created_at DESC
      LIMIT ?`
  ).bind(userId,otherId,otherId,userId,limit).all();
  const messages=(rows.results ?? []).reverse();

  let redEnvelopes=[];
  if(await ownerMessageTableExists(db,"inbox_red_envelopes")){
    const envelopes=await db.prepare(
      `SELECT id,sender_user_id,receiver_user_id,amount,status,created_at,expires_at,claimed_at
         FROM inbox_red_envelopes
        WHERE (sender_user_id=? AND receiver_user_id=?)
           OR (sender_user_id=? AND receiver_user_id=?)
        ORDER BY created_at ASC LIMIT 500`
    ).bind(userId,otherId,otherId,userId).all();
    redEnvelopes=envelopes.results ?? [];
  }

  await audit(
    db,actor,"owner_message_thread_view","user",userId,
    `other=${otherId}; messages=${messages.length}; red_pockets=${redEnvelopes.length}`
  );
  return json({
    ok:true,
    user,
    other_user:other,
    messages,
    red_envelopes:redEnvelopes,
    inspection_does_not_mark_read:true,
  });
}

async function handleThemeMediaUpload(request, env, db, actor) {
  if (request.method !== "PUT") return null;
  requirePermission(actor, "themes.global.save");
  if (!env.FILES) {
    return json({ ok: false, error: "file_storage_not_bound" }, { status: 503 });
  }

  const themeId = String(request.headers.get("x-theme-id") ?? "")
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 80);
  if (!themeId) {
    return json({ ok: false, error: "theme_id_required" }, { status: 400 });
  }

  const type = String(request.headers.get("content-type") ?? "")
    .split(";")[0]
    .trim()
    .toLowerCase();
  const extensions = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
  };
  const extension = extensions[type];
  if (!extension) {
    return json({ ok: false, error: "theme_image_type_invalid" }, { status: 400 });
  }

  const maxBytes = 8 * 1024 * 1024;
  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > maxBytes) {
    return json({ ok: false, error: "theme_image_max_8mb" }, { status: 413 });
  }

  const body = new Uint8Array(await request.arrayBuffer());
  if (!body.length || body.length > maxBytes) {
    return json({ ok: false, error: "theme_image_max_8mb" }, { status: 413 });
  }

  const isPng = body.length >= 8 && body[0] === 137 && body[1] === 80 &&
    body[2] === 78 && body[3] === 71 && body[4] === 13 && body[5] === 10 &&
    body[6] === 26 && body[7] === 10;
  const isJpeg = body.length >= 3 && body[0] === 255 &&
    body[1] === 216 && body[2] === 255;
  const isWebp = body.length >= 12 &&
    String.fromCharCode(...body.slice(0, 4)) === "RIFF" &&
    String.fromCharCode(...body.slice(8, 12)) === "WEBP";
  if ((type === "image/jpeg" && !isJpeg) ||
      (type === "image/png" && !isPng) ||
      (type === "image/webp" && !isWebp)) {
    return json({ ok: false, error: "theme_image_invalid" }, { status: 400 });
  }

  const key =
    "room-themes/owner-panel/" +
    themeId +
    "/theme-" +
    now() +
    "-" +
    randomHex(6) +
    "." +
    extension;
  await env.FILES.put(key, body, {
    httpMetadata: {
      contentType: type,
      cacheControl: "public, max-age=3600",
    },
  });
  await audit(db, actor, "theme_image_upload", "theme", themeId, key);
  return json({ ok: true, key }, { status: 201 });
}

async function handleGiftMediaUpload(request, env, db, actor) {
  if (request.method !== "PUT") return null;
  requirePermission(actor, "gifts.save");
  if (!env.FILES) {
    return json({ ok: false, error: "file_storage_not_bound" }, { status: 503 });
  }

  const giftId = String(request.headers.get("x-gift-id") ?? "")
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 80);
  if (!giftId) {
    return json({ ok: false, error: "gift_id_required" }, { status: 400 });
  }

  const extension = String(request.headers.get("x-video-extension") ?? "")
    .trim()
    .toLowerCase()
    .replace(/^\.+/, "");
  const formats = {
    mp4: { type: "video/mp4", family: "iso-bmff" },
    m4v: { type: "video/mp4", family: "iso-bmff" },
    "3gp": { type: "video/3gpp", family: "iso-bmff" },
    webm: { type: "video/webm", family: "ebml" },
    mkv: { type: "video/x-matroska", family: "ebml" },
    ts: { type: "video/mp2t", family: "transport-stream" },
    m2ts: { type: "video/mp2t", family: "transport-stream" },
    mts: { type: "video/mp2t", family: "transport-stream" },
    mpg: { type: "video/mpeg", family: "mpeg-ps" },
    mpeg: { type: "video/mpeg", family: "mpeg-ps" },
    mpe: { type: "video/mpeg", family: "mpeg-ps" },
  };
  const format = formats[extension];
  const type = String(request.headers.get("content-type") ?? "")
    .split(";")[0]
    .trim()
    .toLowerCase();
  if (!format || type !== format.type) {
    return json({
      ok: false,
      error: "gift_video_format_unsupported",
      supported_formats: ["mp4", "webm", "mkv", "m4v", "3gp", "ts", "m2ts", "mts", "mpg", "mpeg", "mpe"],
    }, { status: 400 });
  }

  const maxBytes = 11 * 1024 * 1024;
  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > maxBytes) {
    return json({ ok: false, error: "gift_video_max_11mb" }, { status: 413 });
  }

  const body = new Uint8Array(await request.arrayBuffer());
  if (!body.length || body.length > maxBytes) {
    return json({ ok: false, error: "gift_video_max_11mb" }, { status: 413 });
  }
  const ascii = (start, end) => String.fromCharCode(...body.slice(start, end));
  let valid = false;
  if (format.family === "iso-bmff") {
    valid = body.length >= 12 && ascii(4, 8) === "ftyp";
  } else if (format.family === "ebml") {
    valid = body.length >= 4 &&
      body[0] === 0x1a && body[1] === 0x45 && body[2] === 0xdf && body[3] === 0xa3;
  } else if (format.family === "transport-stream") {
    const packetStarts = [[0, 188], [4, 192]];
    valid = body.length >= 188 && packetStarts.some(([offset, stride]) =>
      body[offset] === 0x47 &&
      (offset + stride >= body.length || body[offset + stride] === 0x47) &&
      (offset + stride * 2 >= body.length || body[offset + stride * 2] === 0x47)
    );
  } else if (format.family === "mpeg-ps") {
    valid = body.length >= 4 &&
      body[0] === 0x00 && body[1] === 0x00 && body[2] === 0x01 &&
      [0xba, 0xb3, 0xb8, 0x00].includes(body[3]);
  }
  if (!valid) {
    return json({ ok: false, error: "gift_video_invalid" }, { status: 400 });
  }

  const key =
    "custom-gifts/owner-panel/" +
    giftId +
    "/video-" +
    now() +
    "-" +
    randomHex(6) +
    "." +
    extension;
  await env.FILES.put(key, body, {
    httpMetadata: {
      contentType: type,
      cacheControl: "public, max-age=3600",
    },
  });
  await audit(db, actor, "gift_video_upload", "gift", giftId, key);
  return json({ ok: true, key, media_type: type, extension, max_bytes: maxBytes }, { status: 201 });
}

async function handleGiftUpload(request, env, db, actor) {
  if (request.method !== "PUT") return null;
  requirePermission(actor, "gifts.save");
  if (!env.FILES) {
    return json({ ok: false, error: "file_storage_not_bound" }, { status: 503 });
  }

  const giftId = String(request.headers.get("x-gift-id") ?? "")
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 80);
  if (!giftId) {
    return json({ ok: false, error: "gift_id_required" }, { status: 400 });
  }

  const mediaKind = String(request.headers.get("x-media-kind") ?? "").trim().toLowerCase();
  if (mediaKind !== "svga" && mediaKind !== "image") {
    return json({ ok: false, error: "gift_upload_kind_invalid" }, { status: 400 });
  }

  const category = String(request.headers.get("x-gift-category") ?? "normal").trim().toLowerCase();
  const type = String(request.headers.get("content-type") ?? "")
    .split(";")[0]
    .trim()
    .toLowerCase();

  let key = "";
  let contentType = "";
  if (mediaKind === "svga") {
    if (type !== "application/octet-stream") {
      return json({ ok: false, error: "gift_upload_type_invalid" }, { status: 400 });
    }
    key = "gifts/svga/" + giftId + ".svga";
    contentType = "application/octet-stream";
  } else {
    const imageTypes = {
      "image/png": "png",
      "image/jpeg": "jpg",
      "image/webp": "webp",
    };
    const ext = imageTypes[type];
    if (!ext) {
      return json({ ok: false, error: "gift_upload_type_invalid" }, { status: 400 });
    }
    key = (category === "lucky" ? "gifts/glass/" : "gifts/normal-3d/") + giftId + "." + ext;
    contentType = type;
  }

  const maxBytes = 5 * 1024 * 1024;
  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > maxBytes) {
    return json({ ok: false, error: "gift_upload_max_5mb" }, { status: 413 });
  }

  const body = new Uint8Array(await request.arrayBuffer());
  if (!body.length || body.length > maxBytes) {
    return json({ ok: false, error: "gift_upload_max_5mb" }, { status: 413 });
  }

  const ascii = (start, end) => String.fromCharCode(...body.slice(start, end));
  if (mediaKind === "svga") {
    const valid = body.length >= 4 && body[0] === 0x50 && body[1] === 0x4b && body[2] === 0x03 && body[3] === 0x04;
    if (!valid) {
      return json({ ok: false, error: "gift_upload_svga_invalid" }, { status: 400 });
    }
  } else {
    let valid = false;
    if (type === "image/png") {
      valid = body.length >= 8 && ascii(0, 8) === "\x89PNG\r\n\x1a\n";
    } else if (type === "image/jpeg") {
      valid = body.length >= 3 && body[0] === 0xff && body[1] === 0xd8 && body[2] === 0xff;
    } else if (type === "image/webp") {
      valid = body.length >= 12 && ascii(0, 4) === "RIFF" && ascii(8, 12) === "WEBP";
    }
    if (!valid) {
      return json({ ok: false, error: "gift_upload_image_invalid" }, { status: 400 });
    }
  }

  await env.FILES.put(key, body, {
    httpMetadata: {
      contentType,
      cacheControl: "public, max-age=3600",
    },
  });
  await audit(db, actor, "gift_media_upload", "gift", giftId, key);
  return json({ ok: true, key, media_type: mediaKind }, { status: 201 });
}

function imageFileDeclaresTransparency(type, bytes) {
  const ascii = (start, end) => String.fromCharCode(...bytes.slice(start, end));
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (type === "image/png") {
    if (bytes.length < 33 || ascii(0, 8) !== "\x89PNG\r\n\x1a\n") return false;
    const colorType = bytes[25];
    if (colorType === 4 || colorType === 6) return true;
    let offset = 8;
    while (offset + 12 <= bytes.length) {
      const length = view.getUint32(offset, false);
      if (length > bytes.length - offset - 12) return false;
      const chunkType = ascii(offset + 4, offset + 8);
      if (chunkType === "tRNS") return true;
      if (chunkType === "IEND") return false;
      offset += 12 + length;
    }
    return false;
  }
  if (type === "image/webp") {
    if (bytes.length < 20 || ascii(0, 4) !== "RIFF" || ascii(8, 12) !== "WEBP") return false;
    const riffEnd = Math.min(bytes.length, view.getUint32(4, true) + 8);
    let offset = 12;
    while (offset + 8 <= riffEnd) {
      const length = view.getUint32(offset + 4, true);
      const dataOffset = offset + 8;
      if (length > riffEnd - dataOffset) return false;
      const chunkType = ascii(offset, offset + 4);
      if (chunkType === "ALPH") return true;
      if (chunkType === "VP8X" && length >= 1 && (bytes[dataOffset] & 0x10) !== 0) return true;
      if (chunkType === "VP8L" && length >= 5 && (bytes[dataOffset + 4] & 0x10) !== 0) return true;
      offset = dataOffset + length + (length & 1);
    }
  }
  return false;
}

async function handleAssetMediaUpload(request, env, db, actor) {
  if (request.method !== "PUT") return null;
  if (!env.FILES) return json({ ok: false, error: "file_storage_not_bound" }, { status: 503 });

  const kind = String(request.headers.get("x-asset-kind") ?? "").trim().toLowerCase();
  const assetId = String(request.headers.get("x-asset-id") ?? "")
    .trim().toLowerCase().replace(/[^a-z0-9_-]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 80);
  const supportedKinds = new Set(["gift", "frame", "entry", "vehicle", "bubble", "ring", "profile_card", "profile_background", "banner"]);
  if (!supportedKinds.has(kind)) return json({ ok: false, error: "asset_media_kind_invalid" }, { status: 400 });
  requirePermission(actor, kind === "gift" ? "gifts.save" : "assets.save");
  if (!assetId) return json({ ok: false, error: "asset_media_id_required" }, { status: 400 });

  const type = String(request.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
  const types = {
    "image/jpeg": { ext: "jpg", max: 5 * 1024 * 1024 },
    "image/png": { ext: "png", max: 5 * 1024 * 1024 },
    "image/webp": { ext: "webp", max: 5 * 1024 * 1024 },
    "video/mp4": { ext: "mp4", max: 11 * 1024 * 1024 },
    "video/webm": { ext: "webm", max: 11 * 1024 * 1024 },
    "model/gltf-binary": { ext: "glb", max: 25 * 1024 * 1024 },
  };
  const spec = types[type];
  if (!spec) return json({ ok: false, error: "asset_media_type_invalid" }, { status: 400 });
  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > spec.max) return json({ ok: false, error: "asset_media_too_large", max_bytes: spec.max }, { status: 413 });

  const bytes = new Uint8Array(await request.arrayBuffer());
  if (!bytes.length || bytes.length > spec.max) return json({ ok: false, error: "asset_media_too_large", max_bytes: spec.max }, { status: 413 });
  const ascii = (start, end) => String.fromCharCode(...bytes.slice(start, end));
  let valid = false;
  if (type === "video/mp4") valid = bytes.length >= 12 && ascii(4, 8) === "ftyp";
  else if (type === "video/webm") valid = bytes.length >= 4 && bytes[0] === 0x1a && bytes[1] === 0x45 && bytes[2] === 0xdf && bytes[3] === 0xa3;
  else if (type === "model/gltf-binary") {
    const view = bytes.length >= 12 ? new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength) : null;
    valid = bytes.length >= 12 && ascii(0, 4) === "glTF" && view.getUint32(4, true) === 2 && view.getUint32(8, true) === bytes.byteLength;
  } else if (type === "image/png") valid = bytes.length >= 8 && bytes[0] === 137 && ascii(1, 4) === "PNG";
  else if (type === "image/jpeg") valid = bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
  else if (type === "image/webp") valid = bytes.length >= 12 && ascii(0, 4) === "RIFF" && ascii(8, 12) === "WEBP";
  if (!valid) return json({ ok: false, error: "asset_media_signature_invalid" }, { status: 400 });

  // Frames and chat bubbles are transparent overlays, never full-screen cards.
  // Reject JPEG/opaque artwork at the API boundary as well as in both upload UIs.
  if ((kind === "frame" || kind === "bubble") &&
      (!(type === "image/png" || type === "image/webp") || !imageFileDeclaresTransparency(type, bytes))) {
    return json({ ok: false, error: "asset_media_transparency_required" }, { status: 400 });
  }

  const key = "custom-assets/" + kind + "/" + assetId + "/asset-" + now() + "-" + randomHex(6) + "." + spec.ext;
  await env.FILES.put(key, bytes, {
    httpMetadata: { contentType: type, cacheControl: "public, max-age=3600" },
    customMetadata: { kind, assetId, uploadedBy: String(actor.id ?? actor.name ?? "staff").slice(0, 100) },
  });
  await audit(db, actor, "asset_media_upload", kind, assetId, key);
  return json({ ok: true, key, kind, id: assetId, media_type: type, extension: spec.ext, max_bytes: spec.max }, { status: 201 });
}

async function handleBannerMediaUpload(request, env, db, actor) {
  if (request.method !== "PUT") return null;
  requirePermission(actor, "banners.save");
  if (!env.FILES) {
    return json({ ok: false, error: "file_storage_not_bound" }, { status: 503 });
  }

  const bannerId = String(request.headers.get("x-banner-id") ?? "")
    .trim()
    .toLowerCase()
    .replace(/[^a-z0-9_-]+/g, "-")
    .replace(/^-+|-+$/g, "")
    .slice(0, 80);
  if (!bannerId) {
    return json({ ok: false, error: "banner_id_required" }, { status: 400 });
  }

  const type = String(request.headers.get("content-type") ?? "")
    .split(";")[0]
    .trim()
    .toLowerCase();
  const extensions = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
  };
  const extension = extensions[type];
  if (!extension) {
    return json({ ok: false, error: "banner_image_type_invalid" }, { status: 400 });
  }

  const maxBytes = 5 * 1024 * 1024;
  const declared = Number(request.headers.get("content-length") ?? 0);
  if (declared > maxBytes) {
    return json({ ok: false, error: "banner_image_max_5mb" }, { status: 413 });
  }
  const body = new Uint8Array(await request.arrayBuffer());
  if (!body.length || body.length > maxBytes) {
    return json({ ok: false, error: "banner_image_max_5mb" }, { status: 413 });
  }

  const isPng = body.length >= 8 && body[0] === 137 && body[1] === 80 &&
    body[2] === 78 && body[3] === 71 && body[4] === 13 && body[5] === 10 &&
    body[6] === 26 && body[7] === 10;
  const isJpeg = body.length >= 3 && body[0] === 255 &&
    body[1] === 216 && body[2] === 255;
  const isWebp = body.length >= 12 &&
    String.fromCharCode(...body.slice(0, 4)) === "RIFF" &&
    String.fromCharCode(...body.slice(8, 12)) === "WEBP";
  if ((type === "image/jpeg" && !isJpeg) ||
      (type === "image/png" && !isPng) ||
      (type === "image/webp" && !isWebp)) {
    return json({ ok: false, error: "banner_image_invalid" }, { status: 400 });
  }

  const key = "banners/owner-panel/" + bannerId + "/banner-" +
    now() + "-" + randomHex(6) + "." + extension;
  await env.FILES.put(key, body, {
    httpMetadata: { contentType: type, cacheControl: "public, max-age=3600" },
  });
  await audit(db, actor, "banner_image_upload", "banner", bannerId, key);
  return json({ ok: true, key }, { status: 201 });
}

async function handleOwnerMessageMedia(request, env, db, actor, url) {
  if(request.method!=="GET") return null;
  if(actor.type!=="owner"){
    return json({ok:false,error:"owner_only_message_inspection"},{status:403});
  }
  if(!env.FILES) return json({ok:false,error:"file_storage_not_bound"},{status:503});
  const key=String(url.searchParams.get("key") ?? "").trim();
  if(!/^messages\/[a-zA-Z0-9._/-]+\.(jpg|jpeg|png|webp)$/i.test(key)){
    return json({ok:false,error:"invalid_message_image_key"},{status:400});
  }
  const object=await env.FILES.get(key);
  if(!object) return json({ok:false,error:"file_not_found"},{status:404});
  await audit(db,actor,"owner_message_media_view","message_image",key,"private message image viewed");
  const ext=(key.split(".").pop() || "").toLowerCase();
  const contentType=ext==="png"?"image/png":ext==="webp"?"image/webp":"image/jpeg";
  return new Response(object.body,{
    status:200,
    headers:{
      "content-type":contentType,
      "cache-control":"private, no-store",
      "content-disposition":"inline",
    },
  });
}

async function handleUsers(request, db, actor, url, parts) {
  if (parts.length === 3 && request.method === "GET") {
    requirePermission(actor, "users.search");
    const query = String(url.searchParams.get("q") ?? "").trim();
    const normalizedQuery = /^0[1-9]\\d{6}$/.test(query) ? query.slice(1) : query;
    const limit = clampInt(url.searchParams.get("limit"), 1, 200, 100);
    const pattern = `%${query}%`;
    const publicPattern = `%${normalizedQuery}%`;
    const rows = await db.prepare(
      `SELECT u.id, u.public_id, u.display_name, u.role, u.coins, u.diamonds, u.vip_level, u.updated_at,
              COALESCE(c.status,'active') AS status, c.muted_until, c.banned_until
         FROM users u LEFT JOIN owner_user_controls c ON c.user_id = u.id
        WHERE (? = '' OR u.id LIKE ? OR COALESCE(u.public_id,'') LIKE ? OR COALESCE(u.public_id,'') LIKE ? OR u.display_name LIKE ?
          OR EXISTS (SELECT 1 FROM owner_public_id_history h WHERE h.user_id = u.id AND (h.public_id LIKE ? OR h.public_id LIKE ?)))
        ORDER BY u.updated_at DESC LIMIT ?`
    ).bind(query, pattern, pattern, publicPattern, pattern, pattern, publicPattern, limit).all();
    return json({ ok: true, users: rows.results ?? [] });
  }

  const userId = decodeURIComponent(parts[3] ?? "");
  if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });

  if (parts.length === 4 && request.method === "GET") {
    requirePermission(actor, "users.detail");
    const user = await getUserDetails(db, userId);
    return user ? json({ ok: true, user }) : json({ ok: false, error: "not_found" }, { status: 404 });
  }

  if (parts[4] === "messages" && request.method === "GET") {
    return ownerUserMessageInspection(db,actor,userId,url);
  }

  if (parts[4] === "profile" && request.method === "POST") {
    const body = await bodyJson(request);
    const profileFields = [];
    if (Object.prototype.hasOwnProperty.call(body,"display_name")) {
      requirePermission(actor,"users.name.edit");
      profileFields.push("display_name");
    }
    if (Object.prototype.hasOwnProperty.call(body,"role")) {
      requirePermission(actor,"users.role.edit");
      profileFields.push("role");
    }
    if (Object.prototype.hasOwnProperty.call(body,"vip_level")) {
      requirePermission(actor,"users.vip.edit");
      profileFields.push("vip_level");
    }
    if (!profileFields.length) return json({ok:false,error:"no_profile_fields_allowed"},{status:400});
    const current = await db.prepare("SELECT id, display_name, role, vip_level FROM users WHERE id = ?").bind(userId).first();
    if (!current) return json({ ok: false, error: "not_found" }, { status: 404 });
    const name = body.display_name == null ? current.display_name : String(body.display_name).trim().slice(0, 60);
    const role = body.role == null ? current.role : normalizeRole(body.role);
    // Audit F2 (2026-11-22): platform_owner is an in-app economic
    // perk (free 10,000,000-coin room-theme uploads, permanent
    // themes), not panel access — staff holding users.role.edit must
    // not be able to grant it. Only the platform owner may assign it.
    if (body.role != null && role === "platform_owner" && actor.type !== "owner") {
      return json({ ok: false, error: "platform_owner_requires_owner" }, { status: 403 });
    }
    const vip = body.vip_level == null ? Number(current.vip_level ?? 0) : clampInt(body.vip_level, 0, 18, Number(current.vip_level ?? 0));
    const changedAt = now();
    const vipChanged=body.vip_level != null && vip !== Number(current.vip_level ?? 0);
    let activeUntil=null;
    if(vipChanged){
      await ensureVipSchema(db);
      await getVipStatus(db,userId,changedAt);
      if(vip>0){
        const rule=await ownerVipRule(db,vip);
        if(!rule || rule.enabled===false){
          return json({ok:false,error:"vip_level_disabled"},{status:409});
        }
        activeUntil=changedAt+Number(rule.days ?? 30)*24*60*60*1000;
      }
    }
    // Position/tag sync (2026-12-13): coin_seller/merchant me aana ya
    // wahan se hatna setUserPosition se hoga — purana role wallet
    // Treasury sweep (frozen exception) + purana tag sync, warna
    // profile se role badalne par tag/wallet atka reh jata tha.
    const touchesPosition = body.role != null && role !== current.role
      && role !== "platform_owner" && current.role !== "platform_owner"
      && (role === "coin_seller" || role === "merchant"
        || current.role === "coin_seller" || current.role === "merchant");
    if (touchesPosition) {
      try {
        await setUserPosition(db, { user_id: userId, actor: actor.id,
          position: role === "coin_seller" ? "coinseller"
            : role === "merchant" ? "merchant" : "none" });
      } catch (e) {
        return json({ ok: false, error: e.code || "position_conflict" },
          { status: e.status || 409 });
      }
    }
    const statements=[
      db.prepare("UPDATE users SET display_name = ?, role = ?, vip_level = ?, updated_at = ? WHERE id = ?")
        .bind(name || current.display_name, role, vip, changedAt, userId),
    ];
    if(vipChanged){
      statements.push(
        db.prepare(
          "UPDATE user_vip SET level=?,exp_balance=0,active_until=?,free_say_hi_used=0,free_say_hi_cycle=?,updated_at=? WHERE user_id=?"
        ).bind(vip,activeUntil,String(activeUntil ?? ""),changedAt,userId)
      );
    }
    await db.batch(statements);
    await audit(db, actor, "user_profile_update", "user", userId, `role=${role}; vip=${vip}`);
    return json({ ok: true, user: await getUserDetails(db, userId) });
  }

  if (parts[4] === "public-id" && request.method === "POST") {
    requirePermission(actor, "users.public_id.change");
    const body = await bodyJson(request);
    // Any length the owner chooses, 1–9 digits (Mr. Wrong, 2026-11-24):
    // even a single digit like "7". Leading zeros are stripped so "007"
    // and "7" cannot become two different IDs for two users.
    const requested = String(body.public_id ?? "").trim().replace(/^0+(?=\d)/, "");
    if (!/^\d{1,9}$/.test(requested) || Number(requested) < 1) {
      return json({ ok: false, error: "public_id_must_be_1_to_999999999" }, { status: 400 });
    }
    const current = await db.prepare("SELECT public_id FROM users WHERE id = ?").bind(userId).first();
    if (!current) return json({ ok: false, error: "not_found" }, { status: 404 });
    const taken = await db.prepare("SELECT id FROM users WHERE public_id = ? AND id <> ? LIMIT 1").bind(requested, userId).first();
    if (taken) return json({ ok: false, error: "public_id_already_used" }, { status: 409 });
    const reserved = await db.prepare("SELECT user_id FROM owner_public_id_history WHERE public_id = ? AND user_id <> ? LIMIT 1").bind(requested, userId).first();
    if (reserved) return json({ ok: false, error: "public_id_reserved_by_history" }, { status: 409 });
    try {
      const custom = await db.prepare("SELECT user_id FROM user_vip WHERE custom_id = ? AND user_id <> ? LIMIT 1").bind(requested, userId).first();
      if (custom) return json({ ok: false, error: "public_id_owned_by_another_user" }, { status: 409 });
    } catch (error) {
      if (!String(error?.message ?? error).includes("no such table")) throw error;
    }
    try {
      const purchase = await db.prepare("SELECT buyer_user_id FROM unique_id_purchases WHERE public_id = ? AND buyer_user_id <> ? LIMIT 1").bind(requested, userId).first();
      if (purchase) return json({ ok: false, error: "public_id_owned_by_another_user" }, { status: 409 });
    } catch (error) {
      if (!String(error?.message ?? error).includes("no such table")) throw error;
    }
    const previous = String(current.public_id ?? "").trim();
    const ts = now();
    const statements = [
      db.prepare("UPDATE users SET public_id = ?, updated_at = ? WHERE id = ?").bind(requested, ts, userId),
    ];
    if (previous && previous !== requested) {
      statements.push(
        db.prepare("INSERT OR IGNORE INTO owner_public_id_history (user_id, public_id, changed_at, changed_by) VALUES (?, ?, ?, ?)")
          .bind(userId, previous, ts, actor.id)
      );
    }
    await db.batch(statements);
    await audit(db, actor, "public_id_change", "user", userId, `old=${previous || "-"}; new=${requested}`);
    return json({ ok: true, public_id: requested, old_public_id: previous || null });
  }

  if (parts[4] === "wallet" && request.method === "POST") {
    const body = await bodyJson(request);
    const walletType=String(body.role_wallet_type ?? "").trim();
    const hasRoleType=walletType!=="";
    const rawCoinDelta=Number(body.coin_delta ?? 0);
    const rawDiamondDelta=Number(body.diamond_delta ?? 0);
    const rawRoleDelta=Number(body.role_coin_delta ?? 0);
    if(!Number.isSafeInteger(rawCoinDelta)||!Number.isSafeInteger(rawDiamondDelta)||
       !Number.isSafeInteger(rawRoleDelta)){
      return json({ok:false,error:"wallet_change_must_be_a_safe_integer"},{status:400});
    }
    const changesNormal=rawCoinDelta!==0 || rawDiamondDelta!==0;
    const changesRole=hasRoleType && rawRoleDelta!==0;
    const changesRoleStatus=hasRoleType && Object.prototype.hasOwnProperty.call(body,"role_wallet_banned");
    if(hasRoleType && walletType!=="coin_seller" && walletType!=="merchant"){
      return json({ok:false,error:"invalid_role_wallet"},{status:400});
    }
    // Each request must target exactly one wallet system. This prevents a
    // role-wallet failure from partially applying a normal-wallet adjustment.
    if(hasRoleType && changesNormal){
      return json({ok:false,error:"adjust_one_wallet_type_per_request"},{status:400});
    }
    if(changesNormal) requirePermission(actor,"users.wallet.adjust");
    if(changesRole) requirePermission(actor,"users.role_wallet.adjust");
    if(changesRoleStatus) requirePermission(actor,"users.role_wallet.ban");
    if(!changesNormal && !changesRole && !changesRoleStatus){
      return json({ok:false,error:"no_wallet_change_requested"},{status:400});
    }
    const current = await db.prepare("SELECT role,coins,diamonds FROM users WHERE id=?")
      .bind(userId).first();
    if (!current) return json({ok:false,error:"not_found"},{status:404});

    const ts=now();
    const idemKey=String(body.idempotency_key ?? "").trim()
      ? "wallet-adjust:"+String(body.idempotency_key).trim() : "";
    const idemPrior=await claimIdempotency(db,idemKey,actor.id,userId,
      changesRole ? rawRoleDelta : rawCoinDelta,ts);
    if(idemPrior?.duplicate) return json({ok:true,...idemPrior});
    if(idemPrior?.inProgress){
      return json({ok:false,error:"duplicate_wallet_adjust_in_progress"},{status:409});
    }
    if(hasRoleType){
      try{
        let roleWallet;
        if(changesRole){
          roleWallet=await adjustRoleWallet(db,{
            userId,
            walletType,
            coinDelta:rawRoleDelta,
            referenceId:"owner:"+actor.id,
            ts,
          });
        }else{
          roleWallet=await roleWalletDetail(db,userId,walletType,25,ts);
        }
        if(changesRoleStatus){
          const nextStatus=body.role_wallet_banned===true?"banned":"active";
          await db.prepare(
            "UPDATE role_wallets SET status=?,updated_at=? WHERE user_id=? AND wallet_type=?"
          ).bind(nextStatus,ts,userId,walletType).run();
          roleWallet={...roleWallet,status:nextStatus,banned:nextStatus==="banned"};
        }
        await audit(db,actor,"role_wallet_adjustment","user",userId,
          `wallet=${walletType}; coins=${rawRoleDelta}; banned=${body.role_wallet_banned===true}`);
        const roleResponse={role_wallet:roleWallet};
        await completeIdempotency(db,idemKey,roleResponse);
        return json({ok:true,...roleResponse});
      }catch(error){
        await releaseIdempotency(db,idemKey);
        return json({ok:false,error:String(error?.message ?? error)},{status:400});
      }
    }

    const nextCoins=Number(current.coins ?? 0)+rawCoinDelta;
    const nextDiamonds=Number(current.diamonds ?? 0)+rawDiamondDelta;
    if(!Number.isSafeInteger(nextCoins)||!Number.isSafeInteger(nextDiamonds)||
       nextCoins<0||nextDiamonds<0){
      return json({ok:false,error:"invalid_balance_change"},{status:400});
    }
    // Relative update guarded by the funds check (audit 2026-11-20: the
    // old absolute SET from a stale read lost concurrent adjustments).
    // Vinay, 2026-11-22: a POSITIVE coin adjustment is funded by the
    // treasury — the owner cannot mint coins from nowhere via wallet
    // adjust. The debit, the user credit and the treasury ledger row
    // ride ONE batch (same pattern as treasury send): if the treasury
    // cannot cover the amount, nothing moves (409). Negative coin
    // adjustments (taking coins away) and diamond adjustments do NOT
    // touch the treasury — diamonds have no treasury, and removed coins
    // simply leave circulation.
    let treasuryAfter = null;
    if (rawCoinDelta > 0) {
      const batchResults = await db.batch([
        db.prepare(
          "UPDATE owner_treasury SET balance = balance - ?, updated_at = ? WHERE id = 'main' AND balance >= ?"
        ).bind(rawCoinDelta, ts, rawCoinDelta),
        db.prepare(
          "UPDATE users SET coins=coins+?,diamonds=diamonds+?,updated_at=? WHERE id=? AND coins+?>=0 AND diamonds+?>=0 AND changes()=1"
        ).bind(rawCoinDelta,rawDiamondDelta,ts,userId,rawCoinDelta,rawDiamondDelta),
        db.prepare(
          "INSERT INTO owner_treasury_ledger (id, amount, balance_after, kind, target_user_id, actor_id, note, created_at) " +
          "SELECT ?,?,(SELECT balance FROM owner_treasury WHERE id='main'),'wallet_adjust',?,?,?,? WHERE changes()=1"
        ).bind(id(), -rawCoinDelta, userId, actor.id, "", ts),
      ]);
      if (Number(batchResults?.[0]?.meta?.changes ?? 0) !== 1) {
        await releaseIdempotency(db,idemKey);
        return json({ok:false,error:"insufficient_treasury_balance"},{status:409});
      }
      const treasuryRow = await db.prepare("SELECT balance FROM owner_treasury WHERE id = 'main'").first();
      treasuryAfter = Number(treasuryRow?.balance ?? 0);
    } else {
      const updated = await db.prepare(
        "UPDATE users SET coins=coins+?,diamonds=diamonds+?,updated_at=? WHERE id=? AND coins+?>=0 AND diamonds+?>=0"
      ).bind(rawCoinDelta,rawDiamondDelta,ts,userId,rawCoinDelta,rawDiamondDelta).run();
      if (Number(updated.meta?.changes ?? 0) !== 1) {
        await releaseIdempotency(db,idemKey);
        return json({ok:false,error:"invalid_balance_change"},{status:400});
      }
    }
    const afterRow = await db.prepare("SELECT coins,diamonds FROM users WHERE id=?").bind(userId).first();
    const coinsAfter = Number(afterRow?.coins ?? 0);
    const diamondsAfter = Number(afterRow?.diamonds ?? 0);
    if(rawCoinDelta!==0){
      await db.prepare(
        "INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES(?,?,'owner_adjustment',?,?,?,?)"
      ).bind(id(),userId,rawCoinDelta,coinsAfter,actor.id,ts).run();
    }
    // Diamond adjust ledger row (2026-12-13): pehle sirf audit banta
    // tha, per-user diamond history ledger me dikhti hi nahi thi.
    if(rawDiamondDelta!==0){
      await db.prepare(
        "INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES(?,?,'owner_diamond_adjustment',?,?,?,?)"
      ).bind(id(),userId,rawDiamondDelta,diamondsAfter,actor.id,ts).run();
    }
    await audit(db,actor,"user_wallet_adjustment","user",userId,
      `coins=${rawCoinDelta}; diamonds=${rawDiamondDelta}` + (treasuryAfter == null ? "" : `; treasury_after=${treasuryAfter}`));
    const adjustResponse={coins:coinsAfter,diamonds:diamondsAfter, ...(treasuryAfter == null ? {} : {treasury_balance: treasuryAfter})};
    await completeIdempotency(db,idemKey,adjustResponse);
    return json({ok:true,...adjustResponse});
  }

  if (parts[4] === "moderation" && request.method === "POST") {
    requirePermission(actor,"users.moderation");
    const body = await bodyJson(request);
    const status = ["active", "suspended", "banned"].includes(String(body.status)) ? String(body.status) : "active";
    const mutedUntil = body.muted_until == null ? null : Math.max(0, Number(body.muted_until) || 0);
    const bannedUntil = body.banned_until == null ? null : Math.max(0, Number(body.banned_until) || 0);
    const note = String(body.note ?? "").trim().slice(0, 500);
    await db.prepare(
      `INSERT INTO owner_user_controls (user_id, status, muted_until, banned_until, note, updated_at)
       VALUES (?, ?, ?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET status=excluded.status, muted_until=excluded.muted_until,
         banned_until=excluded.banned_until, note=excluded.note, updated_at=excluded.updated_at`
    ).bind(userId, status, mutedUntil, bannedUntil, note, now()).run();
    await audit(db, actor, "moderation_update", "user", userId, `status=${status}`);
    return json({ ok: true, user: await getUserDetails(db, userId) });
  }

  if (parts[4] === "owner-overrides" && request.method === "POST") {
    const body = await bodyJson(request);
    const requested = {
      invisible_id:Object.prototype.hasOwnProperty.call(body,"invisible_id"),
      locked_room_bypass:Object.prototype.hasOwnProperty.call(body,"locked_room_bypass"),
      wallet_banned:Object.prototype.hasOwnProperty.call(body,"wallet_banned"),
      wallet_frozen:Object.prototype.hasOwnProperty.call(body,"wallet_frozen"),
    };
    if(requested.invisible_id) requirePermission(actor,"users.override.invisible");
    if(requested.locked_room_bypass) requirePermission(actor,"users.override.lock_bypass");
    if(requested.wallet_banned) requirePermission(actor,"users.wallet.ban");
    if(requested.wallet_frozen) requirePermission(actor,"users.wallet.freeze");
    if(!Object.values(requested).some(Boolean)){
      return json({ok:false,error:"no_override_change_requested"},{status:400});
    }
    const exists = await db.prepare("SELECT id FROM users WHERE id=?").bind(userId).first();
    if (!exists) return json({ok:false,error:"not_found"},{status:404});
    const current=await db.prepare(
      "SELECT invisible_id,locked_room_bypass,wallet_banned,wallet_frozen FROM owner_user_overrides WHERE user_id=?"
    ).bind(userId).first();
    const invisible=requested.invisible_id ? (body.invisible_id===true?1:0) : Number(current?.invisible_id ?? 0);
    const bypass=requested.locked_room_bypass ? (body.locked_room_bypass===true?1:0) : Number(current?.locked_room_bypass ?? 0);
    const walletBanned=requested.wallet_banned ? (body.wallet_banned===true?1:0) : Number(current?.wallet_banned ?? 0);
    const frozen=requested.wallet_frozen ? (body.wallet_frozen===true?1:0) : Number(current?.wallet_frozen ?? 0);
    await db.prepare(
      `INSERT INTO owner_user_overrides(user_id,invisible_id,locked_room_bypass,wallet_frozen,wallet_banned,updated_at)
       VALUES(?,?,?,?,?,?)
       ON CONFLICT(user_id) DO UPDATE SET invisible_id=excluded.invisible_id,
         locked_room_bypass=excluded.locked_room_bypass,wallet_frozen=excluded.wallet_frozen,
         wallet_banned=excluded.wallet_banned,updated_at=excluded.updated_at`
    ).bind(userId,invisible,bypass,frozen,walletBanned,now()).run();
    await audit(db,actor,"user_owner_overrides","user",userId,
      `invisible=${invisible}; bypass=${bypass}; wallet_frozen=${frozen}; wallet_banned=${walletBanned}`);
    return json({ok:true,user:await getUserDetails(db,userId)});
  }

  if (parts[4] === "device-ban" && request.method === "POST") {
    requirePermission(actor, "users.device.ban");
    const body = await bodyJson(request);
    const deviceKey = String(body.device_key ?? body.token ?? "").trim().slice(0,500);
    if (!deviceKey) return json({ok:false,error:"device_key_required"},{status:400});
    const banned = body.banned === false ? 0 : 1;
    const note = String(body.note ?? "").trim().slice(0,300);
    await db.prepare(
      `INSERT INTO owner_device_bans(device_key,user_id,banned,note,updated_at) VALUES(?,?,?,?,?)
       ON CONFLICT(device_key) DO UPDATE SET user_id=excluded.user_id,banned=excluded.banned,note=excluded.note,updated_at=excluded.updated_at`
    ).bind(deviceKey,userId,banned,note,now()).run();
    if (banned) {
      await db.prepare("UPDATE push_devices SET enabled=0 WHERE user_id=? AND (device_key=? OR token=?)")
        .bind(userId,deviceKey,deviceKey).run();
    }
    await audit(db,actor,banned?"device_ban":"device_unban","user",userId,deviceKey.slice(0,80));
    return json({ok:true,user:await getUserDetails(db,userId)});
  }

  return null;
}

async function handleRooms(request, db, actor, url, parts, env) {
  if (parts.length === 3 && request.method === "GET") {
    requirePermission(actor, "rooms.view");
    return json({ ok: true, rooms: await listRooms(db, url.searchParams.get("q") ?? "") });
  }
  const roomId = decodeURIComponent(parts[3] ?? "");
  if (!roomId) return json({ ok: false, error: "room_id_required" }, { status: 400 });

  if (parts.length === 4 && request.method === "POST") {
    const body = await bodyJson(request);
    const editsRoom=Object.prototype.hasOwnProperty.call(body,"name") || Object.prototype.hasOwnProperty.call(body,"seat_count");
    const editsLock=Object.prototype.hasOwnProperty.call(body,"locked");
    if(editsRoom) requirePermission(actor,"rooms.edit");
    if(editsLock) requirePermission(actor,"rooms.lock");
    if(!editsRoom && !editsLock) return json({ok:false,error:"no_room_change_requested"},{status:400});
    const room = await db.prepare("SELECT id, name, seat_count, locked FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "not_found" }, { status: 404 });
    const name = body.name == null ? room.name : String(body.name).trim().slice(0, 80) || room.name;
    const seats = body.seat_count == null ? Number(room.seat_count) : clampInt(body.seat_count, 8, 42, Number(room.seat_count));
    const locked = body.locked == null ? Number(room.locked) : (body.locked === true ? 1 : 0);
    await db.prepare("UPDATE rooms SET name = ?, seat_count = ?, locked = ?, updated_at = ? WHERE id = ?")
      .bind(name, seats, locked, now(), roomId).run();
    await audit(db, actor, "room_update", "room", roomId, `locked=${locked}; seats=${seats}`);
    return json({ ok: true });
  }

  if (parts.length === 4 && request.method === "DELETE") {
    // Only the platform owner deletes rooms (Vinay, 2026-11-20): panel
    // staff cannot, and there is no rooms.delete permission to grant
    // anymore — the permission was removed with this check.
    if (actor.type !== "owner") return json({ ok:false,error:"owner_only" }, { status:403 });
    // Full room teardown (audit 2026-11-20): the old delete removed only
    // the controls row and the room row, orphaning every room-scoped row
    // (admins, bans, messages, themes, pouches, lamp state) and the R2
    // avatar. The controls row goes too, so a deleted room leaves no
    // stale platform ban behind for a later room with the same id.
    const { avatarKey } = await deleteRoomRows(db, roomId, env?.FILES ?? null);
    await db.prepare("DELETE FROM owner_room_controls WHERE room_id = ?").bind(roomId).run();
    await ensureRoomPinSchema(db);
    await db.prepare("DELETE FROM room_pins WHERE room_id = ?").bind(roomId).run();
    if (avatarKey) {
      try {
        if (env?.FILES) await env.FILES.delete(avatarKey);
      } catch (_) {}
    }
    await audit(db, actor, "room_delete", "room", roomId, "room removed");
    return json({ ok: true });
  }

  if (parts[4] === "pin" && request.method === "POST") {
    // Room pin (Mr. Wrong, 2026-12-12): fixed list position 1..100,
    // or {position:null} to unpin. Same rooms.edit permission as
    // room name/seats edits.
    requirePermission(actor,"rooms.edit");
    const body=await bodyJson(request);
    const exists=await db.prepare("SELECT id FROM rooms WHERE id=?").bind(roomId).first();
    if(!exists)return json({ok:false,error:"not_found"},{status:404});
    if(!Object.prototype.hasOwnProperty.call(body,"position")) {
      return json({ok:false,error:"position_required"},{status:400});
    }
    try {
      const result=await setRoomPin(db,roomId,body.position,now());
      await audit(db,actor,result.pin_position==null?"room_unpin":"room_pin","room",roomId,
        result.pin_position==null?"unpinned":`position=${result.pin_position}`);
      return json({ok:true,...result});
    } catch (error) {
      if (error?.code === "invalid_pin_position") {
        return json({ok:false,error:"invalid_pin_position"},{status:400});
      }
      throw error;
    }
  }

  if (parts[4] === "ban" && request.method === "POST") {
    requirePermission(actor,"rooms.ban");
    const body=await bodyJson(request);
    const exists=await db.prepare("SELECT id FROM rooms WHERE id=?").bind(roomId).first();
    if(!exists)return json({ok:false,error:"not_found"},{status:404});
    const banned=body.banned===false?0:1;
    const note=String(body.note ?? "").trim().slice(0,300);
    await db.prepare(
      `INSERT INTO owner_room_controls(room_id,banned,note,updated_at) VALUES(?,?,?,?)
       ON CONFLICT(room_id) DO UPDATE SET banned=excluded.banned,note=excluded.note,updated_at=excluded.updated_at`
    ).bind(roomId,banned,note,now()).run();
    if(banned) await db.prepare("DELETE FROM room_members WHERE room_id=?").bind(roomId).run();
    await audit(db,actor,banned?"room_ban":"room_unban","room",roomId,note);
    return json({ok:true,banned:Boolean(banned)});
  }

  if (parts[4] === "live" && request.method === "GET") {
    requirePermission(actor,"rooms.live");
    const room = await db.prepare(
      `SELECT r.*,COALESCE(u.display_name,'') AS owner_name,ri.image_key,
              COALESCE(rs.theme_id,'dark') AS theme_id,COALESCE(rs.announcement,'') AS announcement,
              COALESCE(rs.party_mode,'Friends-making Party') AS party_mode,
              COALESCE(rs.room_mode,'voice') AS room_mode,COALESCE(rs.lock_password_code,'') AS lock_code,
              COALESCE(ct.asset_key,'') AS background_key
         FROM rooms r LEFT JOIN users u ON u.id=r.owner_user_id
         LEFT JOIN room_images ri ON ri.room_id=r.id
         LEFT JOIN room_settings rs ON rs.room_id=r.id
         LEFT JOIN room_custom_themes ct ON ct.id=rs.theme_id AND ct.room_id=r.id
        WHERE r.id=?`
    ).bind(roomId).first();
    if(!room) return json({ok:false,error:"not_found"},{status:404});
    // The room lock code is a credential (audit A5, 2026-11-20): staff
    // investigating a room only learn whether a code is set; only the
    // platform owner sees the code itself.
    const lockCode = String(room.lock_code ?? "");
    room.lock_code_set = lockCode.length > 0;
    if (actor.type !== "owner") room.lock_code = "";
    const members=await db.prepare(
      `SELECT m.user_id,m.seat_index,m.mic_muted,m.joined_at,m.updated_at,
              u.public_id,u.display_name,u.avatar_key,u.vip_level
         FROM room_members m LEFT JOIN users u ON u.id=m.user_id
        WHERE m.room_id=? ORDER BY CASE WHEN m.seat_index IS NULL THEN 1 ELSE 0 END,m.seat_index,m.joined_at`
    ).bind(roomId).all();
    return json({ok:true,room,members:members.results ?? []});
  }

  if (parts[4] === "media" && request.method === "POST") {
    requirePermission(actor,"rooms.media");
    const body=await bodyJson(request);
    const room=await db.prepare("SELECT owner_user_id FROM rooms WHERE id=?").bind(roomId).first();
    if(!room) return json({ok:false,error:"not_found"},{status:404});
    const ts=now();
    if(Object.prototype.hasOwnProperty.call(body,"image_key")){
      const imageKey=String(body.image_key ?? "").trim().slice(0,500);
      if(imageKey){
        await db.prepare(
          "INSERT INTO room_images(room_id,image_key,updated_at) VALUES(?,?,?) ON CONFLICT(room_id) DO UPDATE SET image_key=excluded.image_key,updated_at=excluded.updated_at"
        ).bind(roomId,imageKey,ts).run();
      }else{
        await db.prepare("DELETE FROM room_images WHERE room_id=?").bind(roomId).run();
      }
    }
    if(Object.prototype.hasOwnProperty.call(body,"background_key")){
      const backgroundKey=String(body.background_key ?? "").trim().slice(0,500);
      await db.prepare("INSERT OR IGNORE INTO room_settings(room_id,updated_at) VALUES(?,?)").bind(roomId,ts).run();
      if(backgroundKey){
        const themeId="owner-theme-"+roomId;
        await db.prepare(
          `INSERT INTO room_custom_themes(id,room_id,owner_user_id,name,asset_key,price_coins,created_at,expires_at)
           VALUES(?,?,?,?,?,0,?,NULL)
           ON CONFLICT(id) DO UPDATE SET asset_key=excluded.asset_key,created_at=excluded.created_at,expires_at=NULL`
        ).bind(themeId,roomId,room.owner_user_id,"Owner Background",backgroundKey,ts).run();
        await db.prepare("UPDATE room_settings SET theme_id=?,updated_at=? WHERE room_id=?").bind(themeId,ts,roomId).run();
      }else{
        await db.prepare("UPDATE room_settings SET theme_id='dark',updated_at=? WHERE room_id=?").bind(ts,roomId).run();
        await db.prepare("DELETE FROM room_custom_themes WHERE id=?").bind("owner-theme-"+roomId).run();
      }
    }
    await audit(db,actor,"room_media_update","room",roomId,"DP/background override");
    return json({ok:true});
  }

  if (parts[4] === "theme" && request.method === "POST") {
    requirePermission(actor,"rooms.theme");
    const body=await bodyJson(request);
    const themeId=String(body.theme_id ?? "dark").trim().slice(0,120);
    await db.prepare("INSERT OR IGNORE INTO room_settings(room_id,updated_at) VALUES(?,?)").bind(roomId,now()).run();
    await db.prepare("UPDATE room_settings SET theme_id=?,updated_at=? WHERE room_id=?").bind(themeId,now(),roomId).run();
    await audit(db,actor,"room_theme_override","room",roomId,themeId);
    return json({ok:true,theme_id:themeId});
  }
  return null;
}


async function handleEconomy(request, db, actor) {
  const key = "economy.coin_rate";
  const fallback = 8000000;
  if (request.method === "GET") {
    requirePermission(actor, "economy.view");
    const row = await db.prepare("SELECT value_json, updated_at FROM owner_settings WHERE key = ?").bind(key).first();
    const value = safeParse(row?.value_json, {});
    const parsed = Number(value?.coins_per_usd);
    const coinsPerUsd = Number.isSafeInteger(parsed) && parsed > 0 ? parsed : fallback;
    return json({ ok: true, coins_per_usd: coinsPerUsd, updated_at: row?.updated_at ?? null });
  }
  if (request.method !== "POST") return null;

  requirePermission(actor, "economy.coin_rate.edit");
  const body = await bodyJson(request);
  const coinsPerUsd = Number(body.coins_per_usd);
  if (!Number.isSafeInteger(coinsPerUsd) || coinsPerUsd < 1 || coinsPerUsd > 900000000000000) {
    return json({ ok: false, error: "invalid_coins_per_usd" }, { status: 400 });
  }
  const current = await db.prepare("SELECT value_json FROM owner_settings WHERE key = ?").bind(key).first();
  const oldValue = safeParse(current?.value_json, {});
  const oldRate = Number.isSafeInteger(Number(oldValue?.coins_per_usd)) && Number(oldValue?.coins_per_usd) > 0
    ? Number(oldValue.coins_per_usd)
    : fallback;
  const ts = now();
  const value = { coins_per_usd: coinsPerUsd };
  await db.prepare(
    "INSERT INTO owner_settings (key, value_json, updated_at) VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json, updated_at=excluded.updated_at"
  ).bind(key, JSON.stringify(value), ts).run();
  await audit(db, actor, "coin_rate_update", "economy", "coin_rate", `old=${oldRate}; new=${coinsPerUsd}`);
  return json({ ok: true, coins_per_usd: coinsPerUsd, updated_at: ts });
}

async function handleSettings(request, db, actor, parts) {
  if (parts.length === 3 && request.method === "GET") {
    const settingPermissions={
      "feature.voice":"settings.feature.voice",
      "feature.gifts":"settings.feature.gifts",
      "feature.games":"settings.feature.games",
      "feature.messages":"settings.feature.messages",
      "feature.room_creation":"settings.feature.room_creation",
      "feature.aladdin_lamp":"settings.feature.aladdin_lamp",
      "feature.red_pocket":"settings.feature.red_pocket",
      "feature.friends_call":"settings.feature.friends_call",
      "feature.visitors":"settings.feature.visitors",
      "maintenance":"settings.maintenance",
    };
    const mayViewAll=can(actor,"settings.view");
    const selectedKeys=Object.entries(settingPermissions).filter(([,permission])=>can(actor,permission)).map(([key])=>key);
    if(!mayViewAll&&!selectedKeys.length)requirePermission(actor,"settings.view");
    const rows = await db.prepare("SELECT key, value_json, updated_at FROM owner_settings ORDER BY key ASC").all();
    const visible=(rows.results ?? []).filter((row)=>mayViewAll||selectedKeys.includes(String(row.key)));
    return json({ ok: true, settings: visible.map((row) => ({ ...row, value: safeParse(row.value_json, {}) })) });
  }
  if (parts.length === 4 && request.method === "POST") {
    const key = decodeURIComponent(parts[3]).trim().slice(0, 100);
    const permissionByKey={
      "feature.voice":"settings.feature.voice",
      "feature.gifts":"settings.feature.gifts",
      "feature.games":"settings.feature.games",
      "feature.messages":"settings.feature.messages",
      "feature.room_creation":"settings.feature.room_creation",
      "feature.aladdin_lamp":"settings.feature.aladdin_lamp",
      "feature.red_pocket":"settings.feature.red_pocket",
      "feature.friends_call":"settings.feature.friends_call",
      "feature.visitors":"settings.feature.visitors",
      "maintenance":"settings.maintenance",
    };
    const settingPermission=permissionByKey[key];
    if(!settingPermission)return json({ok:false,error:"setting_not_assignable"},{status:403});
    requirePermission(actor,settingPermission);
    const body = await bodyJson(request);
    const value = body.value ?? {};
    await db.prepare(
      "INSERT INTO owner_settings (key, value_json, updated_at) VALUES (?, ?, ?) ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json, updated_at=excluded.updated_at"
    ).bind(key, JSON.stringify(value), now()).run();
    await audit(db, actor, "setting_update", "setting", key, "configuration updated");
    return json({ ok: true, key, value });
  }
  return null;
}



async function handleNotifications(request, db, actor, parts) {
  if(actor.type!=="owner"){
    const error=new Error("owner_only_notifications");
    error.status=403;
    throw error;
  }
  if(parts.length===3 && request.method==="GET"){
    requirePermission(actor,"notifications.read");
    const rows=await db.prepare(
      "SELECT id,kind,title,body,user_id,read_at,created_at FROM owner_notifications ORDER BY created_at DESC LIMIT 300"
    ).all();
    return json({ok:true,notifications:rows.results ?? []});
  }
  if(parts.length===3 && request.method==="POST"){
    requirePermission(actor,"notifications.write");
    const body=await bodyJson(request);
    const title=String(body.title ?? "Owner notification").trim().slice(0,160);
    const message=String(body.body ?? "").trim().slice(0,2000);
    if(!message) return json({ok:false,error:"body_required"},{status:400});
    const notificationId=id();
    await db.prepare(
      "INSERT INTO owner_notifications(id,kind,title,body,user_id,read_at,created_at) VALUES(?,?,?,?,?,NULL,?)"
    ).bind(notificationId,String(body.kind ?? "platform").slice(0,40),title,message,String(body.user_id ?? "").trim()||null,now()).run();
    await audit(db,actor,"notification_create","notification",notificationId,title);
    return json({ok:true,id:notificationId});
  }
  const notificationId=decodeURIComponent(parts[3] ?? "");
  if(notificationId && parts[4]==="read" && request.method==="POST"){
    requirePermission(actor,"notifications.write");
    await db.prepare("UPDATE owner_notifications SET read_at=? WHERE id=?").bind(now(),notificationId).run();
    return json({ok:true});
  }
  if(notificationId && request.method==="DELETE"){
    requirePermission(actor,"notifications.write");
    await db.prepare("DELETE FROM owner_notifications WHERE id=?").bind(notificationId).run();
    await audit(db,actor,"notification_delete","notification",notificationId,"deleted");
    return json({ok:true});
  }
  return null;
}

async function handleMessaging(request, db, actor, url, parts) {
  if(parts[2]==="messages" && request.method==="POST"){
    const body=await bodyJson(request);
    requirePermission(actor,body.all_users===true?"messaging.send.all":"messaging.send.selected");
    const message=String(body.text ?? "").trim().slice(0,2000);
    if(!message) return json({ok:false,error:"message_required"},{status:400});
    let recipients=[];
    if(body.all_users===true){
      const rows=await db.prepare("SELECT id FROM users WHERE id<>'darkvibex_official' ORDER BY created_at ASC LIMIT 10000").all();
      recipients=(rows.results ?? []).map(r=>String(r.id));
    }else{
      recipients=Array.isArray(body.user_ids)?body.user_ids.map(String).filter(Boolean).slice(0,1000):[];
    }
    const ts=now();
    await audit(db,actor,"official_message_started","users",body.all_users===true?"all":String(recipients.length),`${recipients.length} recipients`);
    // Sequential per-user inserts timed out past a few thousand users and
    // left a partial send with no audit trail (audit A4, 2026-11-20):
    // batch the inserts in chunks of 100 instead.
    const MESSAGE_BATCH_SIZE = 100;
    for (let start = 0; start < recipients.length; start += MESSAGE_BATCH_SIZE) {
      const chunk = recipients.slice(start, start + MESSAGE_BATCH_SIZE);
      await db.batch(chunk.map((userId) => db.prepare(
        "INSERT INTO direct_messages(id,sender_user_id,receiver_user_id,text,created_at,read_at) VALUES(?,?,?,?,?,NULL)"
      ).bind(id(), "darkvibex_official", userId, message, ts)));
    }
    await audit(db,actor,"official_message","users",body.all_users===true?"all":String(recipients.length),message.slice(0,120));
    return json({ok:true,sent:recipients.length});
  }
  // Role tags only (Vinay, 2026-11-23): drop any pre-existing custom /
  // V Official rows on every tags call — the one-shot schema wipe only
  // runs once per worker isolate, so it cannot be relied on here.
  if(parts[2]==="tags"){
    await db.prepare("DELETE FROM owner_user_tags WHERE kind <> 'role_tag'").run();
  }
  if(parts[2]==="tags" && request.method==="POST"){
    requirePermission(actor,"tags.apply");
    const body=await bodyJson(request);
    // Role tags only (Vinay, 2026-11-23): the Owner Panel shows just the
    // six role-tag images — no name, colour, designation or type. The
    // panel sends a public ID (or internal ids) plus the chosen tag.
    const ROLE_TAGS={
      "coin-seller":"Coin Seller",
      "cs":"CS",
      "cs-leader":"CS Leader",
      "merchant":"Merchant",
      "admin":"Admin",
      "official":"Official",
    };
    const roleTag=String(body.role_tag ?? "").trim().toLowerCase();
    if(!ROLE_TAGS[roleTag]) return json({ok:false,error:"invalid_role_tag"},{status:400});
    const userIds=new Set(Array.isArray(body.user_ids)?body.user_ids.map(String).filter(Boolean):[]);
    const publicIds=Array.isArray(body.public_ids)
      ? body.public_ids.map((value)=>String(value).replace(/\D/g,"")).filter(Boolean)
      : [];
    if(publicIds.length){
      const variants=new Set();
      for(const raw of publicIds){
        const stripped=String(Number(raw));
        variants.add(stripped);
        variants.add(stripped.padStart(8,"0"));
      }
      const values=[...variants];
      const rows=await db.prepare(
        `SELECT id FROM users WHERE public_id IN (${values.map(() => "?").join(",")})`
      ).bind(...values).all();
      for(const row of rows.results ?? []) userIds.add(String(row.id));
    }
    const ids=[...userIds].slice(0,1000);
    if(!ids.length) return json({ok:false,error:"users_required"},{status:400});
    const name=ROLE_TAGS[roleTag];
    const tagId="role-"+roleTag;
    const ts=now();
    // Tag lagte hi wallet automatic add hota hai (Vinay, 2026-11-23):
    // a seller/merchant wallet only exists when users.role matches
    // (ensureRoleWallet throws otherwise), and the app only shows it
    // for that role — so the tag sets the role first, then creates
    // the wallet. Granting a role needs users.role.edit, the same
    // permission as the user-edit screen — checked up front so a
    // tag is never half-applied. Removing a tag later never touches
    // the wallet or the role: the wallet holds money.
    const walletRole=roleTag==="coin-seller" ? "coin_seller" : roleTag==="merchant" ? "merchant" : null;
    if(walletRole && !can(actor,"users.role.edit")){
      return json({ok:false,error:"users_role_edit_required"},{status:403});
    }
    for(const userId of ids){
      if(walletRole){
        // Coinseller/merchant tag = position (2026-12-13): ek hi core
        // role + wallet + purana tag sync karta hai, purane role
        // wallet ke coins Treasury sweep (frozen exception). Treasury
        // asal balance confirm bina sweep wala switch fail-closed.
        try {
          await setUserPosition(db,{user_id:userId,actor:actor.id,
            position:walletRole==="coin_seller" ? "coinseller" : "merchant"});
        } catch(e){
          return json({ok:false,error:e.code || "position_conflict"},
            {status:e.status || 409});
        }
        continue;
      }
      // One role tag per ID: applying a new one replaces the old.
      await db.prepare("DELETE FROM owner_user_tags WHERE user_id=? AND kind='role_tag'").bind(userId).run();
      await db.prepare(
        `INSERT INTO owner_user_tags(user_id,tag_id,name,color,kind,designation,background_color,created_at,updated_at)
         VALUES(?,?,?,?, 'role_tag','','',?,?)
         ON CONFLICT(user_id,tag_id) DO UPDATE SET name=excluded.name,updated_at=excluded.updated_at`
      ).bind(userId,tagId,name,"#FFD54F",ts,ts).run();
    }
    await audit(db,actor,"tag_apply","users",String(ids.length),name+(walletRole ? " + "+walletRole+" wallet" : ""));
    return json({ok:true,tagged:ids.length,name,tag_id:tagId,role_tag:roleTag,wallet_added:Boolean(walletRole),role:walletRole});
  }
  if(parts[2]==="tags" && request.method==="GET"){
    requirePermission(actor,"tags.view");
    const kind=String(url.searchParams.get("kind") ?? "").trim();
    const rows=await db.prepare(
      `SELECT t.user_id,t.tag_id,t.name,t.color,t.kind,t.designation,t.background_color,t.updated_at,
              u.public_id,u.display_name,u.avatar_key
         FROM owner_user_tags t LEFT JOIN users u ON u.id=t.user_id
        WHERE (?='' OR t.kind=?) ORDER BY t.designation,t.updated_at DESC LIMIT 1000`
    ).bind(kind,kind).all();
    return json({ok:true,tags:rows.results ?? []});
  }
  const userId=decodeURIComponent(parts[3] ?? "");
  const tagId=decodeURIComponent(parts[4] ?? "");
  if(parts[2]==="tags" && userId && tagId && request.method==="DELETE"){
    requirePermission(actor,"tags.remove");
    // Coinseller/merchant tag hatana = position hatana (2026-12-13):
    // role/wallet/tag sync rahe, purane wallet coins Treasury sweep
    // (frozen exception). Baaki tags sirf tag row hat ti hai.
    const posRole=tagId==="role-coin-seller" ? "coin_seller"
      : tagId==="role-merchant" ? "merchant" : null;
    if(posRole){
      const u=await db.prepare("SELECT role FROM users WHERE id=?").bind(userId).first();
      if(u && String(u.role)===posRole){
        try {
          await setUserPosition(db,{user_id:userId,actor:actor.id,position:"none"});
        } catch(e){
          return json({ok:false,error:e.code || "position_conflict"},
            {status:e.status || 409});
        }
        await audit(db,actor,"tag_remove","user",userId,tagId);
        return json({ok:true});
      }
    }
    await db.prepare("DELETE FROM owner_user_tags WHERE user_id=? AND tag_id=?").bind(userId,tagId).run();
    await audit(db,actor,"tag_remove","user",userId,tagId);
    return json({ok:true});
  }
  return null;
}

async function handleRolesPosts(request, db, actor, url, parts) {
  const kind=String(url.searchParams.get("kind") ?? "role").trim()==="post"?"post":"role";
  if(parts.length===3 && request.method==="GET"){
    requirePermission(actor,"roles.view");
    const rows=await db.prepare(
      "SELECT kind,id,name,enabled,sort_order,price_coins,json_data,updated_at FROM owner_catalog WHERE kind=? ORDER BY sort_order,updated_at DESC"
    ).bind(kind).all();
    return json({ok:true,kind,items:(rows.results ?? []).map(parseStoreRow)});
  }
  if(parts.length===3 && request.method==="POST"){
    requirePermission(actor,"roles.save");
    const body=await bodyJson(request);
    const itemId=String(body.id ?? id()).trim().slice(0,100);
    const name=String(body.name ?? "").trim().slice(0,100);
    if(!name) return json({ok:false,error:"name_required"},{status:400});
    const data=body.data&&typeof body.data==="object"&&!Array.isArray(body.data)?body.data:{};
    await db.prepare(
      `INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES(?,?,?,?,?,0,'',?,?)
       ON CONFLICT(kind,id) DO UPDATE SET name=excluded.name,enabled=excluded.enabled,sort_order=excluded.sort_order,json_data=excluded.json_data,updated_at=excluded.updated_at`
    ).bind(kind,itemId,name,body.enabled===false?0:1,clampInt(body.sort_order ?? 0,-100000,100000,0),JSON.stringify(data),now()).run();
    await audit(db,actor,"role_post_upsert",kind,itemId,name);
    return json({ok:true,id:itemId});
  }
  const itemId=decodeURIComponent(parts[3] ?? "");
  if(itemId && request.method==="DELETE"){
    requirePermission(actor,"roles.delete");
    await db.prepare("DELETE FROM owner_catalog WHERE kind=? AND id=?").bind(kind,itemId).run();
    await audit(db,actor,"role_post_delete",kind,itemId,"deleted");
    return json({ok:true});
  }
  return null;
}

async function handleBanners(request, db, actor, parts) {
  if(parts.length===3 && request.method==="GET"){
    requirePermission(actor,"banners.view");
    const rows=await db.prepare(
      "SELECT kind,id,name,enabled,sort_order,price_coins,json_data,updated_at FROM owner_catalog WHERE kind='banner' ORDER BY sort_order,updated_at DESC"
    ).all();
    return json({ok:true,banners:(rows.results ?? []).map(parseStoreRow)});
  }
  if(parts.length===3 && request.method==="POST"){
    requirePermission(actor,"banners.save");
    const body=await bodyJson(request);
    const bannerId=String(body.id ?? id()).trim().slice(0,100);
    const name=String(body.name ?? "Banner").trim().slice(0,100);
    const data={asset_key:String(body.asset_key ?? "").trim().slice(0,500),link:String(body.link ?? "").trim().slice(0,500),
      starts_at:Number(body.starts_at ?? 0)||null,ends_at:Number(body.ends_at ?? 0)||null};
    await db.prepare(
      `INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES('banner',?,?,?, ?,0,'',?,?)
       ON CONFLICT(kind,id) DO UPDATE SET name=excluded.name,enabled=excluded.enabled,sort_order=excluded.sort_order,json_data=excluded.json_data,updated_at=excluded.updated_at`
    ).bind(bannerId,name,body.enabled===false?0:1,clampInt(body.sort_order ?? 0,-100000,100000,0),JSON.stringify(data),now()).run();
    await audit(db,actor,"banner_upsert","banner",bannerId,name);
    return json({ok:true,id:bannerId});
  }
  const bannerId=decodeURIComponent(parts[3] ?? "");
  if(bannerId && request.method==="DELETE"){
    requirePermission(actor,"banners.delete");
    await db.prepare("DELETE FROM owner_catalog WHERE kind='banner' AND id=?").bind(bannerId).run();
    await audit(db,actor,"banner_delete","banner",bannerId,"deleted");
    return json({ok:true});
  }
  return null;
}

// The three games the app actually offers (audit A7, 2026-11-20): the
// Games view used to list only saved game_config overrides, so with no
// overrides the owner could not discover what is configurable. The GET
// below always lists these three, merged with their saved override.
const BASE_GAMES = [
  { id: "ludo", name: "Ludo" },
  { id: "fruit-party", name: "Girls Party" },
  { id: "greedy-girl", name: "Greedy Girl" },
];

async function handleGamesOwner(request, db, actor, url) {
  if(request.method==="GET"){
    requirePermission(actor,"games.view");
    const userQuery=String(url.searchParams.get("user_id") ?? "").trim();
    const [catalog,bets]=await Promise.all([
      db.prepare("SELECT kind,id,name,enabled,sort_order,price_coins,json_data,updated_at FROM owner_catalog WHERE kind='game_config' ORDER BY sort_order,updated_at DESC").all(),
      db.prepare(
        `SELECT game_id,COUNT(*) AS bets,COALESCE(SUM(stake),0) AS wagered,COALESCE(SUM(payout),0) AS payout,
                COALESCE(SUM(stake-payout),0) AS house_result
           FROM game_bets GROUP BY game_id ORDER BY wagered DESC LIMIT 100`
      ).all()
    ]);
    let userInvestigation=null;
    let userError=null;
    if(userQuery){
      const user=await db.prepare(
        "SELECT id,public_id,display_name FROM users WHERE id=? OR public_id=? LIMIT 1"
      ).bind(userQuery,userQuery).first();
      if(!user){
        userError="user_not_found";
      }else{
        const [summary,recent,byGame]=await Promise.all([
          db.prepare(
            `SELECT COUNT(*) AS bet_count,COALESCE(SUM(stake),0) AS wagered,
                    COALESCE(SUM(payout),0) AS payout,COALESCE(SUM(stake-payout),0) AS house_result
               FROM game_bets WHERE user_id=?`
          ).bind(user.id).first(),
          db.prepare(
            "SELECT game_id,stake,result,payout,created_at FROM game_bets WHERE user_id=? ORDER BY created_at DESC LIMIT 100"
          ).bind(user.id).all(),
          db.prepare(
            `SELECT game_id,COUNT(*) AS bets,COALESCE(SUM(stake),0) AS wagered,
                    COALESCE(SUM(payout),0) AS payout,COALESCE(SUM(stake-payout),0) AS house_result
               FROM game_bets WHERE user_id=? GROUP BY game_id ORDER BY wagered DESC LIMIT 100`
          ).bind(user.id).all(),
        ]);
        userInvestigation={
          user:{id:String(user.id),public_id:user.public_id,display_name:user.display_name},
          bet_count:Number(summary?.bet_count ?? 0),
          wagered:Number(summary?.wagered ?? 0),
          payout:Number(summary?.payout ?? 0),
          house_result:Number(summary?.house_result ?? 0),
          by_game:byGame.results ?? [],
          recent:recent.results ?? [],
        };
      }
    }
    const overrides = new Map((catalog.results ?? []).map((row) => [String(row.id), parseStoreRow(row)]));
    const games = [
      ...BASE_GAMES.map((base) => overrides.get(base.id) ?? {
        kind: "game_config",
        id: base.id,
        name: base.name,
        enabled: 1,
        sort_order: 0,
        price_coins: 0,
        country: "",
        data: { min_bet: 1, max_bet: 1000000 },
        updated_at: 0,
        source: "base",
      }),
      ...[...overrides.values()].filter((row) => !BASE_GAMES.some((base) => base.id === row.id)),
    ];
    return json({ok:true,games,stats:bets.results ?? [],user_investigation:userInvestigation,user_error:userError});
  }
  if(request.method==="POST"){
    requirePermission(actor,"games.configure");
    const body=await bodyJson(request);
    const gameId=String(body.id ?? "").trim().slice(0,100);
    if(!gameId) return json({ok:false,error:"game_id_required"},{status:400});
    const existing=await db.prepare("SELECT name,json_data FROM owner_catalog WHERE kind='game_config' AND id=?").bind(gameId).first();
    const oldData=safeParse(existing?.json_data,{});
    const data={...oldData,...(body.data&&typeof body.data==="object"?body.data:{}),
      min_bet:clampInt(body.min_bet ?? oldData.min_bet ?? 1,1,900000000000000,1),
      max_bet:clampInt(body.max_bet ?? oldData.max_bet ?? 1000000,1,900000000000000,1000000)};
    await db.prepare(
      `INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES('game_config',?,?,?,0,0,'',?,?)
       ON CONFLICT(kind,id) DO UPDATE SET name=excluded.name,enabled=excluded.enabled,json_data=excluded.json_data,updated_at=excluded.updated_at`
    ).bind(gameId,String(body.name ?? existing?.name ?? gameId).slice(0,100),body.enabled===false?0:1,JSON.stringify(data),now()).run();
    await audit(db,actor,"game_config_update","game",gameId,`enabled=${body.enabled!==false}`);
    return json({ok:true});
  }
  return null;
}


const OWNER_PRICE_KINDS=new Set([
  "gift","frame","vehicle","entry","ring","bubble","profile_card","profile_background",
  "theme","banner","unique_id","room_theme"
]);

async function handlePricingOverrides(request, db, actor, url, parts) {
  if(request.method==="GET"){
    requirePermission(actor,"pricing.view");
    const userQuery=String(url.searchParams.get("user_id") ?? "").trim();
    const kind=String(url.searchParams.get("kind") ?? "").trim();
    let resolvedUserId=userQuery;
    if(userQuery){
      const found=await db.prepare("SELECT id FROM users WHERE id=? OR public_id=? LIMIT 1").bind(userQuery,userQuery).first();
      if(!found)return json({ok:true,overrides:[]});
      resolvedUserId=String(found.id);
    }
    const rows=await db.prepare(
      `SELECT o.user_id,o.kind,o.item_id,o.price_coins,o.free,o.duration_days,o.updated_at,
              u.public_id,u.display_name
         FROM owner_user_price_overrides o
         LEFT JOIN users u ON u.id=o.user_id
        WHERE (?='' OR o.user_id=?) AND (?='' OR o.kind=?)
        ORDER BY o.updated_at DESC LIMIT 500`
    ).bind(resolvedUserId,resolvedUserId,kind,kind).all();
    return json({ok:true,overrides:rows.results ?? []});
  }
  if(parts.length===3 && request.method==="POST"){
    requirePermission(actor,"pricing.save");
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim().slice(0,120);
    const kind=String(body.kind ?? "").trim().slice(0,60);
    const itemId=String(body.item_id ?? "*").trim().slice(0,120)||"*";
    if(!userId)return json({ok:false,error:"user_id_required"},{status:400});
    if(!OWNER_PRICE_KINDS.has(kind))return json({ok:false,error:"unsupported_price_override_kind"},{status:400});
    const user=await db.prepare("SELECT id FROM users WHERE id=? OR public_id=? LIMIT 1").bind(userId,userId).first();
    if(!user)return json({ok:false,error:"user_not_found"},{status:404});
    const resolvedUserId=String(user.id);
    const free=body.free===true?1:0;
    if(kind==="gift" && free===1){
      return json({ok:false,error:"free_gift_not_supported_use_price_override"},{status:400});
    }
    const rawPrice=body.price_coins;
    const price=rawPrice==null||rawPrice===""?null:Number(rawPrice);
    const rawDuration=body.duration_days;
    const duration=rawDuration==null||rawDuration===""?null:Number(rawDuration);
    if(price!=null&&(!Number.isSafeInteger(price)||price<0||price>900000000000000)){
      return json({ok:false,error:"invalid_override_price"},{status:400});
    }
    if(duration!=null&&(!Number.isSafeInteger(duration)||duration<0||duration>3650)){
      return json({ok:false,error:"invalid_override_duration"},{status:400});
    }
    await db.prepare(
      `INSERT INTO owner_user_price_overrides(user_id,kind,item_id,price_coins,free,duration_days,updated_at)
       VALUES(?,?,?,?,?,?,?)
       ON CONFLICT(user_id,kind,item_id) DO UPDATE SET price_coins=excluded.price_coins,
         free=excluded.free,duration_days=excluded.duration_days,updated_at=excluded.updated_at`
    ).bind(resolvedUserId,kind,itemId,price,free,duration,now()).run();
    await audit(db,actor,"user_price_override","user",resolvedUserId,
      `kind=${kind}; item=${itemId}; price=${price}; free=${free}; days=${duration}`);
    return json({ok:true,user_id:resolvedUserId,kind,item_id:itemId});
  }
  if(parts.length>=6 && request.method==="DELETE"){
    requirePermission(actor,"pricing.delete");
    const userId=decodeURIComponent(parts[3] ?? "");
    const kind=decodeURIComponent(parts[4] ?? "");
    const itemId=decodeURIComponent(parts.slice(5).join("/") || "*");
    await db.prepare("DELETE FROM owner_user_price_overrides WHERE user_id=? AND kind=? AND item_id=?")
      .bind(userId,kind,itemId).run();
    await audit(db,actor,"user_price_override_remove","user",userId,`kind=${kind}; item=${itemId}`);
    return json({ok:true});
  }
  return null;
}

async function handlePoliciesOwner(request, db, actor, parts) {
  if(request.method==="GET"){
    requirePermission(actor,"policies.view");
    const rows=await db.prepare(
      "SELECT key,value_json,updated_at FROM owner_settings WHERE key LIKE 'policy.%' ORDER BY key"
    ).all();
    return json({ok:true,policies:(rows.results ?? []).map(r=>({key:r.key,value:safeParse(r.value_json,{}),updated_at:r.updated_at}))});
  }
  if(request.method==="POST"){
    requirePermission(actor,"policies.save");
    const body=await bodyJson(request);
    const key=String(body.key ?? "").trim().slice(0,100);
    if(!key || /agency|\bbd\b|host|guardian|verification/i.test(key)){
      return json({ok:false,error:"invalid_or_excluded_policy"},{status:400});
    }
    // Audit F1 (2026-11-22): policies.save must never write economy.*
    // keys. A staffer holding only policies.save could otherwise POST
    // {"key":"economy.coin_rate"} and rewrite the coin rate, which is
    // protected behind economy.coin_rate.edit on the dedicated
    // /api/owner/economy endpoint. economy.* keys are rejected here
    // for every actor; the owner uses the economy endpoint instead.
    if(key.startsWith("economy.")){
      return json({ok:false,error:"invalid_or_excluded_policy"},{status:400});
    }
    const fullKey=key.startsWith("policy.")?key:"policy."+key;
    const value=body.value&&typeof body.value==="object"&&!Array.isArray(body.value)?body.value:{value:body.value};
    await db.prepare(
      "INSERT INTO owner_settings(key,value_json,updated_at) VALUES(?,?,?) ON CONFLICT(key) DO UPDATE SET value_json=excluded.value_json,updated_at=excluded.updated_at"
    ).bind(fullKey,JSON.stringify(value),now()).run();
    await audit(db,actor,"policy_update","policy",fullKey,JSON.stringify(value).slice(0,160));
    return json({ok:true,key:fullKey,value});
  }
  const key=decodeURIComponent(parts[3] ?? "");
  if(key && request.method==="DELETE"){
    requirePermission(actor,"policies.delete");
    // Audit F1: economy.* keys cannot be deleted through the policies
    // endpoint either (deleting economy.coin_rate would silently fall
    // back to the 8,000,000 default).
    if(key.startsWith("economy.")){
      return json({ok:false,error:"invalid_or_excluded_policy"},{status:400});
    }
    const fullKey=key.startsWith("policy.")?key:"policy."+key;
    await db.prepare("DELETE FROM owner_settings WHERE key=?").bind(fullKey).run();
    await audit(db,actor,"policy_delete","policy",fullKey,"deleted");
    return json({ok:true});
  }
  return null;
}


async function handleVipRules(request, db, actor, parts) {
  if (request.method === "GET") {
    requirePermission(actor,"vip.view");
    const overrides=await db.prepare(
      "SELECT id,name,enabled,json_data,updated_at FROM owner_catalog WHERE kind='vip_rule' ORDER BY CAST(id AS INTEGER) ASC"
    ).all();
    const byLevel=new Map((overrides.results ?? []).map(row=>[Number(row.id),row]));
    const levels=VIP_LEVELS.map(base=>{
      const row=byLevel.get(Number(base.level));
      const data=safeParse(row?.json_data,{});
      return {
        level:Number(base.level),
        id:String(base.level),
        name:String(row?.name ?? ("VIP "+base.level)),
        enabled:row==null ? 1 : Number(row.enabled ?? 1),
        upgrade_exp:Number(data.upgrade_exp ?? base.upgrade),
        maintain_exp:Number(data.maintain_exp ?? base.maintain),
        validity_days:Number(data.validity_days ?? base.days),
        entry_id:String(data.entry_id ?? ""),
        frame_id:String(data.frame_id ?? ""),
        chat_box_id:String(data.chat_box_id ?? ""),
        entry_effect_id:String(data.entry_effect_id ?? ""),
        vip_banner_id:String(data.vip_banner_id ?? ""),
        vehicle_entry_id:String(data.vehicle_entry_id ?? ""),
        mini_profile_panel_id:String(data.mini_profile_panel_id ?? ""),
        updated_at:Number(row?.updated_at ?? 0),
        source:row ? "owner" : "base",
      };
    });
    return json({ok:true,levels});
  }
  if (request.method === "POST") {
    requirePermission(actor,"vip.save");
    const body=await bodyJson(request);
    const level=clampInt(body.level,1,18,0);
    if(level<1||level>18)return json({ok:false,error:"vip_level_must_be_1_to_18"},{status:400});
    const base=VIP_LEVELS[level-1];
    const upgrade=Number(body.upgrade_exp);
    const maintain=Number(body.maintain_exp);
    const days=Number(body.validity_days);
    if(!Number.isFinite(upgrade)||upgrade<0)return json({ok:false,error:"invalid_upgrade_exp"},{status:400});
    if(!Number.isFinite(maintain)||maintain<0)return json({ok:false,error:"invalid_maintain_exp"},{status:400});
    if(!Number.isSafeInteger(days)||days<1||days>3650)return json({ok:false,error:"invalid_validity_days"},{status:400});
    const name=String(body.name ?? ("VIP "+level)).trim().slice(0,80)||("VIP "+level);
    const data={
      upgrade_exp:upgrade,
      maintain_exp:maintain,
      validity_days:days,
      entry_id:String(body.entry_id ?? "").trim().slice(0,120),
      frame_id:String(body.frame_id ?? "").trim().slice(0,120),
      chat_box_id:String(body.chat_box_id ?? "").trim().slice(0,120),
      entry_effect_id:String(body.entry_effect_id ?? "").trim().slice(0,120),
      vip_banner_id:String(body.vip_banner_id ?? "").trim().slice(0,120),
      vehicle_entry_id:String(body.vehicle_entry_id ?? "").trim().slice(0,120),
      mini_profile_panel_id:String(body.mini_profile_panel_id ?? "").trim().slice(0,120),
      base_total:Number(base?.total ?? 0),
    };
    await db.prepare(
      `INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES('vip_rule',?,?,?,?,0,'',?,?)
       ON CONFLICT(kind,id) DO UPDATE SET name=excluded.name,enabled=excluded.enabled,
         sort_order=excluded.sort_order,json_data=excluded.json_data,updated_at=excluded.updated_at`
    ).bind(String(level),name,body.enabled===false?0:1,level,JSON.stringify(data),now()).run();
    await audit(db,actor,"vip_rule_update","vip",String(level),
      `upgrade_exp=${upgrade}; maintain_exp=${maintain}; days=${days}; enabled=${body.enabled!==false}`);
    return json({ok:true,level});
  }
  const level=clampInt(decodeURIComponent(parts[3] ?? ""),1,18,0);
  if(level && request.method==="DELETE"){
    requirePermission(actor,"vip.reset");
    await db.prepare("DELETE FROM owner_catalog WHERE kind='vip_rule' AND id=?").bind(String(level)).run();
    await audit(db,actor,"vip_rule_reset","vip",String(level),"reset to base rule");
    return json({ok:true,level,reset:true});
  }
  return null;
}

function baseStoreItems(kind) {
  const k=String(kind ?? "").trim();
  if (k==="gift") {
    // H5-only catalog (2026-12-07): no hardcoded base gifts — the catalog
    // comes from D1 owner_catalog (kind='gift') only.
    return [];
  }
  if (k==="unique_id") {
    return BASE_UNIQUE_ID_CATALOG.map((item,index)=>({
      kind:k,id:String(item.public_id),name:String(item.public_id),enabled:1,sort_order:index,
      price_coins:Number(item.price_coins ?? 0),source:"base",
      data:{duration_days:Number(item.duration_days ?? 0),min_vip_level:0,tier:0,asset_key:""},
    }));
  }
  return COSMETIC_CATALOG.filter(item=>String(item.kind)===k).map((item,index)=>({
    kind:k,id:String(item.id),name:String(item.name),enabled:1,sort_order:index,
    price_coins:Number(item.price_coins ?? 0),source:"base",
    data:{
      min_vip_level:Number(item.min_vip_level ?? 0),
      duration_days:Number(item.duration_days ?? 30),
      tier:Number(item.tier ?? 0),
      asset_key:String(item.asset_key ?? ""),
      description:String(item.description ?? ""),
    },
  }));
}

function parseStoreRow(row) {
  let data={};
  try { data=JSON.parse(String(row?.json_data ?? "{}")) || {}; } catch (_) {}
  return {
    kind:String(row?.kind ?? ""),
    id:String(row?.id ?? ""),
    name:String(row?.name ?? ""),
    enabled:Number(row?.enabled ?? 1),
    sort_order:Number(row?.sort_order ?? 0),
    price_coins:Number(row?.price_coins ?? 0),
    updated_at:row?.updated_at ?? null,
    data,
  };
}

async function effectiveOwnerStore(db, kind) {
  const map=new Map(baseStoreItems(kind).map(item=>[item.id,item]));
  const rows=await db.prepare(
    "SELECT kind,id,name,enabled,sort_order,price_coins,json_data,updated_at FROM owner_catalog WHERE kind=? ORDER BY sort_order ASC,updated_at DESC"
  ).bind(kind).all();
  for(const raw of rows.results ?? []) {
    const row=parseStoreRow(raw);
    const previous=map.get(row.id) ?? {kind,id:row.id,source:"custom",data:{}};
    map.set(row.id,{
      ...previous,...row,
      source:previous.source==="base"?"override":"custom",
      data:{...(previous.data ?? {}),...(row.data ?? {})},
    });
  }
  return [...map.values()].sort((a,b)=>
    Number(a.sort_order ?? 0)-Number(b.sort_order ?? 0) ||
    String(a.name ?? "").localeCompare(String(b.name ?? ""))
  );
}

function storePermissionForKind(kind, action) {
  const normalized=String(kind ?? "").trim();
  if(normalized==="gift"||normalized==="gift_category") return "gifts."+action;
  if(normalized==="theme") return "themes.global."+action;
  if(["frame","vehicle","entry","ring","bubble","profile_card","profile_background","banner"].includes(normalized)) {
    return "assets."+action;
  }
  return "store."+action;
}

// Owner catalog/store kinds (audit A1, 2026-11-20): only the kinds a surface
// actually manages may be written through it. vip_rule and game_config have
// their own endpoints (vip.save / games.configure) and must never be written
// via catalog.save or store.save — a catalog-only staffer could otherwise
// overwrite VIP thresholds or bet limits. vip / vip_privilege / tag / custom
// have no readers at all, so writes to them are rejected too.
const CATALOG_KINDS = new Set(["gift","theme","frame","vehicle","entry","ring","bubble","profile_card","profile_background","banner"]);
const STORE_KINDS = new Set([...CATALOG_KINDS, "gift_category", "unique_id"]);

async function handleStore(request, db, actor, url, parts) {
  if (parts.length===3 && request.method==="GET") {
    const kind=String(url.searchParams.get("kind") ?? "").trim().slice(0,60);
    if(!kind) return json({ok:false,error:"kind_required"},{status:400});
    if(!STORE_KINDS.has(kind)) return json({ok:false,error:"kind_not_allowed"},{status:400});
    requirePermission(actor,storePermissionForKind(kind,"view"));
    return json({ok:true,kind,items:await effectiveOwnerStore(db,kind)});
  }
  if (parts.length===3 && request.method==="POST") {
    const body=await bodyJson(request);
    const kind=String(body.kind ?? "").trim().slice(0,60);
    if(kind && !STORE_KINDS.has(kind)) return json({ok:false,error:"kind_not_allowed"},{status:400});
    requirePermission(actor,storePermissionForKind(kind,"save"));
    const itemId=String(body.id ?? "").trim().slice(0,100);
    const name=String(body.name ?? itemId).trim().slice(0,120);
    if(!kind||!itemId||!name) return json({ok:false,error:"kind_id_name_required"},{status:400});
    if(kind==="unique_id"&&!/^\d{4,8}$/.test(itemId)) {
      return json({ok:false,error:"numeric_unique_id_required"},{status:400});
    }
    const price=clampInt(body.price_coins ?? 0,0,900000000000000,0);
    const sortOrder=clampInt(body.sort_order ?? 0,-100000,100000,0);
    const enabled=body.enabled===false?0:1;
    const data=body.data&&typeof body.data==="object"&&!Array.isArray(body.data)?body.data:{};
    await db.prepare(
      `INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES(?,?,?,?,?,?,?,?,?)
       ON CONFLICT(kind,id) DO UPDATE SET
         name=excluded.name,enabled=excluded.enabled,sort_order=excluded.sort_order,
         price_coins=excluded.price_coins,json_data=excluded.json_data,updated_at=excluded.updated_at`
    ).bind(kind,itemId,name,enabled,sortOrder,price,"",JSON.stringify(data),now()).run();
    await audit(db,actor,"store_upsert",kind,itemId,`${name}; price=${price}; enabled=${enabled}`);
    const items=await effectiveOwnerStore(db,kind);
    return json({ok:true,item:items.find(item=>item.id===itemId) ?? null});
  }
  if (parts.length===5 && request.method==="DELETE") {
    const kind=decodeURIComponent(parts[3]);
    const itemId=decodeURIComponent(parts[4]);
    if(!STORE_KINDS.has(kind)) return json({ok:false,error:"kind_not_allowed"},{status:400});
    requirePermission(actor,storePermissionForKind(kind,"remove"));
    const items=await effectiveOwnerStore(db,kind);
    const item=items.find(row=>row.id===itemId);
    if(!item) return json({ok:false,error:"not_found"},{status:404});
    await db.prepare(
      `INSERT INTO owner_catalog(kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES(?,?,?,?,?,?,?,?,?)
       ON CONFLICT(kind,id) DO UPDATE SET enabled=0,updated_at=excluded.updated_at`
    ).bind(kind,itemId,String(item.name||itemId),0,Number(item.sort_order||0),Number(item.price_coins||0),"",JSON.stringify(item.data||{}),now()).run();
    await audit(db,actor,"store_remove",kind,itemId,"removed from app store");
    return json({ok:true});
  }
  return null;
}

async function handleCatalog(request, db, actor, url, parts) {
  if (parts.length === 3 && request.method === "GET") {
    requirePermission(actor, "catalog.view");
    const filter = String(url.searchParams.get("kind") ?? "").trim();
    if (filter && !CATALOG_KINDS.has(filter)) return json({ ok: false, error: "kind_not_allowed" }, { status: 400 });
    const rows = filter
      ? await db.prepare("SELECT kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at FROM owner_catalog WHERE kind = ? ORDER BY sort_order ASC, updated_at DESC").bind(filter).all()
      : await db.prepare(`SELECT kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at FROM owner_catalog WHERE kind IN (${[...CATALOG_KINDS].map(() => "?").join(",")}) ORDER BY kind ASC, sort_order ASC, updated_at DESC LIMIT 500`).bind(...CATALOG_KINDS).all();
    return json({ ok: true, items: (rows.results ?? []).map((row) => ({ ...row, data: safeParse(row.json_data, {}) })) });
  }
  if (parts.length === 3 && request.method === "POST") {
    const body = await bodyJson(request);
    const itemKind = String(body.kind ?? "").trim().slice(0, 60);
    if (!CATALOG_KINDS.has(itemKind)) return json({ ok: false, error: "kind_not_allowed" }, { status: 400 });
    requirePermission(actor, "catalog.save");
    const itemId = String(body.id ?? "").trim().slice(0, 100) || id();
    const name = String(body.name ?? "").trim().slice(0, 120);
    if (!itemKind || !name) return json({ ok: false, error: "kind_and_name_required" }, { status: 400 });
    const enabled = body.enabled === false ? 0 : 1;
    const sortOrder = clampInt(body.sort_order ?? 0, -100000, 100000, 0);
    const priceCoins = clampInt(body.price_coins ?? 0, 0, 900000000000000, 0);
    const data = body.data && typeof body.data === "object" ? body.data : {};
    await db.prepare(
      `INSERT INTO owner_catalog (kind,id,name,enabled,sort_order,price_coins,country,json_data,updated_at)
       VALUES (?,?,?,?,?,?,?,?,?)
       ON CONFLICT(kind,id) DO UPDATE SET name=excluded.name, enabled=excluded.enabled,
         sort_order=excluded.sort_order, price_coins=excluded.price_coins, country=excluded.country,
         json_data=excluded.json_data, updated_at=excluded.updated_at`
    ).bind(itemKind, itemId, name, enabled, sortOrder, priceCoins, "", JSON.stringify(data), now()).run();
    await audit(db, actor, "catalog_upsert", itemKind, itemId, name);
    return json({ ok: true, id: itemId });
  }
  if (parts.length === 5 && request.method === "DELETE") {
    const itemKind = decodeURIComponent(parts[3]);
    const itemId = decodeURIComponent(parts[4]);
    if (!CATALOG_KINDS.has(itemKind)) return json({ ok: false, error: "kind_not_allowed" }, { status: 400 });
    requirePermission(actor, "catalog.remove");
    await db.prepare("DELETE FROM owner_catalog WHERE kind = ? AND id = ?").bind(itemKind, itemId).run();
    await audit(db, actor, "catalog_delete", itemKind, itemId, "item removed");
    return json({ ok: true });
  }
  return null;
}

async function handleAnnouncements(request, db, actor, parts) {
  if (parts.length === 3 && request.method === "GET") {
    requirePermission(actor, "announcements.view");
    const rows = await db.prepare(
      "SELECT id,title,body,enabled,starts_at,ends_at,created_at,updated_at FROM owner_announcements ORDER BY updated_at DESC LIMIT 200"
    ).all();
    return json({ ok: true, announcements: rows.results ?? [] });
  }
  if (parts.length === 3 && request.method === "POST") {
    requirePermission(actor, "announcements.save");
    const body = await bodyJson(request);
    const announcementId = String(body.id ?? "").trim() || id();
    const title = String(body.title ?? "").trim().slice(0, 120);
    const message = String(body.body ?? "").trim().slice(0, 2000);
    if (!title || !message) return json({ ok: false, error: "title_and_body_required" }, { status: 400 });
    const ts = now();
    const startsAt=body.starts_at==null||body.starts_at===""?null:Number(body.starts_at);
    const endsAt=body.ends_at==null||body.ends_at===""?null:Number(body.ends_at);
    if(startsAt!=null&&!Number.isFinite(startsAt))return json({ok:false,error:"invalid_announcement_start"},{status:400});
    if(endsAt!=null&&!Number.isFinite(endsAt))return json({ok:false,error:"invalid_announcement_end"},{status:400});
    if(startsAt!=null&&endsAt!=null&&endsAt<=startsAt){
      return json({ok:false,error:"announcement_end_must_be_after_start"},{status:400});
    }
    await db.prepare(
      `INSERT INTO owner_announcements (id,title,body,enabled,starts_at,ends_at,country,created_at,updated_at)
       VALUES (?,?,?,?,?,?,?,?,?)
       ON CONFLICT(id) DO UPDATE SET title=excluded.title, body=excluded.body, enabled=excluded.enabled,
         starts_at=excluded.starts_at, ends_at=excluded.ends_at, country=excluded.country, updated_at=excluded.updated_at`
    ).bind(
      announcementId, title, message, body.enabled === false ? 0 : 1,
      startsAt, endsAt, "", ts, ts,
    ).run();
    await audit(db, actor, "announcement_upsert", "announcement", announcementId, title);
    return json({ ok: true, id: announcementId });
  }
  if (parts.length === 4 && request.method === "DELETE") {
    requirePermission(actor, "announcements.delete");
    const announcementId = decodeURIComponent(parts[3]);
    await db.prepare("DELETE FROM owner_announcements WHERE id = ?").bind(announcementId).run();
    await audit(db, actor, "announcement_delete", "announcement", announcementId, "announcement removed");
    return json({ ok: true });
  }
  return null;
}

async function handleStaff(request, db, actor, parts) {
  if (parts.length === 3 && request.method === "GET") {
    requirePermission(actor, "staff.view");
    const rows = await db.prepare(
      "SELECT id,display_name,email,role,permissions_json,enabled,created_at,updated_at,last_used_at FROM owner_staff ORDER BY created_at DESC"
    ).all();
    return json({
      ok: true,
      staff: (rows.results ?? []).map((row) => ({
        ...row,
        email: actor.type === "owner" ? String(row.email ?? "") : "",
        permissions: safeParse(row.permissions_json, []),
      })),
    });
  }
  if (parts.length === 3 && request.method === "POST") {
    requirePermission(actor, "staff.create");
    if (actor.type !== "owner") {
      return json({ ok: false, error: "owner_only_staff_credentials" }, { status: 403 });
    }
    const body = await bodyJson(request);
    const displayName = String(body.display_name ?? "").trim().slice(0, 80);
    const role = ["super_admin", "admin", "manager", "moderator"].includes(String(body.role)) ? String(body.role) : "manager";
    const email = normalizeStaffEmail(body.email);
    const password = String(body.password ?? "");
    if (!displayName) return json({ ok: false, error: "display_name_required" }, { status: 400 });
    if (!email) return json({ ok: false, error: "valid_gmail_required" }, { status: 400 });
    if (!validateStaffPassword(password)) {
      return json({ ok: false, error: "staff_password_must_be_8_to_128_characters" }, { status: 400 });
    }

    const existing = await db.prepare("SELECT id FROM owner_staff WHERE email=? LIMIT 1").bind(email).first();
    if (existing) return json({ ok: false, error: "staff_gmail_already_used" }, { status: 409 });

    const staffCountRow = await db.prepare("SELECT COUNT(*) AS value FROM owner_staff").first();
    const staffCount = Number(staffCountRow?.value ?? 0);
    if (staffCount >= 20) {
      return json({ ok: false, error: "staff_panel_limit_20_reached", limit: 20, count: staffCount }, { status: 409 });
    }

    const staffId = id();
    const tokenHash = await sha256Hex("credential-only:" + staffId + ":" + randomHex(24));
    const passwordSalt = randomHex(16);
    const passwordIterations = 120000;
    const passwordHash = await deriveStaffPasswordHash(password, passwordSalt, passwordIterations);
    const permissions = sanitizeStaffPermissions(actor, body.permissions);
    const ts = now();
    await db.prepare(
      `INSERT INTO owner_staff (
         id,display_name,role,token_hash,email,password_salt,password_hash,password_iterations,
         permissions_json,enabled,created_at,updated_at,last_used_at
       ) VALUES (?,?,?,?,?,?,?,?,?,1,?,?,NULL)`
    ).bind(
      staffId, displayName, role, tokenHash, email, passwordSalt, passwordHash,
      passwordIterations, JSON.stringify(permissions), ts, ts,
    ).run();
    await audit(db, actor, "staff_create", "staff", staffId, `${displayName}; role=${role}; gmail=${email}`);
    return json({
      ok: true,
      staff: { id: staffId, display_name: displayName, email, role, permissions },
    });
  }

  const staffId = decodeURIComponent(parts[3] ?? "");
  if (!staffId) return null;
  if (parts.length === 4 && request.method === "POST") {
    const body = await bodyJson(request);
    const credentialChange = body.email != null || body.password != null;
    const changesPermissions = Array.isArray(body.permissions) || body.display_name != null || body.role != null;
    const changesEnabled = body.enabled != null;
    if (credentialChange && actor.type !== "owner") {
      return json({ ok: false, error: "owner_only_staff_password_change" }, { status: 403 });
    }
    if(changesPermissions) requirePermission(actor,"staff.permissions.edit");
    if(changesEnabled) requirePermission(actor,"staff.toggle");
    if(!credentialChange && !changesPermissions && !changesEnabled) {
      return json({ok:false,error:"no_staff_change_requested"},{status:400});
    }
    const current = await db.prepare(
      "SELECT id,display_name,email,role,permissions_json,enabled,password_salt,password_hash,password_iterations FROM owner_staff WHERE id = ?"
    ).bind(staffId).first();
    if (!current) return json({ ok: false, error: "not_found" }, { status: 404 });

    // Audit F4 (2026-11-22): staff hierarchy guard. sanitizeStaffPermissions
    // already caps what a staffer may GRANT, but nothing stopped a staffer
    // from rewriting, disabling or deleting a MORE privileged staff row.
    // A non-owner actor may not touch their own row, nor any row holding a
    // permission the actor does not hold. The platform owner is exempt.
    if (actor.type !== "owner") {
      if (actor.id === staffId) {
        return json({ ok: false, error: "cannot_edit_own_staff_row" }, { status: 403 });
      }
      const targetPermissions = safeParse(current.permissions_json, []).map(String);
      const aboveActor = targetPermissions.filter((permission) => !can(actor, permission));
      if (aboveActor.length) {
        return json({ ok: false, error: "cannot_edit_more_privileged_staff" }, { status: 403 });
      }
    }

    const displayName = body.display_name == null
      ? current.display_name
      : String(body.display_name).trim().slice(0, 80) || current.display_name;
    const role = body.role == null
      ? current.role
      : (["super_admin", "admin", "manager", "moderator"].includes(String(body.role)) ? String(body.role) : current.role);
    const permissions = Array.isArray(body.permissions)
      ? sanitizeStaffPermissions(actor, body.permissions)
      : safeParse(current.permissions_json, []).map(String).filter((permission) => STAFF_ASSIGNABLE_PERMISSIONS.has(permission));
    const enabled = body.enabled == null ? Number(current.enabled) : (body.enabled === true ? 1 : 0);

    let email = String(current.email ?? "");
    if (body.email != null) {
      email = normalizeStaffEmail(body.email);
      if (!email) return json({ ok: false, error: "valid_gmail_required" }, { status: 400 });
      const emailOwner = await db.prepare("SELECT id FROM owner_staff WHERE email=? AND id<>? LIMIT 1").bind(email, staffId).first();
      if (emailOwner) return json({ ok: false, error: "staff_gmail_already_used" }, { status: 409 });
    }

    let passwordSalt = String(current.password_salt ?? "");
    let passwordHash = String(current.password_hash ?? "");
    let passwordIterations = Math.max(10000, Number(current.password_iterations ?? 120000));
    if (body.password != null && String(body.password).length > 0) {
      if (!validateStaffPassword(body.password)) {
        return json({ ok: false, error: "staff_password_must_be_8_to_128_characters" }, { status: 400 });
      }
      passwordSalt = randomHex(16);
      passwordIterations = 120000;
      passwordHash = await deriveStaffPasswordHash(String(body.password), passwordSalt, passwordIterations);
      await db.prepare("DELETE FROM owner_staff_sessions WHERE staff_id=?").bind(staffId).run();
    }

    await db.prepare(
      `UPDATE owner_staff
          SET display_name=?,role=?,permissions_json=?,enabled=?,email=?,
              password_salt=?,password_hash=?,password_iterations=?,updated_at=?
        WHERE id=?`
    ).bind(
      displayName, role, JSON.stringify(permissions), enabled, email,
      passwordSalt, passwordHash, passwordIterations, now(), staffId,
    ).run();
    await audit(
      db,
      actor,
      "staff_update",
      "staff",
      staffId,
      `${displayName}; role=${role}; enabled=${enabled}; gmail=${email}; password_changed=${body.password != null && String(body.password).length > 0}`,
    );
    return json({ ok: true });
  }
  if (parts.length === 4 && request.method === "DELETE") {
    requirePermission(actor, "staff.delete");
    if (actor.type === "staff" && actor.id === staffId) {
      return json({ ok: false, error: "cannot_delete_current_staff" }, { status: 400 });
    }
    // Audit F4: same hierarchy guard as the staff edit path — a
    // staffer may not delete a more-privileged staff row.
    if (actor.type !== "owner") {
      const target = await db.prepare("SELECT permissions_json FROM owner_staff WHERE id = ?").bind(staffId).first();
      if (target) {
        const targetPermissions = safeParse(target.permissions_json, []).map(String);
        const aboveActor = targetPermissions.filter((permission) => !can(actor, permission));
        if (aboveActor.length) {
          return json({ ok: false, error: "cannot_delete_more_privileged_staff" }, { status: 403 });
        }
      }
    }
    await db.prepare("DELETE FROM owner_staff_sessions WHERE staff_id=?").bind(staffId).run();
    await db.prepare("DELETE FROM owner_staff WHERE id = ?").bind(staffId).run();
    await audit(db, actor, "staff_delete", "staff", staffId, "staff removed");
    return json({ ok: true });
  }
  return null;
}

async function handleTreasury(request, db, actor) {
  if (request.method === "GET") {
    requirePermission(actor, "treasury.view");
    const row = await db.prepare("SELECT balance, updated_at FROM owner_treasury WHERE id = 'main'").first();
    const ledger = await db.prepare(
      "SELECT id, amount, balance_after, kind, target_user_id, actor_id, note, created_at FROM owner_treasury_ledger ORDER BY created_at DESC LIMIT 100"
    ).all();
    return json({ ok: true, treasury: { balance: Number(row?.balance ?? 0), updated_at: row?.updated_at ?? null }, ledger: ledger.results ?? [] });
  }
  if (request.method !== "POST") return null;

  const body = await bodyJson(request);
  const action = String(body.action ?? "").trim().toLowerCase();
  const amount = clampInt(body.amount ?? 0, 1, 900000000000000, 0);
  if (!amount) return json({ ok: false, error: "amount_required" }, { status: 400 });
  const ts = now();
  const note = String(body.note ?? "").trim().slice(0, 200);

  const current = await db.prepare("SELECT balance FROM owner_treasury WHERE id = 'main'").first();
  const balance = Number(current?.balance ?? 0);

  if (action === "add" || action === "deduct") {
    if (actor.type !== "owner") return json({ ok: false, error: "owner_only" }, { status: 403 });
    const idemKey = String(body.idempotency_key ?? "").trim()
      ? "treasury-" + action + ":" + String(body.idempotency_key).trim() : "";
    const idemPrior = await claimIdempotency(db, idemKey, actor.id, "main",
      action === "add" ? amount : -amount, ts);
    if (idemPrior?.duplicate) return json({ ok: true, ...idemPrior });
    if (idemPrior?.inProgress) {
      return json({ ok: false, error: "duplicate_treasury_adjust_in_progress" }, { status: 409 });
    }
    const delta = action === "add" ? amount : -amount;
    const next = balance + delta;
    if (!Number.isSafeInteger(next) || next < 0) {
      await releaseIdempotency(db, idemKey);
      return json({ ok: false, error: "invalid_treasury_balance" }, { status: 400 });
    }
    // Relative update (audit 2026-11-20: the old absolute SET from a
    // stale read lost concurrent top-ups/deducts). The deduct is guarded
    // by the funds check, so two concurrent deducts cannot overdraw.
    const updated = await db.prepare(
      "UPDATE owner_treasury SET balance = balance + ?, updated_at = ? WHERE id = 'main' AND balance + ? >= 0"
    ).bind(delta, ts, delta).run();
    if (Number(updated.meta?.changes ?? 0) !== 1) {
      await releaseIdempotency(db, idemKey);
      return json({ ok: false, error: "invalid_treasury_balance" }, { status: 400 });
    }
    const afterRow = await db.prepare("SELECT balance FROM owner_treasury WHERE id = 'main'").first();
    const balanceAfter = Number(afterRow?.balance ?? 0);
    await db.prepare("INSERT INTO owner_treasury_ledger (id, amount, balance_after, kind, target_user_id, actor_id, note, created_at) VALUES (?, ?, ?, ?, NULL, ?, ?, ?)")
      .bind(id(), delta, balanceAfter, action === "add" ? "owner_topup" : "owner_deduct", actor.id, note, ts).run();
    await audit(db, actor, action === "add" ? "treasury_add" : "treasury_deduct", "treasury", "main", `amount=${amount}`);
    await completeIdempotency(db, idemKey, { balance: balanceAfter });
    return json({ ok: true, balance: balanceAfter });
  }

  if (action === "send") {
    requirePermission(actor,"treasury.send");
    const userId = String(body.user_id ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const user = await db.prepare("SELECT id, coins FROM users WHERE id = ?").bind(userId).first();
    if (!user) return json({ ok: false, error: "user_not_found" }, { status: 404 });
    if (balance < amount) return json({ ok: false, error: "insufficient_treasury_balance" }, { status: 409 });
    const nextUser = Number(user.coins ?? 0) + amount;
    if (!Number.isSafeInteger(nextUser)) return json({ ok: false, error: "invalid_user_balance" }, { status: 400 });
    // Conditional treasury debit + relative user credit (audit 2026-11-20:
    // the old absolute SETs from stale reads let two concurrent sends
    // debit the treasury once while crediting both users).
    // Idempotency (Wallet audit H1, 2026-11-22): the owner panel
    // sends one key per click. A retry with the same key returns the
    // stored result instead of paying the user twice.
    const idempotencyKey = String(body.idempotency_key ?? "").trim();
    if (idempotencyKey) {
      const prior = await db.prepare(
        "SELECT result_json,created_at FROM owner_treasury_idempotency WHERE idempotency_key=?"
      ).bind(idempotencyKey).first();
      if (prior?.result_json) {
        try { return json({ ok: true, duplicate: true, ...JSON.parse(String(prior.result_json)) }); } catch (_) {}
      }
      if (prior && ts - Number(prior.created_at ?? 0) < 60000) {
        return json({ ok: false, error: "duplicate_treasury_send_in_progress" }, { status: 409 });
      }
      await db.prepare(
        "INSERT OR REPLACE INTO owner_treasury_idempotency(idempotency_key,actor_id,target_user_id,amount,created_at) VALUES(?,?,?,?,?)"
      ).bind(idempotencyKey, actor.id, userId, amount, ts).run();
    }
    // Atomicity (Wallet audit H4, 2026-11-22): the debit, the user
    // credit and both ledger rows now ride ONE db.batch, so a crash
    // can no longer leave the treasury debited with the user
    // uncredited (or credited with no ledger row). Each step after
    // the debit is gated on changes()=1, like the gift path.
    const batchResults = await db.batch([
      db.prepare(
        "UPDATE owner_treasury SET balance = balance - ?, updated_at = ? WHERE id = 'main' AND balance >= ?"
      ).bind(amount, ts, amount),
      db.prepare(
        "UPDATE users SET coins = coins + ?, updated_at = ? WHERE id = ? AND changes()=1"
      ).bind(amount, ts, userId),
      db.prepare(
        "INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at) " +
        "SELECT ?,u.id,'owner_treasury',?,u.coins,?,? FROM users u WHERE u.id=? AND changes()=1"
      ).bind(id(), amount, actor.id, ts, userId),
      db.prepare(
        "INSERT INTO owner_treasury_ledger (id, amount, balance_after, kind, target_user_id, actor_id, note, created_at) " +
        "SELECT ?,?,(SELECT balance FROM owner_treasury WHERE id='main'),'send_to_user',?,?,?,? WHERE changes()=1"
      ).bind(id(), -amount, userId, actor.id, note, ts),
    ]);
    if (Number(batchResults?.[0]?.meta?.changes ?? 0) !== 1) {
      if (idempotencyKey) {
        await db.prepare("DELETE FROM owner_treasury_idempotency WHERE idempotency_key=?").bind(idempotencyKey).run();
      }
      return json({ ok: false, error: "insufficient_treasury_balance" }, { status: 409 });
    }
    const treasuryRow = await db.prepare("SELECT balance FROM owner_treasury WHERE id = 'main'").first();
    const treasuryAfter = Number(treasuryRow?.balance ?? 0);
    const userRow = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(userId).first();
    const userAfter = Number(userRow?.coins ?? 0);
    await audit(db, actor, "treasury_send", "user", userId, `amount=${amount}`);
    const response = { balance: treasuryAfter, user_balance: userAfter };
    if (idempotencyKey) {
      await db.prepare(
        "UPDATE owner_treasury_idempotency SET result_json=? WHERE idempotency_key=?"
      ).bind(JSON.stringify(response), idempotencyKey).run();
    }
    return json({ ok: true, ...response });
  }

  return json({ ok: false, error: "invalid_treasury_action" }, { status: 400 });
}

async function handleAudit(request, db, actor, url, parts) {
  if (request.method === "GET") {
    requirePermission(actor, "audit.view");
    const limit = clampInt(url.searchParams.get("limit"), 1, 500, 100);
    const rows = actor.type==="owner"
      ? await db.prepare(
          "SELECT id,actor_type,actor_id,action,target_type,target_id,summary,created_at FROM owner_audit ORDER BY created_at DESC LIMIT ?"
        ).bind(limit).all()
      : await db.prepare(
          "SELECT id,actor_type,actor_id,action,target_type,target_id,summary,created_at FROM owner_audit WHERE actor_type='staff' AND actor_id=? ORDER BY created_at DESC LIMIT ?"
        ).bind(actor.id,limit).all();
    return json({ ok: true, audit: rows.results ?? [], owner_can_delete:actor.type==="owner" });
  }
  if(request.method==="DELETE"){
    if(actor.type!=="owner"){
      return json({ok:false,error:"owner_only_audit_delete"},{status:403});
    }
    const auditId=decodeURIComponent(parts[3] ?? "");
    if(auditId){
      await db.prepare("DELETE FROM owner_audit WHERE id=?").bind(auditId).run();
      return json({ok:true,deleted:auditId});
    }
    await db.prepare("DELETE FROM owner_audit").run();
    return json({ok:true,cleared:true});
  }
  return null;
}

// Give VIP to a user by Public ID (Mr. Wrong, 2026-11-24): the owner
// types any user's public ID, picks a level (1-18) and days; the grant
// is a real vip_grants row (source owner_grant) and expires on its own.
// One owner grant per user: a later grant replaces the earlier one, so
// the owner can change the level or extend the days.
// Ludo gudda (Mr. Wrong 2026-12-12): Owner Panel ID activate /
// deactivate. Recharge users get the puppet token automatically;
// deactivate switches it off for them too (owner final control).
// Override row is permanent in D1 (same table the gateway op
// owner_ludo_gudda_set writes); no balance is touched.
async function handleOwnerLudoGudda(request, db, actor) {
  if (request.method !== "POST") return null;
  requirePermission(actor, "users.moderation");
  const body = await bodyJson(request);
  if (typeof body.active !== "boolean") {
    return json({ ok: false, error: "invalid_active" }, { status: 400 });
  }
  const rawId = String(body.user_id ?? "").trim().replace(/^0+(?=\d)/, "");
  if (!/^\d{1,12}$/.test(rawId)) {
    return json({ ok: false, error: "invalid_user" }, { status: 400 });
  }
  const user = await db.prepare(
    "SELECT id, public_id FROM users WHERE id = ? OR public_id = ? LIMIT 1"
  ).bind(rawId, rawId).first();
  if (!user) return json({ ok: false, error: "user_not_found" }, { status: 404 });
  const userId = String(user.id);
  await db.prepare(`CREATE TABLE IF NOT EXISTS ludo_gudda_overrides (
    user_id TEXT PRIMARY KEY, active INTEGER NOT NULL DEFAULT 0,
    actor TEXT NOT NULL DEFAULT '', updated_at INTEGER NOT NULL)`).run();
  await db.prepare(
    `INSERT INTO ludo_gudda_overrides (user_id, active, actor, updated_at)
     VALUES (?, ?, ?, ?)
     ON CONFLICT(user_id) DO UPDATE SET
       active=excluded.active, actor=excluded.actor,
       updated_at=excluded.updated_at`)
    .bind(userId, body.active ? 1 : 0, String(actor.id || "owner"), now()).run();
  const table = await db.prepare(
    "SELECT name FROM sqlite_master WHERE type='table' AND name='play_purchases'")
    .first();
  const purchase = table ? await db.prepare(
    "SELECT purchase_token FROM play_purchases WHERE user_id=? AND status='granted' LIMIT 1")
    .bind(userId).first() : null;
  const recharged = !!purchase;
  const gudda = body.active === true;
  await audit(db, actor, "ludo_gudda", "user", userId,
    `gudda ${gudda ? "activated" : "deactivated"} (recharged=${recharged})`);
  return json({
    ok: true, user_id: userId, public_id: user.public_id ?? null,
    recharged, owner_override: gudda, gudda,
  });
}

async function handleOwnerVipGrant(request, db, actor) {
  if (request.method !== "POST") return null;
  requirePermission(actor, "users.vip.edit");
  const body = await bodyJson(request);
  const publicId = String(body.public_id ?? "").trim().replace(/^0+(?=\d)/, "");
  if (!/^\d{1,9}$/.test(publicId) || Number(publicId) < 1) {
    return json({ ok: false, error: "public_id_must_be_1_to_999999999" }, { status: 400 });
  }
  const level = Number(body.level);
  if (!Number.isInteger(level) || level < 1 || level > 18) {
    return json({ ok: false, error: "vip_level_must_be_1_to_18" }, { status: 400 });
  }
  const days = Number(body.days);
  if (!Number.isInteger(days) || days < 1 || days > 365) {
    return json({ ok: false, error: "vip_days_must_be_1_to_365" }, { status: 400 });
  }
  const user = await db.prepare(
    "SELECT id, display_name, public_id FROM users WHERE public_id = ? LIMIT 1"
  ).bind(publicId).first();
  if (!user) return json({ ok: false, error: "user_not_found" }, { status: 404 });
  const rule = await ownerVipRule(db, level);
  if (!rule || rule.enabled === false) {
    return json({ ok: false, error: "vip_level_disabled" }, { status: 409 });
  }
  const ts = now();
  const expiresAt = ts + days * 24 * 60 * 60 * 1000;
  await ensureVipSchema(db);
  const updated = await db.prepare(
    "UPDATE vip_grants SET level=?, granted_at=?, expires_at=? WHERE user_id=? AND source='owner_grant'"
  ).bind(level, ts, expiresAt, user.id).run();
  if (Number(updated.meta?.changes ?? 0) === 0) {
    await createVipGrant(db, user.id, level, days, "owner_grant", null, ts);
  } else {
    await db.prepare(
      "UPDATE users SET vip_level=?, updated_at=? WHERE id=? AND vip_level<?"
    ).bind(level, ts, user.id, level).run();
  }
  await audit(db, actor, "vip_grant_owner", "user", user.id, `level=${level}; days=${days}; public_id=${publicId}`);
  return json({
    ok: true,
    user: { id: user.id, display_name: user.display_name, public_id: user.public_id },
    grant: { level, expires_at: expiresAt, source: "owner_grant" },
  });
}

// Report a Problem + automatic crash reports (Mr. Wrong, 2026-11-24):
// owner-only lists of user reports and crash reports, plus the
// private-bucket reader for feedback screenshots.
async function handleFeedbackOwner(request, db, actor, url) {
  if (request.method !== "GET") return null;
  requirePermission(actor, "feedback.view");
  const limit = Number(url.searchParams.get("limit") ?? 50);
  return json({ ok: true, feedback: await feedbackListForOwner(db, limit) });
}

async function handleCrashReportsOwner(request, db, actor, url) {
  if (request.method !== "GET") return null;
  requirePermission(actor, "feedback.view");
  const limit = Number(url.searchParams.get("limit") ?? 50);
  return json({ ok: true, crashes: await crashListForOwner(db, limit) });
}

async function handleFeedbackScreenshot(request, env, db, actor, url) {
  if (request.method !== "GET") return null;
  requirePermission(actor, "feedback.view");
  if (!env.ID_FILES) return json({ ok: false, error: "id_files_not_bound" }, { status: 503 });
  const key = String(url.searchParams.get("key") ?? "").trim();
  if (!/^users\/[a-zA-Z0-9._/-]+\/misc\/feedback-[a-zA-Z0-9._-]+\.(jpg|jpeg|png|webp)$/i.test(key)) {
    return json({ ok: false, error: "invalid_feedback_screenshot_key" }, { status: 400 });
  }
  const object = await env.ID_FILES.get(key);
  if (!object) return json({ ok: false, error: "file_not_found" }, { status: 404 });
  await audit(db, actor, "owner_feedback_screenshot_view", "feedback_screenshot", key, "feedback screenshot viewed");
  const ext = (key.split(".").pop() || "").toLowerCase();
  const contentType = ext === "png" ? "image/png" : ext === "webp" ? "image/webp" : "image/jpeg";
  return new Response(object.body, {
    status: 200,
    headers: {
      "content-type": contentType,
      "cache-control": "private, no-store",
      "content-disposition": "inline",
    },
  });
}

async function handleSupportTickets(request, db, actor, url, parts) {
  await ensureSupportSchema(db);
  const ticketId = parts[3] ? decodeURIComponent(parts[3]) : "";
  if (!ticketId && request.method === "GET") {
    requirePermission(actor, "support.view");
    const status = String(url.searchParams.get("status") ?? "all");
    const rows = await db.prepare(
      `SELECT t.id,t.user_id,t.subject,t.status,t.created_at,t.updated_at,
              COALESCE(u.display_name,'') AS display_name,u.vip_level,
              (SELECT body FROM vip_support_messages m WHERE m.ticket_id=t.id ORDER BY m.created_at DESC LIMIT 1) AS last_message,
              (SELECT sender_type FROM vip_support_messages m WHERE m.ticket_id=t.id ORDER BY m.created_at DESC LIMIT 1) AS last_sender
         FROM vip_support_tickets t LEFT JOIN users u ON u.id=t.user_id
        WHERE (?='all' OR t.status=?) ORDER BY t.updated_at DESC LIMIT 300`
    ).bind(status, status).all();
    return json({ ok: true, tickets: rows.results ?? [] });
  }
  if (!ticketId) return null;
  const ticket = await db.prepare(
    `SELECT t.id,t.user_id,t.subject,t.status,t.created_at,t.updated_at,
            COALESCE(u.display_name,'') AS display_name,u.vip_level
       FROM vip_support_tickets t LEFT JOIN users u ON u.id=t.user_id WHERE t.id=?`
  ).bind(ticketId).first();
  if (!ticket) return json({ ok: false, error: "not_found" }, { status: 404 });
  if (request.method === "GET" && parts.length === 4) {
    requirePermission(actor, "support.view");
    const rows = await db.prepare("SELECT id,sender_type,sender_id,body,created_at FROM vip_support_messages WHERE ticket_id=? ORDER BY created_at ASC LIMIT 500").bind(ticketId).all();
    return json({ ok: true, ticket, messages: rows.results ?? [] });
  }
  if (request.method === "POST" && parts[4] === "reply") {
    requirePermission(actor, "support.reply");
    if (ticket.status !== "open") return json({ ok: false, error: "ticket_closed" }, { status: 409 });
    const body = await bodyJson(request);
    const message = String(body.message ?? "").trim();
    if (!message || message.length > 2000) return json({ ok: false, error: "message_length_invalid" }, { status: 400 });
    const ts = now();
    await db.batch([
      db.prepare("INSERT INTO vip_support_messages (id,ticket_id,sender_type,sender_id,body,created_at) VALUES (?,?,?,?,?,?)").bind(id(), ticketId, "staff", actor.id, message, ts),
      db.prepare("UPDATE vip_support_tickets SET updated_at=? WHERE id=?").bind(ts, ticketId),
    ]);
    await audit(db, actor, "support_reply", "vip_support_ticket", ticketId, `reply to ${ticket.user_id}`);
    return json({ ok: true });
  }
  if (request.method === "POST" && parts[4] === "close") {
    requirePermission(actor, "support.close");
    const ts = now();
    await db.prepare("UPDATE vip_support_tickets SET status='closed',updated_at=? WHERE id=?").bind(ts, ticketId).run();
    await audit(db, actor, "support_close", "vip_support_ticket", ticketId, `closed for ${ticket.user_id}`);
    return json({ ok: true });
  }
  return null;
}

// Room Speaker (Mr. Wrong, 2026-12-13): main owner live-sun sakta hai
// user jis room me hai waha jo jo bol raha hai. Subscribe-only token
// (canPublish=false, canPublishData=false), 15 minute, owner-only,
// audit hota hai. Voice record/store bilkul nahi — sirf live.
async function handleOwnerListenToken(request, env, db, actor) {
  if (request.method !== "POST") {
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }
  if (actor.type !== "owner") {
    return json({ ok: false, error: "owner_only" }, { status: 403 });
  }
  if (!env.LIVEKIT_URL || !env.LIVEKIT_API_KEY || !env.LIVEKIT_API_SECRET) {
    return json({ ok: false, error: "voice_not_configured" }, { status: 503 });
  }
  const body = await bodyJson(request);
  const userId = String(body.user_id ?? "").trim().replace(/^0+(?=\d)/, "").slice(0, 100);
  if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
  const user = await db.prepare(
    "SELECT id FROM users WHERE id = ? OR public_id = ? LIMIT 1"
  ).bind(userId, userId).first();
  if (!user) return json({ ok: false, error: "user_not_found" }, { status: 404 });
  // Current room — same room_members query as getUserDetails.
  const room = await db.prepare(
    `SELECT m.room_id, m.seat_index, m.mic_muted, m.joined_at, m.updated_at, r.name AS room_name
       FROM room_members m LEFT JOIN rooms r ON r.id = m.room_id
      WHERE m.user_id = ? ORDER BY m.updated_at DESC LIMIT 1`
  ).bind(user.id).first();
  if (!room) return json({ ok: false, error: "user_not_in_room" }, { status: 404 });
  const seconds = Math.floor(Date.now() / 1000);
  const token = await signLiveKitJwt(String(env.LIVEKIT_API_SECRET), {
    iss: String(env.LIVEKIT_API_KEY),
    sub: "owner-speaker-" + actor.id,
    name: "Owner",
    nbf: seconds - 5,
    exp: seconds + 15 * 60,
    video: {
      room: String(room.room_id),
      roomJoin: true,
      canPublish: false,
      canSubscribe: true,
      canPublishData: false,
    },
  });
  await audit(db, actor, "room_speaker_listen", "user", user.id,
    `room=${room.room_id}; room_name=${room.room_name ?? ""}`);
  return json({
    ok: true,
    server_url: String(env.LIVEKIT_URL),
    url: String(env.LIVEKIT_URL),
    room: String(room.room_id),
    room_name: room.room_name ?? "",
    user_id: user.id,
    token,
    expires_at: seconds + 15 * 60,
  });
}

export async function handleOwnerApi
(request, env, url) {
  if (!env.OWNER_ADMIN_TOKEN) {
    return json({ ok: false, error: "owner_token_not_configured" }, { status: 503 });
  }
  if (!env.DB) return json({ ok: false, error: "database_not_bound" }, { status: 503 });
  const db = env.DB;

  try {
    await ensureOwnerSchema(db);
    if (url.pathname === "/api/owner/login" && request.method === "POST") {
      const body = await bodyJson(request);
      return await loginStaffWithPassword(db, body);
    }
    if (url.pathname === "/api/owner/google-login" && request.method === "POST") {
      const body = await bodyJson(request);
      return await loginMainOwnerWithGoogle(db, env, body);
    }
    const actor = await authenticate(request, env, db);
    if (!actor) return json({ ok: false, error: "unauthorized" }, { status: 401 });
    const parts = url.pathname.split("/").filter(Boolean);

    if (url.pathname === "/api/owner/session" && request.method === "GET") {
      return json({ ok: true, actor: { type:actor.type, id: actor.id, name: actor.name, role: actor.role, permissions: actor.permissions } });
    }
    if (url.pathname === "/api/owner/overview" && request.method === "GET") return await handleOverview(db, actor);

    let response = null;
    if (parts[2] === "theme-media") response = await handleThemeMediaUpload(request, env, db, actor);
    else if (parts[2] === "gift-media") response = await handleGiftMediaUpload(request, env, db, actor);
    else if (parts[2] === "gift-upload") response = await handleGiftUpload(request, env, db, actor);
    else if (parts[2] === "asset-media") response = await handleAssetMediaUpload(request, env, db, actor);
    else if (parts[2] === "banner-media") response = await handleBannerMediaUpload(request, env, db, actor);
    else if (parts[2] === "message-media") response = await handleOwnerMessageMedia(request, env, db, actor, url);
    else if (parts[2] === "users") response = await handleUsers(request, db, actor, url, parts);
    else if (parts[2] === "support-tickets") response = await handleSupportTickets(request, db, actor, url, parts);
    else if (parts[2] === "vip-grant") response = await handleOwnerVipGrant(request, db, actor);
    else if (parts[2] === "ludo-gudda") response = await handleOwnerLudoGudda(request, db, actor);
    else if (parts[2] === "listen-token") response = await handleOwnerListenToken(request, env, db, actor);
    else if (parts[2] === "feedback") response = await handleFeedbackOwner(request, db, actor, url);
    else if (parts[2] === "crash-reports") response = await handleCrashReportsOwner(request, db, actor, url);
    else if (parts[2] === "feedback-screenshot") response = await handleFeedbackScreenshot(request, env, db, actor, url);
    else if (parts[2] === "notifications") response = await handleNotifications(request, db, actor, parts);
    else if (parts[2] === "messages" || parts[2] === "tags") response = await handleMessaging(request, db, actor, url, parts);
    else if (parts[2] === "rooms") response = await handleRooms(request, db, actor, url, parts, env);
    else if (parts[2] === "roles-posts") response = await handleRolesPosts(request, db, actor, url, parts);
    else if (parts[2] === "banners") response = await handleBanners(request, db, actor, parts);
    else if (parts[2] === "games") response = await handleGamesOwner(request, db, actor, url);
    else if (parts[2] === "policies") response = await handlePoliciesOwner(request, db, actor, parts);
    else if (parts[2] === "pricing-overrides") response = await handlePricingOverrides(request, db, actor, url, parts);
    else if (parts[2] === "vip-rules") response = await handleVipRules(request, db, actor, parts);
    else if (parts[2] === "economy") response = await handleEconomy(request, db, actor);
    else if (parts[2] === "settings") response = await handleSettings(request, db, actor, parts);
    else if (parts[2] === "store") response = await handleStore(request, db, actor, url, parts);
    else if (parts[2] === "catalog") response = await handleCatalog(request, db, actor, url, parts);
    else if (parts[2] === "announcements") response = await handleAnnouncements(request, db, actor, parts);
    else if (parts[2] === "treasury") response = await handleTreasury(request, db, actor);
    else if (parts[2] === "staff") response = await handleStaff(request, db, actor, parts);
    else if (parts[2] === "audit") response = await handleAudit(request, db, actor, url, parts);
    if (response) return response;

    return json({ ok: false, error: "not_found" }, { status: 404 });
  } catch (error) {
    const message = String(error?.message ?? error);
    return json({ ok: false, error: message }, { status: Number(error?.status ?? 400) });
  }
}
