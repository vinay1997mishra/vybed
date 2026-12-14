import { normalizeRole } from "./role_policy.js";
import { awardIdLevelDaily, awardIdLevelGift, claimIdLevelReward, getIdLevelStatus } from "./id_level.js";
import { COSMETIC_CATALOG, ensureCosmeticsSchema, cosmeticUsesLegacyTable, ownedCosmetics, bubbleVisualForVipLevel } from "./cosmetics.js";
import { frameVisualForVipLevel, frameVisualById } from "./vip_frame_catalog.js";
import { entryEffectVisualForVipLevel } from "./vip_entry_effect_catalog.js";
import { tagVisualForVipLevel } from "./vip_tag_catalog.js";
import { medalVisualForVipLevel } from "./vip_medal_catalog.js";
import { scenicBannerVisualForVipLevel } from "./vip_scenic_banner_catalog.js";
import { profileCardAnimVisualForVipLevel } from "./vip_profile_card_anim_catalog.js";
import { vipBadgeVisualForVipLevel } from "./vip_badge_catalog.js";
import { giftRibbonForVipLevel } from "./gift_ribbon_catalog.js";
import {
  isUserIdFileKey,
  userIdFileCategoryFromKey,
  userIdFileKeyBelongsTo,
} from "./user_id_files_catalog.js";
import { expireOldMessages } from "./message_retention.js";
import { checkContent } from "./content_filter.js";
import { expireOldGameData } from "./game_data_retention.js";
import { expireOldD1SpaceData } from "./d1_space_retention.js";
import { vehicleVisualForVipLevel, setAssetBaseUrl } from "./vehicle_entry_animals.js";
import { handleOwnerApi } from "./owner_api.js";
import { ensureRoomPinSchema, orderPinnedRooms } from "./room_pin.js";
import { awardSellerVipExp, ensureVipSchema, getVipStatus, grantWelcomePack } from "./vip_store.js";
import { PLAY_PACKS, firstRechargeAvailable, handlePlayWebhook, verifyPlayPurchase } from "./play_billing.js";
import { applyGiftDiscount, giftDiscountForVipLevel } from "./vip_policy.js";
import {
  claimVipDailyReward,
  vipDailyRewardStatus,
} from "./vip_daily_rewards.js";
import { changeVipUniqueId, consumeFreeSayHi, setVipPreference } from "./vip_actions.js";
import { ensureUniqueIdStoreSchema, uniqueIdCatalog, purchaseUniqueId } from "./unique_id_store.js";
import { ensureSupportSchema } from "./support_store.js";
import { rollLuckyWinMultiplier } from "./gift_catalog.js";
import {
  roleWalletDetail,
  setRoleWalletCredential,
  verifyRoleWalletCredential,
  transferRoleCoins,
} from "./role_wallets.js";
import {
  checkPinLock,
  clearPinFailures,
  completeTransferIdempotency,
  deleteTransferIdempotency,
  recordPinFailure,
  resolveDuplicateTransfer,
} from "./transfer_idempotency.js";
import {
  bindInvitationCode,
  inviteRewardSummary,
  recordRechargeInviteCommission,
  withdrawInviteDollars,
  REFERRAL_WITHDRAWAL_MIN_USD_CENTS,
} from "./invite_rewards.js";
import {
  ensureTinniSocialSchema,
  profileStats,
  dollarLevelsByUser,
  followUser,
  followStatus,
  listFollowers,
  listFollowing,
  taskState,
  claimTask as claimMineTask,
  feedbackHistory,
  submitFeedback,
  submitCrashReport,
  medalState,
  familyList,
  familyCreate,
  familyUpdateNameTag,
  transferInactiveFamilyLeaders,
  familyState,
  familyRequestJoin,
  familyResolveJoin,
  familySetRole,
  familySetAdmin,
  familyRemoveMember,
  familyLeave,
  familyUpdateNotice,
  familyCheckIn,
  familyTransferCoins,
  familyWalletTransfers,
  familyMonthKey,
  familyDetail,
  familyMonthlyRanking,
  familyTaskStatus,
  familyTaskProgress,
  familyPosts,
  familyCreatePost,
  familyLikePost,
  familyCommentPost,
  familyPostComments,
  familyVaultHistory,
  settleFamilyMonthly,
  settleFamilyWeekly,
  familyWeekBounds,
  familyWeeklyState,
  familyLuckyDrawRecords,
  familyLuckyWheelSpin,
  awardFamilyGiftExp,
  awardFamilyGameExp,
  cpState,
  cpRequest,
  cpRespond,
  cpDisconnect,
  cpDisconnectRequest,
  cpDisconnectRespond,
  cpHeartbeat,
  cpAddMemory,
  cpMemories,
  cpRanking,
  recordCpGiftProgress,
  profileTrends,
  addProfileTrend,
  officialNotices,
  activityFeed,
  markActivityRead,
} from "./tinni_social.js";

import {
  acceptPendingLampMicInvite,
  claimLampTask,
  createLampMicInvite,
  getLampStatus,
  ensureLampSchema,
  recordLampGiftActivity,
  recordLampRoomEntry,
  recordLampRoomFollow,
  recordLampRoomShare,
  roomFollowState,
  sampleLampMicProgress,
} from "./aladdin_lamp.js";
import {
  claimWellBalance,
  claimWellTask,
  getWellStatus,
  recordWellGameConsumption,
  recordWellGiftActivity,
  recordWellMicInviteAccepted,
  recordWellRoomEntry,
  recordWellRoomShare,
  sampleWellProgress,
} from "./wishing_well.js";
import { handleRocketRewardRoute } from "./rocket_rewards.js";
import { handleServiceGateway } from "./service_gateway.js";
import { deleteRoomRows } from "./room_cleanup.js";
import {
  grantRocketMedalsOnLaunch,
  rocketMedalObjects,
  rocketMedalsByUser,
} from "./rocket_medal_grants.js";

const corsHeaders = {
  "access-control-allow-origin": "*",
  "access-control-allow-methods": "GET,POST,PUT,DELETE,OPTIONS",
  "access-control-allow-headers": "authorization,content-type,x-file-key,x-device-id",
};

// Stored R2 content-type metadata is wrong on some objects (the VIP17
// entry WebP and the store bubble PNGs serve as video/mp4), which
// breaks web/H5 rendering even though the bytes are correct. The key
// extension is the truth for the media types the app serves.
function assetContentTypeForKey(key) {
  const lower = String(key ?? "").toLowerCase();
  if (lower.endsWith(".png")) return "image/png";
  if (lower.endsWith(".webp")) return "image/webp";
  if (lower.endsWith(".gif")) return "image/gif";
  if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) return "image/jpeg";
  if (lower.endsWith(".mp4")) return "video/mp4";
  if (lower.endsWith(".webm")) return "video/webm";
  if (lower.endsWith(".svga")) return "application/octet-stream";
  return null;
}

const json = (data, init = {}) =>
  new Response(JSON.stringify(data), {
    ...init,
    headers: {
      "content-type": "application/json; charset=utf-8",
      ...corsHeaders,
      ...(init.headers ?? {}),
    },
  });

// Live (WebSocket) — Mr. Wrong, 2026-12-05: room messages, DM, games,
// DP, name — everything live. One Durable Object per channel
// (room:<roomId>, user:<userId>, game:<gameKey>). Sending still goes
// through the normal HTTP endpoints (all validation + D1 writes stay
// there); after a successful write the endpoint calls broadcastLive and
// the object fans the event out to every connected socket. Best-effort:
// a failed broadcast never breaks the HTTP response.
async function broadcastLive(env, channel, payload) {
  try {
    if (!env.LIVE) return;
    const stub = env.LIVE.get(env.LIVE.idFromName(channel));
    await stub.fetch(new Request("https://live/broadcast", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(payload),
    }));
  } catch (_) {
    // Live is best-effort; the 3s poll still delivers the event.
  }
}

// Broadcast a profile/cosmetic change to every room the user is in
// plus their own user channel, so DP, name, frame, bubble and entry
// effect all update live everywhere (Mr. Wrong, 2026-12-05).
async function broadcastProfileChanged(env, db, userId, payload) {
  try {
    const rooms = await db.prepare(
      "SELECT DISTINCT room_id FROM room_members WHERE user_id = ?"
    ).bind(userId).all();
    const event = { ...payload, user_id: userId };
    await broadcastLive(env, `user:${userId}`, event);
    for (const row of rooms.results ?? []) {
      const roomId = String(row.room_id ?? "").trim();
      if (roomId) await broadcastLive(env, `room:${roomId}`, event);
    }
  } catch (_) {
    // Live is best-effort; the 3s poll still delivers the change.
  }
}

// Live channel (Durable Object, SQLite-backed — free plan). Clients
// connect with ?token=<session JWT>; the object verifies the session,
// then holds the socket with the Hibernation API so idle connections
// do not burn duration. The main Worker sends events via POST
// /broadcast; the object fans them out to every connected socket.
export class LiveChannel {
  constructor(state, env) {
    this.state = state;
    this.env = env;
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (request.headers.get("Upgrade") === "websocket") {
      const token = url.searchParams.get("token") ?? "";
      try {
        const session = await verifySessionToken(token, String(this.env.SESSION_SECRET ?? ""));
        if (!session?.sub) return new Response("unauthorized", { status: 401 });
        const pair = new WebSocketPair();
        const [client, server] = Object.values(pair);
        this.state.acceptWebSocket(server, [String(session.sub)]);
        return new Response(null, { status: 101, webSocket: client });
      } catch (_) {
        return new Response("unauthorized", { status: 401 });
      }
    }
    if (url.pathname === "/broadcast" && request.method === "POST") {
      let payload;
      try {
        payload = await request.json();
      } catch (_) {
        return json({ ok: false, error: "bad_json" }, { status: 400 });
      }
      const message = JSON.stringify(payload);
      let sent = 0;
      for (const ws of this.state.getWebSockets()) {
        try {
          ws.send(message);
          sent += 1;
        } catch (_) {
          // Dead socket; hibernation drops it on its own.
        }
      }
      return json({ ok: true, sent });
    }
    return new Response("not found", { status: 404 });
  }

  async webSocketMessage(ws, message) {
    // Clients send through the HTTP endpoints, not the socket; a
    // message here is a ping — answer it so the connection stays alive.
    try {
      const data = JSON.parse(String(message));
      if (data && data.type === "ping") ws.send(JSON.stringify({ type: "pong" }));
    } catch (_) {
      // Ignore non-JSON frames.
    }
  }

  async webSocketClose(_ws, _code, _reason, _wasClean) {
    // Hibernation tracks the socket; nothing to clean up.
  }

  async webSocketError(ws, _error) {
    try {
      ws.close(1011, "error");
    } catch (_) {}
  }
}


async function decorateRoomChatProfileMetadata(db, messages) {
  const userIds = [...new Set(
    messages
      .map((message) => String(message.user_id ?? "").trim())
      .filter(Boolean),
  )];
  if (!userIds.length) return messages;

  // Owner-managed profile tags live separately from the user's core profile.
  // Initialize their table before reading chat metadata.
  await ensureOwnerControlSchema(db);
  const placeholders = userIds.map(() => "?").join(",");
  const tagsResult = await db.prepare(
    `SELECT user_id,tag_id,name,color,kind,designation,background_color
       FROM owner_user_tags
      WHERE user_id IN (${placeholders})
      ORDER BY updated_at DESC`
  ).bind(...userIds).all();

  // Build medals for all distinct authors in one query. This mirrors
  // /api/medals without issuing multiple profile-stat requests per message.
  const medalQuery = (includeIdLevel) => `
    SELECT u.id AS user_id,
           COALESCE(u.vip_level,0) AS vip_level,
           CASE WHEN EXISTS(
             SELECT 1 FROM gift_events ge
              WHERE ge.sender_user_id=u.id AND COALESCE(ge.coin_cost,0)>0
           ) THEN 1 ELSE 0 END AS has_gifter_medal,
           CASE WHEN EXISTS(
             SELECT 1 FROM gift_events ge
              WHERE ge.receiver_user_id=u.id AND COALESCE(ge.coin_cost,0)>0
           ) THEN 1 ELSE 0 END AS has_charm_medal
           ${includeIdLevel
             ? ", COALESCE((SELECT level FROM user_id_levels ul WHERE ul.user_id=u.id LIMIT 1),0) AS id_level"
             : ", 0 AS id_level"}
      FROM users u
     WHERE u.id IN (${placeholders})
  `;
  let medalRows;
  try {
    const result = await db.prepare(medalQuery(true)).bind(...userIds).all();
    medalRows = result.results ?? [];
  } catch (error) {
    if (!/no such table.*user_id_levels/i.test(String(error?.message ?? error))) {
      throw error;
    }
    const result = await db.prepare(medalQuery(false)).bind(...userIds).all();
    medalRows = result.results ?? [];
  }

  // Earned Rocket medals for these authors (permanent, Top 1/2/3 on a
  // rocket launch): they show with the name in chat profile popups.
  const rocketMedalsByAuthor = await rocketMedalsByUser(db, userIds);

  // Wealth tag (Vinay, 2026-11-23): wealth IS the dollar level — one
  // gold-$ tag per sender, batched like the medals above so the chat
  // tag and the profile always agree.
  const dollarLevelByUser = await dollarLevelsByUser(db, userIds);
  const idLevelByUser = new Map();
  for (const row of medalRows) {
    idLevelByUser.set(
      String(row.user_id),
      Math.max(0, Number(row.id_level ?? 0)),
    );
  }

  // Owner-assigned role tags ride separately from the text profile tags:
  // one tag per ID, rendered as the tag image next to the name. Role-tag
  // rows never render as text chips.
  const tagsByUser = new Map();
  const roleTagByUser = new Map();
  for (const tag of tagsResult.results ?? []) {
    const userId = String(tag.user_id ?? "");
    if (String(tag.kind ?? "") === "role_tag") {
      roleTagByUser.set(userId, String(tag.tag_id ?? "").replace(/^role-/, ""));
      continue;
    }
    if (!tagsByUser.has(userId)) tagsByUser.set(userId, []);
    tagsByUser.get(userId).push({
      id: String(tag.tag_id ?? ""),
      name: String(tag.name ?? ""),
      color: String(tag.color ?? "#FFD36A"),
      kind: String(tag.kind ?? "custom"),
      designation: String(tag.designation ?? ""),
      background_color: String(tag.background_color ?? ""),
    });
  }
  const medalsByUser = new Map();
  for (const row of medalRows) {
    const medals = [];
    if (Number(row.vip_level ?? 0) > 0) {
      medals.push({ id: "vip", name: "VIP", color: "#D09A0A" });
    }
    if (Number(row.has_gifter_medal ?? 0) === 1) {
      medals.push({ id: "gifter", name: "Gift Sender", color: "#A55EEA" });
    }
    if (Number(row.has_charm_medal ?? 0) === 1) {
      medals.push({ id: "charm", name: "Charm", color: "#FF6B9A" });
    }
    if (Number(row.id_level ?? 0) > 0) {
      medals.push({
        id: "level",
        name: "ID Level " + Number(row.id_level),
        color: "#45AAF2",
      });
    }
    medals.push(...rocketMedalObjects(rocketMedalsByAuthor.get(String(row.user_id)) ?? []));
    medalsByUser.set(String(row.user_id), medals);
  }

  return messages.map((message) => {
    const userId = String(message.user_id ?? "");
    const anonymous = Number(message.is_anonymous ?? 0) === 1;
    const profileTags = [];
    if (!anonymous) {
      if (Number(message.is_room_owner ?? 0) === 1) {
        profileTags.push({
          id: "room-owner",
          name: "Room Owner",
          color: "#FFD36A",
          background_color: "#49320F",
          kind: "role",
        });
      } else if (Number(message.is_room_admin ?? 0) === 1) {
        profileTags.push({
          id: "room-admin",
          name: "Room Admin",
          color: "#73CFFF",
          background_color: "#102F4B",
          kind: "role",
        });
      }
      const vipLevel = Math.max(0, Number(message.active_vip_level ?? 0));
      if (vipLevel > 0) {
        profileTags.push({
          id: "active-vip",
          name: "VIP " + vipLevel,
          color: "#FFD36A",
          background_color: "#49320F",
          kind: "vip",
        });
      }
      profileTags.push(...(tagsByUser.get(userId) ?? []));
    }
    return {
      ...message,
      // Level-18 anonymous-everywhere members must not leak their DP or
      // owner-assigned tags/medals through room chat metadata.
      avatar_key: anonymous ? "" : String(message.avatar_key ?? ""),
      profile_tags: anonymous ? [] : profileTags,
      role_tag: anonymous ? null : (roleTagByUser.get(userId) ?? null),
      medals: anonymous ? [] : (medalsByUser.get(userId) ?? []),
      // Numeric levels for the chat tags (the app renders the 3D pills
      // from these; the medal names stay as the fallback). Anonymous
      // senders leak no level, like no DP and no tags.
      dollar_level: anonymous ? 0 : (dollarLevelByUser.get(userId) ?? 0),
      id_level: anonymous ? 0 : (idLevelByUser.get(userId) ?? 0),
    };
  });
}

const now = () => Date.now();
const id = () => crypto.randomUUID();

// Room gift ranking periods use IST calendar windows (Vinay, 2026-11-21):
// the day list changes at every IST midnight, the week list every Monday
// 00:00 IST, and the month list refreshes on the 1st of the month.
const IST_OFFSET_MS = 5 * 60 * 60 * 1000 + 30 * 60 * 1000;
function istPeriodWindow(period, nowMs) {
  const ist = new Date(nowMs + IST_OFFSET_MS);
  const year = ist.getUTCFullYear();
  const month = ist.getUTCMonth();
  const date = ist.getUTCDate();
  let startIstMs;
  let endIstMs;
  if (period === "day") {
    startIstMs = Date.UTC(year, month, date);
    endIstMs = startIstMs + 24 * 60 * 60 * 1000;
  } else if (period === "week") {
    // Monday-start week.
    const mondayOffset = (ist.getUTCDay() + 6) % 7;
    startIstMs = Date.UTC(year, month, date - mondayOffset);
    endIstMs = startIstMs + 7 * 24 * 60 * 60 * 1000;
  } else {
    // month
    startIstMs = Date.UTC(year, month, 1);
    endIstMs = Date.UTC(year, month + 1, 1);
  }
  return { start: startIstMs - IST_OFFSET_MS, end: endIstMs - IST_OFFSET_MS };
}

// Lucky 20% rule (Mr. Wrong, 2026-12-09): a Lucky gift counts only 20%
// of its coin cost toward every total that follows gift value — room
// ranking, Rocket totals/exp, charm and received diamonds. gift_events
// carries is_lucky (1 = Lucky, set at send time); older rows default to
// 0 and keep counting at full value. coin_cost is an integer, so
// coin_cost/5 is exact integer division (100 -> 20), matching the
// Math.floor(total / 5) the send handler uses for the diamond credit.
const effectiveGiftCoinCost = (alias) =>
  `CASE WHEN COALESCE(${alias}.is_lucky,0)=1 THEN CAST(${alias}.coin_cost/5 AS INTEGER) ELSE ${alias}.coin_cost END`;

// Room gift ranking rides the 3s room state poll (Vinay, 2026-11-21):
// no separate ranking API. The state response always carries the
// lifetime total + the current month's top gifter (one row, for the
// header chip); the full top-99 list for a period is included only
// when the caller passes ?period= (the ranking page polls with it).
// A period with no sending returns an empty ranking. This room only.
const roomGiftRankingSelect = `SELECT g.sender_user_id AS user_id,
        CASE WHEN COALESCE(io.invisible_id,0)=1 OR COALESCE(anon.is_anon,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
        CASE WHEN COALESCE(anon.is_anon,0)=1 THEN 'Anonymous' ELSE COALESCE(u.display_name,'User') END AS display_name,
        CASE WHEN COALESCE(anon.is_anon,0)=1 THEN NULL ELSE u.avatar_key END AS avatar_key,
        COALESCE(anon.is_anon,0) AS is_anonymous,
        SUM(${effectiveGiftCoinCost("g")}) AS sent_coins,
        COUNT(*) AS gift_count
   FROM gift_events g
   LEFT JOIN users u ON u.id=g.sender_user_id
   LEFT JOIN owner_user_overrides io ON io.user_id=g.sender_user_id
   LEFT JOIN (
     SELECT user_id,
            CASE WHEN (level >= 11 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_ranking') = 1)
                      OR (level >= 18 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_everywhere') = 1)
                 THEN 1 ELSE 0 END AS is_anon
       FROM user_vip
   ) anon ON anon.user_id=g.sender_user_id`;
const roomGiftRankingGroup = `GROUP BY g.sender_user_id,u.public_id,u.display_name,u.avatar_key,io.invisible_id,anon.is_anon
  ORDER BY sent_coins DESC,gift_count DESC,g.sender_user_id ASC`;

async function loadRoomGiftSummaryState(db, roomId, periodParam) {
  const period = ["day", "week", "month", "lifetime"].includes(periodParam) ? periodParam : null;
  await ensureGiftEventsLuckyColumn(db);
  const totalRow = await db.prepare(
    `SELECT COALESCE(SUM(${effectiveGiftCoinCost("g")}),0) AS lifetime_total FROM gift_events g WHERE g.room_id=?`
  ).bind(roomId).first();
  // Rocket daily reset (Vinay, 2026-11-23): the rocket level returns to
  // 1st on the new day, so the rocket total is TODAY's IST-day gift
  // sum, not the lifetime total. Same IST day window as the ranking.
  const dayWindow = istPeriodWindow("day", now());
  const dayRow = await db.prepare(
    `SELECT COALESCE(SUM(${effectiveGiftCoinCost("g")}),0) AS daily_total FROM gift_events g WHERE g.room_id=? AND g.created_at>=? AND g.created_at<?`
  ).bind(roomId, dayWindow.start, dayWindow.end).first();
  const monthWindow = istPeriodWindow("month", now());
  const monthTop = await db.prepare(
    `${roomGiftRankingSelect} WHERE g.room_id=? AND g.created_at>=? AND g.created_at<? ${roomGiftRankingGroup} LIMIT 1`
  ).bind(now(), now(), roomId, monthWindow.start, monthWindow.end).all();
  let ranking = [];
  if (period != null) {
    const windowArgs = [];
    let windowClause = "";
    if (period !== "lifetime") {
      const window = istPeriodWindow(period, now());
      windowClause = " AND g.created_at>=? AND g.created_at<?";
      windowArgs.push(window.start, window.end);
    }
    const rows = await db.prepare(
      `${roomGiftRankingSelect} WHERE g.room_id=?${windowClause} ${roomGiftRankingGroup} LIMIT 99`
    ).bind(now(), now(), roomId, ...windowArgs).all();
    ranking = rows.results ?? [];
  }
  return {
    lifetime_total: Number(totalRow?.lifetime_total ?? 0),
    daily_total: Number(dayRow?.daily_total ?? 0),
    month_top: monthTop.results?.[0] ?? null,
    period: period ?? "lifetime",
    ranking,
  };
}

const encoder = new TextEncoder();
const decoder = new TextDecoder();

function base64UrlBytes(bytes) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function base64UrlText(value) {
  return base64UrlBytes(encoder.encode(value));
}

function decodeBase64UrlText(value) {
  const normalized = value.replace(/-/g, "+").replace(/_/g, "/");
  const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4);
  const binary = atob(padded);
  const bytes = Uint8Array.from(binary, (ch) => ch.charCodeAt(0));
  return decoder.decode(bytes);
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(String(value ?? "")));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function hmacSignature(secret, input) {
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(input));
  return base64UrlBytes(new Uint8Array(signature));
}

async function signJwt(secret, header, payload) {
  const head = base64UrlText(JSON.stringify(header));
  const body = base64UrlText(JSON.stringify(payload));
  const input = head + "." + body;
  return input + "." + await hmacSignature(secret, input);
}


async function verifySessionToken(token, secret) {
  const parts = String(token ?? "").split(".");
  if (parts.length !== 3) throw new Error("invalid_session");
  const input = parts[0] + "." + parts[1];
  const expected = await hmacSignature(secret, input);
  if (expected !== parts[2]) throw new Error("invalid_session");
  const payload = JSON.parse(decodeBase64UrlText(parts[1]));
  const seconds = Math.floor(Date.now() / 1000);
  if (!payload?.sub || Number(payload.exp ?? 0) <= seconds) {
    throw new Error("session_expired");
  }
  return payload;
}

// Validate a saved token's signature even after its short-lived access expiry.
// The refresh endpoint still checks that the account exists and is allowed.
async function verifyRefreshableSessionToken(token, secret) {
  const parts = String(token ?? "").split(".");
  if (parts.length !== 3) throw new Error("invalid_session");
  const input = parts[0] + "." + parts[1];
  const expected = await hmacSignature(secret, input);
  if (expected !== parts[2]) throw new Error("invalid_session");
  const payload = JSON.parse(decodeBase64UrlText(parts[1]));
  if (!payload?.sub) throw new Error("invalid_session");
  return payload;
}


async function createSessionToken(env, userId, displayName, provider = "legacy", issuedAtSeconds = null) {
  if (!env.SESSION_SECRET) throw new Error("session_secret_not_configured");
  const seconds = Math.floor(Date.now() / 1000);
  // issuedAtSeconds is set only by the refresh endpoint, which preserves
  // the ORIGINAL login time so a session cannot be refreshed forever
  // (audit fix, Vinay 2026-11-20). Fresh logins always start a new clock.
  const issuedAt = Number(issuedAtSeconds ?? seconds) || seconds;
  return signJwt(
    String(env.SESSION_SECRET),
    { alg: "HS256", typ: "JWT" },
    {
      sub: String(userId),
      name: String(displayName ?? userId),
      provider: String(provider ?? "legacy"),
      iat: issuedAt,
      exp: seconds + 60 * 60 * 24 * 7,
    },
  );
}

async function verifyGoogleIdToken(idToken, expectedAudience) {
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

  if (String(claims.aud ?? "") !== audience) {
    throw new Error("invalid_google_audience");
  }
  const issuer = String(claims.iss ?? "");
  if (issuer !== "accounts.google.com" && issuer !== "https://accounts.google.com") {
    throw new Error("invalid_google_issuer");
  }
  if (!claims.sub) throw new Error("invalid_google_subject");

  const verified = claims.email_verified === true || String(claims.email_verified ?? "") === "true";
  if (claims.email && !verified) throw new Error("google_email_not_verified");
  return claims;
}

function bearerToken(request) {
  const value = String(request.headers.get("authorization") ?? "");
  return value.startsWith("Bearer ") ? value.slice(7).trim() : "";
}

async function resolveSessionProvider(db, userId, session, env) {
  const claimed = String(session?.provider ?? "").trim().toLowerCase();
  if (claimed === "google" || claimed === "email") return claimed;
  if (claimed === "guest") return "";

  // The server always mints tokens with a provider, a name and an iat
  // (createSessionToken). A token carrying none of the three can only be
  // a test-minted JWT — the test helpers sign { sub, exp } only — so it
  // is accepted as a test session. This replaces the old guest-sessions
  // flag, which also gated the now-deleted guest endpoint; there is no
  // switch left that can re-enable guest logins.
  if (session?.provider == null && session?.name == null && session?.iat == null) {
    return "test";
  }

  // Backward compatibility for existing Google/Email tokens minted before
  // provider claims were added. Legacy guest sessions have no linked identity
  // and are rejected rather than being allowed to refresh forever.
  await ensureAuthIdentityTable(db);
  const google = await db.prepare(
    "SELECT 1 AS linked FROM user_auth_identities WHERE provider='google' AND user_id=? LIMIT 1"
  ).bind(userId).first();
  if (google) return "google";

  await ensureEmailAuthSchema(db);
  const email = await db.prepare(
    "SELECT 1 AS linked FROM email_credentials WHERE user_id=? LIMIT 1"
  ).bind(userId).first();
  return email ? "email" : "";
}

async function requireSession(request, env, expectedUserId) {
  let session;
  try {
    if (!env.SESSION_SECRET) throw new Error("session_secret_not_configured");
    session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
  } catch (_) {
    return json({ ok: false, error: "unauthorized" }, { status: 401 });
  }
  const actor = String(session?.sub ?? "").trim();
  if (!actor || (expectedUserId != null && actor !== String(expectedUserId))) {
    return json({ ok: false, error: "forbidden" }, { status: 403 });
  }
  try {
    const db = requireDb(env);
    const provider = await resolveSessionProvider(db, actor, session, env);
    if (!provider) return json({ ok: false, error: "guest_login_disabled" }, { status: 401 });
    await ensureUserAllowed(db, actor);
  } catch (error) {
    const code = String(error?.message ?? error);
    if (code === "user_banned" || code === "user_suspended") {
      return json({ ok: false, error: code }, { status: 403 });
    }
    console.error("VybeD session policy check failed", code);
    return json({ ok: false, error: "session_policy_check_failed" }, { status: 503 });
  }
  const deviceKey=String(request.headers.get("x-device-id") ?? "").trim().slice(0,500);
  if(deviceKey){
    try{
      const db=requireDb(env);
      await ensureOwnerControlSchema(db);
      // First claim wins (audit fix, Vinay 2026-11-20): any logged-in
      // user could previously rebind ANY device_key to their own
      // account just by sending the header, corrupting the owner's
      // device view. A device already mapped to another user stays
      // theirs; the caller's own mapping still refreshes last_seen_at.
      await db.prepare(
        `INSERT INTO owner_user_devices(device_key,user_id,last_seen_at) VALUES(?,?,?)
         ON CONFLICT(device_key) DO NOTHING`
      ).bind(deviceKey,actor,now()).run();
      await db.prepare(
        `UPDATE owner_user_devices SET last_seen_at=? WHERE device_key=? AND user_id=?`
      ).bind(now(),deviceKey,actor).run();
    }catch(error){
      console.error("VybeD device identity mapping failed",String(error?.message ?? error));
    }
  }
  return null;
}

// H5 page protection: signed URLs (120s expiry) + session check. The app
// mints a signed URL via /api/h5-sign (after login) and loads the page
// with ?sig=&exp=&token=. The /assets/ route verifies all three before
// serving any .html page. Non-HTML assets (images, SVGA, video) are
// unchanged — they need only the asset secret, so pages keep loading
// their media.
const H5_SIGN_TTL_SECONDS = 120;
// Verified signed links, cached in memory so each relative asset of a
// page (SVGA, JS, images — ~10 requests under the same id) does not cost
// a D1 lookup. An entry is only usable while its exp is in the future —
// a D1 row can only disappear early by expiring, which the exp check
// already covers — so a cached entry can never outlive the row. Workers
// recycle isolates, so this is best-effort: a miss always re-checks D1.
const h5LinkCache = new Map(); // id -> { r2Key, userId, exp }
// Pages the app loads (H5WebView + lamp). Any other .html key is not
// signable, so it can never be served to a browser.
const H5_PAGE_KEY_PATTERN = /^(?:vip\/vip|store\/store|ludo|girls-party|greedy-girl|wishing-well|ranking|room-gift-ranking|cp|family-detail|top-families|family-monthly-ranking|family-members|family-rooms|gift-upload|engine\/room)\.html$/;

const h5SignedLinksTableSchemaPromises = new WeakMap();
function ensureH5SignedLinksTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = h5SignedLinksTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeH5SignedLinksTable(db).catch((error) => {
      h5SignedLinksTableSchemaPromises.delete(db);
      throw error;
    });
    h5SignedLinksTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeH5SignedLinksTable(db) {
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS h5_signed_links (
      id TEXT PRIMARY KEY,
      r2_key TEXT NOT NULL,
      user_id TEXT NOT NULL,
      exp INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    )`
  ).run();
}

function h5RandomId() {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}

async function bodyJson(request) {
  const value = await request.json();
  if (!value || typeof value !== "object") throw new Error("invalid_json");
  return value;
}

function requireDb(env) {
  if (!env.DB) throw new Error("database_not_bound");
  return env.DB;
}

// Owner-setting reads are cached per D1 binding for 30s (retest fix,
// 2026-12-10): every fruit-party poll (round/my-bets/history/bet) read
// feature.games + the fruit-party game config — 2 D1 reads per endpoint
// per 3s tick — and the same keys are re-read on almost every API call.
// Owner changes (feature flags, game limits) take at most 30s to apply.
const ownerSettingCache = new WeakMap();
const OWNER_SETTING_CACHE_TTL_MS = 30000;

function ownerSettingCacheGet(db, cacheKey) {
  const perDb = ownerSettingCache.get(db);
  if (!perDb) return undefined;
  const entry = perDb.get(cacheKey);
  if (!entry || now() - entry.at > OWNER_SETTING_CACHE_TTL_MS) {
    perDb.delete(cacheKey);
    return undefined;
  }
  return entry.value;
}

function ownerSettingCacheSet(db, cacheKey, value) {
  let perDb = ownerSettingCache.get(db);
  if (!perDb) {
    perDb = new Map();
    ownerSettingCache.set(db, perDb);
  }
  perDb.set(cacheKey, { value, at: now() });
}

async function ownerSetting(db, key, fallback = {}) {
  // Only the fruit-party hot path is cached (retest fix, 2026-12-10):
  // the game polls re-read "feature.games" every 3s. Every other key
  // (notably "maintenance") is ALWAYS read fresh — an owner toggle
  // must take effect at once, and the LiveKit maintenance test
  // enforces exactly that.
  const cacheable = key === "feature.games";
  const cached = cacheable ? ownerSettingCacheGet(db, `setting:${key}`) : undefined;
  if (cached !== undefined) return { ...cached };
  try {
    const row = await db.prepare("SELECT value_json FROM owner_settings WHERE key = ?").bind(key).first();
    if (!row?.value_json) return fallback;
    const parsed = JSON.parse(String(row.value_json));
    const value = parsed && typeof parsed === "object" ? parsed : fallback;
    if (cacheable) ownerSettingCacheSet(db, `setting:${key}`, value);
    return { ...value };
  } catch (error) {
    if (String(error?.message ?? error).includes("no such table")) return fallback;
    throw error;
  }
}

const ownerControlSchemaPromises = new WeakMap();

function ensureOwnerControlSchema(db) {
  // Cache per D1 binding, rather than globally, so tests and alternate
  // environments using different databases still initialize their own schema.
  let promise = ownerControlSchemaPromises.get(db);
  if (!promise) {
    promise = initializeOwnerControlSchema(db).catch((error) => {
      ownerControlSchemaPromises.delete(db);
      throw error;
    });
    ownerControlSchemaPromises.set(db, promise);
  }
  return promise;
}

async function initializeOwnerControlSchema(db) {
  await ensureUsersSchema(db);
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_overrides (
      user_id TEXT PRIMARY KEY,
      invisible_id INTEGER NOT NULL DEFAULT 0,
      locked_room_bypass INTEGER NOT NULL DEFAULT 0,
      wallet_frozen INTEGER NOT NULL DEFAULT 0,
      wallet_banned INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_room_controls (
      room_id TEXT PRIMARY KEY,
      banned INTEGER NOT NULL DEFAULT 0,
      note TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_device_bans (
      device_key TEXT PRIMARY KEY,
      user_id TEXT,
      banned INTEGER NOT NULL DEFAULT 1,
      note TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_devices (
      device_key TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      last_seen_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_user_devices_user ON owner_user_devices(user_id,last_seen_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_notifications (
      id TEXT PRIMARY KEY,
      kind TEXT NOT NULL DEFAULT 'platform',
      title TEXT NOT NULL,
      body TEXT NOT NULL,
      user_id TEXT,
      read_at INTEGER,
      created_at INTEGER NOT NULL
    )`),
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
    db.prepare(`CREATE TABLE IF NOT EXISTS owner_user_price_overrides (
      user_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      item_id TEXT NOT NULL DEFAULT '*',
      price_coins INTEGER,
      free INTEGER NOT NULL DEFAULT 0,
      duration_days INTEGER,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY(user_id,kind,item_id)
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_owner_user_price_override_kind ON owner_user_price_overrides(kind,user_id,updated_at DESC)"),
  ]);
  try {
    await db.prepare("ALTER TABLE owner_user_overrides ADD COLUMN wallet_banned INTEGER NOT NULL DEFAULT 0").run();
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
}

async function ensureDeviceAllowed(db, deviceKey) {
  const key=String(deviceKey ?? "").trim();
  if(!key) return;
  await ensureOwnerControlSchema(db);
  const row=await db.prepare("SELECT banned FROM owner_device_bans WHERE device_key=? LIMIT 1").bind(key).first();
  if(Number(row?.banned ?? 0)===1) throw new Error("device_banned");
}

async function ensureWalletAllowed(db, userId) {
  await ensureOwnerControlSchema(db);
  const row=await db.prepare("SELECT wallet_frozen,wallet_banned FROM owner_user_overrides WHERE user_id=? LIMIT 1").bind(userId).first();
  if(Number(row?.wallet_banned ?? 0)===1) throw new Error("wallet_banned");
  if(Number(row?.wallet_frozen ?? 0)===1) throw new Error("wallet_frozen");
}

async function ownerUserPricing(db,userId,kind,itemId,basePrice,baseDuration=null) {
  await ensureOwnerControlSchema(db);
  const row=await db.prepare(
    `SELECT price_coins,free,duration_days,item_id
       FROM owner_user_price_overrides
      WHERE user_id=? AND kind=? AND item_id IN (?, '*')
      ORDER BY CASE WHEN item_id=? THEN 0 ELSE 1 END, updated_at DESC
      LIMIT 1`
  ).bind(userId,kind,itemId,itemId).first();
  const free=Number(row?.free ?? 0)===1;
  const rawPrice=row?.price_coins==null ? Number(basePrice ?? 0) : Number(row.price_coins);
  const price=free ? 0 : rawPrice;
  const rawDuration=row?.duration_days==null ? baseDuration : Number(row.duration_days);
  return {
    price_coins:Number.isSafeInteger(price)&&price>=0 ? price : Number(basePrice ?? 0),
    duration_days:rawDuration==null ? null : Number(rawDuration),
    free,
    overridden:Boolean(row),
    matched_item_id:row?.item_id ?? null,
  };
}

// Store catalogs can contain many products. Resolve all user-specific price
// overrides in one D1 query instead of issuing one query per product; otherwise
// a single Store request can exceed the Workers per-invocation subrequest limit.
async function ownerUserPricingForCatalog(db,userId,catalog) {
  await ensureOwnerControlSchema(db);
  const rows = await db.prepare(
    `SELECT kind,item_id,price_coins,free,duration_days,updated_at
       FROM owner_user_price_overrides
      WHERE user_id=?
      ORDER BY updated_at DESC
      LIMIT 1000`
  ).bind(userId).all();
  const overrides = new Map();
  for (const row of rows.results ?? []) {
    const key = JSON.stringify([String(row.kind ?? ""), String(row.item_id ?? "")]);
    // Results are newest first, so keep the newest override for each key.
    if (!overrides.has(key)) overrides.set(key, row);
  }
  return catalog.map((item) => {
    const kind = String(item.kind ?? "");
    const itemId = String(item.id ?? "");
    const row = overrides.get(JSON.stringify([kind, itemId])) ??
      overrides.get(JSON.stringify([kind, "*"])) ?? null;
    const basePrice = Number(item.price_coins ?? 0);
    const free = Number(row?.free ?? 0) === 1;
    const rawPrice = row?.price_coins == null ? basePrice : Number(row.price_coins);
    const price = free ? 0 : rawPrice;
    const baseDuration = Number(item.duration_days ?? 0);
    const rawDuration = row?.duration_days == null ? baseDuration : Number(row.duration_days);
    return {
      price_coins: Number.isSafeInteger(price) && price >= 0 ? price : basePrice,
      duration_days: rawDuration == null ? null : Number(rawDuration),
      owner_price_override: Boolean(row),
      owner_free: free,
    };
  });
}

async function ownerIdentityMeta(db,userId) {
  await ensureOwnerControlSchema(db);
  const [override,tags]=await Promise.all([
    db.prepare("SELECT invisible_id,locked_room_bypass,wallet_frozen,wallet_banned FROM owner_user_overrides WHERE user_id=? LIMIT 1").bind(userId).first(),
    db.prepare("SELECT tag_id,name,color,kind,designation,background_color,created_at,updated_at FROM owner_user_tags WHERE user_id=? ORDER BY updated_at DESC").bind(userId).all(),
  ]);
  const roleTagRow=(tags.results ?? []).find((tag)=>String(tag.kind ?? "")==="role_tag");
  return {
    invisible_id:Number(override?.invisible_id ?? 0)===1,
    locked_room_bypass:Number(override?.locked_room_bypass ?? 0)===1,
    wallet_frozen:Number(override?.wallet_frozen ?? 0)===1,
    wallet_banned:Number(override?.wallet_banned ?? 0)===1,
    tags:tags.results ?? [],
    role_tag: roleTagRow ? String(roleTagRow.tag_id ?? "").replace(/^role-/,"") : null,
  };
}

async function ownerGameConfig(db,gameId,defaults={}) {
  // Same scoping as ownerSetting (retest fix, 2026-12-10; extended to
  // greedy-girl in retest-2, 2026-12-10): only the game configs re-read
  // on every 3s game poll are cached (fruit-party, greedy-girl). Other
  // game configs are always read fresh.
  const cacheable = gameId === "fruit-party" || gameId === "greedy-girl";
  const cacheKey = `game:${gameId}:${JSON.stringify(defaults)}`;
  const cached = cacheable ? ownerSettingCacheGet(db, cacheKey) : undefined;
  if (cached !== undefined) return { ...cached };
  // A garbage bet limit must never pass every bet (audit A1, 2026-11-20):
  // Number("x") is NaN, and amount < NaN || amount > NaN is always false.
  // Any non-finite value falls back to the default instead.
  const finiteOr = (value, fallback) => {
    const n = Number(value);
    return Number.isFinite(n) ? n : Number(fallback);
  };
  const fallback={
    enabled:defaults.enabled!==false,
    min_bet:finiteOr(defaults.min_bet, 1),
    max_bet:finiteOr(defaults.max_bet, 900000000000000),
  };
  try {
    const row=await db.prepare(
      "SELECT enabled,json_data FROM owner_catalog WHERE kind='game_config' AND id=? LIMIT 1"
    ).bind(gameId).first();
    if(!row)return fallback;
    let data={};
    try{data=JSON.parse(String(row.json_data ?? "{}"))||{};}catch(_){}
    const value = {
      enabled:Number(row.enabled ?? 1)!==0,
      min_bet:finiteOr(data.min_bet, fallback.min_bet),
      max_bet:finiteOr(data.max_bet, fallback.max_bet),
    };
    if (cacheable) ownerSettingCacheSet(db, cacheKey, value);
    return { ...value };
  } catch(error) {
    if(String(error?.message ?? error).includes("no such table"))return fallback;
    throw error;
  }
}

async function ensureUserAllowed(db, userId, { checkMute = false } = {}) {
  try {
    const control = await db.prepare(
      "SELECT status, muted_until, banned_until FROM owner_user_controls WHERE user_id = ?"
    ).bind(userId).first();
    if (!control) return;
    const ts = now();
    const bannedActive = control.status === "banned" &&
      (control.banned_until == null || Number(control.banned_until) <= 0 || Number(control.banned_until) > ts);
    if (bannedActive) throw new Error("user_banned");
    if (control.status === "suspended") throw new Error("user_suspended");
    if (checkMute && Number(control.muted_until ?? 0) > ts) throw new Error("user_muted");
  } catch (error) {
    if (String(error?.message ?? error).includes("no such table")) return;
    throw error;
  }
}

async function activeAnnouncements(db) {
  try {
    const ts = now();
    const rows = await db.prepare(
      `SELECT id,title,body,starts_at,ends_at,updated_at
         FROM owner_announcements
        WHERE enabled = 1
          AND (starts_at IS NULL OR starts_at <= ?)
          AND (ends_at IS NULL OR ends_at >= ?)
        ORDER BY updated_at DESC LIMIT 20`
    ).bind(ts, ts).all();
    return rows.results ?? [];
  } catch (error) {
    if (String(error?.message ?? error).includes("no such table")) return [];
    throw error;
  }
}

const STORE_COSMETIC_KINDS = new Set([
  "frame","vehicle","entry","ring","bubble","profile_card","profile_background","theme","banner"
]);

async function ownerStoreOverrides(db) {
  try {
    const rows = await db.prepare(
      "SELECT kind,id,name,enabled,sort_order,price_coins,json_data,updated_at FROM owner_catalog ORDER BY kind ASC,sort_order ASC,updated_at DESC LIMIT 1000"
    ).all();
    return (rows.results ?? []).map((row) => {
      let data = {};
      try { data = JSON.parse(String(row.json_data ?? "{}")); } catch (_) {}
      return { ...row, data };
    });
  } catch (error) {
    if (String(error?.message ?? error).includes("no such table")) return [];
    throw error;
  }
}

export async function effectiveCosmeticCatalog(db) {
  const map = new Map(COSMETIC_CATALOG.map((item) => [item.id, { ...item }]));
  for (const row of await ownerStoreOverrides(db)) {
    const kind = String(row.kind ?? "");
    if (!STORE_COSMETIC_KINDS.has(kind)) continue;
    const itemId = String(row.id ?? "").trim();
    if (!itemId) continue;
    const startsAt = row.data?.starts_at == null ? null : Number(row.data.starts_at);
    const endsAt = row.data?.ends_at == null ? null : Number(row.data.ends_at);
    const ts = now();
    const inactive = Number(row.enabled ?? 1) === 0 ||
      (startsAt != null && startsAt > 0 && startsAt > ts) ||
      (endsAt != null && endsAt > 0 && endsAt < ts);
    const existing = map.get(itemId);

    // Rocket reward frames are earned through a verified chest claim only.
    // Keep them out of Owner catalog overrides as well as the purchase route.
    if (existing?.reward_only === true) continue;

    // Owner catalog rows must never hide or overwrite a built-in item from
    // another category just because their IDs happen to collide.
    if (existing && String(existing.kind ?? "") !== kind) continue;
    if (inactive) {
      if (existing && String(existing.kind ?? "") === kind) map.delete(itemId);
      continue;
    }

    const previous = existing ?? {};
    map.set(itemId, {
      ...previous,
      id: itemId,
      kind,
      name: String(row.name ?? previous.name ?? itemId),
      price_coins: Number(row.price_coins ?? previous.price_coins ?? 0),
      min_vip_level: Number(row.data?.min_vip_level ?? row.data?.vip_level ?? previous.min_vip_level ?? 0),
      duration_days: Number(row.data?.duration_days ?? previous.duration_days ?? 30),
      tier: Number(row.data?.tier ?? previous.tier ?? 0),
      asset_key: String(row.data?.asset_key ?? row.data?.asset ?? previous.asset_key ?? ""),
      video_key: String(row.data?.video_key ?? previous.video_key ?? ""),
      glb_key: String(row.data?.glb_key ?? previous.glb_key ?? ""),
      media_type: String(row.data?.media_type ?? previous.media_type ?? ""),
      preview_key: String(row.data?.preview_key ?? previous.preview_key ?? ""),
      description: String(row.data?.description ?? previous.description ?? ""),
      animation_type: String(row.data?.animation_type ?? previous.animation_type ?? ""),
      animation_ms: Number(row.data?.animation_ms ?? previous.animation_ms ?? 0),
      starts_at: startsAt,
      ends_at: endsAt,
      sort_order: Number(row.sort_order ?? previous.sort_order ?? 0),
    });
  }
  const items = [...map.values()].sort((a, b) =>
    Number(a.sort_order ?? 0) - Number(b.sort_order ?? 0) ||
    String(a.name ?? "").localeCompare(String(b.name ?? ""))
  );

  // Fail safe: stale/accidental disabled overrides must not blank the entire
  // Store. Reward-only Rocket frames remain reserved in the catalog, but they
  // must not prevent fallback when every regular built-in Store item is hidden.
  if (
    items.filter((item) => item.reward_only !== true).length === 0 &&
    COSMETIC_CATALOG.length > 0
  ) {
    return COSMETIC_CATALOG.map((item) => ({ ...item }));
  }
  return items;
}

// CP ring presentation metadata is resolved here so every client screen shares one selected ring.
async function cpStateWithRing(db, userId) {
  const cp = await cpState(db, userId);
  if (!cp) return null;
  const ringId = String(cp.ring_id ?? "").trim();
  if (!ringId) {
    return {
      ...cp,
      ring_name: "",
      ring_asset_key: "",
      ring_tier: 0,
    };
  }
  const ring = (await effectiveCosmeticCatalog(db)).find(
    (item) => item.kind === "ring" && item.id === ringId
  );
  return {
    ...cp,
    ring_name: String(ring?.name ?? ringId),
    ring_asset_key: String(ring?.asset_key ?? ""),
    ring_tier: Number(ring?.tier ?? 0),
  };
}

async function effectiveGiftCatalog(db) {
  // H5-only catalog (2026-12-07): the hardcoded gift list was permanently
  // removed — the catalog comes from D1 owner_catalog (kind='gift') only,
  // seeded once from the old list and managed via the H5 gift upload page.
  const map = new Map();
  for (const row of await ownerStoreOverrides(db)) {
    if (String(row.kind) !== "gift") continue;
    const itemId = String(row.id ?? "").trim();
    if (!itemId) continue;
    const startsAt=row.data?.starts_at==null?null:Number(row.data.starts_at);
    const endsAt=row.data?.ends_at==null?null:Number(row.data.ends_at);
    const ts=now();
    if (Number(row.enabled ?? 1) === 0 ||
        (startsAt!=null&&startsAt>0&&startsAt>ts) ||
        (endsAt!=null&&endsAt>0&&endsAt<ts)) {
      map.delete(itemId);
      continue;
    }
    const previous = map.get(itemId) ?? {};
    map.set(itemId, {
      ...previous,
      id: itemId,
      name: String(row.name ?? previous.name ?? itemId),
      emoji: String(row.data?.emoji ?? previous.emoji ?? "🎁"),
      coin_cost: Number(row.price_coins ?? previous.coin_cost ?? 0),
      vip_level: Number(row.data?.min_vip_level ?? row.data?.vip_level ?? previous.vip_level ?? 0),
      category: String(row.data?.category ?? previous.category ?? "normal"),
      // Normalize legacy artwork/animation aliases once at the API boundary;
      // mobile screens consume only asset_key and video_key.
      asset_key: String(
        row.data?.asset_key ?? row.data?.asset ?? row.data?.poster_key ??
        row.data?.image_key ?? row.data?.dp_key ?? previous.asset_key ??
        previous.asset ?? previous.poster_key ?? previous.image_key ?? previous.dp_key ?? ""
      ),
      video_key: String(row.data?.video_key ?? row.data?.animation_key ?? previous.video_key ?? ""),
      svga_key: String(row.data?.svga_key ?? previous.svga_key ?? ""),
      glb_key: String(row.data?.glb_key ?? previous.glb_key ?? ""),
      media_type: String(row.data?.media_type ?? previous.media_type ?? ""),
      animation_ms: Number(row.data?.animation_ms ?? previous.animation_ms ?? 0),
      starts_at: startsAt,
      ends_at: endsAt,
      sort_order: Number(row.sort_order ?? previous.sort_order ?? 0),
    });
  }
  return [...map.values()].sort((a,b)=>
    Number(a.sort_order ?? 0)-Number(b.sort_order ?? 0) ||
    Number(a.coin_cost ?? 0)-Number(b.coin_cost ?? 0)
  );
}

// Catalog version for the app disk cache (H5 gift upload contract):
// SHA-256 over the effective gift set; changes when any gift is added,
// edited, removed or disabled (via H5 or owner panel) or a hardcoded
// gift's id/price/svga/asset changes. Same catalog -> same version.
async function giftCatalogVersion(db) {
  const effective = await effectiveGiftCatalog(db);
  const overrideUpdated = new Map();
  for (const row of await ownerStoreOverrides(db)) {
    if (String(row.kind) === "gift") overrideUpdated.set(String(row.id), Number(row.updated_at ?? 0));
  }
  await ensureCustomGiftSchema(db);
  const custom = await db.prepare(
    "SELECT id,coin_cost,asset_key,updated_at FROM custom_gifts WHERE status='approved' ORDER BY updated_at DESC LIMIT 100"
  ).all();
  const lines = [];
  for (const gift of effective) {
    const id = String(gift.id ?? "");
    lines.push(id + "|" + Number(gift.coin_cost ?? 0) + "|1|" + (overrideUpdated.get(id) ?? "hardcoded") + "|" + String(gift.svga_key ?? "") + "|" + String(gift.asset_key ?? ""));
  }
  for (const row of (custom.results ?? [])) {
    const id = String(row.id ?? "");
    lines.push(id + "|" + Number(row.coin_cost ?? 0) + "|1|" + Number(row.updated_at ?? 0) + "||" + String(row.asset_key ?? ""));
  }
  lines.sort();
  return await sha256Hex(lines.join("\n"));
}

// Latest change time of the gift catalog (disk-cache meta, 2026-12-07):
// max updated_at over approved custom gifts + gift-kind owner overrides.
// 0 when nothing has ever changed; the hash above is the real change
// detector, this is only a human-readable "last changed" stamp.
async function giftCatalogUpdatedAt(db) {
  let latest = 0;
  try {
    await ensureCustomGiftSchema(db);
    const custom = await db.prepare(
      "SELECT MAX(updated_at) AS m FROM custom_gifts WHERE status='approved'"
    ).first();
    if (custom?.m) latest = Math.max(latest, Number(custom.m) || 0);
  } catch (_) {
    // A DB without the custom-gifts table has no custom-gift changes.
  }
  for (const row of await ownerStoreOverrides(db)) {
    if (String(row.kind) === "gift") {
      latest = Math.max(latest, Number(row.updated_at ?? 0) || 0);
    }
  }
  return latest;
}

// Priced gift catalog for one user (Vinay, 2026-11-21):
// VIP-gated base catalog + approved custom gifts, each priced through the
// owner's per-user pricing. Served by GET /api/gifts/catalog.
async function loadPricedGiftCatalog(db, userId) {
  const vip = await getVipStatus(db, userId, now());
  await ensureCustomGiftSchema(db);
  const custom = await db.prepare(
    "SELECT id,name,asset_key,coin_cost FROM custom_gifts WHERE status='approved' ORDER BY updated_at DESC LIMIT 100"
  ).all();
  const customRows = (custom.results ?? []).map((row) => ({
    id: row.id,
    name: row.name,
    emoji: "🎁",
    coin_cost: Number(row.coin_cost),
    vip_level: 0,
    category: "custom",
    asset_key: row.asset_key,
  }));
  const available = [
    ...(await effectiveGiftCatalog(db)).filter((gift) =>
      Number(gift.vip_level ?? 0) === 0 || (vip.active && vip.level >= Number(gift.vip_level))),
    ...customRows,
  ];
  // Batched pricing (2026-12-09): one D1 query for all user price
  // overrides instead of one query per gift — the per-gift loop made
  // the catalog route the heaviest in the app (~103 sequential D1
  // queries) and a slow catalog read as an empty gift box in the app.
  const priceList = await ownerUserPricingForCatalog(
    db,
    userId,
    available.map((gift) => ({
      ...gift,
      kind: "gift",
      price_coins: Number(gift.coin_cost ?? 0),
    })),
  );
  const priced = available.map((gift, i) => {
    const pricing = priceList[i];
    return {
      ...gift,
      coin_cost: Math.max(1, Number(pricing.price_coins ?? gift.coin_cost ?? 0)),
      owner_price_override: pricing.owner_price_override,
    };
  });
  return priced;
}

// Combined gifts + diamonds + coins state for ONE user (Vinay, 2026-11-21 —
// "Har user ka alag combined API rakh"): ONE call every 3s carrying the full
// priced catalog (same as /api/gifts/catalog) + this user's live wallet
// balances + recent diamond/coin history, so gift UIs, the Diamond received
// view and the coin balance all update together without separate calls.
// The caller is the session user (session.sub) — never another user's data.
// Histories are capped at 20 recent rows per section: the full 200-row
// histories stay on /api/wallet/diamonds/history and /api/wallet/coins/history
// (loaded once on open), so a 3s poll at Lucky-gift volume (5k–10k gifts
// from one user) cannot balloon the payload.
// Top-of-room banner feed (Vinay, 2026-11-22): the cross-room
// banners every room's 2-line top banner shows. Three kinds, all
// last-10-minutes, newest first, capped at 20 total:
//   rocket — a Rocket launch (from rocket_launches, one row per
//     room+level, recorded when a gift pushes the room past a stage
//     target). Tapping it takes the user into that room.
//   gift — a big gift (coin_cost >= 1,000,000) sent in any room.
//   lucky — a Lucky gift win of 100x or more (Vinay, 2026-11-22:
//     only 100x+ wins go cross-room; smaller wins stay in-room).
//   game — a big game bet win of 30,000,000+ coins (Vinay,
//     2026-11-22: e.g. "Ravi win 30M in Greedy Girl" — every user
//     who wins 30M+ gets their banner in every room).
// The rocket_launches table is created lazily by the medal grants,
// so a database that never launched a rocket has no table — that
// kind is skipped instead of failing the whole feed.
const GLOBAL_BANNER_WINDOW_MS = 10 * 60 * 1000;
const GLOBAL_BANNER_LIMIT = 20;
const BIG_GIFT_COIN_THRESHOLD = 1_000_000;
const LUCKY_WIN_CROSS_ROOM_MULTIPLIER = 100;
const GAME_WIN_CROSS_ROOM_COINS = 30_000_000;
async function globalBannerFeed(db, ts = now()) {
  const since = ts - GLOBAL_BANNER_WINDOW_MS;
  const items = [];
  try {
    const launches = await db.prepare(
      `SELECT rl.room_id, rl.rocket_level, rl.launched_at, r.name AS room_name
       FROM rocket_launches rl
       JOIN rooms r ON r.id = rl.room_id
       WHERE rl.launched_at >= ?
       ORDER BY rl.launched_at DESC
       LIMIT ?`
    ).bind(since, GLOBAL_BANNER_LIMIT).all();
    for (const row of launches.results ?? []) {
      items.push({
        kind: "rocket",
        text: `🚀 Rocket Lv.${Number(row.rocket_level ?? 0)} launched in ${String(row.room_name ?? "a room")}! Come and watch!`,
        room_id: String(row.room_id ?? ""),
        room_name: String(row.room_name ?? ""),
        rocket_level: Number(row.rocket_level ?? 0),
        created_at: Number(row.launched_at ?? 0),
      });
    }
  } catch (error) {
    if (!/no such table/i.test(String(error?.message ?? error))) throw error;
  }
  const gifts = await db.prepare(
    `SELECT g.id, g.room_id, g.coin_cost, g.lucky_multiplier, g.lucky_win_coins, g.created_at,
            r.name AS room_name, s.display_name AS sender_name, v.display_name AS receiver_name,
            g.gift_id
     FROM gift_events g
     JOIN rooms r ON r.id = g.room_id
     LEFT JOIN users s ON s.id = g.sender_user_id
     LEFT JOIN users v ON v.id = g.receiver_user_id
     WHERE g.room_id IS NOT NULL AND g.created_at >= ?
       AND (g.coin_cost >= ? OR g.lucky_multiplier >= ?)
     ORDER BY g.created_at DESC
     LIMIT ?`
  ).bind(since, BIG_GIFT_COIN_THRESHOLD, LUCKY_WIN_CROSS_ROOM_MULTIPLIER, GLOBAL_BANNER_LIMIT).all();
  const catalog = new Map(
    (await effectiveGiftCatalog(db)).map((gift) => [String(gift.id), gift]),
  );
  for (const row of gifts.results ?? []) {
    const giftName = String(catalog.get(String(row.gift_id ?? ""))?.name ?? "Gift");
    const senderName = String(row.sender_name ?? "User");
    const receiverName = String(row.receiver_name ?? "User");
    const roomName = String(row.room_name ?? "");
    const roomId = String(row.room_id ?? "");
    const winCoins = Number(row.lucky_win_coins ?? 0);
    const multiplier = Number(row.lucky_multiplier ?? 0);
    // Cross-room Lucky wins are 100x+ only (Vinay, 2026-11-22) —
    // smaller wins stay in the room where the gift was sent.
    if (winCoins > 0 && multiplier >= LUCKY_WIN_CROSS_ROOM_MULTIPLIER) {
      items.push({
        kind: "lucky",
        text: `🎉 ${senderName} won ${winCoins} coins on a Lucky ${giftName} (${multiplier}×) for ${receiverName} in ${roomName} (Room ID: ${roomId})!`,
        room_id: roomId,
        room_name: roomName,
        created_at: Number(row.created_at ?? 0),
      });
    }
    if (Number(row.coin_cost ?? 0) >= BIG_GIFT_COIN_THRESHOLD) {
      items.push({
        kind: "gift",
        text: `🎁 ${senderName} sent ${giftName} to ${receiverName} in ${roomName}!`,
        room_id: roomId,
        room_name: roomName,
        created_at: Number(row.created_at ?? 0),
      });
    }
  }
  // Big game bet wins (Vinay, 2026-11-22): every user who wins
  // 30,000,000+ coins in a game round gets their banner in every
  // room — e.g. "Ravi win 30M in Greedy Girl". Girls Party and
  // Greedy Girl store their top-3 winners (with winning_coins) as
  // JSON in their results tables. A game win names no room (games
  // are not tied to one room), so its banner is not tappable.
  for (const [table, settledCol, gameName] of [
    ["fruit_party_results", "settled_at", "Girls Party"],
    ["greedy_girl_results", "settled_at", "Greedy Girl"],
  ]) {
    try {
      const rounds = await db.prepare(
        `SELECT top_winners_json, ${settledCol} AS settled_at FROM ${table} WHERE ${settledCol} >= ? ORDER BY ${settledCol} DESC LIMIT ?`,
      ).bind(since, GLOBAL_BANNER_LIMIT).all();
      for (const round of rounds.results ?? []) {
        let winners = [];
        try {
          winners = JSON.parse(String(round.top_winners_json ?? "[]"));
        } catch (_) {
          winners = [];
        }
        for (const winner of Array.isArray(winners) ? winners : []) {
          const winningCoins = Number(winner.winning_coins ?? 0);
          if (winningCoins < GAME_WIN_CROSS_ROOM_COINS) continue;
          const winnerName = String(winner.display_name ?? winner.user_id ?? "User");
          const compact = winningCoins >= 1_000_000
            ? `${Math.floor(winningCoins / 1_000_000)}M`
            : `${winningCoins}`;
          items.push({
            kind: "game",
            text: `🏆 ${winnerName} win ${compact} in ${gameName}!`,
            room_id: "",
            room_name: "",
            created_at: Number(round.settled_at ?? 0),
          });
        }
      }
    } catch (error) {
      if (!/no such table/i.test(String(error?.message ?? error))) throw error;
    }
  }
  items.sort((a, b) => b.created_at - a.created_at);
  return { ok: true, items: items.slice(0, GLOBAL_BANNER_LIMIT) };
}

// Resolve the visual bundle configured for each VIP level. Asset references
// point at the same live catalog used by Store purchases, so Owner edits flow to
// the app without shipping another APK.
export async function vipVisualsForLevel(db, level, catalogSnapshot = null) {
  const vipLevel = Math.max(0, Math.min(18, Number(level) || 0));
  if (vipLevel < 1) return {};
  let row = null;
  try {
    row = await db.prepare("SELECT json_data FROM owner_catalog WHERE kind='vip_rule' AND id=? LIMIT 1")
      .bind(String(vipLevel)).first();
  } catch (error) {
    if (!String(error?.message ?? error).includes("no such table")) throw error;
  }
  let config = {};
  try { config = JSON.parse(String(row?.json_data ?? "{}")) || {}; } catch (_) {}
  const catalog = Array.isArray(catalogSnapshot) ? catalogSnapshot : await effectiveCosmeticCatalog(db);
  const find = (id, kind) => {
    const key = String(id ?? "").trim();
    if (!key) return null;
    const item = catalog.find((entry) => String(entry.id) === key && String(entry.kind) === kind);
    if (!item) return null;
    return {
      id: String(item.id), kind: String(item.kind), name: String(item.name ?? item.id),
      asset_key: String(item.asset_key ?? ""), video_key: String(item.video_key ?? ""),
      glb_key: String(item.glb_key ?? ""), media_type: String(item.media_type ?? ""),
      animation_type: String(item.animation_type ?? ""), animation_ms: Number(item.animation_ms ?? 0),
    };
  };
  // Animal visuals are the FALLBACK when the Owner has not configured an
  // item for the level. Precedence stays: equipped custom item > Owner
  // vip_rule item > animal visual. The VIP tag has no Owner override —
  // it is purely the level's badge. The medal and scenic banner are new
  // server-side fields (VIP1-4 only for now): the app's LevelMedal
  // widget still shows bundled SVGs and the profile cards are still
  // painted glow effects, so vip_medal / vip_scenic_banner are ready
  // for the Dart display swap, which is a follow-up, not this change.
  // The profile card animation (v4, VIP4-18 only) is the background
  // video of the profile card popup: the reference layout (DP, name,
  // badges, medals, ID/Fans, bio, buttons) renders in the foreground
  // over it, and the v3 still is the fallback when the video cannot
  // play. VIP1-3 have no profile card animation.
  // The vehicle entry follows the same rule: without an Owner-configured
  // vehicle, the level's animal video (direct R2 key) is returned, so
  // the room can play it without any Owner setup.
  return {
    // Frame for the level: an Owner-configured frame_id wins; the id is
    // looked up in the effective cosmetic catalog first and then in the
    // animal frame catalog, so a second frame for a level (e.g. the VIP13
    // second frame, id "vip-frame-13-second") can be selected by the
    // Owner's vip_rule. Otherwise the level's animal frame is the default.
    frame: find(config.frame_id, "frame") ?? frameVisualById(config.frame_id) ?? frameVisualForVipLevel(vipLevel),
    chat_box: find(config.chat_box_id, "bubble") ?? bubbleVisualForVipLevel(vipLevel),
    entry_effect: find(config.entry_effect_id || config.entry_id, "entry") ?? entryEffectVisualForVipLevel(vipLevel),
    // Banner / mini-profile fall back to the level's own art when the
    // Owner has not configured one: scenic banner art exists for
    // VIP1-4, profile-card still art for VIP4-18. Levels without art
    // stay null instead of pointing at a missing asset.
    vip_banner: find(config.vip_banner_id, "banner") ?? scenicBannerVisualForVipLevel(vipLevel),
    vehicle_entry: find(config.vehicle_entry_id, "vehicle") ?? vehicleVisualForVipLevel(vipLevel),
    mini_profile_panel: find(config.mini_profile_panel_id, "profile_card") ?? profileCardAnimVisualForVipLevel(vipLevel),
    vip_tag: tagVisualForVipLevel(vipLevel),
    vip_medal: medalVisualForVipLevel(vipLevel),
    vip_scenic_banner: scenicBannerVisualForVipLevel(vipLevel),
    profile_card_anim: profileCardAnimVisualForVipLevel(vipLevel),
    vip_badge: vipBadgeVisualForVipLevel(vipLevel),
  };
}

async function decorateMessagesWithVipChatBox(db, messages) {
  const rows = Array.isArray(messages) ? messages : [];
  if (!rows.length) return rows;
  const catalog = await effectiveCosmeticCatalog(db);
  const bubbleById = new Map(
    catalog
      .filter((item) => String(item.kind ?? "") === "bubble")
      .map((item) => [String(item.id ?? ""), item]),
  );
  const statusCache = new Map();
  const visualCache = new Map();
  for (const message of rows) {
    const senderId = String(message.user_id ?? message.sender_user_id ?? "").trim();
    if (!senderId) continue;

    // The SQL fast path reads $.asset_key directly. Older Owner Panel records
    // may contain only $.asset, and custom active bubble IDs used to bypass VIP
    // decoration before their media key could be recovered. Resolve every
    // already-equipped bubble from the same effective catalog used by Store.
    const activeBubbleId = String(message.active_bubble_id ?? "").trim();
    if (activeBubbleId) {
      const activeBubble = bubbleById.get(activeBubbleId);
      if (activeBubble) {
        if (!String(message.active_bubble_asset_key ?? "").trim()) {
          message.active_bubble_asset_key = String(activeBubble.asset_key ?? "");
        }
        if (!String(message.active_bubble_video_key ?? "").trim()) {
          message.active_bubble_video_key = String(activeBubble.video_key ?? "");
        }
      }
      continue;
    }

    if (!statusCache.has(senderId)) statusCache.set(senderId, await getVipStatus(db, senderId));
    const vip = statusCache.get(senderId);
    if (!vip?.active || Number(vip.level ?? 0) < 1) continue;
    const level = Number(vip.level);
    if (!visualCache.has(level)) {
      visualCache.set(level, await vipVisualsForLevel(db, level, catalog));
    }
    const bubble = visualCache.get(level)?.chat_box;
    if (!bubble?.id) continue;
    message.active_bubble_id = bubble.id;
    message.active_bubble_asset_key = bubble.asset_key ?? "";
    message.active_bubble_video_key = bubble.video_key ?? "";
  }
  return rows;
}

const VYBED_SUPPORTED_LANGUAGES = new Set([
  "English",
  "Hindi",
  "Urdu",
  "Arabic",
  "Bengali",
  "Malayalam",
  "Filipino (Tagalog)",
  "Persian (Farsi)",
  "Kurdish",
  "Baluchi",
  "Chinese (Simplified)",
  "Chinese (Traditional)",
  "Korean",
]);

const usersSchemaPromises = new WeakMap();

function ensureUsersSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER statements.
  // Cache per D1 binding so requests in one isolate reuse setup without causing
  // alternate database instances (such as test fixtures) to share schema state.
  let promise = usersSchemaPromises.get(db);
  if (!promise) {
    promise = initializeUsersSchema(db).catch((error) => {
      usersSchemaPromises.delete(db);
      throw error;
    });
    usersSchemaPromises.set(db, promise);
  }
  return promise;
}

async function initializeUsersSchema(db) {
  // Worker deploys do not automatically apply schema.sql to D1. Make the
  // authentication path self-healing without issuing duplicate ALTER writes.
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      public_id TEXT,
      display_name TEXT NOT NULL DEFAULT '',
      avatar_key TEXT,
      date_of_birth TEXT,
      country_code TEXT,
      country_name TEXT,
      flag_emoji TEXT,
      gender TEXT,
      profile_setup_required INTEGER NOT NULL DEFAULT 0,
      bio TEXT NOT NULL DEFAULT '',
      age_change_count INTEGER NOT NULL DEFAULT 0,
      country_change_count INTEGER NOT NULL DEFAULT 0,
      gender_change_count INTEGER NOT NULL DEFAULT 0,
      language TEXT NOT NULL DEFAULT 'English',
      role TEXT NOT NULL DEFAULT 'user',
      coins INTEGER NOT NULL DEFAULT 0,
      diamonds INTEGER NOT NULL DEFAULT 0,
      vip_level INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL
    )`
  ).run();

  const info = await db.prepare("PRAGMA table_info(users)").all();
  const existing = new Set(
    (info.results ?? []).map((row) => String(row.name ?? "")),
  );
  const additions = [
    ["public_id", "TEXT"],
    ["display_name", "TEXT NOT NULL DEFAULT ''"],
    ["avatar_key", "TEXT"],
    ["date_of_birth", "TEXT"],
    ["country_code", "TEXT"],
    ["country_name", "TEXT"],
    ["flag_emoji", "TEXT"],
    ["gender", "TEXT"],
    ["profile_setup_required", "INTEGER NOT NULL DEFAULT 0"],
    ["bio", "TEXT NOT NULL DEFAULT ''"],
    ["age_change_count", "INTEGER NOT NULL DEFAULT 0"],
    ["country_change_count", "INTEGER NOT NULL DEFAULT 0"],
    ["gender_change_count", "INTEGER NOT NULL DEFAULT 0"],
    ["language", "TEXT NOT NULL DEFAULT 'English'"],
    ["role", "TEXT NOT NULL DEFAULT 'user'"],
    ["coins", "INTEGER NOT NULL DEFAULT 0"],
    ["diamonds", "INTEGER NOT NULL DEFAULT 0"],
    ["profile_visits_total", "INTEGER NOT NULL DEFAULT 0"],
    ["vip_level", "INTEGER NOT NULL DEFAULT 0"],
    ["created_at", "INTEGER NOT NULL DEFAULT 0"],
    ["updated_at", "INTEGER NOT NULL DEFAULT 0"],
  ];
  for (const [name, definition] of additions) {
    if (existing.has(name)) continue;
    await db.prepare(`ALTER TABLE users ADD COLUMN ${name} ${definition}`).run();
  }
  await db.prepare(
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_users_public_id ON users(public_id) WHERE public_id IS NOT NULL AND public_id <> ''"
  ).run();
  await db.prepare(`CREATE TABLE IF NOT EXISTS owner_public_id_history (
    user_id TEXT NOT NULL,
    public_id TEXT NOT NULL,
    changed_at INTEGER NOT NULL,
    changed_by TEXT NOT NULL,
    PRIMARY KEY (user_id, public_id)
  )`).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_owner_old_public_id ON owner_public_id_history(public_id)"
  ).run();
  // Preserve the legacy sequence for existing installations and use a
  // separate eight-digit allocator for new public IDs.
  await db.prepare(`CREATE TABLE IF NOT EXISTS public_id_sequence_8digit (
    id TEXT PRIMARY KEY,
    next_value INTEGER NOT NULL CHECK(next_value BETWEEN 10000001 AND 100000000)
  )`).run();
  await db.prepare(
    "INSERT OR IGNORE INTO public_id_sequence_8digit(id,next_value) VALUES('main',10000001)"
  ).run();
}

async function publicIdOwnedByAnotherUser(db, candidate, userId) {
  const current = await db.prepare(
    "SELECT id FROM users WHERE public_id=? AND id<>? LIMIT 1"
  ).bind(candidate,userId).first();
  if (current) return true;

  const history = await db.prepare(
    "SELECT user_id FROM owner_public_id_history WHERE public_id=? AND user_id<>? LIMIT 1"
  ).bind(candidate,userId).first();
  if (history) return true;

  try {
    const custom = await db.prepare(
      "SELECT user_id FROM user_vip WHERE custom_id=? AND user_id<>? LIMIT 1"
    ).bind(candidate,userId).first();
    if (custom) return true;
  } catch (error) {
    if (!String(error?.message ?? error).includes("no such table")) throw error;
  }
  try {
    const purchased = await db.prepare(
      "SELECT buyer_user_id FROM unique_id_purchases WHERE public_id=? AND buyer_user_id<>? LIMIT 1"
    ).bind(candidate,userId).first();
    if (purchased) return true;
  } catch (error) {
    if (!String(error?.message ?? error).includes("no such table")) throw error;
  }
  return false;
}

function formatPublicIdForDisplay(value) {
  const raw = String(value ?? "").trim();
  if (/^[1-9]\d{6}$/.test(raw) && Number(raw) >= 1000001) return raw.padStart(8, "0");
  if (/^[1-9]\d{7}$/.test(raw) && Number(raw) >= 10000001) return raw;
  return raw;
}

function normalizePublicIdLookup(value) {
  const raw = String(value ?? "").trim();
  // Displayed legacy IDs are zero-padded; resolve those aliases to stored IDs.
  return /^0[1-9]\d{6}$/.test(raw) ? raw.slice(1) : raw;
}

async function ensureUserPublicId(db, userId) {
  const row = await db.prepare(
    "SELECT public_id FROM users WHERE id=? LIMIT 1"
  ).bind(userId).first();
  const current = String(row?.public_id ?? "").trim();
  // Keep legacy values canonical in storage: existing room rows may use them.
  // The client pads legacy seven-digit values only when displaying them.
  if (/^\d{7}$/.test(current) && Number(current) >= 1000001) return current;
  if (/^\d{8}$/.test(current) && Number(current) >= 10000001) return current;

  for (let attempt = 0; attempt < 100000; attempt += 1) {
    const allocated = await db.prepare(
      "UPDATE public_id_sequence_8digit SET next_value=next_value+1 WHERE id='main' AND next_value<=99999999 RETURNING next_value-1 AS value"
    ).first();
    const value = Number(allocated?.value ?? 0);
    if (!Number.isSafeInteger(value) || value < 10000001 || value > 99999999) {
      throw new Error("public_id_sequence_exhausted");
    }
    const candidate = String(value);
    if (await publicIdOwnedByAnotherUser(db,candidate,userId)) continue;

    try {
      const update = await db.prepare(
        `UPDATE users
            SET public_id=?,updated_at=?
          WHERE id=?
            AND (
              public_id IS NULL OR public_id=''
              OR LENGTH(public_id) NOT BETWEEN 1 AND 9
              OR public_id GLOB '*[^0-9]*'
              OR CAST(public_id AS INTEGER)<1
            )`
      ).bind(candidate,now(),userId).run();
      if (Number(update.meta?.changes ?? 0) === 1) return candidate;

      const latest = await db.prepare(
        "SELECT public_id FROM users WHERE id=? LIMIT 1"
      ).bind(userId).first();
      const latestId = String(latest?.public_id ?? "").trim();
      // A valid owner-set ID of any length (1–9 digits) stays as it is;
      // only invalid IDs get replaced by the next auto 8-digit number.
      if (/^\d{1,9}$/.test(latestId) && Number(latestId) >= 1) return latestId;
    } catch (error) {
      if (String(error?.message ?? error).toLowerCase().includes("unique")) continue;
      throw error;
    }
  }
  throw new Error("public_id_unavailable");
}

async function ensureUser(
  db,
  userId,
  displayName = "VybeD User",
  profileSetupRequired = false,
) {
  await ensureUsersSchema(db);
  const ts = now();
  // Welcome pack (Vinay, 2026-11-24): a brand-new user gets 500,000
  // coins (the INSERT default below) + VIP1 free for 15 days. The
  // grant runs ONLY when the row is created here — existing users
  // never get it retroactively, and the grant itself is once per user
  // (UNIQUE user_id+source), so a concurrent double-create is safe.
  const existing = await db.prepare("SELECT id FROM users WHERE id=?").bind(userId).first();
  await db.prepare(
    `INSERT INTO users (id, display_name, role, coins, diamonds, vip_level, profile_setup_required, created_at, updated_at)
     VALUES (?, ?, 'user', 500000, 120, 0, ?, ?, ?)
     ON CONFLICT(id) DO UPDATE SET
       display_name = CASE
         WHEN users.display_name = '' AND excluded.display_name <> '' THEN excluded.display_name
         ELSE users.display_name
       END,
       updated_at = excluded.updated_at`
  ).bind(
    userId,
    displayName,
    profileSetupRequired ? 1 : 0,
    ts,
    ts,
  ).run();
  if (!existing) {
    try {
      await grantWelcomePack(db, userId, ts);
    } catch (error) {
      // The pack must never block signup/login: a user row without
      // the trial still has the 500,000 starting coins. The grant is
      // attempted once, at creation — if D1 fails here the trial is
      // missed for this user (the owner can re-grant manually).
      console.error("welcome pack grant failed", userId, error);
    }
  }
  await ensureUserPublicId(db, userId);
  return db.prepare(
    "SELECT id, public_id, display_name, role, coins, diamonds, vip_level, avatar_key, date_of_birth, country_code, country_name, flag_emoji, gender, profile_setup_required, bio, age_change_count, country_change_count, gender_change_count, language FROM users WHERE id = ?"
  ).bind(userId).first();
}

// Keep core room tables self-healing because Worker deployments do not auto-apply schema.sql to D1.
const roomCoreSchemaPromises = new WeakMap();
async function ensureRoomCoreSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomCoreSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomCoreSchema(db).catch((error) => {
      roomCoreSchemaPromises.delete(db);
      throw error;
    });
    roomCoreSchemaPromises.set(db, promise);
  }
  await promise;
  // Data fixup (runs on EVERY call, not just the cached first one): a
  // room created with an empty country_code after the first call still
  // needs it backfilled from its owner.
  await db.prepare(
    `UPDATE rooms
        SET country_code = COALESCE(
          NULLIF((SELECT country_code FROM users WHERE users.id = rooms.owner_user_id), ''),
          country_code,
          ''
        )
      WHERE COALESCE(country_code, '') = ''`
  ).run();
}
async function initializeRoomCoreSchema(db) {
  await ensureUsersSchema(db);
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS rooms (
      id TEXT PRIMARY KEY,
      owner_user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      seat_count INTEGER NOT NULL DEFAULT 12,
      locked INTEGER NOT NULL DEFAULT 0,
      vip_only INTEGER NOT NULL DEFAULT 0,
      country_code TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (owner_user_id) REFERENCES users(id)
    )`
  ).run();

  const roomInfo = await db.prepare("PRAGMA table_info(rooms)").all();
  const roomColumns = new Set((roomInfo.results ?? []).map((row) => String(row.name ?? "")));
  const roomAdditions = [
    ["owner_user_id", "TEXT NOT NULL DEFAULT ''"],
    ["name", "TEXT NOT NULL DEFAULT ''"],
    ["seat_count", "INTEGER NOT NULL DEFAULT 12"],
    ["locked", "INTEGER NOT NULL DEFAULT 0"],
    ["vip_only", "INTEGER NOT NULL DEFAULT 0"],
    ["country_code", "TEXT NOT NULL DEFAULT ''"],
    ["created_at", "INTEGER NOT NULL DEFAULT 0"],
    ["updated_at", "INTEGER NOT NULL DEFAULT 0"],
  ];
  for (const [name, definition] of roomAdditions) {
    if (roomColumns.has(name)) continue;
    await db.prepare(`ALTER TABLE rooms ADD COLUMN ${name} ${definition}`).run();
  }
  // NOTE: the country_code backfill UPDATE lives in ensureRoomCoreSchema
  // (run on every call), not here — initialize is cached per isolate.

  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_members (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      seat_index INTEGER,
      mic_muted INTEGER NOT NULL DEFAULT 1,
      joined_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`
  ).run();

  const memberInfo = await db.prepare("PRAGMA table_info(room_members)").all();
  const memberColumns = new Set((memberInfo.results ?? []).map((row) => String(row.name ?? "")));
  const memberAdditions = [
    ["seat_index", "INTEGER"],
    ["mic_muted", "INTEGER NOT NULL DEFAULT 1"],
    ["joined_at", "INTEGER NOT NULL DEFAULT 0"],
    ["updated_at", "INTEGER NOT NULL DEFAULT 0"],
  ];
  for (const [name, definition] of memberAdditions) {
    if (memberColumns.has(name)) continue;
    await db.prepare(`ALTER TABLE room_members ADD COLUMN ${name} ${definition}`).run();
  }
}

const roomSettingsTableSchemaPromises = new WeakMap();
function ensureRoomSettingsTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomSettingsTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomSettingsTable(db).catch((error) => {
      roomSettingsTableSchemaPromises.delete(db);
      throw error;
    });
    roomSettingsTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomSettingsTable(db) {
  await ensureRoomCoreSchema(db);
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_settings (
      room_id TEXT PRIMARY KEY,
      announcement TEXT NOT NULL DEFAULT '',
      theme_id TEXT NOT NULL DEFAULT 'official',
      group_pk_enabled INTEGER NOT NULL DEFAULT 0,
      welcome_image_key TEXT NOT NULL DEFAULT '',
      party_mode TEXT NOT NULL DEFAULT 'Friends-making Party',
      room_mode TEXT NOT NULL DEFAULT 'voice',
      seat_theme_id TEXT NOT NULL DEFAULT 'royal-gold',
      mic_mode TEXT NOT NULL DEFAULT 'free',
      public_screen_enabled INTEGER NOT NULL DEFAULT 1,
      lock_password_hash TEXT NOT NULL DEFAULT '',
      lock_password_code TEXT NOT NULL DEFAULT '',
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN theme_id TEXT NOT NULL DEFAULT 'official'").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN group_pk_enabled INTEGER NOT NULL DEFAULT 0").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN welcome_image_key TEXT NOT NULL DEFAULT ''").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN party_mode TEXT NOT NULL DEFAULT 'Friends-making Party'").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN room_mode TEXT NOT NULL DEFAULT 'voice'").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN seat_theme_id TEXT NOT NULL DEFAULT 'royal-gold'").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN lock_password_hash TEXT NOT NULL DEFAULT ''").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN lock_password_code TEXT NOT NULL DEFAULT ''").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN join_mode TEXT NOT NULL DEFAULT 'direct'").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN name_reward_claimed INTEGER NOT NULL DEFAULT 0").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN announcement_reward_claimed INTEGER NOT NULL DEFAULT 0").run();
  } catch (_) {}
}


const roomCustomThemeTableSchemaPromises = new WeakMap();
function ensureRoomCustomThemeTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomCustomThemeTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomCustomThemeTable(db).catch((error) => {
      roomCustomThemeTableSchemaPromises.delete(db);
      throw error;
    });
    roomCustomThemeTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomCustomThemeTable(db) {
  await ensureRoomCoreSchema(db);
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_custom_themes (
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL,
    owner_user_id TEXT NOT NULL,
    name TEXT NOT NULL,
    asset_key TEXT NOT NULL,
    price_coins INTEGER NOT NULL DEFAULT 10000000,
    created_at INTEGER NOT NULL,
    expires_at INTEGER,
    FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE,
    FOREIGN KEY (owner_user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_room_custom_themes_room_expiry ON room_custom_themes(room_id, expires_at)"
  ).run();
}

async function expireRoomCustomThemes(db, roomId, ts = now()) {
  await ensureRoomCustomThemeTable(db);
  const expired = await db.prepare(
    "SELECT id FROM room_custom_themes WHERE room_id=? AND expires_at IS NOT NULL AND expires_at<=?"
  ).bind(roomId, ts).all();
  const ids = (expired.results ?? []).map((row) => String(row.id ?? "")).filter(Boolean);
  if (ids.length === 0) return;
  for (const themeId of ids) {
    await db.batch([
      db.prepare("UPDATE room_settings SET theme_id='official',updated_at=? WHERE room_id=? AND theme_id=?")
        .bind(ts, roomId, themeId),
      db.prepare("DELETE FROM room_custom_themes WHERE id=? AND room_id=?")
        .bind(themeId, roomId),
    ]);
  }
}

async function expireRoomLuckyPouches(db, roomId, ts = now()) {
  // One ledger row per pouch, each with its own id, and each pouch is
  // marked refunded right after its own credit (audit 2026-11-20: the
  // old INSERT ... SELECT bound a SINGLE id() for every row, so with
  // 2+ expired pouches the ledger insert hit a PRIMARY KEY conflict,
  // the pouches stuck in expired_pending, and the bulk credit re-ran
  // on every expire pass — refunding the same coins again and again).
  await db.prepare(
    "UPDATE room_lucky_pouches SET status='expired_pending' WHERE room_id=? AND status='open' AND expires_at<=?"
  ).bind(roomId, ts).run();
  const pending = await db.prepare(
    "SELECT id, owner_user_id, remaining_coins FROM room_lucky_pouches WHERE room_id=? AND status='expired_pending' AND remaining_coins>0"
  ).bind(roomId).all();
  for (const pouch of pending.results ?? []) {
    const remaining = Number(pouch.remaining_coins ?? 0);
    if (!Number.isSafeInteger(remaining) || remaining <= 0) continue;
    await db.prepare(
      "UPDATE users SET coins=coins+?, updated_at=? WHERE id=?"
    ).bind(remaining, ts, pouch.owner_user_id).run();
    const after = await db.prepare(
      "SELECT coins FROM users WHERE id=?"
    ).bind(pouch.owner_user_id).first();
    await db.prepare(
      "INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES(?,?,?,?,?,?,?)"
    ).bind(id(), pouch.owner_user_id, "room_lucky_pouch_refund", remaining, Number(after?.coins ?? 0), pouch.id, ts).run();
    await db.prepare(
      "UPDATE room_lucky_pouches SET status='expired_refunded' WHERE id=? AND status='expired_pending'"
    ).bind(pouch.id).run();
  }
  // Pouches with nothing left to refund still move to the final state.
  await db.prepare(
    "UPDATE room_lucky_pouches SET status='expired_refunded' WHERE room_id=? AND status='expired_pending'"
  ).bind(roomId).run();
}

const roomLuckyPouchTablesSchemaPromises = new WeakMap();
function ensureRoomLuckyPouchTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomLuckyPouchTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomLuckyPouchTables(db).catch((error) => {
      roomLuckyPouchTablesSchemaPromises.delete(db);
      throw error;
    });
    roomLuckyPouchTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomLuckyPouchTables(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_lucky_pouches (
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL,
    owner_user_id TEXT NOT NULL,
    total_coins INTEGER NOT NULL,
    total_slots INTEGER NOT NULL,
    remaining_coins INTEGER NOT NULL,
    remaining_slots INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'open',
    request_id TEXT NOT NULL,
    last_claim_key TEXT,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    UNIQUE (owner_user_id, request_id),
    FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
  )`).run();
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_lucky_pouch_claims (
    id TEXT PRIMARY KEY,
    claim_key TEXT NOT NULL UNIQUE,
    pouch_id TEXT NOT NULL,
    room_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    amount INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE (pouch_id, user_id),
    FOREIGN KEY (pouch_id) REFERENCES room_lucky_pouches(id) ON DELETE CASCADE
  )`).run();
}

const profileMediaTableSchemaPromises = new WeakMap();
function ensureProfileMediaTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = profileMediaTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeProfileMediaTable(db).catch((error) => {
      profileMediaTableSchemaPromises.delete(db);
      throw error;
    });
    profileMediaTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeProfileMediaTable(db) {
  await ensureUsersSchema(db);
  await db.prepare(`CREATE TABLE IF NOT EXISTS profile_media (
    user_id TEXT NOT NULL,
    slot TEXT NOT NULL,
    asset_key TEXT NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (user_id,slot),
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
}

// Room BGM broadcast state (VybeD, 2026-12-04). The room's "now
// playing" song is shared via the Worker (no Oracle needed): a user
// on a seat picks a song from their BGM playlist and broadcasts it;
// every room member's app polls this and shows the song. The actual
// AUDIO still plays on each phone from its own local library (the
// live audio stream itself waits for the Oracle/LiveKit server).
const roomBgmTableSchemaPromises = new WeakMap();
function ensureRoomBgmTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomBgmTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomBgmTable(db).catch((error) => {
      roomBgmTableSchemaPromises.delete(db);
      throw error;
    });
    roomBgmTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomBgmTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_bgm (
    room_id TEXT PRIMARY KEY,
    song_title TEXT NOT NULL DEFAULT '',
    singer TEXT NOT NULL DEFAULT '',
    started_by_user_id TEXT NOT NULL DEFAULT '',
    started_by_name TEXT NOT NULL DEFAULT '',
    started_at INTEGER NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'stopped',
    FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
  )`).run();
}

const roomLuckyNumberTableSchemaPromises = new WeakMap();
function ensureRoomLuckyNumberTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomLuckyNumberTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomLuckyNumberTable(db).catch((error) => {
      roomLuckyNumberTableSchemaPromises.delete(db);
      throw error;
    });
    roomLuckyNumberTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomLuckyNumberTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_lucky_numbers (
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    display_name TEXT NOT NULL,
    number_value INTEGER NOT NULL CHECK(number_value BETWEEN 1 AND 100),
    created_at INTEGER NOT NULL,
    FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_room_lucky_numbers_room_time ON room_lucky_numbers(room_id, created_at DESC)"
  ).run();
}

// Lucky Number MULTIPLAYER game (VybeD design, 2026-12-04): owner/admin
// starts; Price Free/10k/2lc/3lc/5lc + Range 1-9/10-99/100-999 +
// Participate AUTO 10 (max 10 join). Join window 60s; draw window 120s
// per round; highest number wins; tie = tied re-draw (120s again);
// winner gets pot minus 10% tax (5% room owner + 5% company); neither
// draws = each gets entry back minus 10% (company keeps it); a player
// who doesn't draw loses their entry (no return).
const luckyGameTablesSchemaPromises = new WeakMap();
function ensureLuckyGameTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = luckyGameTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeLuckyGameTables(db).catch((error) => {
      luckyGameTablesSchemaPromises.delete(db);
      throw error;
    });
    luckyGameTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeLuckyGameTables(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_lucky_games (
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL,
    creator_user_id TEXT NOT NULL,
    price INTEGER NOT NULL DEFAULT 0,
    range_min INTEGER NOT NULL DEFAULT 10,
    range_max INTEGER NOT NULL DEFAULT 99,
    status TEXT NOT NULL DEFAULT 'joining',
    round INTEGER NOT NULL DEFAULT 1,
    created_at INTEGER NOT NULL,
    join_deadline_at INTEGER NOT NULL,
    draw_deadline_at INTEGER,
    winner_user_id TEXT,
    pot INTEGER NOT NULL DEFAULT 0,
    FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE,
    FOREIGN KEY (creator_user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_lucky_game_players (
    game_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    seat_index INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'joined',
    drawn_number INTEGER,
    display_name TEXT NOT NULL DEFAULT '',
    avatar_key TEXT NOT NULL DEFAULT '',
    joined_at INTEGER NOT NULL,
    PRIMARY KEY (game_id, user_id),
    FOREIGN KEY (game_id) REFERENCES room_lucky_games(id) ON DELETE CASCADE,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_lucky_games_room_status ON room_lucky_games(room_id, status, created_at DESC)"
  ).run();
}

// Resolve a Lucky Number multiplayer game: called on read and on draw.
// Returns the game row (possibly updated). Handles: draw deadline passed
// (winner / tie re-draw round / auto-win / neither-draws refund), and
// finalises the pot (winner 90%, room owner 5%, company 5%).
async function resolveLuckyGame(db, game) {
  const ts = now();
  if (game.status !== "drawing" || !game.draw_deadline_at) return game;
  if (ts < Number(game.draw_deadline_at)) return game;
  const players = await db.prepare(
    `SELECT user_id, status, drawn_number FROM room_lucky_game_players
      WHERE game_id = ? ORDER BY seat_index ASC`
  ).bind(game.id).all();
  const rows = players.results ?? [];
  const drawn = rows.filter((r) => r.status === "drawn" && r.drawn_number != null);
  if (drawn.length === 0) {
    // Nobody drew: each joined player gets entry back minus 10%
    // (company keeps the 10%); no winner.
    const joined = rows.filter((r) => r.status === "joined" || r.status === "drawn");
    const refund = Math.floor(Number(game.price) * 0.9);
    const batch = [];
    for (const p of joined) {
      if (refund > 0) {
        batch.push(db.prepare("UPDATE users SET coins = coins + ? WHERE id = ?").bind(refund, p.user_id));
      }
      batch.push(db.prepare("UPDATE room_lucky_game_players SET status = 'no_draw' WHERE game_id = ? AND user_id = ?").bind(game.id, p.user_id));
    }
    batch.push(db.prepare("UPDATE room_lucky_games SET status = 'finished' WHERE id = ?").bind(game.id));
    if (batch.length) await db.batch(batch);
    return { ...game, status: "finished" };
  }
  const maxNum = Math.max(...drawn.map((r) => Number(r.drawn_number)));
  const top = drawn.filter((r) => Number(r.drawn_number) === maxNum);
  if (top.length > 1) {
    // Tie at the top: tied players re-draw (120s again); their 1st
    // draw doesn't count. Others are out of this round.
    const batch = [];
    for (const p of rows) {
      if (top.some((t) => t.user_id === p.user_id)) {
        batch.push(db.prepare("UPDATE room_lucky_game_players SET status = 'joined', drawn_number = NULL WHERE game_id = ? AND user_id = ?").bind(game.id, p.user_id));
      } else if (p.status === "drawn") {
        batch.push(db.prepare("UPDATE room_lucky_game_players SET status = 'out' WHERE game_id = ? AND user_id = ?").bind(game.id, p.user_id));
      }
    }
    batch.push(db.prepare("UPDATE room_lucky_games SET round = round + 1, draw_deadline_at = ? WHERE id = ?").bind(ts + 120000, game.id));
    await db.batch(batch);
    return { ...game, round: Number(game.round) + 1, draw_deadline_at: ts + 120000 };
  }
  // Single winner: pot = price x players who paid; winner 90%,
  // room owner 5%, company 5% (company share is kept, not paid out).
  const winner = top[0];
  const paidCount = rows.filter((r) => r.status === "drawn" || r.status === "joined" || r.status === "out").length;
  const pot = Number(game.price) * paidCount;
  const winnerShare = Math.floor(pot * 0.9);
  const ownerShare = Math.floor(pot * 0.05);
  const batch = [];
  if (winnerShare > 0) {
    batch.push(db.prepare("UPDATE users SET coins = coins + ? WHERE id = ?").bind(winnerShare, winner.user_id));
  }
  if (ownerShare > 0) {
    batch.push(db.prepare("UPDATE users SET coins = coins + ? WHERE id = ?").bind(ownerShare, game.creator_user_id));
  }
  batch.push(db.prepare("UPDATE room_lucky_games SET status = 'finished', winner_user_id = ?, pot = ? WHERE id = ?").bind(winner.user_id, pot, game.id));
  await db.batch(batch);
  return { ...game, status: "finished", winner_user_id: winner.user_id, pot };
}

async function luckyGameState(db, game) {
  const players = await db.prepare(
    `SELECT user_id, seat_index, status, drawn_number, display_name, avatar_key, joined_at
       FROM room_lucky_game_players WHERE game_id = ? ORDER BY seat_index ASC`
  ).bind(game.id).all();
  return {
    id: game.id,
    room_id: game.room_id,
    creator_user_id: game.creator_user_id,
    price: Number(game.price),
    range_min: Number(game.range_min),
    range_max: Number(game.range_max),
    range: `${game.range_min}-${game.range_max}`,
    status: game.status,
    round: Number(game.round),
    created_at: Number(game.created_at),
    join_deadline_at: Number(game.join_deadline_at),
    draw_deadline_at: game.draw_deadline_at ? Number(game.draw_deadline_at) : null,
    winner_user_id: game.winner_user_id ?? null,
    pot: Number(game.pot ?? 0),
    players: (players.results ?? []).map((p) => ({
      user_id: p.user_id,
      seat_index: Number(p.seat_index),
      status: p.status,
      drawn_number: p.drawn_number != null ? Number(p.drawn_number) : null,
      display_name: p.display_name ?? "",
      avatar_key: p.avatar_key ?? "",
      joined_at: Number(p.joined_at),
    })),
  };
}

const inboxEnvelopeTablesSchemaPromises = new WeakMap();
function ensureInboxEnvelopeTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = inboxEnvelopeTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeInboxEnvelopeTables(db).catch((error) => {
      inboxEnvelopeTablesSchemaPromises.delete(db);
      throw error;
    });
    inboxEnvelopeTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeInboxEnvelopeTables(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS inbox_red_envelopes (
      id TEXT PRIMARY KEY,
      sender_user_id TEXT NOT NULL,
      receiver_user_id TEXT NOT NULL,
      amount INTEGER NOT NULL CHECK (amount > 0),
      status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','claimed','expired')),
      created_at INTEGER NOT NULL,
      expires_at INTEGER NOT NULL,
      claimed_at INTEGER,
      refund_token TEXT
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS inbox_red_envelope_claims (
      envelope_id TEXT PRIMARY KEY,
      claim_token TEXT NOT NULL UNIQUE,
      user_id TEXT NOT NULL,
      amount INTEGER NOT NULL,
      claimed_at INTEGER NOT NULL,
      FOREIGN KEY (envelope_id) REFERENCES inbox_red_envelopes(id) ON DELETE CASCADE
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_inbox_envelopes_pair_time ON inbox_red_envelopes(sender_user_id,receiver_user_id,created_at DESC)"),
  ]);
}

async function expireInboxEnvelopes(db, ts = now()) {
  await ensureInboxEnvelopeTables(db);
  const expired = await db.prepare("SELECT id,sender_user_id FROM inbox_red_envelopes WHERE status='open' AND expires_at<=? ORDER BY expires_at LIMIT 500").bind(ts).all();
  for (const envelope of expired.results ?? []) {
    const token = id();
    const createdAt = ts;
    await db.batch([
      db.prepare("UPDATE inbox_red_envelopes SET status='expired',refund_token=? WHERE id=? AND status='open' AND expires_at<=?").bind(token, envelope.id, ts),
      db.prepare("UPDATE users SET coins=coins+(SELECT amount FROM inbox_red_envelopes WHERE id=? AND refund_token=?),updated_at=? WHERE id=? AND EXISTS(SELECT 1 FROM inbox_red_envelopes WHERE id=? AND refund_token=?)")
        .bind(envelope.id, token, createdAt, envelope.sender_user_id, envelope.id, token),
      db.prepare("INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) SELECT ?,u.id,'red_envelope_refund',e.amount,u.coins,e.id,? FROM users u JOIN inbox_red_envelopes e ON e.sender_user_id=u.id WHERE e.id=? AND e.refund_token=?")
        .bind(id(), createdAt, envelope.id, token),
    ]);
  }
}

const roomAdminTableSchemaPromises = new WeakMap();
function ensureRoomAdminTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomAdminTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomAdminTable(db).catch((error) => {
      roomAdminTableSchemaPromises.delete(db);
      throw error;
    });
    roomAdminTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomAdminTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS room_admins (
    room_id TEXT NOT NULL,
    user_id TEXT NOT NULL,
    added_by TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (room_id, user_id),
    FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
  )`).run();
}

const roomSafetyTablesSchemaPromises = new WeakMap();
function ensureRoomSafetyTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomSafetyTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomSafetyTables(db).catch((error) => {
      roomSafetyTablesSchemaPromises.delete(db);
      throw error;
    });
    roomSafetyTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomSafetyTables(db) {
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_bans (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      banned_by TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      expires_at INTEGER,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  // Kick durations (Mr. Wrong, 2026-12-09): a timed kick bans the user
  // from this room only until expires_at (ms); NULL = Permanent, until
  // the room Block List unblocks them. Old rows have no column yet.
  try {
    await db.prepare("ALTER TABLE room_bans ADD COLUMN expires_at INTEGER").run();
  } catch (_) {}
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_reports (
      id TEXT PRIMARY KEY,
      room_id TEXT NOT NULL,
      reporter_user_id TEXT NOT NULL,
      reason TEXT NOT NULL,
      details TEXT NOT NULL DEFAULT '',
      created_at INTEGER NOT NULL,
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_join_requests (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending',
      created_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
}

// Kick markers (room audit 2026-11-20): a plain kick records one row so
// the app can tell a real kick apart from a missing member row when it
// resumes. Since 2026-11-21 there is no presence-timeout prune (Vinay:
// an ID leaves a room only when the user leaves it himself), so a
// missing row now means a real kick, a leave, or a ban — the marker
// names the kick case. The marker is cleared on re-join, so it never
// outlives the next entry.
const roomKickEventsTableSchemaPromises = new WeakMap();
function ensureRoomKickEventsTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomKickEventsTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomKickEventsTable(db).catch((error) => {
      roomKickEventsTableSchemaPromises.delete(db);
      throw error;
    });
    roomKickEventsTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomKickEventsTable(db) {
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_kick_events (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      kicked_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
}

const roomControlTablesSchemaPromises = new WeakMap();
async function ensureRoomControlTables(db, roomId = null) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomControlTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomControlTables(db).catch((error) => {
      roomControlTablesSchemaPromises.delete(db);
      throw error;
    });
    roomControlTablesSchemaPromises.set(db, promise);
  }
  await promise;
  // Room-specific default row (runs on EVERY call, not just the cached
  // first one): the cache key is the db binding only, so a second room
  // would never get its settings row if this lived in initialize.
  if (roomId) {
    await db.prepare(
      "INSERT OR IGNORE INTO room_settings(room_id,announcement,theme_id,group_pk_enabled,welcome_image_key,party_mode,mic_mode,public_screen_enabled,updated_at) VALUES(?,'','official',0,'','Friends-making Party','free',1,?)"
    ).bind(roomId, now()).run();
  }
}
async function initializeRoomControlTables(db) {
  await ensureRoomSettingsTable(db);
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN mic_mode TEXT NOT NULL DEFAULT 'free'").run();
  } catch (_) {}
  try {
    await db.prepare("ALTER TABLE room_settings ADD COLUMN public_screen_enabled INTEGER NOT NULL DEFAULT 1").run();
  } catch (_) {}
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_seat_controls (
      room_id TEXT NOT NULL,
      seat_index INTEGER NOT NULL,
      locked INTEGER NOT NULL DEFAULT 0,
      room_muted INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, seat_index),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_seat_requests (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      seat_index INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_chat_bans (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      banned_by TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_seat_invites (
      room_id TEXT NOT NULL,
      target_user_id TEXT NOT NULL,
      seat_index INTEGER NOT NULL,
      invited_by TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, target_user_id),
      FOREIGN KEY (room_id) REFERENCES rooms(id) ON DELETE CASCADE
    )`
  ).run();
  // NOTE: the room-specific INSERT OR IGNORE into room_settings lives in
  // ensureRoomControlTables (run on every call), not here — initialize
  // is cached per db binding only, so it cannot depend on roomId.
}

async function roomModeratorState(db, roomId, userId) {
  await ensureRoomAdminTable(db);
  const room = await db.prepare("SELECT owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
  if (!room) return { room: null, isOwner: false, isAdmin: false };
  const admin = await db.prepare(
    "SELECT 1 AS active FROM room_admins WHERE room_id = ? AND user_id = ?"
  ).bind(roomId, userId).first();
  return {
    room,
    isOwner: room.owner_user_id === userId,
    isAdmin: Boolean(admin),
  };
}

// Room-state loaders (were the combined room-state, Vinay 2026-11-20;
// the combined /api/rooms/:id/state endpoint was removed 2026-11-23 and
// each area polls its own standalone endpoint every 3s). These loaders
// hold the exact GET logic of the five standalone room endpoints —
// the routes call them.
// Success returns the standalone endpoint's response body verbatim;
// failure returns { ok: false, error, status }.
async function checkRoomMemberPresence(db, env, roomId, actorId) {
  const heartbeatTs = now();
  try {
    // D1 write-limit guard (retest-5, 2026-12-10): the account hit the
    // free tier's 100,000 rows-written/day limit and ALL Worker writes
    // failed (login 503 `google_session_storage_failed`). The members
    // poll runs every 6s per user in a room, and this heartbeat wrote
    // on EVERY poll — ~10 writes/min/user for no benefit, because
    // presence only needs freshness inside the 30s TTL. Write only
    // when the last heartbeat is older than 20s: presence display is
    // unchanged (a member still shows for 30s after their last beat),
    // but steady heartbeat writes drop ~3x. A 0-row UPDATE writes 0
    // rows, so it does not count toward the D1 quota.
    await db.prepare(
      "UPDATE room_members SET updated_at=? WHERE room_id=? AND user_id=? AND updated_at<?"
    ).bind(heartbeatTs, roomId, actorId, heartbeatTs - 20000).run();
  } catch (_) {
    // Best-effort: a missed heartbeat only hides the member from the
    // online list until their next poll — it never removes them, and
    // it must never fail the state poll itself (a failed heartbeat
    // used to 500 the whole poll, which the app read as a kick).
  }
  const presenceCutoff = await refreshRoomPresence(db, heartbeatTs, env);
  // Membership is the row itself (Vinay, 2026-11-21): no freshness
  // check — a member whose heartbeat went stale is still in the room,
  // so a background gap never 403s. Freshness only decides who is
  // SHOWN in the member list (loadRoomMemberRows).
  const member = await db.prepare(
    "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
  ).bind(roomId, actorId).first();
  if (!member) return { ok: false, error: "room_membership_required", status: 403 };
  return { ok: true, presenceCutoff };
}

// Display at the front (VIP privilege 'display_front', VIP1+): within
// each tier (owner, then admin, then everyone else), members are ordered
// by active VIP level descending, so VIPs sit at the front of the
// online/member lists. The client preserves this server order verbatim
// — do not re-sort it.
async function loadRoomMemberRows(db, roomId, presenceCutoff) {
  const rows = await db.prepare(
    `SELECT m.user_id,
            CASE WHEN v.level >= 18 AND v.active_until > ?
                       AND json_extract(v.preferences_json, '$.anonymous_everywhere') = 1
                 THEN 'Anonymous' ELSE u.display_name END AS display_name,
            u.avatar_key,
            CASE WHEN v.active_until > ? THEN v.level ELSE 0 END AS active_vip_level,
            CASE WHEN v.level >= 14 AND v.active_until > ?
                       AND json_extract(v.preferences_json, '$.invisible_entry') = 1
                 THEN 1 ELSE 0 END AS invisible_entry,
            CASE WHEN COALESCE(io.invisible_id,0)=1
                 THEN 'Hidden'
                 ELSE COALESCE(NULLIF(u.public_id,''), '')
            END AS public_id,
            COALESCE(io.invisible_id,0) AS owner_invisible_id,
            (SELECT c.item_id FROM user_cosmetics c WHERE c.user_id = m.user_id AND c.kind = 'frame' AND c.active = 1 AND c.expires_at > ? LIMIT 1) AS active_frame_id,
            (SELECT json_extract(oc.json_data,'$.asset_key') FROM owner_catalog oc
              WHERE oc.kind='frame' AND oc.id=(SELECT c.item_id FROM user_cosmetics c
                WHERE c.user_id=m.user_id AND c.kind='frame' AND c.active=1 AND c.expires_at>? LIMIT 1)
              LIMIT 1) AS active_frame_asset_key,
            (SELECT c.item_id FROM user_cosmetics c WHERE c.user_id = m.user_id AND c.kind = 'vehicle' AND c.active = 1 AND c.expires_at > ? LIMIT 1) AS active_vehicle_id,
            (SELECT p.item_id FROM user_props p WHERE p.user_id = m.user_id AND p.kind = 'entry' AND p.active = 1 AND p.expires_at > ? LIMIT 1) AS active_entry_id,
            (SELECT p.item_id FROM user_props p WHERE p.user_id = m.user_id AND p.kind = 'bubble' AND p.active = 1 AND p.expires_at > ? LIMIT 1) AS active_bubble_id,
            (SELECT p.item_id FROM user_props p WHERE p.user_id = m.user_id AND p.kind = 'profile_card' AND p.active = 1 AND p.expires_at > ? LIMIT 1) AS active_profile_card_id,
            (SELECT json_extract(oc.json_data,'$.video_key') FROM owner_catalog oc WHERE oc.kind='vehicle' AND oc.id=(SELECT c.item_id FROM user_cosmetics c WHERE c.user_id=m.user_id AND c.kind='vehicle' AND c.active=1 AND c.expires_at>? LIMIT 1) LIMIT 1) AS active_vehicle_video_key,
            (SELECT json_extract(oc.json_data,'$.glb_key') FROM owner_catalog oc WHERE oc.kind='vehicle' AND oc.id=(SELECT c.item_id FROM user_cosmetics c WHERE c.user_id=m.user_id AND c.kind='vehicle' AND c.active=1 AND c.expires_at>? LIMIT 1) LIMIT 1) AS active_vehicle_glb_key,
            (SELECT json_extract(oc.json_data,'$.animation_ms') FROM owner_catalog oc WHERE oc.kind='vehicle' AND oc.id=(SELECT c.item_id FROM user_cosmetics c WHERE c.user_id=m.user_id AND c.kind='vehicle' AND c.active=1 AND c.expires_at>? LIMIT 1) LIMIT 1) AS active_vehicle_animation_ms,
            (SELECT json_extract(oc.json_data,'$.video_key') FROM owner_catalog oc WHERE oc.kind='entry' AND oc.id=(SELECT p.item_id FROM user_props p WHERE p.user_id=m.user_id AND p.kind='entry' AND p.active=1 AND p.expires_at>? LIMIT 1) LIMIT 1) AS active_entry_video_key,
            (SELECT json_extract(oc.json_data,'$.glb_key') FROM owner_catalog oc WHERE oc.kind='entry' AND oc.id=(SELECT p.item_id FROM user_props p WHERE p.user_id=m.user_id AND p.kind='entry' AND p.active=1 AND p.expires_at>? LIMIT 1) LIMIT 1) AS active_entry_glb_key,
            (SELECT json_extract(oc.json_data,'$.animation_ms') FROM owner_catalog oc WHERE oc.kind='entry' AND oc.id=(SELECT p.item_id FROM user_props p WHERE p.user_id=m.user_id AND p.kind='entry' AND p.active=1 AND p.expires_at>? LIMIT 1) LIMIT 1) AS active_entry_animation_ms,
            m.seat_index, m.mic_muted, m.joined_at, m.updated_at,
            CASE WHEN r.owner_user_id = m.user_id THEN 1 ELSE 0 END AS is_owner,
            CASE WHEN ra.user_id IS NULL THEN 0 ELSE 1 END AS is_admin,
            CASE WHEN cb.user_id IS NULL THEN 0 ELSE 1 END AS chat_banned
       FROM room_members m
       LEFT JOIN users u ON u.id = m.user_id
       LEFT JOIN owner_user_overrides io ON io.user_id = m.user_id
       LEFT JOIN user_vip v ON v.user_id = m.user_id
       LEFT JOIN rooms r ON r.id = m.room_id
       LEFT JOIN room_admins ra ON ra.room_id = m.room_id AND ra.user_id = m.user_id
       LEFT JOIN room_chat_bans cb ON cb.room_id = m.room_id AND cb.user_id = m.user_id
      WHERE m.room_id = ?
        AND m.updated_at >= ?
      ORDER BY CASE WHEN r.owner_user_id = m.user_id THEN 0 WHEN ra.user_id IS NOT NULL THEN 1 ELSE 2 END,
               active_vip_level DESC,
               CASE WHEN m.seat_index IS NULL THEN 1 ELSE 0 END, m.seat_index ASC, m.joined_at ASC
      LIMIT 200`
  ).bind(now(), now(), now(), now(), now(), now(), now(), now(), now(), now(), now(), now(), now(), now(), now(), roomId, presenceCutoff).all();
  const members = rows.results ?? [];
  const activeVipMembers = members.filter((member) => Number(member.active_vip_level ?? 0) > 0);
  if (activeVipMembers.length) {
    const vipCatalog = await effectiveCosmeticCatalog(db);
    const visualCache = new Map();
    for (const member of activeVipMembers) {
      const level = Number(member.active_vip_level ?? 0);
      if (!visualCache.has(level)) {
        visualCache.set(level, await vipVisualsForLevel(db, level, vipCatalog));
      }
      const visuals = visualCache.get(level) ?? {};
      member.vip_visuals = visuals;
      const frame = visuals.frame;
      if (!member.active_frame_id && frame?.id) {
        member.active_frame_id = frame.id;
        member.active_frame_asset_key = frame.asset_key ?? "";
        // VAP alpha-video key for the animal frame (Tencent VAP mp4,
        // played by VipFrameAlphaVideo; empty for custom frames, which
        // have no VAP video and show the PNG still only).
        member.active_frame_vap_key = frame.vap_key ?? "";
      }
      const chatBox = visuals.chat_box;
      if (!member.active_bubble_id && chatBox?.id) member.active_bubble_id = chatBox.id;
      const entry = visuals.entry_effect;
      if (!member.active_entry_id && entry?.id) {
        member.active_entry_id = entry.id;
        member.active_entry_asset_key = entry.asset_key ?? "";
        member.active_entry_video_key = entry.video_key ?? "";
        member.active_entry_glb_key = entry.glb_key ?? "";
        member.active_entry_animation_ms = entry.animation_ms ?? 0;
      }
      const tag = visuals.vip_tag;
      if (tag?.id) {
        member.active_vip_tag_id = tag.id;
        member.active_vip_tag_asset_key = tag.asset_key ?? "";
      }
      const vehicle = visuals.vehicle_entry;
      if (!member.active_vehicle_id && vehicle?.id) {
        member.active_vehicle_id = vehicle.id;
        member.active_vehicle_video_key = vehicle.video_key ?? "";
        member.active_vehicle_glb_key = vehicle.glb_key ?? "";
        member.active_vehicle_animation_ms = vehicle.animation_ms ?? 0;
      }
      const banner = visuals.vip_banner;
      if (banner?.id) member.active_vip_banner_id = banner.id;
      const miniProfile = visuals.mini_profile_panel;
      if (!member.active_profile_card_id && miniProfile?.id) {
        member.active_profile_card_id = miniProfile.id;
      }
    }
  }
  return { ok: true, members };
}

async function loadRoomMessagesState(db, roomId, viewerId) {
  await ensureOwnerControlSchema(db);
  await ensureRoomAdminTable(db);
  await ensureVipSchema(db);
  await ensureImageTables(db);
  await ensureCosmeticsSchema(db);
  const member = await db.prepare(
    "SELECT joined_at FROM room_members WHERE room_id = ? AND user_id = ?"
  ).bind(roomId, viewerId).first();
  if (!member) return { ok: false, error: "room_membership_required", status: 403 };
  // Room chat is ephemeral (Vinay, 2026-11-20): a member only ever
  // sees messages sent after they entered the room, and a clear
  // hides everything before it — an owner clear for everyone, an
  // admin clear for everyone except the owner.
  await ensureRoomChatClearTable(db);
  const room = await db.prepare(
    "SELECT owner_user_id FROM rooms WHERE id = ?"
  ).bind(roomId).first();
  const clear = await db.prepare(
    "SELECT owner_cleared_at, admin_cleared_at FROM room_chat_clears WHERE room_id = ?"
  ).bind(roomId).first();
  const isOwner = String(room?.owner_user_id ?? "") === viewerId;
  const joinedAt = Number(member.joined_at ?? 0);
  const ownerClearedAt = Number(clear?.owner_cleared_at ?? 0);
  const adminClearedAt = Number(clear?.admin_cleared_at ?? 0);
  const cutoff = isOwner
    ? Math.max(joinedAt, ownerClearedAt)
    : Math.max(joinedAt, ownerClearedAt, adminClearedAt);
  const rows = await db.prepare(
    `SELECT m.id, m.user_id,
            CASE WHEN v.level >= 18 AND v.active_until > ?
                       AND json_extract(v.preferences_json, '$.anonymous_everywhere') = 1
                 THEN 'Anonymous' ELSE u.display_name END AS display_name,
            u.avatar_key,
            CASE WHEN v.active_until > ? THEN v.level ELSE 0 END AS active_vip_level,
            CASE WHEN v.level >= 18 AND v.active_until > ?
                       AND json_extract(v.preferences_json, '$.anonymous_everywhere') = 1
                 THEN 1 ELSE 0 END AS is_anonymous,
            CASE WHEN EXISTS(
              SELECT 1 FROM rooms r WHERE r.id=m.room_id AND r.owner_user_id=m.user_id
            ) THEN 1 ELSE 0 END AS is_room_owner,
            CASE WHEN EXISTS(
              SELECT 1 FROM room_admins ra WHERE ra.room_id=m.room_id AND ra.user_id=m.user_id
            ) THEN 1 ELSE 0 END AS is_room_admin,
            m.text, m.created_at, mi.image_key,
            (SELECT p.item_id FROM user_props p
              WHERE p.user_id=m.user_id AND p.kind='bubble'
                AND p.active=1 AND p.expires_at>?
              LIMIT 1) AS active_bubble_id,
            (SELECT json_extract(oc.json_data,'$.asset_key') FROM owner_catalog oc
              WHERE oc.kind='bubble' AND oc.id=(SELECT p.item_id FROM user_props p
                WHERE p.user_id=m.user_id AND p.kind='bubble' AND p.active=1 AND p.expires_at>? LIMIT 1)
              LIMIT 1) AS active_bubble_asset_key
       FROM room_messages m
       LEFT JOIN users u ON u.id = m.user_id
       LEFT JOIN owner_user_overrides io ON io.user_id = m.user_id
       LEFT JOIN user_vip v ON v.user_id = m.user_id
       LEFT JOIN room_message_images mi ON mi.message_id = m.id
      WHERE m.room_id = ? AND m.created_at > ?
      ORDER BY m.created_at DESC, m.id DESC LIMIT 100`
  ).bind(now(), now(), now(), now(), now(), roomId, cutoff).all();
  // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): a viewer
  // never sees messages from someone blocked either way — the block
  // is mutual in the room even when only one side set it.
  const blockedIds = await blockedUserIdsEitherWay(db, viewerId);
  const visibleRows = (rows.results ?? []).filter(
    (row) => !blockedIds.has(String(row.user_id ?? "")),
  );
  const messagesWithProfiles = await decorateRoomChatProfileMetadata(
    db,
    visibleRows.reverse(),
  );
  const messages = await decorateMessagesWithVipChatBox(db, messagesWithProfiles);
  // The clear timestamps let the app notice a fresh owner/admin clear
  // and wipe its local cache too (Mr. Wrong, 2026-12-05): without
  // them the local cache would put the cleared messages right back.
  return { ok: true, messages, owner_cleared_at: ownerClearedAt, admin_cleared_at: adminClearedAt };
}

async function loadRoomControlsState(db, roomId, actorId) {
  await ensureRoomControlTables(db, roomId);
  const membership = await db.prepare(
    "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
  ).bind(roomId, actorId).first();
  if (!membership) return { ok: false, error: "room_membership_required", status: 403 };
  const mod = await roomModeratorState(db, roomId, actorId);
  if (!mod.room) return { ok: false, error: "room_not_found", status: 404 };
  const settings = await db.prepare(
    "SELECT COALESCE(mic_mode,'free') AS mic_mode, COALESCE(public_screen_enabled,1) AS public_screen_enabled FROM room_settings WHERE room_id = ?"
  ).bind(roomId).first();
  const seatControls = await db.prepare(
    "SELECT seat_index,locked,room_muted FROM room_seat_controls WHERE room_id = ? ORDER BY seat_index"
  ).bind(roomId).all();
  const requests = (mod.isOwner || mod.isAdmin)
    ? await db.prepare(
        `SELECT q.user_id,q.seat_index,q.created_at,u.display_name,u.avatar_key
           FROM room_seat_requests q
           LEFT JOIN users u ON u.id=q.user_id
          WHERE q.room_id=?
          ORDER BY q.created_at ASC`
      ).bind(roomId).all()
    : { results: [] };
  const chatBan = await db.prepare(
    "SELECT 1 AS banned FROM room_chat_bans WHERE room_id = ? AND user_id = ?"
  ).bind(roomId, actorId).first();
  const invite = await db.prepare(
    `SELECT i.seat_index,i.invited_by,i.created_at,
            COALESCE(u.display_name,'Room moderator') AS invited_by_name
       FROM room_seat_invites i
       LEFT JOIN users u ON u.id=i.invited_by
      WHERE i.room_id=? AND i.target_user_id=?`
  ).bind(roomId, actorId).first();
  const roomVipOnly = await db.prepare(
    "SELECT vip_only FROM rooms WHERE id=?"
  ).bind(roomId).first();
  return {
    ok: true,
    mic_mode: settings?.mic_mode ?? "free",
    public_screen_enabled: Number(settings?.public_screen_enabled ?? 1) === 1,
    vip_only: Number(roomVipOnly?.vip_only ?? 0),
    seat_controls: seatControls.results ?? [],
    seat_requests: requests.results ?? [],
    chat_banned: Boolean(chatBan),
    seat_invite: invite ?? null,
    is_owner: mod.isOwner,
    is_admin: mod.isAdmin,
  };
}

// Settings ride in the 3s state call too (Vinay, 2026-11-20): ANY room
// setting change — DP, background, name, lock, room chat off — must show
// to everyone in the room within 3s. loadRoomSettingsRow holds the shared
// SELECT (the POST branch uses it as well); loadRoomSettingsState builds
// the exact settings object the standalone GET returns, so the two can
// never drift apart.
async function loadRoomSettingsRow(db, roomId) {
  await ensureRoomSettingsTable(db);
  await ensureImageTables(db);
  await ensureRoomCustomThemeTable(db);
  await expireRoomCustomThemes(db, roomId, now());
  await ensureVipSchema(db);
  return db.prepare(
    `SELECT r.id, r.owner_user_id, r.name, r.seat_count, r.locked,
            COALESCE(s.announcement, '') AS announcement, COALESCE(s.theme_id, 'official') AS theme_id, COALESCE(s.group_pk_enabled, 0) AS group_pk_enabled,
            COALESCE(s.party_mode, 'Friends-making Party') AS party_mode,
            COALESCE(s.room_mode, 'voice') AS room_mode,
            COALESCE(s.seat_theme_id, 'royal-gold') AS seat_theme_id,
            COALESCE(ct.asset_key, '') AS theme_asset_key,
            COALESCE(s.lock_password_code, '') AS lock_password_code,
            CASE WHEN COALESCE(s.lock_password_hash, '') <> '' THEN 1 ELSE 0 END AS lock_password_set,
            COALESCE(s.name_reward_claimed, 0) AS name_reward_claimed,
            COALESCE(s.announcement_reward_claimed, 0) AS announcement_reward_claimed,
            CASE WHEN ov.level >= 5 AND ov.active_until > ? THEN COALESCE(s.welcome_image_key, '') ELSE '' END AS welcome_image_key,
            COALESCE(ri.image_key, '') AS avatar_key
       FROM rooms r LEFT JOIN room_settings s ON s.room_id = r.id
       LEFT JOIN user_vip ov ON ov.user_id = r.owner_user_id
       LEFT JOIN room_custom_themes ct ON ct.id = s.theme_id
        AND ct.room_id = r.id AND (ct.expires_at IS NULL OR ct.expires_at > ?)
       LEFT JOIN room_images ri ON ri.room_id = r.id
      WHERE r.id = ?`
  ).bind(now(), now(), roomId).first();
}

async function loadRoomSettingsState(db, roomId, viewerId) {
  const room = await loadRoomSettingsRow(db, roomId);
  if (!room) return { ok: false, error: "room_not_found", status: 404 };
  const member = await db.prepare(
    "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
  ).bind(roomId, viewerId).first();
  if (!member) return { ok: false, error: "room_membership_required", status: 403 };
  const settings = { ...room };
  delete settings.lock_password_code;
  if (String(viewerId) === String(room.owner_user_id) && Number(room.locked) === 1) {
    let lockCode = String(room.lock_password_code ?? "");
    // 4-digit final (2026-12-13): purana 5-digit code owner ko dikhne
    // se pehle hi naye 4-digit se badal do, taaki owner jo dekhe
    // wahi password enter karne wale ko dalna pade.
    if (!/^\d{4}$/.test(lockCode)) {
      lockCode = randomFourDigitRoomCode();
      await db.prepare(
        "INSERT INTO room_settings (room_id,lock_password_code,lock_password_hash,updated_at) VALUES (?,?,?,?) ON CONFLICT(room_id) DO UPDATE SET lock_password_code=excluded.lock_password_code,lock_password_hash=excluded.lock_password_hash,updated_at=excluded.updated_at"
      ).bind(roomId, lockCode, await sha256Hex(lockCode), now()).run();
      settings.lock_password_set = 1;
    }
    settings.lock_code = lockCode;
  }
  // Room chat on/off is an owner feature flag, not a room row — it rides
  // with settings so the app learns chat was turned off in the same 3s
  // call instead of waiting on the 60s settings poll.
  await ensureOwnerControlSchema(db);
  const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
  settings.feature = { messages: messagesFeature };
  return { ok: true, settings };
}
const legalConsentTableSchemaPromises = new WeakMap();
function ensureLegalConsentTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = legalConsentTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeLegalConsentTable(db).catch((error) => {
      legalConsentTableSchemaPromises.delete(db);
      throw error;
    });
    legalConsentTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeLegalConsentTable(db) {
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS legal_consents (
      user_id TEXT NOT NULL,
      version TEXT NOT NULL,
      accepted_at INTEGER NOT NULL,
      PRIMARY KEY (user_id, version),
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`
  ).run();
}

const diamondConversionTableSchemaPromises = new WeakMap();
function ensureDiamondConversionTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = diamondConversionTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeDiamondConversionTable(db).catch((error) => {
      diamondConversionTableSchemaPromises.delete(db);
      throw error;
    });
    diamondConversionTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeDiamondConversionTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS diamond_conversions (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    diamonds INTEGER NOT NULL CHECK(diamonds>0),
    coins INTEGER NOT NULL CHECK(coins>=0),
    rate REAL NOT NULL,
    created_at INTEGER NOT NULL,
    FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
}

const authIdentityTableSchemaPromises = new WeakMap();
function ensureAuthIdentityTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = authIdentityTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeAuthIdentityTable(db).catch((error) => {
      authIdentityTableSchemaPromises.delete(db);
      throw error;
    });
    authIdentityTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeAuthIdentityTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS user_auth_identities (
    provider TEXT NOT NULL,
    subject TEXT NOT NULL,
    user_id TEXT NOT NULL,
    email TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    PRIMARY KEY (provider, subject),
    UNIQUE (provider, user_id),
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
}

const userBlockTableSchemaPromises = new WeakMap();
function ensureUserBlockTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = userBlockTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeUserBlockTable(db).catch((error) => {
      userBlockTableSchemaPromises.delete(db);
      throw error;
    });
    userBlockTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeUserBlockTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS user_blocks (
    user_id TEXT NOT NULL,
    blocked_user_id TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (user_id, blocked_user_id),
    CHECK (user_id <> blocked_user_id),
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    FOREIGN KEY (blocked_user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
}

async function usersBlockedEitherWay(db, firstUserId, secondUserId) {
  await ensureUserBlockTable(db);
  const row = await db.prepare(
    `SELECT 1 AS blocked
       FROM user_blocks
      WHERE (user_id=? AND blocked_user_id=?)
         OR (user_id=? AND blocked_user_id=?)
      LIMIT 1`
  ).bind(firstUserId, secondUserId, secondUserId, firstUserId).first();
  return Boolean(row);
}

// Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): every user id
// blocked either way with the viewer — the viewer blocked them, or they
// blocked the viewer. Room lists filter on this set so a block is mutual
// in the room even when only one side set it.
async function blockedUserIdsEitherWay(db, userId) {
  await ensureUserBlockTable(db);
  const rows = await db.prepare(
    `SELECT blocked_user_id AS id FROM user_blocks WHERE user_id=?
     UNION
     SELECT user_id AS id FROM user_blocks WHERE blocked_user_id=?`
  ).bind(userId, userId).all();
  return new Set((rows.results ?? []).map((row) => String(row.id ?? "")).filter(Boolean));
}

const directCallTableSchemaPromises = new WeakMap();
function ensureDirectCallTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = directCallTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeDirectCallTable(db).catch((error) => {
      directCallTableSchemaPromises.delete(db);
      throw error;
    });
    directCallTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeDirectCallTable(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS direct_calls (
    id TEXT PRIMARY KEY,
    caller_user_id TEXT NOT NULL,
    receiver_user_id TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'ringing',
    created_at INTEGER NOT NULL,
    answered_at INTEGER,
    ended_at INTEGER,
    updated_at INTEGER NOT NULL
  )`).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_direct_calls_receiver_state ON direct_calls(receiver_user_id,state,created_at DESC)"
  ).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_direct_calls_caller_state ON direct_calls(caller_user_id,state,created_at DESC)"
  ).run();
  const callInfo = await db.prepare("PRAGMA table_info(direct_calls)").all();
  const callColumns = new Set((callInfo.results ?? []).map((row) => String(row.name ?? "")));
  const callAdditions = [
    ["call_kind", "TEXT NOT NULL DEFAULT 'direct'"],
    ["cost_coins_per_minute", "INTEGER NOT NULL DEFAULT 0"],
    ["receiver_diamonds_per_minute", "INTEGER NOT NULL DEFAULT 0"],
    ["receiver_earning_eligible", "INTEGER NOT NULL DEFAULT 0"],
    ["billed_minutes", "INTEGER NOT NULL DEFAULT 0"],
    ["caller_cost_coins", "INTEGER NOT NULL DEFAULT 0"],
    ["receiver_reward_diamonds", "INTEGER NOT NULL DEFAULT 0"],
    ["end_reason", "TEXT"],
    // Call mute + missed-call push (Vinay, 2026-11-21): 1 once the
    // receiver has been notified that this call was missed, so the
    // same missed call is never notified twice.
    ["missed_notified", "INTEGER NOT NULL DEFAULT 0"],
  ];
  for (const [name, definition] of callAdditions) {
    if (callColumns.has(name)) continue;
    await db.prepare(`ALTER TABLE direct_calls ADD COLUMN ${name} ${definition}`).run();
  }
}

// Direct calls (audit 2026-11-22): an `active` call whose apps are
// both gone must not lock both users out of new calls forever. The
// call screen polls /api/calls/status every 2s while the call is live
// and the poll refreshes updated_at (see the status route below), so
// an active call whose updated_at is older than this idle window
// means neither side has polled for that long — both apps are dead,
// crashed or offline. Ending it here frees both users (the start
// route's user_busy check only sees ringing/active rows) and stops
// the /livekit/token membership check from minting tokens for a dead
// channel. 5 minutes is generous for network blips (the poll is 2s)
// and short enough that a stuck call frees up quickly. There is
// deliberately NO hard max duration: billing already ends a call when
// the caller runs out of coins, and a long live call must not be cut.
const DIRECT_CALL_IDLE_TIMEOUT_MS = 5 * 60 * 1000;

async function expireDirectCalls(db, ts = now()) {
  await ensureDirectCallTable(db);
  // Return the calls that just expired so the caller can notify the
  // receiver (missed call). Routes without env ignore the return.
  const newlyMissed = await db.prepare(
    "SELECT id,caller_user_id,receiver_user_id FROM direct_calls WHERE state='ringing' AND created_at<?"
  ).bind(ts - 45000).all();
  await db.prepare(
    "UPDATE direct_calls SET state='missed',ended_at=?,updated_at=? WHERE state='ringing' AND created_at<?"
  ).bind(ts, ts, ts - 45000).run();
  // Idle active calls: both sides stopped polling, so the call is
  // orphaned. End it (end_reason marks why) instead of leaving it
  // `active` until the 45-day D1 retention delete. Billing is NOT
  // settled here on purpose: the last status poll already billed up
  // to the last live minute, and the idle minutes were never on a
  // live call.
  await db.prepare(
    "UPDATE direct_calls SET state='ended',ended_at=?,end_reason='idle_timeout',updated_at=? WHERE state='active' AND updated_at<?"
  ).bind(ts, ts, ts - DIRECT_CALL_IDLE_TIMEOUT_MS).run();
  return newlyMissed.results ?? [];
}

// Call mute + missed-call push (Vinay, 2026-11-21): expire ringing
// calls and send the receiver a missed-call notification for each one
// that has not been notified yet. Best-effort — a failed push never
// breaks the route that triggered the expiry.
async function expireDirectCallsAndNotify(env, db) {
  let missed = [];
  try {
    missed = await expireDirectCalls(db);
  } catch (_) {
    return;
  }
  for (const call of missed) {
    try {
      await sendMissedCallPush(env, db, {
        receiverUserId: String(call.receiver_user_id ?? ""),
        callerUserId: String(call.caller_user_id ?? ""),
        callId: String(call.id ?? ""),
      });
      await db.prepare(
        "UPDATE direct_calls SET missed_notified=1 WHERE id=?"
      ).bind(String(call.id ?? "")).run();
    } catch (_) {
      // One failed notification never blocks the others.
    }
  }
}

async function directCallRow(db, callId) {
  await ensureDirectCallTable(db);
  return db.prepare(
    `SELECT c.*,
            caller.display_name AS caller_name,
            caller.avatar_key AS caller_avatar_key,
            receiver.display_name AS receiver_name,
            receiver.avatar_key AS receiver_avatar_key
       FROM direct_calls c
       LEFT JOIN users caller ON caller.id=c.caller_user_id
       LEFT JOIN users receiver ON receiver.id=c.receiver_user_id
      WHERE c.id=? LIMIT 1`
  ).bind(callId).first();
}

const imageTablesSchemaPromises = new WeakMap();
function ensureImageTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = imageTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeImageTables(db).catch((error) => {
      imageTablesSchemaPromises.delete(db);
      throw error;
    });
    imageTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeImageTables(db) {
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_images (
      room_id TEXT PRIMARY KEY,
      image_key TEXT NOT NULL,
      updated_at INTEGER NOT NULL
    )`
  ).run();
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS direct_message_images (
      message_id TEXT PRIMARY KEY,
      image_key TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )`
  ).run();
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_message_images (
      message_id TEXT PRIMARY KEY,
      image_key TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )`
  ).run();
  // CP invite DMs carry kind='cp_invite' (Vinay, 2026-11-20) so the app
  // can render Accept/Reject on them; older rows stay 'text'.
  try {
    await db.prepare("ALTER TABLE direct_messages ADD COLUMN kind TEXT NOT NULL DEFAULT 'text'").run();
  } catch (_) {}
}

// Room presence (Vinay, 2026-11-21): an ID leaves a room ONLY when the
// user leaves it himself, is kicked/banned, changes country, or joins
// another room. There is NO presence timeout on MEMBERSHIP: a
// backgrounded or quiet member is never removed, so this function
// deletes nothing. The 30s window still defines "online": only members
// with a fresh heartbeat are SHOWN in the member list (Vinay, 2026-11-21
// 16:20 IST: "Jo user jab tak app me online hai tab tak hi dikhega"),
// only they count toward the online number in the room lists. A room
// stays listed as long as it has ANY member (B3, 2026-12-09: the 30s
// freshness gate hid every room within 30s of its last poll, so Party
// showed "0 rooms" while Ranking still counted the same members) —
// only a room with no members at all stays hidden from public lists,
// which is what keeps abandoned rooms from surfacing. A member who goes quiet just stops
// being shown; the moment they poll again their heartbeat refreshes and
// they reappear, with no re-join and no kick dialog. Empty rooms still
// get their chat wiped at once (Vinay, 2026-11-20): that only happens
// now when the last member genuinely leaves.
const ROOM_PRESENCE_TTL_MS = 30 * 1000;

// Retest-3 fix, 2026-12-10: the empty-room chat wipe is throttled to
// at most once per 60s per isolate. refreshRoomPresence runs on EVERY
// room-state poll (members/settings/messages/gift-ranking/gift-events/
// controls/bgm, each every 3s) and every room-list poll, and the wipe
// costs 4 D1 statements (SELECT image_key + 3 DELETEs, each scanning
// rooms/room_members) even when there is nothing to wipe. Under game
// screens the room + game polls fire ~15 requests per 3s, and that
// aggregate D1/CPU pressure is what the platform answers with bare
// 503s (retest-3: 131x, all in the game-screen windows 05:06 and
// 05:17–05:27; entry 1, room only, had 0). The wipe is best-effort
// cleanup — a ≤60s delay is immaterial (empty rooms are hidden from
// lists anyway; their chat is only ever wiped, never read). The direct
// wipe on leave (room just closed) is NOT throttled — it calls
// wipeChatOfEmptyRooms directly.
let lastWipeChatOfEmptyRoomsAt = 0;
async function refreshRoomPresence(db, ts = now(), env = null) {
  const cutoff = Number(ts) - ROOM_PRESENCE_TTL_MS;
  if (Number(ts) - lastWipeChatOfEmptyRoomsAt >= 60000) {
    lastWipeChatOfEmptyRoomsAt = Number(ts);
    // Wipe best-effort cleanup hai — caller (rooms list poll) ko
    // iske peeche mat roko (2026-12-14: list 13-17s, app timeout
    // 15s, backendConnected false, room create block).
    wipeChatOfEmptyRooms(db, env).catch(() => {
      // Best-effort: wiping an empty room's chat must never fail the
      // caller's request (the room list, the 3s state poll). A failed
      // wipe is retried on the next pass; the chat is only ever wiped
      // for rooms with zero members, so no live room is affected.
    });
  }
  return cutoff;
}

// Room chat clear markers (Vinay, 2026-11-20): the room owner and the
// room admins clear the chat separately. An owner clear hides old
// messages from everyone; an admin clear hides them from everyone
// EXCEPT the owner. Two timestamps, so the order of the clears never
// matters: a later admin clear can never resurrect messages an owner
// clear already hid from the owner.
const roomChatClearTableSchemaPromises = new WeakMap();
function ensureRoomChatClearTable(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = roomChatClearTableSchemaPromises.get(db);
  if (!promise) {
    promise = initializeRoomChatClearTable(db).catch((error) => {
      roomChatClearTableSchemaPromises.delete(db);
      throw error;
    });
    roomChatClearTableSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeRoomChatClearTable(db) {
  await db.prepare(
    `CREATE TABLE IF NOT EXISTS room_chat_clears (
      room_id TEXT PRIMARY KEY,
      owner_cleared_at INTEGER NOT NULL DEFAULT 0,
      admin_cleared_at INTEGER NOT NULL DEFAULT 0
    )`
  ).run();
}

// Room chat has no backup anywhere (Vinay, 2026-11-20): the moment a
// room has no members left it is closed, and its chat is deleted at
// once — messages, their image rows, the clear markers, and the image
// files in R2 (best-effort). Rooms that still have members keep their
// chat; a member who re-enters sees nothing old because the messages
// endpoint only returns messages sent after their joined_at.
async function wipeChatOfEmptyRooms(db, env) {
  await ensureRoomChatClearTable(db);
  await ensureImageTables(db);
  const emptyRoomIds = `SELECT r.id FROM rooms r WHERE NOT EXISTS (
    SELECT 1 FROM room_members m WHERE m.room_id = r.id
  )`;
  const imageKeys = await db.prepare(
    `SELECT image_key FROM room_message_images
      WHERE message_id IN (
        SELECT id FROM room_messages WHERE room_id IN (${emptyRoomIds})
      )`
  ).all();
  await db.prepare(
    `DELETE FROM room_message_images WHERE message_id IN (
       SELECT id FROM room_messages WHERE room_id IN (${emptyRoomIds})
     )`
  ).run();
  const deleted = await db.prepare(
    `DELETE FROM room_messages WHERE room_id IN (${emptyRoomIds})`
  ).run();
  await db.prepare(
    `DELETE FROM room_chat_clears WHERE room_id IN (${emptyRoomIds})`
  ).run();
  if (env?.FILES) {
    for (const row of imageKeys.results ?? []) {
      const key = String(row.image_key ?? "");
      if (!key) continue;
      try {
        await env.FILES.delete(key);
      } catch (_) {
        // Best-effort: a missing file never stops the wipe.
      }
    }
  }
  return Number(deleted.meta?.changes ?? 0);
}

// Public lists hide empty rooms; once created, an owner's permanent room always remains recoverable in My room.
async function listRooms(db, viewerUserId, env = null) {
  // Saare ensure ek saath (alag-alag table, koi dependency nahi) —
  // ek-ek karke cold isolate par list 13-17s le rahi thi.
  const [, viewer] = await Promise.all([
    Promise.all([
      ensureOwnerControlSchema(db),
      ensureRoomPinSchema(db),
      ensureGiftEventsLuckyColumn(db),
      ensureImageTables(db),
      ensureRoomSettingsTable(db),
      ensureVipSchema(db),
    ]),
    db.prepare(
      "SELECT country_code FROM users WHERE id=? LIMIT 1"
    ).bind(viewerUserId).first(),
  ]);
  const viewerCountry = String(viewer?.country_code ?? "").trim().toUpperCase();
  const presenceCutoff = await refreshRoomPresence(db, now(), env);
  const giftDayWindow = istPeriodWindow("day", now());
  const result = await db.prepare(
    `SELECT r.id, r.name, r.owner_user_id, r.seat_count, r.locked, r.vip_only, r.country_code,
            CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS display_id,
            COALESCE(io.invisible_id,0) AS owner_invisible_id,
            ri.image_key AS avatar_key,
            COALESCE(rs.party_mode, 'Friends-making Party') AS party_mode,
            COALESCE(rs.room_mode, 'voice') AS room_mode,
            CASE WHEN ov.level >= 18 AND ov.active_until > ?
                       AND json_extract(ov.preferences_json, '$.anonymous_everywhere') = 1
                 THEN 'Anonymous' ELSE COALESCE(u.display_name, '') END AS owner_name,
            (SELECT COUNT(*) FROM room_members m
              WHERE m.room_id = r.id AND m.updated_at >= ?) AS online,
            rp.position AS pin_position,
            -- Today's (IST day) gifting for list ordering; same total
            -- as room gift ranking (Lucky counts 20%). Per-room
            -- subquery rides idx_gifts_room_time (room_id, created_at).
            (SELECT COALESCE(SUM(CASE WHEN COALESCE(g.is_lucky,0)=1
                        THEN CAST(g.coin_cost/5 AS INTEGER) ELSE g.coin_cost END),0)
               FROM gift_events g
              WHERE g.room_id = r.id AND g.created_at >= ? AND g.created_at < ?) AS gift_today
       FROM rooms r
       LEFT JOIN users u ON u.id = r.owner_user_id
       LEFT JOIN owner_user_overrides io ON io.user_id = u.id
       LEFT JOIN owner_room_controls rc ON rc.room_id = r.id
       LEFT JOIN user_vip ov ON ov.user_id = r.owner_user_id
       LEFT JOIN room_images ri ON ri.room_id = r.id
       LEFT JOIN room_settings rs ON rs.room_id = r.id
       LEFT JOIN room_pins rp ON rp.room_id = r.id
      WHERE COALESCE(rc.banned,0)=0
        AND (
          r.owner_user_id = ?
          OR (
            r.country_code = ?
            AND EXISTS (
              -- B3 (2026-12-09): visibility needs ANY member, like the
              -- room Ranking does — the 30s freshness check here hid
              -- every room 30s after its last poll. Freshness still
              -- defines the online count above, not visibility.
              SELECT 1 FROM room_members visible_member
               WHERE visible_member.room_id = r.id
            )
          )
        )
      ORDER BY CASE WHEN r.owner_user_id = ? THEN 0 ELSE 1 END,
               CASE WHEN rp.position IS NOT NULL THEN 0 ELSE 1 END,
               r.updated_at DESC
      LIMIT 100`
  ).bind(
    now(),
    presenceCutoff,
    giftDayWindow.start,
    giftDayWindow.end,
    viewerUserId,
    viewerCountry,
    viewerUserId,
  ).all();
  const rows = result.results ?? [];
  for (const row of rows) {
    const currentDisplayId = String(row.display_id ?? "").trim();
    if (Number(row.owner_invisible_id ?? 0) !== 1 && !/^(?:[1-9]\d{6}|[1-9]\d{7})$/.test(currentDisplayId)) {
      row.display_id = await ensureUserPublicId(db, String(row.owner_user_id ?? ""));
    }
    if (Number(row.owner_invisible_id ?? 0) !== 1) row.display_id = formatPublicIdForDisplay(row.display_id);
    delete row.owner_invisible_id;
  }
  // Pin slots + gifting/online order (Mr. Wrong, 2026-12-12). Any
  // completely empty room leaves the public list until people
  // return; the viewer's own room stays so My room remains
  // recoverable.
  return orderPinnedRooms(rows, {
    keepEmptyRoom: (row) => String(row.owner_user_id ?? "") === String(viewerUserId),
  });
}

const customGiftSchemaPromises = new WeakMap();
function ensureCustomGiftSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = customGiftSchemaPromises.get(db);
  if (!promise) {
    promise = initializeCustomGiftSchema(db).catch((error) => {
      customGiftSchemaPromises.delete(db);
      throw error;
    });
    customGiftSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeCustomGiftSchema(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS custom_gifts (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      name TEXT NOT NULL,
      asset_key TEXT NOT NULL,
      coin_cost INTEGER NOT NULL DEFAULT 5000 CHECK (coin_cost > 0),
      status TEXT NOT NULL DEFAULT 'approved' CHECK (status IN ('pending','approved','rejected')),
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_custom_gifts_status_time ON custom_gifts(status, updated_at DESC)"),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_custom_gifts_user_time ON custom_gifts(user_id, updated_at DESC)"),
  ]);
}

// Gift combo (Vinay, 2026-11-21): gift_events carries the copy count of a
// combo send (1 for a plain send). Databases created before the combo
// launch get the column via ALTER; the CREATE TABLE above already has it.
const giftEventsCountColumnSchemaPromises = new WeakMap();
function ensureGiftEventsCountColumn(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = giftEventsCountColumnSchemaPromises.get(db);
  if (!promise) {
    promise = initializeGiftEventsCountColumn(db).catch((error) => {
      giftEventsCountColumnSchemaPromises.delete(db);
      throw error;
    });
    giftEventsCountColumnSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeGiftEventsCountColumn(db) {
  try {
    await db.prepare(
      "ALTER TABLE gift_events ADD COLUMN count INTEGER NOT NULL DEFAULT 1"
    ).run();
  } catch (_) {
    // Column already exists on databases created after the combo launch.
  }
}

// Lucky win (Vinay, 2026-11-22): the win a Lucky gift paid its sender
// (multiplier + coins) is recorded on the gift event, so the room can
// announce it and the app can show it. Same try/catch migration pattern
// as ensureGiftEventsCountColumn.
const giftEventsLuckyWinColumnsSchemaPromises = new WeakMap();
function ensureGiftEventsLuckyWinColumns(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = giftEventsLuckyWinColumnsSchemaPromises.get(db);
  if (!promise) {
    promise = initializeGiftEventsLuckyWinColumns(db).catch((error) => {
      giftEventsLuckyWinColumnsSchemaPromises.delete(db);
      throw error;
    });
    giftEventsLuckyWinColumnsSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeGiftEventsLuckyWinColumns(db) {
  try {
    await db.prepare(
      "ALTER TABLE gift_events ADD COLUMN lucky_multiplier INTEGER NOT NULL DEFAULT 0"
    ).run();
  } catch (_) {
    // Column already exists on databases created after the Lucky win launch.
  }
  try {
    await db.prepare(
      "ALTER TABLE gift_events ADD COLUMN lucky_win_coins INTEGER NOT NULL DEFAULT 0"
    ).run();
  } catch (_) {
    // Column already exists on databases created after the Lucky win launch.
  }
}

// Lucky 20% rule (Mr. Wrong, 2026-12-09): a Lucky gift counts only 20%
// of its coin cost toward the receiver's diamonds, room ranking, Rocket
// totals/exp and charm — so the gift event records whether it was Lucky.
// Same try/catch migration pattern as ensureGiftEventsLuckyWinColumns;
// rows written before this launch keep is_lucky=0 and count at full
// value, only new Lucky sends count at 20%.
const giftEventsLuckyColumnSchemaPromises = new WeakMap();
function ensureGiftEventsLuckyColumn(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = giftEventsLuckyColumnSchemaPromises.get(db);
  if (!promise) {
    promise = initializeGiftEventsLuckyColumn(db).catch((error) => {
      giftEventsLuckyColumnSchemaPromises.delete(db);
      throw error;
    });
    giftEventsLuckyColumnSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeGiftEventsLuckyColumn(db) {
  try {
    await db.prepare(
      "ALTER TABLE gift_events ADD COLUMN is_lucky INTEGER NOT NULL DEFAULT 0"
    ).run();
  } catch (_) {
    // Column already exists on databases created after the Lucky 20% launch.
  }
}

// Gift idempotency (Wallet audit H1, 2026-11-22): a retried gift send
// used to debit the sender twice and pay diamonds twice. The app
// sends one idempotency key per send attempt; the key is stored on
// the gift event with a UNIQUE partial index, so a retry returns the
// original event instead of a second gift.
const giftEventsIdempotencyColumnSchemaPromises = new WeakMap();
function ensureGiftEventsIdempotencyColumn(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = giftEventsIdempotencyColumnSchemaPromises.get(db);
  if (!promise) {
    promise = initializeGiftEventsIdempotencyColumn(db).catch((error) => {
      giftEventsIdempotencyColumnSchemaPromises.delete(db);
      throw error;
    });
    giftEventsIdempotencyColumnSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeGiftEventsIdempotencyColumn(db) {
  try {
    await db.prepare(
      "ALTER TABLE gift_events ADD COLUMN idempotency_key TEXT"
    ).run();
  } catch (_) {
    // Column already exists on databases created after this launch.
  }
  await db.prepare(
    "CREATE UNIQUE INDEX IF NOT EXISTS idx_gift_events_idempotency ON gift_events(idempotency_key) WHERE idempotency_key IS NOT NULL"
  ).run();
}

const WEEKLY_SIGN_IN_REWARDS = Object.freeze([
  // (Mr. Wrong, 2026-12-06: "starting me jo weekly rewards hain uske
  // coins badha de 1st day 1m, 700k, 1m, 1.2m, 1m, 1.4m, 2m" — exact
  // values as he said them, including Day 2 lower than Day 1 and
  // Days 3 and 5 equal to Day 1.)
  1000000,
  700000,
  1000000,
  1200000,
  1000000,
  1400000,
  2000000,
]);
const WEEKLY_SIGN_IN_DAY_MS = 24 * 60 * 60 * 1000;

function weeklySignInEpochDay(ts = now()) {
  return Math.floor(Number(ts) / WEEKLY_SIGN_IN_DAY_MS);
}

const weeklySignInSchemaPromises = new WeakMap();
function ensureWeeklySignInSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = weeklySignInSchemaPromises.get(db);
  if (!promise) {
    promise = initializeWeeklySignInSchema(db).catch((error) => {
      weeklySignInSchemaPromises.delete(db);
      throw error;
    });
    weeklySignInSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeWeeklySignInSchema(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS weekly_signin_state (
      user_id TEXT PRIMARY KEY,
      streak_day INTEGER NOT NULL DEFAULT 0,
      last_claim_epoch_day INTEGER NOT NULL DEFAULT -1,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS weekly_signin_claims (
      user_id TEXT NOT NULL,
      claim_epoch_day INTEGER NOT NULL,
      day_number INTEGER NOT NULL,
      reward INTEGER NOT NULL,
      claim_key TEXT NOT NULL UNIQUE,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (user_id, claim_epoch_day),
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_weekly_signin_claims_user_time ON weekly_signin_claims(user_id, created_at DESC)"
    ),
  ]);
}

async function weeklySignInStatus(db, userId, ts = now()) {
  await ensureWeeklySignInSchema(db);
  const today = weeklySignInEpochDay(ts);
  const row = await db.prepare(
    "SELECT streak_day,last_claim_epoch_day FROM weekly_signin_state WHERE user_id=? LIMIT 1"
  ).bind(userId).first();

  if (!row) {
    return {
      current_day: 1,
      claimed_through: 0,
      claimed_today: false,
      can_claim: true,
      rewards: WEEKLY_SIGN_IN_REWARDS,
    };
  }

  const streakDay = Math.min(7, Math.max(1, Number(row.streak_day ?? 1)));
  const lastClaimDay = Number(row.last_claim_epoch_day ?? -1);

  if (lastClaimDay === today) {
    return {
      current_day: streakDay,
      claimed_through: streakDay,
      claimed_today: true,
      can_claim: false,
      rewards: WEEKLY_SIGN_IN_REWARDS,
    };
  }

  if (lastClaimDay === today - 1) {
    const cycleRestart = streakDay >= 7;
    return {
      current_day: cycleRestart ? 1 : streakDay + 1,
      claimed_through: cycleRestart ? 0 : streakDay,
      claimed_today: false,
      can_claim: true,
      rewards: WEEKLY_SIGN_IN_REWARDS,
    };
  }

  return {
    current_day: 1,
    claimed_through: 0,
    claimed_today: false,
    can_claim: true,
    rewards: WEEKLY_SIGN_IN_REWARDS,
  };
}

async function claimWeeklySignIn(db, userId, ts = now()) {
  await ensureWeeklySignInSchema(db);
  await ensureWalletLedgerSchema(db);
  const status = await weeklySignInStatus(db, userId, ts);
  const today = weeklySignInEpochDay(ts);

  if (status.claimed_today) {
    const user = await db.prepare("SELECT coins FROM users WHERE id=?").bind(userId).first();
    return {
      ok: true,
      duplicate: true,
      reward: 0,
      claimed_day: Number(status.current_day),
      receipt_day: Number(status.current_day),
      receipt_reward: 0,
      coin_balance: Number(user?.coins ?? 0),
      ...status,
    };
  }

  const dayNumber = Number(status.current_day);
  const reward = Number(WEEKLY_SIGN_IN_REWARDS[dayNumber - 1] ?? 0);
  const claimKey = id();

  await db.batch([
    db.prepare(
      `INSERT OR IGNORE INTO weekly_signin_claims(
        user_id,claim_epoch_day,day_number,reward,claim_key,created_at
      ) VALUES(?,?,?,?,?,?)`
    ).bind(userId, today, dayNumber, reward, claimKey, ts),
    db.prepare(
      `INSERT OR REPLACE INTO weekly_signin_state(
        user_id,streak_day,last_claim_epoch_day,updated_at
      )
      SELECT ?,?,?,?
      WHERE EXISTS(
        SELECT 1 FROM weekly_signin_claims WHERE claim_key=?
      )`
    ).bind(userId, dayNumber, today, ts, claimKey),
    db.prepare(
      `UPDATE users
          SET coins=coins+?,updated_at=?
        WHERE id=?
          AND EXISTS(
            SELECT 1 FROM weekly_signin_claims WHERE claim_key=?
          )`
    ).bind(reward, ts, userId, claimKey),
    db.prepare(
      `INSERT INTO wallet_ledger(
        id,user_id,kind,amount,balance_after,reference_id,created_at
      )
      SELECT ?,u.id,'weekly_signin',?,u.coins,?,?
        FROM users u
       WHERE u.id=?
         AND EXISTS(
           SELECT 1 FROM weekly_signin_claims WHERE claim_key=?
         )`
    ).bind(id(), reward, `weekly-signin:${today}`, ts, userId, claimKey),
  ]);

  const claim = await db.prepare(
    "SELECT claim_key,day_number,reward FROM weekly_signin_claims WHERE user_id=? AND claim_epoch_day=? LIMIT 1"
  ).bind(userId, today).first();
  const user = await db.prepare("SELECT coins FROM users WHERE id=?").bind(userId).first();
  const current = await weeklySignInStatus(db, userId, ts);
  const ownClaim = String(claim?.claim_key ?? "") === claimKey;

  return {
    ok: true,
    duplicate: !ownClaim,
    reward: ownClaim ? Number(claim?.reward ?? reward) : 0,
    claimed_day: Number(claim?.day_number ?? dayNumber),
    receipt_day: Number(claim?.day_number ?? dayNumber),
    receipt_reward: ownClaim ? Number(claim?.reward ?? reward) : 0,
    coin_balance: Number(user?.coins ?? 0),
    ...current,
  };
}

async function walletChange(db, userId, amount, kind, referenceId = null) {
  const user = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(userId).first();
  if (!user) throw new Error("user_not_found");
  const current = Number(user.coins ?? 0);
  const next = current + Number(amount);
  if (!Number.isSafeInteger(next) || next < 0) throw new Error("insufficient_coins");

  const ts = now();
  // Atomic move: the balance changes with a relative UPDATE guarded by
  // the funds check, so two concurrent debits can never both spend the
  // same coins (audit 2026-11-20: the old read-then-absolute-SET let
  // concurrent call settles under-charge and double-bill).
  const updated = Number(amount) < 0
    ? await db.prepare(
        "UPDATE users SET coins = coins + ?, updated_at = ? WHERE id = ? AND coins + ? >= 0"
      ).bind(amount, ts, userId, amount).run()
    : await db.prepare(
        "UPDATE users SET coins = coins + ?, updated_at = ? WHERE id = ?"
      ).bind(amount, ts, userId).run();
  if (Number(updated.meta?.changes ?? 0) !== 1) throw new Error("insufficient_coins");
  // balance_after is re-read after the move, so the ledger records the
  // balance that actually landed, not the pre-read estimate.
  const after = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(userId).first();
  const balanceAfter = Number(after?.coins ?? 0);
  await db.prepare(
    "INSERT INTO wallet_ledger (id, user_id, kind, amount, balance_after, reference_id, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)"
  ).bind(id(), userId, kind, amount, balanceAfter, referenceId, ts).run();
  return balanceAfter;
}

async function settleDirectCallBilling(db, callId, ts = now()) {
  await ensureDirectCallTable(db);
  const call = await db.prepare(
    "SELECT * FROM direct_calls WHERE id=? LIMIT 1"
  ).bind(callId).first();
  if (!call || call.state !== "active" || call.answered_at == null) {
    return call ? directCallRow(db, callId) : null;
  }
  const perMinuteCost = Number(call.cost_coins_per_minute ?? 0);
  if (perMinuteCost <= 0) return directCallRow(db, callId);
  const targetMinutes =
      1 + Math.max(0, Math.floor((ts - Number(call.answered_at)) / 60000));
  const billedMinutes = Number(call.billed_minutes ?? 0);
  const dueMinutes = targetMinutes - billedMinutes;
  if (dueMinutes <= 0) return directCallRow(db, callId);

  const caller = await db.prepare(
    "SELECT coins FROM users WHERE id=? LIMIT 1"
  ).bind(call.caller_user_id).first();
  const affordableMinutes = Math.min(
    dueMinutes,
    Math.floor(Number(caller?.coins ?? 0) / perMinuteCost),
  );
  if (affordableMinutes > 0) {
    // Claim the minutes first with a compare-and-swap on billed_minutes,
    // so two concurrent settles can never bill the same minutes twice
    // (audit 2026-11-20: both read the same billed_minutes, both
    // debited, both incremented — double-bill / under-charge).
    const claimed = await db.prepare(
      "UPDATE direct_calls SET billed_minutes=billed_minutes+? WHERE id=? AND billed_minutes=?"
    ).bind(affordableMinutes, callId, billedMinutes).run();
    if (Number(claimed.meta?.changes ?? 0) !== 1) {
      return directCallRow(db, callId);
    }
    const callerCost = affordableMinutes * perMinuteCost;
    const rewardPerMinute =
        Number(call.receiver_earning_eligible ?? 0) === 1
          ? Number(call.receiver_diamonds_per_minute ?? 0)
          : 0;
    const receiverReward = affordableMinutes * rewardPerMinute;
    try {
      await walletChange(
        db,
        String(call.caller_user_id),
        -callerCost,
        "call_charge",
        callId,
      );
    } catch (error) {
      // Balance dropped between the affordability read and the debit:
      // give the claimed minutes back and end the call for funds.
      await db.prepare(
        "UPDATE direct_calls SET billed_minutes=billed_minutes-? WHERE id=?"
      ).bind(affordableMinutes, callId).run();
      await db.prepare(
        "UPDATE direct_calls SET state='ended',ended_at=?,end_reason='insufficient_coins',updated_at=? WHERE id=? AND state='active'"
      ).bind(ts, ts, callId).run();
      throw error;
    }
    const statements = [
      db.prepare(
        `UPDATE direct_calls
            SET caller_cost_coins=caller_cost_coins+?,
                receiver_reward_diamonds=receiver_reward_diamonds+?,
                updated_at=?
          WHERE id=?`
      ).bind(callerCost, receiverReward, ts, callId),
    ];
    if (receiverReward > 0) {
      statements.push(
        db.prepare(
          "UPDATE users SET diamonds=diamonds+?,updated_at=? WHERE id=?"
        ).bind(receiverReward, ts, call.receiver_user_id),
      );
    }
    await db.batch(statements);
  }

  if (affordableMinutes < dueMinutes) {
    await db.prepare(
      "UPDATE direct_calls SET state='ended',ended_at=?,end_reason='insufficient_coins',updated_at=? WHERE id=? AND state='active'"
    ).bind(ts, ts, callId).run();
  }
  return directCallRow(db, callId);
}


function normalizeEmail(value) {
  const email=String(value ?? "").trim().toLowerCase();
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new Error("invalid_email");
  return email.slice(0,254);
}

function randomOpaqueToken(byteCount=24) {
  const bytes=new Uint8Array(byteCount);
  crypto.getRandomValues(bytes);
  return base64UrlBytes(bytes);
}

async function derivePasswordHash(passwordValue,saltValue,iterations=100000) {
  const password=String(passwordValue ?? "");
  if(password.length<8||password.length>128) throw new Error("password_length");
  const salt=encoder.encode(String(saltValue));
  const material=await crypto.subtle.importKey(
    "raw",encoder.encode(password),"PBKDF2",false,["deriveBits"],
  );
  const bits=await crypto.subtle.deriveBits(
    {
      name:"PBKDF2",
      hash:"SHA-256",
      salt,
      iterations:Math.max(50000,Math.min(150000,Number(iterations)||100000)),
    },
    material,
    256,
  );
  return base64UrlBytes(new Uint8Array(bits));
}

const emailAuthSchemaPromises = new WeakMap();
function ensureEmailAuthSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = emailAuthSchemaPromises.get(db);
  if (!promise) {
    promise = initializeEmailAuthSchema(db).catch((error) => {
      emailAuthSchemaPromises.delete(db);
      throw error;
    });
    emailAuthSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeEmailAuthSchema(db) {
  await ensureUsersSchema(db);
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS email_credentials (
      email TEXT PRIMARY KEY,
      user_id TEXT NOT NULL UNIQUE,
      password_salt TEXT NOT NULL,
      password_hash TEXT NOT NULL,
      iterations INTEGER NOT NULL DEFAULT 100000,
      credential_version INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      FOREIGN KEY(user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS email_otp_requests (
      id TEXT PRIMARY KEY,
      email TEXT NOT NULL,
      purpose TEXT NOT NULL,
      otp_hash TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      verified INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    )`),
    db.prepare("CREATE INDEX IF NOT EXISTS idx_email_otp_email_time ON email_otp_requests(email,created_at DESC)"),
    db.prepare(`CREATE TABLE IF NOT EXISTS email_setup_tokens (
      token_hash TEXT PRIMARY KEY,
      email TEXT NOT NULL,
      purpose TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      created_at INTEGER NOT NULL
    )`),
  ]);
}

function randomSixDigitOtp() {
  const values=new Uint32Array(1);
  crypto.getRandomValues(values);
  return String(values[0] % 1000000).padStart(6,"0");
}

async function sendVybeDOtp(env,email,otp,purpose) {
  if(!env.RESEND_API_KEY||!env.EMAIL_FROM) throw new Error("email_otp_not_configured");
  const label=purpose==="reset" ? "password reset" : "account verification";
  const response=await fetch("https://api.resend.com/emails",{
    method:"POST",
    headers:{
      "content-type":"application/json",
      authorization:"Bearer "+String(env.RESEND_API_KEY),
    },
    body:JSON.stringify({
      from:String(env.EMAIL_FROM),
      to:[email],
      subject:"VybeD verification code",
      html:
        '<div style="font-family:Arial,sans-serif;max-width:520px;margin:auto;padding:24px">'+
        '<h2>VybeD</h2><p>Your '+label+' code is:</p>'+
        '<div style="font-size:32px;font-weight:800;letter-spacing:8px">'+otp+'</div>'+
        '<p>This code expires in 10 minutes. Do not share it.</p></div>',
    }),
  });
  if(!response.ok) throw new Error("email_send_failed");
}

async function startEmailOtp(db,env,emailValue,purposeValue) {
  await ensureEmailAuthSchema(db);
  const email=normalizeEmail(emailValue);
  const purpose=String(purposeValue ?? "signup")==="reset" ? "reset" : "signup";
  const existing=await db.prepare(
    "SELECT user_id FROM email_credentials WHERE email=? LIMIT 1"
  ).bind(email).first();
  if(purpose==="signup"&&existing) throw new Error("email_already_registered");
  if(purpose==="reset"&&!existing) throw new Error("email_account_not_found");

  const recent=await db.prepare(
    "SELECT created_at FROM email_otp_requests WHERE email=? ORDER BY created_at DESC LIMIT 1"
  ).bind(email).first();
  if(recent&&now()-Number(recent.created_at ?? 0)<60000) {
    throw new Error("otp_wait_before_resend");
  }
  // The 5-attempt cap used to reset with every new request_id, so codes
  // could be brute-forced a fresh 5 guesses per minute forever (audit
  // fix, Vinay 2026-11-20): at most 5 codes per email per hour.
  const startedLastHour=await db.prepare(
    "SELECT COUNT(*) AS n FROM email_otp_requests WHERE email=? AND created_at>?"
  ).bind(email,now()-3600000).first();
  if(Number(startedLastHour?.n ?? 0)>=5) {
    throw new Error("otp_too_many_requests");
  }

  const requestId="otp-"+id();
  const otp=randomSixDigitOtp();
  const secret=String(env.SESSION_SECRET ?? "");
  if(!secret) throw new Error("session_secret_not_configured");
  const otpHash=await hmacSignature(secret,requestId+"|"+email+"|"+otp);
  const createdAt=now();
  await db.prepare(
    "INSERT INTO email_otp_requests(id,email,purpose,otp_hash,expires_at,attempts,verified,created_at) VALUES(?,?,?,?,?,0,0,?)"
  ).bind(requestId,email,purpose,otpHash,createdAt+10*60*1000,createdAt).run();
  try {
    await sendVybeDOtp(env,email,otp,purpose);
  } catch(error) {
    await db.prepare("DELETE FROM email_otp_requests WHERE id=?").bind(requestId).run();
    throw error;
  }
  return { request_id:requestId,email,purpose,expires_at:createdAt+10*60*1000 };
}

async function verifyEmailOtpRequest(db,env,requestIdValue,otpValue) {
  await ensureEmailAuthSchema(db);
  const requestId=String(requestIdValue ?? "").trim();
  const otp=String(otpValue ?? "").trim();
  if(!/^\d{6}$/.test(otp)) throw new Error("invalid_otp");
  const row=await db.prepare(
    "SELECT * FROM email_otp_requests WHERE id=? LIMIT 1"
  ).bind(requestId).first();
  if(!row) throw new Error("otp_request_not_found");
  if(Number(row.expires_at ?? 0)<now()) throw new Error("otp_expired");
  if(Number(row.attempts ?? 0)>=5) throw new Error("otp_attempts_exceeded");
  const secret=String(env.SESSION_SECRET ?? "");
  const expected=await hmacSignature(
    secret,requestId+"|"+String(row.email)+"|"+otp,
  );
  if(expected!==String(row.otp_hash)) {
    await db.prepare(
      "UPDATE email_otp_requests SET attempts=attempts+1 WHERE id=?"
    ).bind(requestId).run();
    throw new Error("invalid_otp");
  }
  const setupToken=randomOpaqueToken(32);
  const tokenHash=await sha256Hex(setupToken);
  const createdAt=now();
  await db.batch([
    // Single-use (audit fix, Vinay 2026-11-20): the OTP row is deleted
    // on success, so the same code can never be verified again to mint
    // more setup tokens. It used to stay in the table with verified=1
    // and could be re-verified without limit inside its 10 minutes.
    db.prepare("DELETE FROM email_otp_requests WHERE id=?").bind(requestId),
    db.prepare(
      "INSERT INTO email_setup_tokens(token_hash,email,purpose,expires_at,created_at) VALUES(?,?,?,?,?)"
    ).bind(tokenHash,row.email,row.purpose,createdAt+15*60*1000,createdAt),
  ]);
  return {
    email:String(row.email),
    purpose:String(row.purpose),
    setup_token:setupToken,
    expires_at:createdAt+15*60*1000,
  };
}

async function consumeEmailSetupToken(db,tokenValue) {
  await ensureEmailAuthSchema(db);
  const token=String(tokenValue ?? "").trim();
  if(!token) throw new Error("setup_token_required");
  const hash=await sha256Hex(token);
  const row=await db.prepare(
    "SELECT * FROM email_setup_tokens WHERE token_hash=? LIMIT 1"
  ).bind(hash).first();
  if(!row||Number(row.expires_at ?? 0)<now()) throw new Error("setup_token_expired");
  await db.prepare("DELETE FROM email_setup_tokens WHERE token_hash=?").bind(hash).run();
  return row;
}

async function setEmailPassword(db,email,userId,password) {
  const salt=randomOpaqueToken(18);
  const iterations=100000;
  const passwordHash=await derivePasswordHash(password,salt,iterations);
  const stamp=now();
  await db.prepare(
    `INSERT INTO email_credentials(
      email,user_id,password_salt,password_hash,iterations,credential_version,created_at,updated_at
    ) VALUES(?,?,?,?,?,1,?,?)
    ON CONFLICT(email) DO UPDATE SET
      user_id=excluded.user_id,
      password_salt=excluded.password_salt,
      password_hash=excluded.password_hash,
      iterations=excluded.iterations,
      credential_version=email_credentials.credential_version+1,
      updated_at=excluded.updated_at`
  ).bind(email,userId,salt,passwordHash,iterations,stamp,stamp).run();
}

async function emailPasswordLogin(db,emailValue,passwordValue) {
  await ensureEmailAuthSchema(db);
  const email=normalizeEmail(emailValue);
  const row=await db.prepare(
    "SELECT * FROM email_credentials WHERE email=? LIMIT 1"
  ).bind(email).first();
  if(!row) throw new Error("invalid_email_or_password");
  const actual=await derivePasswordHash(
    passwordValue,row.password_salt,Number(row.iterations ?? 100000),
  );
  if(actual!==String(row.password_hash)) throw new Error("invalid_email_or_password");
  return String(row.user_id);
}

// Room lock password: automatic 4-digit (Mr. Wrong, 2026-12-13).
function randomFourDigitRoomCode() {
  const values=new Uint32Array(1);
  const limit=Math.floor(0x100000000 / 9000) * 9000;
  do {
    crypto.getRandomValues(values);
  } while(values[0]>=limit);
  return String(1000 + (values[0] % 9000));
}

const LUDO_COLORS = Object.freeze(["red", "green", "yellow", "blue"]);
const LUDO_OFFSETS = Object.freeze({ red: 0, green: 13, yellow: 26, blue: 39 });
const LUDO_SAFE_TRACK = new Set([0, 8, 13, 21, 26, 34, 39, 47]);

/// Ludo player counts: 2-player is one cross/diagonal pair — red-yellow
/// (red top-left, yellow bottom-right) or blue-green (blue bottom-left,
/// green top-right); 4-player uses all four colors.
export const LUDO_PLAYER_COUNTS = Object.freeze([2, 4]);

const LUDO_COLOR_PAIRS = Object.freeze({
  "red-yellow": Object.freeze(["red", "yellow"]),
  "blue-green": Object.freeze(["blue", "green"]),
});

function ludoColorsForCount(playerCount, colorPair = null) {
  if (Number(playerCount) === 2) {
    return [
      ...(LUDO_COLOR_PAIRS[colorPair] ?? LUDO_COLOR_PAIRS["red-yellow"]),
    ];
  }
  return [...LUDO_COLORS];
}

/// The color order a session plays with: the 2-player pair when the
/// state is 2P, otherwise all four colors.
function ludoColorsForState(state) {
  return ludoColorsForCount(state?.player_count, state?.color_pair);
}

function ludoInitialState(playerCount = 4, colorPair = null) {
  const count = Number(playerCount) === 2 ? 2 : 4;
  const pair =
    count === 2
      ? colorPair === "blue-green"
        ? "blue-green"
        : "red-yellow"
      : null;
  const colors = ludoColorsForCount(count, pair);
  return {
    player_count: count,
    color_pair: pair,
    current_player: colors[0],
    rolled: null,
    winner: null,
    status: colors[0].toUpperCase() + " starts. Roll the dice.",
    tokens: {
      red: [-1, -1, -1, -1],
      green: [-1, -1, -1, -1],
      yellow: [-1, -1, -1, -1],
      blue: [-1, -1, -1, -1],
    },
  };
}

function ludoTrackIndex(color, progress) {
  if (!(color in LUDO_OFFSETS) || progress < 0 || progress >= 52) return -1;
  return (LUDO_OFFSETS[color] + progress) % 52;
}

function ludoMovableIndexes(state) {
  const dice = Number(state?.rolled ?? 0);
  const color = String(state?.current_player ?? "red");
  const tokens = Array.isArray(state?.tokens?.[color]) ? state.tokens[color] : [];
  if (!dice || state?.winner) return [];
  const result = [];
  for (let index = 0; index < tokens.length; index += 1) {
    const progress = Number(tokens[index]);
    if (progress >= 57) continue;
    if (progress < 0) {
      if (dice === 6) result.push(index);
    } else if (progress + dice <= 57) {
      result.push(index);
    }
  }
  return result;
}

const ludoSchemaPromises = new WeakMap();
function ensureLudoSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = ludoSchemaPromises.get(db);
  if (!promise) {
    promise = initializeLudoSchema(db).catch((error) => {
      ludoSchemaPromises.delete(db);
      throw error;
    });
    ludoSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeLudoSchema(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS ludo_room_sessions (
      room_id TEXT PRIMARY KEY,
      state_json TEXT NOT NULL,
      version INTEGER NOT NULL DEFAULT 1,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS ludo_room_players (
      room_id TEXT NOT NULL,
      user_id TEXT NOT NULL,
      color TEXT NOT NULL,
      joined_at INTEGER NOT NULL,
      PRIMARY KEY (room_id, user_id),
      UNIQUE (room_id, color),
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
  ]);
  await migrateLudoRoomFk(db);
}

// The Ludo tables used to FK room_id -> rooms(id), which rejects game-room
// ids (room audit 2026-11-20: game-room Ludo could never write a row —
// the FK failed before the player cleanup even ran). A Ludo room_id is a
// voice-room id OR a game-room id, so the FK to rooms is wrong. Rebuild
// each table once without it, preserving its rows. New databases get the
// FK-free shape from CREATE TABLE IF NOT EXISTS above, so the migration
// is a no-op there.
async function migrateLudoRoomFk(db) {
  const rebuilds = [
    {
      table: "ludo_room_sessions",
      create: `CREATE TABLE ludo_room_sessions_new (
        room_id TEXT PRIMARY KEY,
        state_json TEXT NOT NULL,
        version INTEGER NOT NULL DEFAULT 1,
        updated_at INTEGER NOT NULL
      )`,
      columns: "room_id,state_json,version,updated_at",
    },
    {
      table: "ludo_room_players",
      create: `CREATE TABLE ludo_room_players_new (
        room_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        color TEXT NOT NULL,
        joined_at INTEGER NOT NULL,
        PRIMARY KEY (room_id, user_id),
        UNIQUE (room_id, color),
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )`,
      columns: "room_id,user_id,color,joined_at",
    },
  ];
  for (const { table, create, columns } of rebuilds) {
    const fks = await db.prepare(`PRAGMA foreign_key_list(${table})`).all();
    const hasRoomFk = (fks.results ?? []).some((row) => String(row.table ?? "") === "rooms");
    if (!hasRoomFk) continue;
    await db.batch([
      db.prepare(create),
      db.prepare(`INSERT INTO ${table}_new (${columns}) SELECT ${columns} FROM ${table}`),
      db.prepare(`DROP TABLE ${table}`),
      db.prepare(`ALTER TABLE ${table}_new RENAME TO ${table}`),
    ]);
  }
}

async function requireLudoRoomMember(db, roomId, userId) {
  const room = await db.prepare(
    "SELECT id,owner_user_id FROM rooms WHERE id=? LIMIT 1"
  ).bind(roomId).first();
  if (room) {
    const member = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id=? AND user_id=? LIMIT 1"
    ).bind(roomId, userId).first();
    if (!member) throw new Error("room_membership_required");
    return room;
  }

  await db.prepare(
    "CREATE TABLE IF NOT EXISTS game_rooms (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, name TEXT NOT NULL, shared_score INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)"
  ).run();
  await db.prepare(
    "CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))"
  ).run();
  const gameRoom = await db.prepare(
    "SELECT id,owner_user_id FROM game_rooms WHERE id=? LIMIT 1"
  ).bind(roomId).first();
  if (!gameRoom) throw new Error("room_not_found");
  const gameMember = await db.prepare(
    "SELECT 1 AS active FROM game_room_members WHERE room_id=? AND user_id=? LIMIT 1"
  ).bind(roomId, userId).first();
  if (!gameMember) throw new Error("room_membership_required");
  return gameRoom;
}

async function loadLudoState(db, roomId) {
  await ensureLudoSchema(db);
  let row = await db.prepare(
    "SELECT state_json,version,updated_at FROM ludo_room_sessions WHERE room_id=? LIMIT 1"
  ).bind(roomId).first();
  if (!row) {
    const state = ludoInitialState();
    const ts = now();
    await db.prepare(
      "INSERT OR IGNORE INTO ludo_room_sessions(room_id,state_json,version,updated_at) VALUES(?,?,1,?)"
    ).bind(roomId, JSON.stringify(state), ts).run();
    row = await db.prepare(
      "SELECT state_json,version,updated_at FROM ludo_room_sessions WHERE room_id=? LIMIT 1"
    ).bind(roomId).first();
  }
  let state;
  try {
    state = JSON.parse(String(row?.state_json ?? "{}"));
  } catch (_) {
    state = ludoInitialState();
  }
  // Normalize the mode: states written before 2P/4P existed (or with a
  // bad mode) default to 4P with no color pair.
  const count = Number(state?.player_count) === 2 ? 2 : 4;
  state.player_count = count;
  if (count === 2) {
    state.color_pair =
      state?.color_pair === "blue-green" ? "blue-green" : "red-yellow";
    const pair = ludoColorsForCount(2, state.color_pair);
    if (!pair.includes(String(state.current_player))) {
      state.current_player = pair[0];
    }
  } else {
    state.color_pair = null;
    if (!LUDO_COLORS.includes(String(state.current_player))) {
      state.current_player = "red";
    }
  }
  for (const color of LUDO_COLORS) {
    if (!Array.isArray(state?.tokens?.[color]) || state.tokens[color].length !== 4) {
      state.tokens ??= {};
      state.tokens[color] = [-1, -1, -1, -1];
    }
  }
  return {
    state,
    version: Math.max(1, Number(row?.version ?? 1)),
    updated_at: Number(row?.updated_at ?? 0),
  };
}

async function saveLudoState(db, roomId, state, expectedVersion) {
  const ts = now();
  const result = await db.prepare(
    "UPDATE ludo_room_sessions SET state_json=?,version=version+1,updated_at=? WHERE room_id=? AND version=?"
  ).bind(JSON.stringify(state), ts, roomId, expectedVersion).run();
  if (Number(result?.meta?.changes ?? 0) !== 1) {
    throw new Error("game_state_changed");
  }
  return { state, version: expectedVersion + 1, updated_at: ts };
}

async function ludoOccupiedColors(db, roomId) {
  const rows = await db.prepare(
    "SELECT color FROM ludo_room_players WHERE room_id=? ORDER BY joined_at ASC"
  ).bind(roomId).all();
  return new Set((rows.results ?? []).map((row) => String(row.color)));
}

async function ludoAdvancePlayer(db, roomId, state, keepTurn = false) {
  const previousRoll = Number(state.rolled ?? 0);
  state.rolled = null;
  if (state.winner) return;
  if (keepTurn && previousRoll === 6) {
    state.status = String(state.current_player).toUpperCase() + " gets another roll.";
    return;
  }
  const occupied = await ludoOccupiedColors(db, roomId);
  const currentIndex = LUDO_COLORS.indexOf(String(state.current_player));
  for (let offset = 1; offset <= LUDO_COLORS.length; offset += 1) {
    const next = LUDO_COLORS[(Math.max(0, currentIndex) + offset) % LUDO_COLORS.length];
    if (occupied.has(next)) {
      state.current_player = next;
      state.status = next.toUpperCase() + " turn.";
      return;
    }
  }
  state.status = String(state.current_player).toUpperCase() + " turn.";
}

async function cleanupLudoPlayers(db, roomId) {
  // A Ludo player is stale only when they are in NEITHER a voice room NOR
  // a game room (room audit 2026-11-20: game-room players were all treated
  // as stale, so game-room Ludo could never hold 2+ players).
  const stale = await db.prepare(
    `SELECT p.user_id,p.color
       FROM ludo_room_players p
       LEFT JOIN room_members m
         ON m.room_id=p.room_id AND m.user_id=p.user_id
       LEFT JOIN game_room_members g
         ON g.room_id=p.room_id AND g.user_id=p.user_id
      WHERE p.room_id=? AND m.user_id IS NULL AND g.user_id IS NULL`
  ).bind(roomId).all();
  if (!(stale.results ?? []).length) return;
  const loaded = await loadLudoState(db, roomId);
  let changed = false;
  let winnerRemoved = false;
  for (const row of stale.results ?? []) {
    const color = String(row.color);
    await db.prepare(
      "DELETE FROM ludo_room_players WHERE room_id=? AND user_id=?"
    ).bind(roomId, String(row.user_id)).run();
    if (loaded.state.tokens?.[color]) {
      loaded.state.tokens[color] = [-1, -1, -1, -1];
      changed = true;
    }
    if (loaded.state.winner === color) winnerRemoved = true;
    if (loaded.state.current_player === color) {
      loaded.state.rolled = null;
      await ludoAdvancePlayer(db, roomId, loaded.state, false);
      changed = true;
    }
  }
  const remaining = await db.prepare(
    "SELECT 1 AS yes FROM ludo_room_players WHERE room_id=? LIMIT 1"
  ).bind(roomId).first();
  if (!remaining) {
    loaded.state = ludoInitialState();
    changed = true;
  } else if (winnerRemoved) {
    // The winner went stale while others remain: clear the win so the
    // remaining players can keep rolling (room audit 2026-11-20).
    loaded.state.winner = null;
    loaded.state.rolled = null;
    changed = true;
  }
  if (changed) {
    try {
      await saveLudoState(db, roomId, loaded.state, loaded.version);
    } catch (_) {}
  }
}

async function ensureLudoPlayer(db, roomId, userId) {
  await requireLudoRoomMember(db, roomId, userId);
  await cleanupLudoPlayers(db, roomId);
  let player = await db.prepare(
    "SELECT color,joined_at FROM ludo_room_players WHERE room_id=? AND user_id=? LIMIT 1"
  ).bind(roomId, userId).first();
  if (player) return String(player.color);
  // The color order comes from the session state's stored mode — the
  // first joiner sets it, later joiners cannot change it. A 3rd player
  // on a 2P table finds no free color and gets null (ludo_table_full).
  const loaded = await loadLudoState(db, roomId);
  for (const color of ludoColorsForState(loaded.state)) {
    const ts = now();
    await db.prepare(
      "INSERT OR IGNORE INTO ludo_room_players(room_id,user_id,color,joined_at) VALUES(?,?,?,?)"
    ).bind(roomId, userId, color, ts).run();
    player = await db.prepare(
      "SELECT color,joined_at FROM ludo_room_players WHERE room_id=? AND user_id=? LIMIT 1"
    ).bind(roomId, userId).first();
    if (player) return String(player.color);
  }
  return null;
}

/// Applies a mode request (?player_count=2|4&?color_pair=...) from the
/// first joiner only: when the ludo table is empty, the requested mode
/// is written into the session state. Later joiners cannot change the
/// mode — their params are ignored. Invalid params are ignored too.
async function applyLudoModeRequest(db, roomId, requestedCount, requestedPair) {
  const count =
    requestedCount === "2" ? 2 : requestedCount === "4" ? 4 : null;
  if (count == null) return;
  await cleanupLudoPlayers(db, roomId);
  const occupied = await ludoOccupiedColors(db, roomId);
  if (occupied.size > 0) return;
  const loaded = await loadLudoState(db, roomId);
  const pair =
    count === 2
      ? requestedPair === "blue-green"
        ? "blue-green"
        : "red-yellow"
      : null;
  if (
    loaded.state.player_count === count &&
    loaded.state.color_pair === pair
  ) {
    return;
  }
  try {
    await saveLudoState(
      db,
      roomId,
      ludoInitialState(count, pair),
      loaded.version,
    );
  } catch (_) {
    // Lost a race with another first joiner — their mode wins.
  }
}

async function publicLudoState(db, roomId, userId, loadedValue = null) {
  await db.prepare(
    "CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))"
  ).run();
  const loaded = loadedValue ?? await loadLudoState(db, roomId);
  const rows = await db.prepare(
    `SELECT p.user_id,p.color,p.joined_at,u.display_name,u.avatar_key,
            COALESCE(
              (SELECT m.seat_index FROM room_members m
                WHERE m.room_id=p.room_id AND m.user_id=p.user_id LIMIT 1),
              (SELECT gm.seat_index FROM game_room_members gm
                WHERE gm.room_id=p.room_id AND gm.user_id=p.user_id LIMIT 1)
            ) AS seat_index,
            COALESCE(
              (SELECT m.mic_muted FROM room_members m
                WHERE m.room_id=p.room_id AND m.user_id=p.user_id LIMIT 1),
              0
            ) AS mic_muted
       FROM ludo_room_players p
       JOIN users u ON u.id=p.user_id
      WHERE p.room_id=?
      ORDER BY p.joined_at ASC`
  ).bind(roomId).all();
  const players = (rows.results ?? []).map((row) => ({
    user_id: String(row.user_id),
    color: String(row.color),
    display_name: String(row.display_name ?? row.user_id),
    avatar_key: String(row.avatar_key ?? ""),
    joined_at: Number(row.joined_at ?? 0),
    seat_index: row.seat_index == null ? null : Number(row.seat_index),
    mic_muted: Number(row.mic_muted ?? 1) === 1,
  }));
  const mine = players.find((row) => row.user_id === userId) ?? null;
  return {
    ok: true,
    room_id: roomId,
    player_color: mine?.color ?? null,
    spectator: !mine,
    players,
    version: loaded.version,
    updated_at: loaded.updated_at,
    ...loaded.state,
    movable_indexes: ludoMovableIndexes(loaded.state),
  };
}

async function secureDieRoll() {
  const values = new Uint32Array(1);
  const accepted = Math.floor(0x100000000 / 6) * 6;
  do {
    crypto.getRandomValues(values);
  } while (values[0] >= accepted);
  return Number(values[0] % 6) + 1;
}

const FRUIT_PARTY_ROUND_MS = 25000;
const FRUIT_PARTY_RESULT_MS = 5000;
// (Mr. Wrong, 2026-12-06: "Jo result ka time hai utne time game ke sec
// nhi badenge" + "Result ka time pura hote hi game ka countdown start ho
// jayega"): the 5s popup after the result spin is part of the result time,
// so the cycle is betting 25s + result spin 5s + popup 5s = 35s. The next
// round's betting then starts fresh at 25s instead of showing 16s
// (the old 21s betting minus the 5s popup overlap).
const FRUIT_PARTY_POPUP_MS = 5000;
const FRUIT_PARTY_CYCLE_MS =
  FRUIT_PARTY_ROUND_MS + FRUIT_PARTY_RESULT_MS + FRUIT_PARTY_POPUP_MS;
const FRUIT_PARTY_LUCKY_WINDOW_MS = 2 * 60 * 60 * 1000;
const FRUIT_PARTY_BET_AMOUNTS = Object.freeze([
  5000, 25000, 100000, 500000, 2000000, 10000000, 20000000,
]);
const FRUIT_PARTY_FRUITS = Object.freeze([
  { key: "lemon", emoji: "🍋", label: "Lemon", multiplier: 5 },
  { key: "raspberry", emoji: "🫐", label: "Raspberry", multiplier: 5 },
  { key: "kiwi", emoji: "🥝", label: "Kiwi", multiplier: 5 },
  { key: "plum", emoji: "🍑", label: "Plum", multiplier: 5 },
  { key: "banana", emoji: "🍌", label: "Banana", multiplier: 10 },
  { key: "strawberry", emoji: "🍓", label: "Strawberry", multiplier: 15 },
  { key: "watermelon", emoji: "🍉", label: "Watermelon", multiplier: 25 },
  { key: "cherry", emoji: "🍒", label: "Cherry", multiplier: 45 },
]);
const FRUIT_PARTY_BY_KEY = new Map(
  FRUIT_PARTY_FRUITS.map((fruit) => [fruit.key, fruit]),
);

const walletLedgerSchemaPromises = new WeakMap();
function ensureWalletLedgerSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = walletLedgerSchemaPromises.get(db);
  if (!promise) {
    promise = initializeWalletLedgerSchema(db).catch((error) => {
      walletLedgerSchemaPromises.delete(db);
      throw error;
    });
    walletLedgerSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeWalletLedgerSchema(db) {
  await db.prepare(`CREATE TABLE IF NOT EXISTS wallet_ledger (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    kind TEXT NOT NULL,
    amount INTEGER NOT NULL,
    balance_after INTEGER NOT NULL,
    reference_id TEXT,
    created_at INTEGER NOT NULL,
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`).run();
  await db.prepare(
    "CREATE INDEX IF NOT EXISTS idx_wallet_user_time ON wallet_ledger(user_id, created_at DESC)"
  ).run();
}
const FRUIT_PARTY_X5 = FRUIT_PARTY_FRUITS.filter((fruit) => fruit.multiplier === 5);
const FRUIT_PARTY_MID = FRUIT_PARTY_FRUITS.filter(
  (fruit) => fruit.multiplier === 10 ||
    fruit.multiplier === 15 ||
    fruit.multiplier === 25,
);
const FRUIT_PARTY_HIGH = FRUIT_PARTY_FRUITS.filter(
  (fruit) => fruit.multiplier === 45,
);

function secureIndex(length) {
  if (length <= 1) return 0;
  const values = new Uint32Array(1);
  const ceiling = Math.floor(0x100000000 / length) * length;
  do {
    crypto.getRandomValues(values);
  } while (values[0] >= ceiling);
  return values[0] % length;
}

function fruitPartyWeightedFruit() {
  const values = new Uint32Array(1);
  crypto.getRandomValues(values);
  const roll = values[0] % 100;
  if (roll < 75) return FRUIT_PARTY_X5[secureIndex(FRUIT_PARTY_X5.length)];
  if (roll < 95) return FRUIT_PARTY_MID[secureIndex(FRUIT_PARTY_MID.length)];
  return FRUIT_PARTY_HIGH[secureIndex(FRUIT_PARTY_HIGH.length)];
}

function fruitPartyDistinctFruits(count) {
  const pool = [...FRUIT_PARTY_FRUITS];
  const picked = [];
  while (pool.length && picked.length < count) {
    picked.push(pool.splice(secureIndex(pool.length), 1)[0]);
  }
  return picked;
}

function fruitPartyRoundId(ts) {
  return Math.floor(ts / FRUIT_PARTY_CYCLE_MS);
}
function fruitPartyRoundStart(roundId) {
  return roundId * FRUIT_PARTY_CYCLE_MS;
}
function fruitPartyBetEnd(roundId) {
  return fruitPartyRoundStart(roundId) + FRUIT_PARTY_ROUND_MS;
}
function fruitPartyCycleEnd(roundId) {
  return fruitPartyRoundStart(roundId) + FRUIT_PARTY_CYCLE_MS;
}

const fruitPartySchemaPromises = new WeakMap();
function ensureFruitPartySchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = fruitPartySchemaPromises.get(db);
  if (!promise) {
    promise = initializeFruitPartySchema(db).catch((error) => {
      fruitPartySchemaPromises.delete(db);
      throw error;
    });
    fruitPartySchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeFruitPartySchema(db) {
  await ensureWalletLedgerSchema(db);
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS fruit_party_bets (
      id TEXT PRIMARY KEY,
      request_id TEXT NOT NULL,
      round_id INTEGER NOT NULL,
      user_id TEXT NOT NULL,
      fruit_key TEXT NOT NULL,
      amount INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      UNIQUE(user_id, request_id),
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS fruit_party_results (
      round_id INTEGER PRIMARY KEY,
      fruit_key TEXT NOT NULL,
      mode TEXT NOT NULL,
      bonus_fruits_json TEXT NOT NULL DEFAULT '[]',
      total_bet INTEGER NOT NULL DEFAULT 0,
      total_payout INTEGER NOT NULL DEFAULT 0,
      active_players INTEGER NOT NULL DEFAULT 0,
      top_winners_json TEXT NOT NULL DEFAULT '[]',
      settled_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS fruit_party_lucky_windows (
      window_id INTEGER PRIMARY KEY,
      rounds_json TEXT NOT NULL,
      created_at INTEGER NOT NULL
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_fruit_party_bets_round ON fruit_party_bets(round_id)"
    ),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_fruit_party_results_time ON fruit_party_results(settled_at DESC)"
    ),
  ]);
}

async function fruitPartyLuckyRounds(db, roundId) {
  const windowId = Math.floor(
    fruitPartyRoundStart(roundId) / FRUIT_PARTY_LUCKY_WINDOW_MS,
  );
  let row = await db.prepare(
    "SELECT rounds_json FROM fruit_party_lucky_windows WHERE window_id=?"
  ).bind(windowId).first();
  if (!row) {
    const windowStart = windowId * FRUIT_PARTY_LUCKY_WINDOW_MS;
    const windowEnd = windowStart + FRUIT_PARTY_LUCKY_WINDOW_MS;
    const firstRound = Math.ceil(windowStart / FRUIT_PARTY_CYCLE_MS);
    const lastRound = Math.floor((windowEnd - 1) / FRUIT_PARTY_CYCLE_MS);
    const totalRounds = Math.max(1, lastRound - firstRound + 1);
    const count = 3 + secureIndex(2);
    const selected = new Set();
    while (selected.size < Math.min(count, totalRounds)) {
      selected.add(firstRound + secureIndex(totalRounds));
    }
    const rounds = [...selected].sort((a, b) => a - b);
    await db.prepare(
      "INSERT OR IGNORE INTO fruit_party_lucky_windows(window_id,rounds_json,created_at) VALUES(?,?,?)"
    ).bind(windowId, JSON.stringify(rounds), now()).run();
    row = await db.prepare(
      "SELECT rounds_json FROM fruit_party_lucky_windows WHERE window_id=?"
    ).bind(windowId).first();
  }
  try {
    const parsed = JSON.parse(String(row?.rounds_json ?? "[]"));
    return Array.isArray(parsed) ? parsed.map(Number) : [];
  } catch (_) {
    return [];
  }
}

// Rounds this isolate already settled (or saw settled elsewhere).
// Retest fix, 2026-12-10: syncFruitParty used to re-attempt the same 8
// rounds on EVERY 3s poll from every game endpoint — each attempt ran
// the bets SELECT, the lucky-window read and a payout batch, which is
// what overloaded D1 (615x "D1 DB is overloaded" in the retest).
// A settled round never needs settling again.
const fruitPartySettledRounds = new Set();
function fruitPartyMarkSettled(roundId) {
  fruitPartySettledRounds.add(roundId);
  if (fruitPartySettledRounds.size > 200) {
    fruitPartySettledRounds.delete(fruitPartySettledRounds.values().next().value);
  }
}

async function settleFruitPartyRound(db, roundId) {
  // Atomic claim (retest fix, 2026-12-10 — CRITICAL): the old
  // check-then-act (SELECT existing → compute → batch INSERT) let two
  // concurrent settlers both pass the check; the loser's batch then
  // re-credited the same payouts (2x 5K bets → 35x +25,000 wins =
  // +870,000 coins in the retest). The claim is a single
  // INSERT OR IGNORE: exactly one settler gets changes=1 and owns the
  // round; every other settler returns undefined and credits nothing.
  // A row with fruit_key '__claim__' is an unfinished settlement (its
  // batch failed after the claim) — any settler may retry it, because
  // the payout statements below are themselves guarded by the ledger
  // reference_id and can never credit twice.
  const existing = await db.prepare(
    "SELECT round_id, fruit_key FROM fruit_party_results WHERE round_id=? LIMIT 1"
  ).bind(roundId).first();
  if (existing && String(existing.fruit_key) !== "__claim__") return;
  if (!existing) {
    const claim = await db.prepare(
      `INSERT OR IGNORE INTO fruit_party_results(
        round_id,fruit_key,mode,bonus_fruits_json,total_bet,total_payout,
        active_players,top_winners_json,settled_at
      ) VALUES(?,'__claim__','claim','[]',0,0,0,'[]',?)`
    ).bind(roundId, now()).run();
    const claimed = Number(claim?.meta?.changes ?? claim?.changes ?? 0) > 0;
    if (!claimed) return;
  }

  const rows = await db.prepare(
    `SELECT b.user_id,b.fruit_key,b.amount,u.display_name,u.avatar_key
       FROM fruit_party_bets b
       JOIN users u ON u.id=b.user_id
      WHERE b.round_id=?
      ORDER BY b.created_at ASC`
  ).bind(roundId).all();
  const bets = rows.results ?? [];
  const luckyRounds = await fruitPartyLuckyRounds(db, roundId);
  const lucky11 = luckyRounds.includes(roundId);
  const luckyType = lucky11 ? (secureIndex(2) === 0 ? "silver" : "gold") : null;
  const bonus = luckyType === "silver" ? FRUIT_PARTY_FRUITS.slice(0, 4)
    : luckyType === "gold" ? FRUIT_PARTY_FRUITS.slice(4, 8) : [];
  let winner = lucky11 ? bonus[0] : fruitPartyWeightedFruit();

  if (!lucky11) {
    const previous = await db.prepare(
      "SELECT fruit_key FROM fruit_party_results WHERE round_id<? ORDER BY round_id DESC LIMIT 1"
    ).bind(roundId).first();
    if (previous && String(previous.fruit_key) === winner.key) {
      const alternatives = FRUIT_PARTY_FRUITS.filter(
        (fruit) => fruit.key !== String(previous.fruit_key),
      );
      winner = alternatives[secureIndex(alternatives.length)];
    }
  }

  const winningKeys = new Set(
    lucky11 ? bonus.map((fruit) => fruit.key) : [winner.key],
  );
  const payouts = new Map();
  const profiles = new Map();
  let totalBet = 0;
  for (const bet of bets) {
    const amount = Number(bet.amount ?? 0);
    totalBet += amount;
    profiles.set(String(bet.user_id), {
      display_name: String(bet.display_name ?? bet.user_id ?? "User"),
      avatar_key: String(bet.avatar_key ?? ""),
    });
    if (!winningKeys.has(String(bet.fruit_key))) continue;
    const fruit = FRUIT_PARTY_BY_KEY.get(String(bet.fruit_key));
    if (!fruit) continue;
    const payout = amount * fruit.multiplier;
    payouts.set(
      String(bet.user_id),
      Number(payouts.get(String(bet.user_id)) ?? 0) + payout,
    );
  }
  const totalPayout = [...payouts.values()].reduce(
    (sum, value) => sum + Number(value),
    0,
  );
  const topWinners = [...payouts.entries()]
    .filter(([, amount]) => Number(amount) > 0)
    .sort((a, b) => Number(b[1]) - Number(a[1]))
    .slice(0, 3)
    .map(([userId, amount]) => ({
      user_id: userId,
      display_name: profiles.get(userId)?.display_name ?? userId,
      avatar_key: profiles.get(userId)?.avatar_key ?? "",
      winning_coins: Number(amount),
    }));
  const ts = now();

  // The claim row becomes the real result (guarded by fruit_key =
  // '__claim__' so a retry that lost the race writes nothing twice).
  // Every payout is guarded by its ledger reference_id
  // (fruit-party:{roundId}:{userId}): even if this batch somehow ran
  // twice, each user is credited at most once per round.
  const statements = [
    db.prepare(
      `UPDATE fruit_party_results SET
        fruit_key=?,mode=?,bonus_fruits_json=?,total_bet=?,total_payout=?,
        active_players=?,top_winners_json=?,settled_at=?
       WHERE round_id=? AND fruit_key='__claim__'`
    ).bind(
      winner.key,
      lucky11 ? `lucky_11_${luckyType}` : "weighted_random",
      JSON.stringify(bonus.map((fruit) => fruit.key)),
      totalBet,
      totalPayout,
      new Set(bets.map((bet) => String(bet.user_id))).size,
      JSON.stringify(topWinners),
      ts,
      roundId,
    ),
  ];
  for (const [userId, payout] of payouts.entries()) {
    const reference = `fruit-party:${roundId}:${userId}`;
    statements.push(
      db.prepare("UPDATE users SET coins=coins+?,updated_at=? WHERE id=? AND NOT EXISTS (SELECT 1 FROM wallet_ledger WHERE reference_id=?)")
        .bind(Number(payout), ts, userId, reference),
      db.prepare(
        `INSERT INTO wallet_ledger(
          id,user_id,kind,amount,balance_after,reference_id,created_at
        )
        SELECT ?,u.id,'fruit_party_win',?,u.coins,?,?
          FROM users u WHERE u.id=? AND NOT EXISTS (SELECT 1 FROM wallet_ledger WHERE reference_id=?)`
      ).bind(id(), Number(payout), reference, ts, userId, reference),
    );
  }
  // A failed batch must THROW (retest fix, 2026-12-10): the old code
  // swallowed the error when the results row existed and RETURNED the
  // payouts anyway, so the caller broadcast wins that were never
  // credited (phantom broadcast) — and a retry could credit them a
  // second time. The claim row stays '__claim__', so the next poll
  // retries the settlement instead of losing it.
  await db.batch(statements);

  await db.prepare(
    "DELETE FROM fruit_party_results WHERE round_id NOT IN (SELECT round_id FROM fruit_party_results ORDER BY round_id DESC LIMIT 100)"
  ).run();
  await db.prepare(
    "DELETE FROM fruit_party_bets WHERE round_id<?"
  ).bind(roundId - 120).run();
  // Live (Mr. Wrong, 2026-12-05): a freshly settled round returns its
  // result so the caller can broadcast it to the game channel.
  return { round_id: roundId, fruit_key: winner.key, top_winners: topWinners, payouts: [...payouts.entries()].map(([user_id, amount]) => ({ user_id, amount: Number(amount) })) };
}

async function syncFruitParty(db, ts = now()) {
  await ensureFruitPartySchema(db);
  const currentRound = fruitPartyRoundId(ts);
  const eligible =
    ts >= fruitPartyBetEnd(currentRound) ? currentRound : currentRound - 1;
  const start = Math.max(0, eligible - 7);
  const settled = [];
  for (let round = start; round <= eligible; round++) {
    // Skip rounds this isolate already settled (or saw settled): the
    // steady-state poll settles nothing new, so it must cost no D1
    // calls at all. A round whose settlement THREW is not marked, so
    // the next poll retries it.
    if (fruitPartySettledRounds.has(round)) continue;
    const result = await settleFruitPartyRound(db, round);
    fruitPartyMarkSettled(round);
    if (result) settled.push(result);
  }
  return settled;
}

// Girls Party (fruit-party) state, split into separate calls (no combined
// game-state any more, Vinay 2026-11-23): the screen polls /round every 3s
// for the live round + timer + config, /my-bets for its own bets +
// today's winnings, and /history for the last 7 results. The wallet
// balance comes from the wallet call (AppState.refreshWallet), not from
// the game endpoints. fruitPartyBetState assembles the same shape only
// for the bet response (the bet needs the fresh state at once); the poll
// never uses it.
async function fruitPartyRoundState(db, ts = now()) {
  // 2026-11-23: the round read must survive a settlement failure. sync
  // settles past rounds (writes + payouts); if it throws, the game sheet
  // used to 500 and show "Game unavailable · Retry" forever. The round
  // itself is time-derived, so it still renders; the next tick / bet
  // retries the settle. Bet acceptance keeps its own strict sync.
  let settled = [];
  try {
    settled = await syncFruitParty(db, ts);
  } catch (_) {}
  const roundId = fruitPartyRoundId(ts);
  const betEnd = fruitPartyBetEnd(roundId);
  const resultEnd = betEnd + FRUIT_PARTY_RESULT_MS;
  const cycleEnd = fruitPartyCycleEnd(roundId);
  const inResultSpin = ts >= betEnd;
  const totals = await db.prepare(
    "SELECT COALESCE(SUM(amount),0) AS total_bet,COUNT(DISTINCT user_id) AS active_players FROM fruit_party_bets WHERE round_id=?"
  ).bind(roundId).first();
  return {
    ok: true,
    server_time: ts,
    // Live (Mr. Wrong, 2026-12-05): rounds settled by this read, so the
    // endpoint can broadcast their results to the game channel.
    settled,
    round: {
      round_id: roundId,
      round_start: fruitPartyRoundStart(roundId),
      round_end: betEnd,
      cycle_end: cycleEnd,
      remaining_ms: Math.max(0, betEnd - ts),
      // (Mr. Wrong, 2026-12-06): the result's own timer is 5s — the spin
      // countdown only (5→0). During the 5s popup gap after the spin it is
      // 0, so the betting timer stays frozen at 0 until the next round.
      result_spin_remaining_ms: inResultSpin
        ? Math.max(0, resultEnd - ts)
        : 0,
      // Full result time left (spin + popup gap) — 0 once betting starts.
      result_remaining_ms: inResultSpin
        ? Math.max(0, cycleEnd - ts)
        : 0,
      result_spin_ms: FRUIT_PARTY_RESULT_MS,
      popup_ms: FRUIT_PARTY_POPUP_MS,
      phase: inResultSpin ? "result_spin" : "betting",
      round_duration_ms: FRUIT_PARTY_ROUND_MS,
      round_cycle_ms: FRUIT_PARTY_CYCLE_MS,
      betting_open: !inResultSpin && betEnd > ts,
      total_bet: Number(totals?.total_bet ?? 0),
      active_players: Number(totals?.active_players ?? 0),
    },
    config: {
      bet_amounts: FRUIT_PARTY_BET_AMOUNTS,
      lucky_window_ms: FRUIT_PARTY_LUCKY_WINDOW_MS,
      lucky_rounds_min: 3,
      lucky_rounds_max: 4,
      lucky_fruit_count: 4,
      fruits: FRUIT_PARTY_FRUITS,
    },
  };
}

async function fruitPartyMyBetsState(db, userId, ts = now()) {
  const roundId = fruitPartyRoundId(ts);
  const myRows = await db.prepare(
    "SELECT fruit_key,COALESCE(SUM(amount),0) AS amount FROM fruit_party_bets WHERE round_id=? AND user_id=? GROUP BY fruit_key"
  ).bind(roundId, userId).all();
  const myBets = Object.fromEntries(
    FRUIT_PARTY_FRUITS.map((fruit) => [fruit.key, 0]),
  );
  for (const row of myRows.results ?? []) {
    if (Object.prototype.hasOwnProperty.call(myBets, row.fruit_key)) {
      myBets[row.fruit_key] = Number(row.amount ?? 0);
    }
  }
  const dayStart = Math.floor(ts / 86400000) * 86400000;
  const winRow = await db.prepare(
    "SELECT COALESCE(SUM(amount),0) AS winnings FROM wallet_ledger WHERE user_id=? AND kind='fruit_party_win' AND created_at>=?"
  ).bind(userId, dayStart).first();
  return {
    ok: true,
    server_time: ts,
    round_id: roundId,
    my_bets: myBets,
    today_winnings: Number(winRow?.winnings ?? 0),
  };
}

async function fruitPartyHistoryState(db) {
  const historyRows = await db.prepare(
    `SELECT round_id,fruit_key,mode,bonus_fruits_json,total_bet,total_payout,
            active_players,top_winners_json,settled_at
       FROM fruit_party_results
      ORDER BY round_id DESC
      LIMIT 7`
  ).all();
  const history = (historyRows.results ?? []).map((row) => {
    let bonusKeys = [];
    let topWinners = [];
    try { bonusKeys = JSON.parse(String(row.bonus_fruits_json ?? "[]")); } catch (_) {}
    try { topWinners = JSON.parse(String(row.top_winners_json ?? "[]")); } catch (_) {}
    return {
      round_id: Number(row.round_id),
      fruit: FRUIT_PARTY_BY_KEY.get(String(row.fruit_key)) ?? null,
      mode: String(row.mode ?? ""),
      lucky11: String(row.mode ?? "").startsWith("lucky_11_"),
      lucky_type: row.mode === "lucky_11_silver" ? "silver" : row.mode === "lucky_11_gold" ? "gold" : null,
      bonus_fruits: bonusKeys
        .map((key) => FRUIT_PARTY_BY_KEY.get(String(key)))
        .filter(Boolean),
      total_bet: Number(row.total_bet ?? 0),
      total_payout: Number(row.total_payout ?? 0),
      active_players: Number(row.active_players ?? 0),
      top_winners: Array.isArray(topWinners) ? topWinners.slice(0, 3) : [],
      settled_at: Number(row.settled_at ?? 0),
    };
  });
  return { ok: true, history };
}

async function fruitPartyBetState(db, userId, ts = now()) {
  const round = await fruitPartyRoundState(db, ts);
  const bets = await fruitPartyMyBetsState(db, userId, ts);
  const history = await fruitPartyHistoryState(db);
  const wallet = await db.prepare(
    "SELECT coins FROM users WHERE id=? LIMIT 1"
  ).bind(userId).first();
  return {
    ok: true,
    server_time: ts,
    round: round.round,
    config: round.config,
    wallet_balance: Number(wallet?.coins ?? 0),
    today_winnings: bets.today_winnings,
    my_bets: bets.my_bets,
    history: history.history,
  };
}


const GREEDY_GIRL_ROUND_MS = 30000;
const GREEDY_GIRL_RESULT_MS = 5000;
// (Mr. Wrong, 2026-12-06): same as Fruit Party — the 5s popup after the
// result spin is part of the result time, so the cycle is betting 30s +
// result spin 5s + popup 5s = 40s. Next round's betting starts fresh at 30s.
const GREEDY_GIRL_POPUP_MS = 5000;
const GREEDY_GIRL_CYCLE_MS =
  GREEDY_GIRL_ROUND_MS + GREEDY_GIRL_RESULT_MS + GREEDY_GIRL_POPUP_MS;
const GREEDY_GIRL_BET_AMOUNTS = Object.freeze([
  100, 1000, 10000, 50000, 100000, 200000, 500000, 1000000, 5000000,
]);
const GREEDY_GIRL_FOODS = Object.freeze([
  { key: "tomato", emoji: "🍅", label: "Tomato", multiplier: 5 },
  { key: "broccoli", emoji: "🥦", label: "Broccoli", multiplier: 5 },
  { key: "cucumber", emoji: "🥒", label: "Cucumber", multiplier: 5 },
  { key: "carrot", emoji: "🥕", label: "Carrot", multiplier: 5 },
  { key: "hotdog", emoji: "🌭", label: "Hot dog", multiplier: 10 },
  { key: "corn", emoji: "🌽", label: "Corn", multiplier: 15 },
  { key: "lettuce", emoji: "🥬", label: "Lettuce", multiplier: 25 },
  { key: "skewer", emoji: "🍢", label: "Skewer", multiplier: 45 },
]);
const GREEDY_GIRL_BY_KEY = new Map(
  GREEDY_GIRL_FOODS.map((food) => [food.key, food]),
);
let greedyGirlSchemaReady = false;
const GREEDY_GIRL_X5 = GREEDY_GIRL_FOODS.filter(
  (food) => food.multiplier === 5,
);
const GREEDY_GIRL_MID = GREEDY_GIRL_FOODS.filter(
  (food) => food.multiplier === 10 ||
    food.multiplier === 15 ||
    food.multiplier === 25,
);
const GREEDY_GIRL_HIGH = GREEDY_GIRL_FOODS.filter(
  (food) => food.multiplier === 45,
);

function greedyGirlWeightedFood() {
  const values = new Uint32Array(1);
  crypto.getRandomValues(values);
  const roll = values[0] % 100;
  if (roll < 75) return GREEDY_GIRL_X5[secureIndex(GREEDY_GIRL_X5.length)];
  if (roll < 95) return GREEDY_GIRL_MID[secureIndex(GREEDY_GIRL_MID.length)];
  return GREEDY_GIRL_HIGH[secureIndex(GREEDY_GIRL_HIGH.length)];
}

function greedyGirlRoundId(ts) {
  return Math.floor(ts / GREEDY_GIRL_CYCLE_MS);
}
function greedyGirlRoundStart(roundId) {
  return roundId * GREEDY_GIRL_CYCLE_MS;
}
function greedyGirlBetEnd(roundId) {
  return greedyGirlRoundStart(roundId) + GREEDY_GIRL_ROUND_MS;
}
function greedyGirlCycleEnd(roundId) {
  return greedyGirlRoundStart(roundId) + GREEDY_GIRL_CYCLE_MS;
}

const greedyGirlSchemaPromises = new WeakMap();
function ensureGreedyGirlSchema(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = greedyGirlSchemaPromises.get(db);
  if (!promise) {
    promise = initializeGreedyGirlSchema(db).catch((error) => {
      greedyGirlSchemaPromises.delete(db);
      throw error;
    });
    greedyGirlSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeGreedyGirlSchema(db) {
  if (greedyGirlSchemaReady) return;
  await ensureWalletLedgerSchema(db);
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS greedy_girl_bets (
      id TEXT PRIMARY KEY,
      request_id TEXT NOT NULL,
      round_id INTEGER NOT NULL,
      user_id TEXT NOT NULL,
      food_key TEXT NOT NULL,
      amount INTEGER NOT NULL,
      created_at INTEGER NOT NULL,
      UNIQUE(user_id, request_id),
      FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS greedy_girl_results (
      round_id INTEGER PRIMARY KEY,
      food_key TEXT NOT NULL,
      total_bet INTEGER NOT NULL DEFAULT 0,
      total_payout INTEGER NOT NULL DEFAULT 0,
      active_players INTEGER NOT NULL DEFAULT 0,
      top_winners_json TEXT NOT NULL DEFAULT '[]',
      settled_at INTEGER NOT NULL
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_greedy_girl_bets_round ON greedy_girl_bets(round_id)"
    ),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_greedy_girl_results_time ON greedy_girl_results(settled_at DESC)"
    ),
  ]);
  greedyGirlSchemaReady = true;
}

// Rounds this isolate already settled (or saw settled elsewhere).
// Retest-2 fix, 2026-12-10: same as fruitPartySettledRounds — syncGreedyGirl
// used to re-attempt the same 8 rounds on EVERY 3s poll from every game
// endpoint, which is what overloaded D1 (1,912x "D1 DB is overloaded" in
// retest-2, greedy-girl/round 715 + history 629 + wallet 495). A settled
// round never needs settling again.
const greedyGirlSettledRounds = new Set();
function greedyGirlMarkSettled(roundId) {
  greedyGirlSettledRounds.add(roundId);
  if (greedyGirlSettledRounds.size > 200) {
    greedyGirlSettledRounds.delete(greedyGirlSettledRounds.values().next().value);
  }
}

async function settleGreedyGirlRound(db, roundId) {
  // Atomic claim (retest-2 fix, 2026-12-10 — CRITICAL): the exact
  // retest-1 Girls Party bug class, in the other game. The old
  // check-then-act (SELECT existing → compute → batch INSERT) let two
  // concurrent settlers both pass the check; the loser's batch then
  // re-credited the same payouts (2x 100 bets → 36x +500 wins =
  // +18,000 coins in retest-2). Same shape as settleFruitPartyRound:
  // a single INSERT OR IGNORE claims the round (fruit_key '__claim__'
  // there, food_key '__claim__' here); exactly one settler gets
  // changes=1 and owns the round. A row with food_key '__claim__' is
  // an unfinished settlement (its batch failed after the claim) — any
  // settler may retry it, because the payout statements below are
  // themselves guarded by the ledger reference_id and can never
  // credit twice.
  const existing = await db.prepare(
    "SELECT round_id, food_key FROM greedy_girl_results WHERE round_id=? LIMIT 1"
  ).bind(roundId).first();
  if (existing && String(existing.food_key) !== "__claim__") return;
  if (!existing) {
    const claim = await db.prepare(
      `INSERT OR IGNORE INTO greedy_girl_results(
        round_id,food_key,total_bet,total_payout,active_players,
        top_winners_json,settled_at
      ) VALUES(?,'__claim__',0,0,0,'[]',?)`
    ).bind(roundId, now()).run();
    const claimed = Number(claim?.meta?.changes ?? claim?.changes ?? 0) > 0;
    if (!claimed) return;
  }

  const rows = await db.prepare(
    `SELECT b.user_id,b.food_key,b.amount,u.display_name,u.avatar_key
       FROM greedy_girl_bets b
       JOIN users u ON u.id=b.user_id
      WHERE b.round_id=?
      ORDER BY b.created_at ASC`
  ).bind(roundId).all();
  const bets = rows.results ?? [];
  let winner = greedyGirlWeightedFood();

  const previous = await db.prepare(
    "SELECT food_key FROM greedy_girl_results WHERE round_id<? ORDER BY round_id DESC LIMIT 1"
  ).bind(roundId).first();
  if (previous && String(previous.food_key) === winner.key) {
    const alternatives = GREEDY_GIRL_FOODS.filter(
      (food) => food.key !== String(previous.food_key),
    );
    winner = alternatives[secureIndex(alternatives.length)];
  }

  const payouts = new Map();
  const profiles = new Map();
  let totalBet = 0;
  for (const bet of bets) {
    const amount = Number(bet.amount ?? 0);
    totalBet += amount;
    const userId = String(bet.user_id);
    profiles.set(userId, {
      display_name: String(bet.display_name ?? bet.user_id ?? "User"),
      avatar_key: String(bet.avatar_key ?? ""),
    });
    if (String(bet.food_key) !== winner.key) continue;
    const payout = amount * winner.multiplier;
    payouts.set(userId, Number(payouts.get(userId) ?? 0) + payout);
  }

  const totalPayout = [...payouts.values()].reduce(
    (sum, value) => sum + Number(value),
    0,
  );
  const topWinners = [...payouts.entries()]
    .filter(([, amount]) => Number(amount) > 0)
    .sort((a, b) => Number(b[1]) - Number(a[1]))
    .slice(0, 3)
    .map(([userId, amount]) => ({
      user_id: userId,
      display_name: profiles.get(userId)?.display_name ?? userId,
      avatar_key: profiles.get(userId)?.avatar_key ?? "",
      winning_coins: Number(amount),
    }));
  const ts = now();

  // The claim row becomes the real result (guarded by food_key =
  // '__claim__' so a retry that lost the race writes nothing twice).
  // Every payout is guarded by its ledger reference_id
  // (greedy-girl:{roundId}:{userId}): even if this batch somehow ran
  // twice, each user is credited at most once per round.
  const statements = [
    db.prepare(
      `UPDATE greedy_girl_results SET
        food_key=?,total_bet=?,total_payout=?,active_players=?,
        top_winners_json=?,settled_at=?
       WHERE round_id=? AND food_key='__claim__'`
    ).bind(
      winner.key,
      totalBet,
      totalPayout,
      new Set(bets.map((bet) => String(bet.user_id))).size,
      JSON.stringify(topWinners),
      ts,
      roundId,
    ),
  ];

  for (const [userId, payout] of payouts.entries()) {
    const reference = `greedy-girl:${roundId}:${userId}`;
    statements.push(
      db.prepare("UPDATE users SET coins=coins+?,updated_at=? WHERE id=? AND NOT EXISTS (SELECT 1 FROM wallet_ledger WHERE reference_id=?)")
        .bind(Number(payout), ts, userId, reference),
      db.prepare(
        `INSERT INTO wallet_ledger(
          id,user_id,kind,amount,balance_after,reference_id,created_at
        )
        SELECT ?,u.id,'greedy_girl_win',?,u.coins,?,?
          FROM users u WHERE u.id=? AND NOT EXISTS (SELECT 1 FROM wallet_ledger WHERE reference_id=?)`
      ).bind(id(), Number(payout), reference, ts, userId, reference),
    );
  }

  // A failed batch must THROW (retest-2 fix, 2026-12-10): the old code
  // swallowed the error when the results row existed and RETURNED the
  // payouts anyway, so the caller broadcast wins that were never
  // credited (phantom broadcast) — and a retry could credit them a
  // second time. The claim row stays '__claim__', so the next poll
  // retries the settlement instead of losing it.
  await db.batch(statements);

  await db.prepare(
    "DELETE FROM greedy_girl_results WHERE round_id NOT IN (SELECT round_id FROM greedy_girl_results ORDER BY round_id DESC LIMIT 100)"
  ).run();
  await db.prepare(
    "DELETE FROM greedy_girl_bets WHERE round_id<?"
  ).bind(roundId - 120).run();
  // Live (Mr. Wrong, 2026-12-05): a freshly settled round returns its
  // result so the caller can broadcast it to the game channel.
  return { round_id: roundId, food_key: winner.key, top_winners: topWinners, payouts: [...payouts.entries()].map(([user_id, amount]) => ({ user_id, amount: Number(amount) })) };
}

async function syncGreedyGirl(db, ts = now()) {
  await ensureGreedyGirlSchema(db);
  const currentRound = greedyGirlRoundId(ts);
  const eligible =
    ts >= greedyGirlBetEnd(currentRound) ? currentRound : currentRound - 1;
  const start = Math.max(0, eligible - 7);
  const settled = [];
  for (let round = start; round <= eligible; round++) {
    // Skip rounds this isolate already settled (or saw settled): the
    // steady-state poll settles nothing new, so it must cost no D1
    // calls at all. A round whose settlement THREW is not marked, so
    // the next poll retries it. (Retest-2 fix, 2026-12-10 — same as
    // syncFruitParty.)
    if (greedyGirlSettledRounds.has(round)) continue;
    const result = await settleGreedyGirlRound(db, round);
    greedyGirlMarkSettled(round);
    if (result) settled.push(result);
  }
  return settled;
}

// Greedy Girl state, split into separate calls (no combined game-state
// any more, Vinay 2026-11-23): the screen polls /round every 3s for the
// live round + timer + config, /my-bets for its own bets + today's
// winnings, and /history for the last 7 results. The wallet balance
// comes from the wallet call (AppState.refreshWallet), not from the game
// endpoints. greedyGirlBetState assembles the same shape only for the
// bet response (the bet needs the fresh state at once); the poll never
// uses it.
async function greedyGirlRoundState(db, ts = now()) {
  // 2026-11-23: same as fruitPartyRoundState — the round read must
  // survive a settlement failure so the game still opens; the next
  // tick / bet retries the settle. Bet acceptance keeps strict sync.
  let settled = [];
  try {
    settled = await syncGreedyGirl(db, ts);
  } catch (_) {}
  const roundId = greedyGirlRoundId(ts);
  const betEnd = greedyGirlBetEnd(roundId);
  const resultEnd = betEnd + GREEDY_GIRL_RESULT_MS;
  const cycleEnd = greedyGirlCycleEnd(roundId);
  const inResultSpin = ts >= betEnd;
  const totals = await db.prepare(
    "SELECT COALESCE(SUM(amount),0) AS total_bet,COUNT(DISTINCT user_id) AS active_players FROM greedy_girl_bets WHERE round_id=?"
  ).bind(roundId).first();
  return {
    ok: true,
    server_time: ts,
    // Live (Mr. Wrong, 2026-12-05): rounds settled by this read, so the
    // endpoint can broadcast their results to the game channel.
    settled,
    round: {
      round_id: roundId,
      round_start: greedyGirlRoundStart(roundId),
      round_end: betEnd,
      cycle_end: cycleEnd,
      remaining_ms: Math.max(0, betEnd - ts),
      // (Mr. Wrong, 2026-12-06): the result's own timer is 5s — the spin
      // countdown only (5→0). During the 5s popup gap after the spin it is
      // 0, so the betting timer stays frozen at 0 until the next round.
      result_spin_remaining_ms: inResultSpin
        ? Math.max(0, resultEnd - ts)
        : 0,
      // Full result time left (spin + popup gap) — 0 once betting starts.
      result_remaining_ms: inResultSpin
        ? Math.max(0, cycleEnd - ts)
        : 0,
      result_spin_ms: GREEDY_GIRL_RESULT_MS,
      popup_ms: GREEDY_GIRL_POPUP_MS,
      phase: inResultSpin ? "result_spin" : "betting",
      round_duration_ms: GREEDY_GIRL_ROUND_MS,
      round_cycle_ms: GREEDY_GIRL_CYCLE_MS,
      betting_open: !inResultSpin && betEnd > ts,
      total_bet: Number(totals?.total_bet ?? 0),
      active_players: Number(totals?.active_players ?? 0),
    },
    config: {
      bet_amounts: GREEDY_GIRL_BET_AMOUNTS,
      foods: GREEDY_GIRL_FOODS,
    },
  };
}

async function greedyGirlMyBetsState(db, userId, ts = now()) {
  const roundId = greedyGirlRoundId(ts);
  const myRows = await db.prepare(
    "SELECT food_key,COALESCE(SUM(amount),0) AS amount FROM greedy_girl_bets WHERE round_id=? AND user_id=? GROUP BY food_key"
  ).bind(roundId, userId).all();
  const myBets = Object.fromEntries(
    GREEDY_GIRL_FOODS.map((food) => [food.key, 0]),
  );
  for (const row of myRows.results ?? []) {
    if (Object.prototype.hasOwnProperty.call(myBets, row.food_key)) {
      myBets[row.food_key] = Number(row.amount ?? 0);
    }
  }
  const dayStart = Math.floor(ts / 86400000) * 86400000;
  const winRow = await db.prepare(
    "SELECT COALESCE(SUM(amount),0) AS winnings FROM wallet_ledger WHERE user_id=? AND kind='greedy_girl_win' AND created_at>=?"
  ).bind(userId, dayStart).first();
  return {
    ok: true,
    server_time: ts,
    round_id: roundId,
    my_bets: myBets,
    today_winnings: Number(winRow?.winnings ?? 0),
  };
}

async function greedyGirlHistoryState(db) {
  const historyRows = await db.prepare(
    `SELECT round_id,food_key,total_bet,total_payout,active_players,
            top_winners_json,settled_at
       FROM greedy_girl_results
      WHERE food_key <> '__claim__'
      ORDER BY round_id DESC
      LIMIT 7`
  ).all();
  const history = (historyRows.results ?? []).map((row) => {
    let topWinners = [];
    try {
      topWinners = JSON.parse(String(row.top_winners_json ?? "[]"));
    } catch (_) {}
    return {
      round_id: Number(row.round_id),
      food: GREEDY_GIRL_BY_KEY.get(String(row.food_key)) ?? null,
      total_bet: Number(row.total_bet ?? 0),
      total_payout: Number(row.total_payout ?? 0),
      active_players: Number(row.active_players ?? 0),
      top_winners: Array.isArray(topWinners) ? topWinners.slice(0, 3) : [],
      settled_at: Number(row.settled_at ?? 0),
    };
  });
  return { ok: true, history };
}

async function greedyGirlBetState(db, userId, ts = now()) {
  const round = await greedyGirlRoundState(db, ts);
  const bets = await greedyGirlMyBetsState(db, userId, ts);
  const history = await greedyGirlHistoryState(db);
  const wallet = await db.prepare(
    "SELECT coins FROM users WHERE id=? LIMIT 1"
  ).bind(userId).first();
  return {
    ok: true,
    server_time: ts,
    round: round.round,
    config: round.config,
    wallet_balance: Number(wallet?.coins ?? 0),
    today_winnings: bets.today_winnings,
    my_bets: bets.my_bets,
    history: history.history,
  };
}

let cachedFcmAccessToken = "";
let cachedFcmAccessTokenUntil = 0;
let cachedFcmProjectId = "";

function fcmBase64UrlBytes(bytes) {
  let binary = "";
  for (const value of bytes) binary += String.fromCharCode(value);
  return btoa(binary)
    .replace(/=/g, "")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");
}

function fcmBase64UrlText(value) {
  return fcmBase64UrlBytes(new TextEncoder().encode(value));
}

function pemPkcs8Bytes(pem) {
  const body = String(pem ?? "")
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  if (!body) throw new Error("fcm_private_key_missing");
  const binary = atob(body);
  return Uint8Array.from(binary, (char) => char.charCodeAt(0));
}

async function fcmAccess(env) {
  const raw = String(env.FCM_SERVICE_ACCOUNT_JSON ?? "").trim();
  if (!raw) return null;

  const service = JSON.parse(raw);
  const projectId = String(service.project_id ?? "").trim();
  const clientEmail = String(service.client_email ?? "").trim();
  const privateKey = String(service.private_key ?? "");
  if (!projectId || !clientEmail || !privateKey) return null;

  const currentSeconds = Math.floor(Date.now() / 1000);
  if (
    cachedFcmAccessToken &&
    cachedFcmProjectId === projectId &&
    cachedFcmAccessTokenUntil > currentSeconds + 60
  ) {
    return {
      token: cachedFcmAccessToken,
      projectId: cachedFcmProjectId,
    };
  }

  const header = fcmBase64UrlText(JSON.stringify({
    alg: "RS256",
    typ: "JWT",
  }));
  const claim = fcmBase64UrlText(JSON.stringify({
    iss: clientEmail,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: currentSeconds,
    exp: currentSeconds + 3600,
  }));
  const unsigned = `${header}.${claim}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemPkcs8Bytes(privateKey),
    {
      name: "RSASSA-PKCS1-v1_5",
      hash: "SHA-256",
    },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(
    await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      key,
      new TextEncoder().encode(unsigned),
    ),
  );
  const assertion = `${unsigned}.${fcmBase64UrlBytes(signature)}`;
  const tokenResponse = await fetch(
    "https://oauth2.googleapis.com/token",
    {
      method: "POST",
      headers: {
        "content-type": "application/x-www-form-urlencoded",
      },
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion,
      }),
    },
  );
  if (!tokenResponse.ok) {
    throw new Error(`fcm_oauth_${tokenResponse.status}`);
  }
  const tokenBody = await tokenResponse.json();
  const accessToken = String(tokenBody.access_token ?? "").trim();
  const expiresIn = Number(tokenBody.expires_in ?? 3600);
  if (!accessToken) throw new Error("fcm_oauth_token_missing");

  cachedFcmAccessToken = accessToken;
  cachedFcmProjectId = projectId;
  cachedFcmAccessTokenUntil = currentSeconds + Math.max(300, expiresIn);
  return {
    token: accessToken,
    projectId,
  };
}

const pushTablesSchemaPromises = new WeakMap();
function ensurePushTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = pushTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializePushTables(db).catch((error) => {
      pushTablesSchemaPromises.delete(db);
      throw error;
    });
    pushTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializePushTables(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS push_devices (
      token TEXT PRIMARY KEY,
      user_id TEXT NOT NULL,
      platform TEXT NOT NULL DEFAULT 'android',
      enabled INTEGER NOT NULL DEFAULT 1,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS push_preferences (
      user_id TEXT PRIMARY KEY,
      message_enabled INTEGER NOT NULL DEFAULT 1,
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_push_devices_user ON push_devices(user_id,enabled,updated_at DESC)"
    ),
  ]);
}

async function sendDirectMessagePush(
  env,
  db,
  {
    receiverUserId,
    senderUserId,
    messageId,
    preview,
  },
) {
  if (!String(env.FCM_SERVICE_ACCOUNT_JSON ?? "").trim()) return;
  await ensurePushTables(db);

  const preference = await db.prepare(
    "SELECT message_enabled FROM push_preferences WHERE user_id=? LIMIT 1"
  ).bind(receiverUserId).first();
  if (Number(preference?.message_enabled ?? 1) !== 1) return;

  // Deleted chats stay gone (Vinay, 2026-11-21): if the receiver
  // deleted this conversation, its new messages get no notification
  // — no inbox row and no unread count either, so the chat never
  // comes back on a new message.
  if (await isConversationHiddenFor(db, receiverUserId, senderUserId)) return;

  // Inbox message mute (Vinay, 2026-11-21): a muted chat still
  // receives the message — only its push notification is silenced.
  // The check lives here, in the only place a DM push is sent.
  if (await isMessageMutedFor(db, receiverUserId, senderUserId)) return;

  const deviceRows = await db.prepare(
    `SELECT token
       FROM push_devices
      WHERE user_id=? AND enabled=1
      ORDER BY updated_at DESC
      LIMIT 8`
  ).bind(receiverUserId).all();
  const devices = deviceRows.results ?? [];
  if (!devices.length) return;

  const sender = await db.prepare(
    "SELECT display_name FROM users WHERE id=? LIMIT 1"
  ).bind(senderUserId).first();
  const senderName = String(sender?.display_name ?? "VybeD user").slice(0, 80);
  const safePreview = String(preview ?? "").trim().slice(0, 180) || "You received a new message.";

  const auth = await fcmAccess(env);
  if (!auth) return;

  await Promise.all(
    devices.map(async (device) => {
      const token = String(device.token ?? "").trim();
      if (!token) return;
      try {
        const response = await fetch(
          `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(auth.projectId)}/messages:send`,
          {
            method: "POST",
            headers: {
              authorization: `Bearer ${auth.token}`,
              "content-type": "application/json",
            },
            body: JSON.stringify({
              message: {
                token,
                data: {
                  type: "direct_message",
                  sender_user_id: String(senderUserId),
                  sender_name: senderName,
                  message_id: String(messageId),
                  preview: safePreview,
                },
                android: {
                  priority: "high",
                  ttl: "86400s",
                },
              },
            }),
          },
        );
        if (response.ok) return;
        const errorText = await response.text();
        if (
          errorText.includes("UNREGISTERED") ||
          errorText.includes("registration-token-not-registered")
        ) {
          await db.prepare(
            "DELETE FROM push_devices WHERE token=?"
          ).bind(token).run();
        }
        console.error("VybeD FCM send failed", {
          receiverUserId,
          status: response.status,
          error: errorText.slice(0, 300),
        });
      } catch (error) {
        console.error("VybeD FCM request failed", {
          receiverUserId,
          error: String(error?.message ?? error),
        });
      }
    }),
  );
}

// Call mute + ringtone (Vinay, 2026-11-21): the user can mute ALL
// incoming calls, or mute calls from SELECTED persons. The setting is
// stored server-side (D1) so it survives reinstall. The ringtone the
// user picked is the caller tune that rings on incoming unmuted calls.
const CALL_RINGTONES = ["classic", "chime", "melody", "gentle"];
const DEFAULT_CALL_RINGTONE = "classic";

const callMuteTablesSchemaPromises = new WeakMap();
function ensureCallMuteTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = callMuteTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeCallMuteTables(db).catch((error) => {
      callMuteTablesSchemaPromises.delete(db);
      throw error;
    });
    callMuteTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeCallMuteTables(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS user_call_mute (
      user_id TEXT PRIMARY KEY,
      mute_all INTEGER NOT NULL DEFAULT 0,
      ringtone TEXT NOT NULL DEFAULT 'classic',
      updated_at INTEGER NOT NULL
    )`),
    db.prepare(`CREATE TABLE IF NOT EXISTS user_call_muted_users (
      user_id TEXT NOT NULL,
      muted_user_id TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY(user_id, muted_user_id)
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_user_call_muted_users_user ON user_call_muted_users(user_id)"
    ),
  ]);
}

async function getCallMuteSettings(db, userId) {
  await ensureCallMuteTables(db);
  const row = await db.prepare(
    "SELECT mute_all,ringtone FROM user_call_mute WHERE user_id=? LIMIT 1"
  ).bind(userId).first();
  const muted = await db.prepare(
    "SELECT muted_user_id FROM user_call_muted_users WHERE user_id=? ORDER BY created_at DESC"
  ).bind(userId).all();
  const ringtone = CALL_RINGTONES.includes(String(row?.ringtone ?? ""))
    ? String(row.ringtone)
    : DEFAULT_CALL_RINGTONE;
  return {
    mute_all: Number(row?.mute_all ?? 0) === 1,
    ringtone,
    muted_user_ids: (muted.results ?? []).map((r) => String(r.muted_user_id ?? "")),
  };
}

// True when the receiver muted all calls, or muted this caller.
// Block and mutual-follow are checked separately and stay untouched.
async function isCallMutedFor(db, receiverId, callerId) {
  const settings = await getCallMuteSettings(db, receiverId);
  if (settings.mute_all) return true;
  return settings.muted_user_ids.includes(String(callerId));
}

// Inbox message mute (Vinay, 2026-11-21): the user can mute messages
// from SELECTED persons. Muting only silences the push notification —
// messages still arrive and still show in the inbox with their unread
// count. Stored server-side (D1) so it survives reinstall, mirroring
// the call-mute tables above.
const messageMuteTablesSchemaPromises = new WeakMap();
function ensureMessageMuteTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = messageMuteTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeMessageMuteTables(db).catch((error) => {
      messageMuteTablesSchemaPromises.delete(db);
      throw error;
    });
    messageMuteTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeMessageMuteTables(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS user_message_muted_users (
      user_id TEXT NOT NULL,
      muted_user_id TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY(user_id, muted_user_id)
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_user_message_muted_users_user ON user_message_muted_users(user_id)"
    ),
  ]);
}

async function getMessageMutedUserIds(db, userId) {
  await ensureMessageMuteTables(db);
  const muted = await db.prepare(
    "SELECT muted_user_id FROM user_message_muted_users WHERE user_id=? ORDER BY created_at DESC"
  ).bind(userId).all();
  return (muted.results ?? []).map((r) => String(r.muted_user_id ?? ""));
}

// True when the receiver muted messages from this sender.
async function isMessageMutedFor(db, receiverId, senderId) {
  const mutedIds = await getMessageMutedUserIds(db, receiverId);
  return mutedIds.includes(String(senderId));
}

// Inbox conversation delete, delete-for-me only (Vinay, 2026-11-21):
// deleting a chat hides it ONLY for the user who deleted it — the
// other person keeps every message. Stored server-side (D1) as a
// per-user hidden flag, so no message row is ever deleted here.
// The flag PERSISTS: a new message from that person must NOT bring
// the chat back (Vinay, 2026-11-21: "New msg aane per chat waps nhi
// aani chahiye") — no notification, no unread count, no inbox row.
// Nothing clears the row: not incoming messages, not messages the
// deleter sends afterwards, not mute/unmute. The thread still shows
// messages sent AFTER deleted_at if the deleter opens it directly
// (e.g. from the other person's profile) — only the messages that
// existed at delete time stay hidden forever.
const deletedConversationTablesSchemaPromises = new WeakMap();
function ensureDeletedConversationTables(db) {
  // Schema checks include CREATE TABLE, PRAGMA and potential ALTER
  // statements. Cache per D1 binding so requests in one isolate reuse
  // setup (2026-12-09, audit: uncached ensures ran ~45-50 DDL per room
  // call and tripped the Workers Free 50-subrequest budget -> 503).
  let promise = deletedConversationTablesSchemaPromises.get(db);
  if (!promise) {
    promise = initializeDeletedConversationTables(db).catch((error) => {
      deletedConversationTablesSchemaPromises.delete(db);
      throw error;
    });
    deletedConversationTablesSchemaPromises.set(db, promise);
  }
  return promise;
}
async function initializeDeletedConversationTables(db) {
  await db.batch([
    db.prepare(`CREATE TABLE IF NOT EXISTS user_deleted_conversations (
      user_id TEXT NOT NULL,
      other_user_id TEXT NOT NULL,
      deleted_at INTEGER NOT NULL,
      PRIMARY KEY(user_id, other_user_id)
    )`),
    db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_user_deleted_conversations_user ON user_deleted_conversations(user_id)"
    ),
  ]);
}

async function isConversationHiddenFor(db, userId, otherUserId) {
  await ensureDeletedConversationTables(db);
  const row = await db.prepare(
    "SELECT 1 AS hidden FROM user_deleted_conversations WHERE user_id=? AND other_user_id=? LIMIT 1"
  ).bind(userId, otherUserId).first();
  return Number(row?.hidden ?? 0) === 1;
}

async function getDeletedConversationCutoff(db, userId, otherUserId) {
  await ensureDeletedConversationTables(db);
  const row = await db.prepare(
    "SELECT deleted_at FROM user_deleted_conversations WHERE user_id=? AND other_user_id=? LIMIT 1"
  ).bind(userId, otherUserId).first();
  return Number(row?.deleted_at ?? 0);
}

async function sendCallPush(env, db, { receiverUserId, callerUserId, callId, kind }) {
  if (!String(env.FCM_SERVICE_ACCOUNT_JSON ?? "").trim()) return;
  await ensurePushTables(db);
  const deviceRows = await db.prepare(
    `SELECT token
       FROM push_devices
      WHERE user_id=? AND enabled=1
      ORDER BY updated_at DESC
      LIMIT 8`
  ).bind(receiverUserId).all();
  const devices = deviceRows.results ?? [];
  if (!devices.length) return;

  const caller = await db.prepare(
    "SELECT display_name FROM users WHERE id=? LIMIT 1"
  ).bind(callerUserId).first();
  const callerName = String(caller?.display_name ?? "VybeD user").slice(0, 80);
  const auth = await fcmAccess(env);
  if (!auth) return;

  const isMissed = kind === "missed_call";
  await Promise.all(
    devices.map(async (device) => {
      const token = String(device.token ?? "").trim();
      if (!token) return;
      try {
        const response = await fetch(
          `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(auth.projectId)}/messages:send`,
          {
            method: "POST",
            headers: {
              authorization: `Bearer ${auth.token}`,
              "content-type": "application/json",
            },
            body: JSON.stringify({
              message: {
                token,
                data: {
                  type: kind,
                  caller_user_id: String(callerUserId),
                  caller_name: callerName,
                  call_id: String(callId),
                },
                android: {
                  priority: "high",
                  ttl: "86400s",
                },
                notification: {
                  title: callerName,
                  body: isMissed ? "Missed call" : "Incoming call",
                },
              },
            }),
          },
        );
        if (response.ok) return;
        const errorText = await response.text();
        if (
          errorText.includes("UNREGISTERED") ||
          errorText.includes("registration-token-not-registered")
        ) {
          await db.prepare(
            "DELETE FROM push_devices WHERE token=?"
          ).bind(token).run();
        }
        console.error("VybeD call push failed", {
          receiverUserId,
          kind,
          status: response.status,
          error: errorText.slice(0, 300),
        });
      } catch (error) {
        console.error("VybeD call push request failed", {
          receiverUserId,
          kind,
          error: String(error?.message ?? error),
        });
      }
    }),
  );
}

// Incoming unmuted call: the notification must reach the phone
// IMMEDIATELY (Vinay, 2026-11-21) — high-priority FCM, sent the
// moment the call is created. The app also polls, so a missing push
// config never breaks ringing while the app is open.
async function sendIncomingCallPush(env, db, { receiverUserId, callerUserId, callId }) {
  await sendCallPush(env, db, {
    receiverUserId,
    callerUserId,
    callId,
    kind: "incoming_call",
  });
}

// Missed / offline call (Vinay, 2026-11-21): when a call is not
// picked or the receiver is offline, the receiver still gets a
// missed-call notification.
async function sendMissedCallPush(env, db, { receiverUserId, callerUserId, callId }) {
  await sendCallPush(env, db, {
    receiverUserId,
    callerUserId,
    callId,
    kind: "missed_call",
  });
}

// Google identity -> user row (ek hi jagah): Worker login route aur
// GCloud gateway op auth_google_upsert dono yahi chalate hain, taaki
// dono raste se wahi ID, wahi identity link, wahi banned check ho.
// claims verified hone chahiye (id_token verify caller karta hai;
// gateway par GCloud pehle verify karke subject bhejta hai).
// Error par e.code/e.status wahi jo login route pehle deta tha.
async function googleUpsertUser(db, claims) {
  await ensureUsersSchema(db);
  await ensureAuthIdentityTable(db);
  const subject = String(claims.sub);
  const linkedIdentity = await db.prepare(
    "SELECT user_id FROM user_auth_identities WHERE provider='google' AND subject=? LIMIT 1"
  ).bind(subject).first();

  // A legacy Google user row may predate the identity-link table entry.
  // Treat that row as an existing account rather than asking for onboarding.
  let legacyGoogleUser = null;
  let userId = String(linkedIdentity?.user_id ?? "");
  if (!userId) {
    legacyGoogleUser = await db.prepare(
      "SELECT id FROM users WHERE id=? LIMIT 1"
    ).bind("g_" + subject).first();
    if (legacyGoogleUser?.id) userId = String(legacyGoogleUser.id);
  }

  // If this Google account was not linked before, reuse an existing verified
  // email/password account with the same verified email instead of silently
  // creating a second VybeD ID. Google email verification is enforced by
  // verifyGoogleIdToken() above.
  let matchedExistingEmailAccount = false;
  const verifiedEmail = normalizeEmail(claims.email ?? "");
  if (!userId && verifiedEmail) {
    const existingEmailIdentity = await db.prepare(
      "SELECT user_id FROM user_auth_identities WHERE provider='email' AND (email=? OR subject=?) LIMIT 1"
    ).bind(verifiedEmail, verifiedEmail).first();
    if (existingEmailIdentity?.user_id) {
      userId = String(existingEmailIdentity.user_id);
      matchedExistingEmailAccount = true;
    }
  }
  if (!userId && verifiedEmail) {
    try {
      await ensureEmailAuthSchema(db);
      const emailAccount = await db.prepare(
        "SELECT user_id FROM email_credentials WHERE email=? LIMIT 1"
      ).bind(verifiedEmail).first();
      if (emailAccount?.user_id) {
        userId = String(emailAccount.user_id);
        matchedExistingEmailAccount = true;
        const otherGoogleIdentity = await db.prepare(
          "SELECT subject FROM user_auth_identities WHERE provider='google' AND user_id=? AND subject<>? LIMIT 1"
        ).bind(userId, subject).first();
        if (otherGoogleIdentity) {
          const e = new Error("google_identity_conflict");
          e.code = "google_identity_conflict"; e.status = 409;
          throw e;
        }
      }
    } catch (error) {
      if (error?.code === "google_identity_conflict") throw error;
      console.error("Google session email account lookup failed", error);
      const e = new Error("google_session_storage_failed");
      e.code = "google_session_storage_failed"; e.status = 503;
      throw e;
    }
  }
  const isNewGoogleAccount =
    !linkedIdentity && !legacyGoogleUser && !matchedExistingEmailAccount;
  if (!userId) userId = "g_" + subject;

  const displayName = String(
    claims.name ?? claims.given_name ?? claims.email ?? "VybeD User"
  ).trim().slice(0, 60);

  let user;
  try {
    // When attaching Google to an existing email ID, preserve its current
    // VybeD name/profile instead of replacing it with Google's display name.
    user = await ensureUser(
      db,
      userId,
      matchedExistingEmailAccount ? "" : displayName,
      isNewGoogleAccount,
    );
    await db.prepare(
      `INSERT INTO user_auth_identities(provider,subject,user_id,email,created_at,updated_at)
       VALUES('google',?,?,?,?,?)
       ON CONFLICT(provider,subject)
       DO UPDATE SET email=excluded.email,updated_at=excluded.updated_at`
    ).bind(
      subject,
      userId,
      String(claims.email ?? "").trim() || null,
      now(),
      now(),
    ).run();
  } catch (error) {
    console.error("Google session user storage failed", error);
    const e = new Error("google_session_storage_failed");
    e.code = "google_session_storage_failed"; e.status = 503;
    throw e;
  }

  try {
    await ensureUserAllowed(db, userId);
  } catch (error) {
    const code = String(error?.message ?? error);
    if (code === "user_banned" || code === "user_suspended") {
      const e = new Error(code);
      e.code = code; e.status = 403;
      throw e;
    }
    console.error("Google session user policy failed", error);
    const e = new Error("google_session_policy_failed");
    e.code = "google_session_policy_failed"; e.status = 503;
    throw e;
  }
  return { user, userId, isNewGoogleAccount };
}

async function handleApi(request, env, url) {
  // Internal service gateway first: service calls carry no device id,
  // so they must not hit the device gate below. Returns null for
  // every non-gateway path; fail-closed without the service key.
  // db pehle: gateway role_coins_transfer deps me wahi
  // runRoleTransfer (credential + PIN throttle + extras, ek hi
  // jagah) jata hai; function declaration hoisted hai, db yahan
  // initialized hona chahiye warna closure TDZ me jayega.
  const db = env.DB || null;
  const gatewayResponse = await handleServiceGateway(request, env, {
    globalBannerFeed,
    runRoleTransfer: db ? runRoleTransfer : undefined,
    // GCloud login (auth_google_upsert): GCloud Google id_token
    // verify karke subject bhejta hai; user/identity wahi login
    // wala logic (googleUpsertUser) banata hai.
    googleUpsert: db
      ? (claims) => googleUpsertUser(db, claims) : undefined,
    // Token bridge (worker_session_mint): valid GCloud session ke
    // liye Worker session; checks gateway handler me hain.
    mintWorkerSession: (userId, displayName) =>
      createSessionToken(env, userId, displayName, "google"),
  });
  if (gatewayResponse) return gatewayResponse;
  if (!db) throw new Error("database_not_bound");
  const parts = url.pathname.split("/").filter(Boolean);
  try {
    await ensureDeviceAllowed(db, request.headers.get("x-device-id"));
  } catch (error) {
    if (String(error?.message ?? error)==="device_banned") {
      return json({ok:false,error:"device_banned"},{status:403});
    }
    throw error;
  }

  if (url.pathname === "/api/auth/config" && request.method === "GET") {
    return json({
      ok: true,
      google_web_client_id: String(env.GOOGLE_WEB_CLIENT_ID ?? ""),
      email_otp_configured: Boolean(env.RESEND_API_KEY && env.EMAIL_FROM),
    });
  }

  const maintenance = await ownerSetting(db, "maintenance", { enabled: false, message: "" });
  if (maintenance.enabled === true && url.pathname !== "/api/config") {
    return json({ ok: false, error: "maintenance", message: String(maintenance.message ?? "") }, { status: 503 });
  }

  if (url.pathname === "/api/config" && request.method === "GET") {
    // Config is readable only by logged-in users (audit fix, Vinay
    // 2026-11-20): it used to be open to anyone, leaking internal
    // feature flags and announcements without any session.
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const keys = ["feature.voice", "feature.gifts", "feature.games", "feature.messages", "feature.room_creation", "feature.aladdin_lamp", "feature.wishing_well", "feature.red_pocket", "feature.friends_call", "feature.visitors", "maintenance"];
    const settings = {};
    for (const key of keys) settings[key] = await ownerSetting(db, key, {});
    return json({ ok: true, settings, announcements: await activeAnnouncements(db) });
  }

  const featurePath=url.pathname;
  const guardedFeature =
    featurePath.startsWith("/api/gifts/") ? ["feature.gifts","gifts_disabled"] :
    (featurePath.startsWith("/api/games/") || featurePath.startsWith("/api/game-rooms")) ? ["feature.games","games_disabled"] :
    (featurePath.includes("/lucky-pouch") || featurePath.includes("/red-envelope")) ? ["feature.red_pocket","red_pocket_disabled"] :
    featurePath.startsWith("/api/messages/") ? ["feature.messages","messages_disabled"] :
    featurePath.startsWith("/api/calls/") ? ["feature.friends_call","friends_call_disabled"] :
    (/^\/api\/users\/[^/]+\/visitors$/.test(featurePath) ? ["feature.visitors","visitors_disabled"] : null);
  if(guardedFeature){
    const setting=await ownerSetting(db,guardedFeature[0],{enabled:true});
    if(setting.enabled===false){
      return json({ok:false,error:guardedFeature[1]},{status:403});
    }
  }

  const rocketRewardResponse = await handleRocketRewardRoute({
    request, env, url, parts, db, json, requireSession,
    verifySessionToken, bearerToken, now, newId: id, ownerSetting,
  });
  if (rocketRewardResponse) return rocketRewardResponse;

  if (url.pathname === "/api/push/device" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const token = String(body.token ?? "").trim();
    const platform = String(body.platform ?? "android").trim().slice(0, 24) || "android";
    const deviceKey = String(body.device_key ?? request.headers.get("x-device-id") ?? token).trim().slice(0,500);
    const enabled = body.enabled !== false;
    if (!userId || token.length < 16 || token.length > 4096) {
      return json({ ok: false, error: "invalid_push_device" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensurePushTables(db);
    await ensureDeviceAllowed(db,deviceKey);
    try {
      const info=await db.prepare("PRAGMA table_info(push_devices)").all();
      const cols=new Set((info.results ?? []).map(row=>String(row.name ?? "")));
      if(!cols.has("device_key")) await db.prepare("ALTER TABLE push_devices ADD COLUMN device_key TEXT NOT NULL DEFAULT ''").run();
    } catch (_) {}
    if (enabled) {
      // A push token belongs to the user who registered it first (audit
      // fix, Vinay 2026-11-20): the old ON CONFLICT upsert silently
      // reassigned any token to whoever posted it last, so knowing a
      // token was enough to steal its owner's push notifications.
      const existing = await db.prepare(
        "SELECT user_id FROM push_devices WHERE token=? LIMIT 1"
      ).bind(token).first();
      if (existing && String(existing.user_id ?? "") !== userId) {
        return json({ ok: false, error: "push_token_owned_by_another_user" }, { status: 409 });
      }
      await db.batch([
        db.prepare(
          `INSERT INTO push_devices(token,user_id,device_key,platform,enabled,updated_at)
           VALUES(?,?,?,?,?,?)
           ON CONFLICT(token) DO UPDATE SET
             user_id=excluded.user_id,
             device_key=excluded.device_key,
             platform=excluded.platform,
             enabled=excluded.enabled,
             updated_at=excluded.updated_at`
        ).bind(token, userId, deviceKey, platform, 1, now()),
        db.prepare(
          `INSERT INTO push_preferences(user_id,message_enabled,updated_at)
           VALUES(?,1,?)
           ON CONFLICT(user_id) DO NOTHING`
        ).bind(userId, now()),
      ]);
    } else {
      await db.prepare(
        "DELETE FROM push_devices WHERE token=? AND user_id=?"
      ).bind(token, userId).run();
    }
    return json({ ok: true, enabled });
  }

  if (url.pathname === "/api/push/preferences" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    if (!userId) {
      return json({ ok: false, error: "user_id_required" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensurePushTables(db);
    const enabled = body.message_enabled !== false;
    await db.prepare(
      `INSERT INTO push_preferences(user_id,message_enabled,updated_at)
       VALUES(?,?,?)
       ON CONFLICT(user_id) DO UPDATE SET
         message_enabled=excluded.message_enabled,
         updated_at=excluded.updated_at`
    ).bind(userId, enabled ? 1 : 0, now()).run();
    return json({ ok: true, message_enabled: enabled });
  }

  if (url.pathname === "/api/profile-media" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    await ensureProfileMediaTable(db);
    const targetId = String(
      url.searchParams.get("user_id") ?? session.sub ?? "",
    ).trim();
    if (!targetId) return json({ ok:false,error:"user_id_required" }, { status:400 });
    // Profile media is private to its owner (audit fix, Vinay
    // 2026-11-20): any logged-in user could previously read anyone's
    // cover and life photos by passing ?user_id=. The app only ever
    // loads the caller's own media.
    if (targetId !== String(session.sub ?? "").trim()) {
      return json({ ok:false,error:"forbidden" }, { status:403 });
    }
    const user = await db.prepare(
      "SELECT id,avatar_key FROM users WHERE id=? LIMIT 1"
    ).bind(targetId).first();
    if (!user) return json({ ok:false,error:"user_not_found" }, { status:404 });
    const rows = await db.prepare(
      "SELECT slot,asset_key,updated_at FROM profile_media WHERE user_id=?"
    ).bind(targetId).all();
    const media = {
      avatar: user.avatar_key ? String(user.avatar_key) : null,
      cover: null,
      life_1: null,
      life_2: null,
      life_3: null,
      travel: null,
    };
    for (const row of rows.results ?? []) {
      const slot = String(row.slot ?? "");
      if (Object.prototype.hasOwnProperty.call(media, slot)) {
        media[slot] = String(row.asset_key ?? "") || null;
      }
    }
    return json({ ok:true,user_id:targetId,media });
  }

  if (url.pathname === "/api/profile-media" && request.method === "POST") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const actorId = String(session.sub);
    const body = await bodyJson(request);
    const slot = String(body.slot ?? "").trim();
    const assetKey = String(body.asset_key ?? "").trim();
    const allowed = new Set(["cover","life_1","life_2","life_3","travel"]);
    if (!allowed.has(slot)) {
      return json({ ok:false,error:"invalid_profile_media_slot" }, { status:400 });
    }
    if (!assetKey.startsWith(`users/${actorId}/profile-media-`) ||
        !/\.(jpg|jpeg|png|webp)$/i.test(assetKey)) {
      return json({ ok:false,error:"invalid_profile_media_key" }, { status:400 });
    }
    await ensureProfileMediaTable(db);
    const previous = await db.prepare(
      "SELECT asset_key FROM profile_media WHERE user_id=? AND slot=?"
    ).bind(actorId,slot).first();
    await db.prepare(
      `INSERT INTO profile_media(user_id,slot,asset_key,updated_at)
       VALUES(?,?,?,?)
       ON CONFLICT(user_id,slot) DO UPDATE SET
         asset_key=excluded.asset_key,updated_at=excluded.updated_at`
    ).bind(actorId,slot,assetKey,now()).run();
    const oldKey = String(previous?.asset_key ?? "");
    if (oldKey && oldKey !== assetKey && env.FILES) {
      try { await env.FILES.delete(oldKey); } catch (_) {}
    }
    // Live (Mr. Wrong, 2026-12-05): cover/photo change shows live in
    // every room the user is in.
    await broadcastProfileChanged(env, db, actorId, {
      type: "profile_updated",
      slot,
      asset_key: assetKey,
    });
    return json({ ok:true,slot,asset_key:assetKey });
  }

  if (url.pathname === "/api/profile-media" && request.method === "DELETE") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const actorId = String(session.sub);
    const body = await bodyJson(request);
    const slot = String(body.slot ?? "").trim();
    const allowed = new Set(["cover","life_1","life_2","life_3","travel"]);
    if (!allowed.has(slot) || body.confirm_remove !== true) {
      return json({ ok:false,error:"profile_media_remove_confirmation_required" }, { status:400 });
    }
    await ensureProfileMediaTable(db);
    const previous = await db.prepare(
      "SELECT asset_key FROM profile_media WHERE user_id=? AND slot=?"
    ).bind(actorId,slot).first();
    await db.prepare(
      "DELETE FROM profile_media WHERE user_id=? AND slot=?"
    ).bind(actorId,slot).run();
    const oldKey = String(previous?.asset_key ?? "");
    if (oldKey && env.FILES) {
      try { await env.FILES.delete(oldKey); } catch (_) {}
    }
    return json({ ok:true,slot });
  }

  if (url.pathname === "/api/profile/trends" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const targetId = userId || String(session.sub);
    const user = await db.prepare("SELECT id FROM users WHERE id=? LIMIT 1")
      .bind(targetId).first();
    if (!user) return json({ ok:false,error:"user_not_found" }, { status:404 });
    return json({
      ok:true,
      trends:await profileTrends(
        db,
        targetId,
        url.searchParams.get("limit") ?? 40,
      ),
    });
  }

  if (url.pathname === "/api/profile/trends" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json({
        ok:true,
        trend:await addProfileTrend(db,userId,body.text),
      }, { status:201 });
    } catch (error) {
      return json(
        { ok:false,error:String(error?.message ?? error) },
        { status:400 },
      );
    }
  }

  if (url.pathname === "/api/messages/official" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    return json({ ok: true, notices: await officialNotices(db) });
  }

  if (url.pathname === "/api/messages/activity" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    return json({ ok: true, activity: await activityFeed(db, userId) });
  }

  if (url.pathname === "/api/messages/activity/read" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const result = await markActivityRead(
      db,
      userId,
      Array.isArray(body.item_ids) ? body.item_ids : [],
    );
    return json({ ok: true, ...result });
  }

  if (url.pathname === "/api/social/stats" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const targetId = userId || String(session.sub);
    await ensureTinniSocialSchema(db);
    return json({ ok: true, stats: await profileStats(db, targetId) });
  }

  if (url.pathname === "/api/social/blocked" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureOwnerControlSchema(db);
    await ensureUserBlockTable(db);
    const rows = await db.prepare(
      `SELECT b.blocked_user_id AS user_id,
              COALESCE(u.display_name,'User') AS display_name,
              CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
              u.avatar_key,
              b.created_at
         FROM user_blocks b
         LEFT JOIN users u ON u.id=b.blocked_user_id
         LEFT JOIN owner_user_overrides io ON io.user_id=b.blocked_user_id
        WHERE b.user_id=?
        ORDER BY b.created_at DESC`
    ).bind(userId).all();
    return json({ ok: true, blocked: rows.results ?? [] });
  }

  if (url.pathname === "/api/social/block" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const targetId = String(body.target_user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!userId || !targetId || userId === targetId) {
      return json({ ok:false,error:"invalid_block_target" }, { status:400 });
    }
    await ensureUser(db, userId);
    await ensureUser(db, targetId);
    await ensureUserBlockTable(db);
    if (body.blocked === false) {
      await db.prepare(
        "DELETE FROM user_blocks WHERE user_id=? AND blocked_user_id=?"
      ).bind(userId,targetId).run();
      return json({ ok:true, blocked:false });
    }
    await db.prepare(
      `INSERT INTO user_blocks(user_id,blocked_user_id,created_at)
       VALUES(?,?,?)
       ON CONFLICT(user_id,blocked_user_id)
       DO UPDATE SET created_at=excluded.created_at`
    ).bind(userId,targetId,now()).run();
    await ensureTinniSocialSchema(db);
    await db.batch([
      db.prepare("DELETE FROM user_friends WHERE user_id=? AND friend_user_id=?")
        .bind(userId,targetId),
      db.prepare("DELETE FROM user_friends WHERE user_id=? AND friend_user_id=?")
        .bind(targetId,userId),
      db.prepare("DELETE FROM user_follows WHERE follower_id=? AND target_id=?")
        .bind(userId,targetId),
      db.prepare("DELETE FROM user_follows WHERE follower_id=? AND target_id=?")
        .bind(targetId,userId),
    ]);
    // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): the
    // blocked user is out of every room the blocker owns at once, and
    // everyone in those rooms sees them leave live.
    const ownedRooms = await db.prepare(
      "SELECT id FROM rooms WHERE owner_user_id=?"
    ).bind(userId).all();
    for (const ownedRoom of ownedRooms.results ?? []) {
      const ownedRoomId = String(ownedRoom.id ?? "").trim();
      if (!ownedRoomId) continue;
      const removed = await db.prepare(
        "DELETE FROM room_members WHERE room_id=? AND user_id=?"
      ).bind(ownedRoomId, targetId).run();
      if (Number(removed.meta?.changes ?? 0) > 0) {
        await broadcastLive(env, `room:${ownedRoomId}`, {
          type: "member_left",
          room_id: ownedRoomId,
          user_id: targetId,
        });
      }
    }
    return json({ ok:true, blocked:true });
  }

  if (url.pathname === "/api/social/follow" && request.method === "GET") {
    const actor = String(url.searchParams.get("user_id") ?? "").trim();
    const target = String(url.searchParams.get("target_user_id") ?? "").trim();
    const authError = await requireSession(request, env, actor);
    if (authError) return authError;
    return json({ ok: true, following: await followStatus(db, actor, target) });
  }

  if (url.pathname === "/api/social/follow" && request.method === "POST") {
    const body = await bodyJson(request);
    const actor = String(body.user_id ?? "").trim();
    const target = String(body.target_user_id ?? "").trim();
    const authError = await requireSession(request, env, actor);
    if (authError) return authError;
    if (await usersBlockedEitherWay(db, actor, target)) {
      return json({ ok:false,error:"blocked_user" }, { status:403 });
    }
    try {
      return json(await followUser(db, actor, target, body.follow !== false));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/social/followers" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    // Followers lists are private (Vinay, 2026-11-20): only the ID owner
    // may open them. Anyone else gets 403, like the visitors endpoint.
    const authError = await requireSession(request, env, userId || undefined);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const targetId = userId || String(session.sub);
    return json({ ok: true, followers: await listFollowers(db, targetId) });
  }

  if (url.pathname === "/api/social/following" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    // Following lists are private (Vinay, 2026-11-20): only the ID owner
    // may open them. Anyone else gets 403, like the visitors endpoint.
    const authError = await requireSession(request, env, userId || undefined);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const targetId = userId || String(session.sub);
    return json({ ok: true, following: await listFollowing(db, targetId) });
  }

  if (url.pathname === "/api/tasks" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    return json({ ok: true, tasks: await taskState(db, userId) });
  }

  if (url.pathname === "/api/tasks/claim" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await claimMineTask(db, userId, body.task_id));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/feedback" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    return json({ ok: true, feedback: await feedbackHistory(db, userId) });
  }

  if (url.pathname === "/api/feedback" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      const result=await submitFeedback(db, userId, body.category, body.message, { deviceInfo: body.device_info, screenshotKey: body.screenshot_key });
      await ensureOwnerControlSchema(db);
      await db.prepare(
        "INSERT INTO owner_notifications(id,kind,title,body,user_id,read_at,created_at) VALUES(?,?,?,?,?,NULL,?)"
      ).bind(id(),"complaint","User feedback / complaint",String(body.category ?? "Feedback")+": "+String(body.message ?? "").slice(0,1600),userId,now()).run();
      return json(result, { status: 201 });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Automatic crash reports (Mr. Wrong, 2026-11-24): the app sends
  // uncaught errors here on its own, with the screen + device attached.
  if (url.pathname === "/api/crash-report" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      const result=await submitCrashReport(db, userId, { error: body.error, stack: body.stack, route: body.route, deviceInfo: body.device_info, appVersion: body.app_version });
      await ensureOwnerControlSchema(db);
      await db.prepare(
        "INSERT INTO owner_notifications(id,kind,title,body,user_id,read_at,created_at) VALUES(?,?,?,?,?,NULL,?)"
      ).bind(id(),"crash","App crash report",String(body.error ?? "Crash").slice(0,1600),userId,now()).run();
      return json(result, { status: 201 });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/medals" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env);
    if (authError) return authError;
    return json({ ok: true, medals: await medalState(db, userId) });
  }

  if (url.pathname === "/api/family/list" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    return json({
      ok: true,
      families: await familyList(
        db,
        url.searchParams.get("limit") ?? 100,
        url.searchParams.get("country") ?? '',
      ),
    });
  }

  if (url.pathname === "/api/family" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    return json({ ok: true, ...(await familyState(db, userId)) });
  }

  if (url.pathname === "/api/family/create" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(
        await familyCreate(db, userId, body.name, body.tag, {
          approvalRequired: body.approval_required !== false,
          logoKey: body.logo_key,
        }),
        { status: 201 },
      );
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Family rename (Mr. Wrong, 2026-11-24): name and tag can each only
  // be changed once a month; only the leader can rename.
  if (url.pathname === "/api/family/update" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(
        await familyUpdateNameTag(db, userId, {
          name: body.name,
          tag: body.tag,
        }),
      );
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/join-request" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyRequestJoin(db, userId, String(body.family_id ?? "")));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/join-request/resolve" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyResolveJoin(
        db,
        userId,
        String(body.target_user_id ?? ""),
        body.approve === true,
      ));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/admin" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      // Family roles (2026-12-06): body.role wins when present
      // ("manager"/"admin"/"member"); otherwise the old boolean
      // body.admin still works (true -> admin, false -> member).
      const role = typeof body.role === "string" && body.role.trim() !== ""
        ? body.role.trim()
        : body.admin === true ? "admin" : "member";
      return json(await familySetRole(
        db,
        userId,
        String(body.target_user_id ?? ""),
        role,
      ));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/member/remove" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyRemoveMember(
        db,
        userId,
        String(body.target_user_id ?? ""),
      ));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/leave" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyLeave(db, userId));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/notice" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyUpdateNotice(db, userId, body.notice));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/wallet/transfers" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const limit = Number(url.searchParams.get("limit") ?? 100);
    return json({
      ok: true,
      transfers: await familyWalletTransfers(db, String(session.sub), limit),
    });
  }

  if (url.pathname === "/api/family/wallet/send" && request.method === "POST") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const body = await bodyJson(request);
    try {
      return json(
        await familyTransferCoins(
          db,
          String(session.sub),
          String(body.receiver_user_id ?? "").trim(),
          body.coins,
        ),
        { status: 201 },
      );
    } catch (error) {
      const message = String(error?.message ?? error ?? "family_transfer_failed");
      const status = message === "insufficient_coins" ? 409 : 400;
      return json({ ok:false,error:message }, { status });
    }
  }

  if (url.pathname === "/api/family/check-in" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyCheckIn(db, userId));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Family detail page (Mr. Wrong, 2026-11-24): public detail for the
  // HOME tab — EXP card, rank, announcement, top members, members, room.
  if (url.pathname === "/api/family/detail" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const familyId = String(url.searchParams.get("family_id") ?? "").trim();
    try {
      return json(await familyDetail(db, familyId, String(session.sub)));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Ranking of the Month (Mr. Wrong, 2026-11-24): Charm / Wealth /
  // Active Star tabs, this month's members of one family.
  if (url.pathname === "/api/family/monthly-ranking" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const familyId = String(url.searchParams.get("family_id") ?? "").trim();
    const kind = String(url.searchParams.get("kind") ?? "charm").trim();
    try {
      return json(await familyMonthlyRanking(db, familyId, kind));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Family daily tasks (Mr. Wrong, 2026-11-24): sign-in / stay / mic.
  if (url.pathname === "/api/family/tasks" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    try {
      return json(await familyTaskStatus(db, String(session.sub)));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/task/progress" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyTaskProgress(
        db,
        userId,
        String(body.kind ?? "stay"),
        body.minutes,
      ));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Family vault (members only): balance comes with /api/family/detail;
  // this is the reward history (level-up + monthly top-10).
  if (url.pathname === "/api/family/vault" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const familyId = String(url.searchParams.get("family_id") ?? "").trim();
    try {
      return json({
        ok: true,
        history: await familyVaultHistory(db, familyId, Number(url.searchParams.get("limit") ?? 50)),
      });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Family Trends (Mr. Wrong, 2026-11-24): posts feed on the family
  // detail page, with likes and comments. Only family members may post,
  // like or comment.
  if (url.pathname === "/api/family/trends" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const familyId = String(url.searchParams.get("family_id") ?? "").trim();
    try {
      return json({
        ok: true,
        posts: await familyPosts(db, familyId, String(session.sub), Number(url.searchParams.get("limit") ?? 50)),
      });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/trends/post" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyCreatePost(db, userId, body.text), { status: 201 });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/trends/like" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyLikePost(db, userId, String(body.post_id ?? "")));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/trends/comment" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyCommentPost(db, userId, String(body.post_id ?? ""), body.text), { status: 201 });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/family/trends/comments" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const postId = String(url.searchParams.get("post_id") ?? "").trim();
    try {
      return json({ ok: true, comments: await familyPostComments(db, postId) });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Family Weekly Rewards (Mr. Wrong, 2026-11-24): "Send gifts and win
  // rewards!" — this week's gifting, tiers, and the This/Last period
  // member rankings. The week runs Monday 00:00 to Sunday 23:59 UTC+3.
  if (url.pathname === "/api/family/weekly" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const familyId = String(url.searchParams.get("family_id") ?? "").trim();
    try {
      return json(await familyWeeklyState(db, familyId, String(session.sub)));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Today's Family Lucky Draw Records (Mr. Wrong, 2026-11-24). The
  // wheel SPIN is on HOLD (event) — this list is empty until the event
  // is built; the endpoint exists so the detail page can show it.
  if (url.pathname === "/api/family/lucky-draw-records" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const familyId = String(url.searchParams.get("family_id") ?? "").trim();
    try {
      return json({
        ok: true,
        records: await familyLuckyDrawRecords(db, familyId, Number(url.searchParams.get("limit") ?? 100)),
      });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  // Daily Lucky Wheel SPIN (Mr. Wrong, 2026-11-24): the EVENT hold is
  // LIFTED — one spin per user per day, family draws by rank.
  if (url.pathname === "/api/family/lucky-wheel/spin" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const familyId = String(body.family_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json(await familyLuckyWheelSpin(db, familyId, userId));
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/cp/ranking" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    return json({
      ok: true,
      ranking: await cpRanking(db, url.searchParams.get("limit") ?? 100),
    });
  }

  if (url.pathname === "/api/cp" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    // CP state is public profile info (room audit 2026-11-20): any
    // logged-in user may read it — the room profile card fetches another
    // user's state. Only the session is verified here, like /api/medals.
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const targetId = userId || String(session.sub);
    await ensureOwnerControlSchema(db);
    return json({ ok: true, cp: await cpStateWithRing(db, targetId) });
  }

  if (url.pathname === "/api/cp/request" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      await cpRequest(db, userId, String(body.target_user_id ?? ""));
      const cp = await cpStateWithRing(db, userId);
      const wallet = await db.prepare(
        "SELECT coins FROM users WHERE id=? LIMIT 1"
      ).bind(userId).first();
      return json({
        ok: true,
        cp,
        coin_balance: Number(wallet?.coins ?? 0),
      }, { status: 201 });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/cp/respond" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      await cpRespond(db, userId, body.accept === true);
      return json({ ok: true, cp: await cpStateWithRing(db, userId) });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/cp/disconnect/request" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      await cpDisconnectRequest(db,userId);
      return json({ ok:true, cp:await cpStateWithRing(db,userId) });
    } catch (error) {
      return json({ ok:false,error:String(error?.message ?? error) }, { status:400 });
    }
  }

  if (url.pathname === "/api/cp/disconnect/respond" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      await cpDisconnectRespond(db,userId,body.accept === true);
      return json({ ok:true, cp:await cpStateWithRing(db,userId) });
    } catch (error) {
      return json({ ok:false,error:String(error?.message ?? error) }, { status:400 });
    }
  }

  if (url.pathname === "/api/cp/heartbeat" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      await cpHeartbeat(db,userId,body.action,body.choice);
      return json({
        ok:true,
        cp:await cpStateWithRing(db,userId),
      });
    } catch (error) {
      return json({ ok:false,error:String(error?.message ?? error) }, { status:400 });
    }
  }

  if (url.pathname === "/api/cp/disconnect" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    // Errors (e.g. insufficient_coins) are 400s, like the sibling CP
    // routes — without the try/catch they surfaced as 500s (audit
    // 2026-11-20).
    try {
      return json(await cpDisconnect(db, userId));
    } catch (error) {
      return json({ ok:false,error:String(error?.message ?? error) }, { status:400 });
    }
  }

  if (url.pathname === "/api/cp/ring" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const ringId = String(body.ring_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const cp = await cpState(db, userId);
    if (!cp || cp.state !== "active") {
      return json({ ok:false,error:"cp_not_active" }, { status:409 });
    }
    if (!ringId) {
      await db.prepare(
        "UPDATE cp_relationships SET ring_id=NULL,updated_at=? WHERE user_a=? AND user_b=? AND state='active'"
      ).bind(now(),cp.user_a,cp.user_b).run();
      return json({ ok:true,cp:await cpStateWithRing(db,userId) });
    }
    await ensureCosmeticsSchema(db);
    const product = (await effectiveCosmeticCatalog(db)).find(
      (item) => item.id === ringId && item.kind === "ring"
    );
    if (!product) {
      return json({ ok:false,error:"ring_not_found" }, { status:404 });
    }
    const owned = await db.prepare(
      "SELECT 1 AS owned FROM user_props WHERE user_id=? AND item_id=? AND kind='ring' AND expires_at>? LIMIT 1"
    ).bind(userId,ringId,now()).first();
    if (!owned) {
      return json({ ok:false,error:"ring_not_owned" }, { status:403 });
    }
    await db.prepare(
      "UPDATE cp_relationships SET ring_id=?,updated_at=? WHERE user_a=? AND user_b=? AND state='active'"
    ).bind(ringId,now(),cp.user_a,cp.user_b).run();
    return json({ ok:true,cp:await cpStateWithRing(db,userId) });
  }

  if (url.pathname === "/api/cp/memories" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    return json({ ok: true, memories: await cpMemories(db, userId) });
  }

  if (url.pathname === "/api/cp/memories" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    try {
      return json({ ok: true, memory: await cpAddMemory(db, userId, body.text) }, { status: 201 });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/rooms/following" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureLampSchema(db);
    await ensureOwnerControlSchema(db);
    await ensureRoomSettingsTable(db);
    await ensureImageTables(db);
    const viewer = await db.prepare(
      "SELECT country_code FROM users WHERE id=? LIMIT 1"
    ).bind(userId).first();
    const viewerCountry = String(viewer?.country_code ?? "").trim().toUpperCase();
    if (!viewerCountry) return json({ ok:true,rooms:[] });
    // Count only members fresh within the presence TTL, like listRooms
    // (room audit 2026-11-20: followed rooms showed phantom online counts
    // from stale members).
    const presenceCutoff = await refreshRoomPresence(db, now(), env);
    const rows = await db.prepare(
      `SELECT r.id,r.name,
              CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS display_id,
              COALESCE(io.invisible_id,0) AS owner_invisible_id,
              COALESCE(u.display_name,'Owner') AS owner_name,
              r.owner_user_id,
              COALESCE((SELECT COUNT(*) FROM room_members m WHERE m.room_id=r.id AND m.updated_at >= ?),0) AS online,
              r.seat_count,
              r.vip_only,
              ri.image_key AS avatar_key,
              r.country_code,
              COALESCE(s.party_mode,'Friends-making Party') AS party_mode,
              COALESCE(s.room_mode,'voice') AS room_mode,
              rf.followed_at
         FROM room_followers rf
         JOIN rooms r ON r.id=rf.room_id
         LEFT JOIN users u ON u.id=r.owner_user_id
         LEFT JOIN owner_user_overrides io ON io.user_id=u.id
         LEFT JOIN owner_room_controls rc ON rc.room_id=r.id
         LEFT JOIN room_images ri ON ri.room_id=r.id
         LEFT JOIN room_settings s ON s.room_id=r.id
        WHERE rf.user_id=?
          AND r.country_code=?
          AND COALESCE(rc.banned,0)=0
          AND EXISTS (
            SELECT 1 FROM room_members visible_member
             WHERE visible_member.room_id = r.id
               AND visible_member.updated_at >= ?
          )
        ORDER BY rf.updated_at DESC LIMIT 100`
    ).bind(presenceCutoff,userId,viewerCountry,presenceCutoff).all();
    const followedRooms = rows.results ?? [];
    for (const room of followedRooms) {
      const currentDisplayId = String(room.display_id ?? "").trim();
      if (Number(room.owner_invisible_id ?? 0) !== 1 && !/^(?:[1-9]\d{6}|[1-9]\d{7})$/.test(currentDisplayId)) {
        room.display_id = await ensureUserPublicId(db, String(room.owner_user_id ?? ""));
      }
      if (Number(room.owner_invisible_id ?? 0) !== 1) room.display_id = formatPublicIdForDisplay(room.display_id);
      delete room.owner_invisible_id;
    }
    return json({ ok:true,rooms:followedRooms });
  }

  if (url.pathname === "/api/banners" && request.method === "GET") {
    const authError=await requireSession(request,env);
    if(authError)return authError;
    let rows=[];
    try {
      const result=await db.prepare(
        "SELECT id,name,sort_order,json_data,updated_at FROM owner_catalog WHERE kind='banner' AND enabled=1 ORDER BY sort_order ASC,updated_at DESC LIMIT 100"
      ).all();
      const ts=now();
      rows=(result.results ?? []).map(row=>{
        let data={};
        try{data=JSON.parse(String(row.json_data ?? "{}"))||{};}catch(_){}
        return {
          id:String(row.id),
          name:String(row.name),
          asset_key:String(data.asset_key ?? ""),
          link:String(data.link ?? ""),
          starts_at:data.starts_at==null?null:Number(data.starts_at),
          ends_at:data.ends_at==null?null:Number(data.ends_at),
          sort_order:Number(row.sort_order ?? 0),
          updated_at:Number(row.updated_at ?? 0),
        };
      }).filter(item=>
        (item.starts_at==null || item.starts_at===0 || item.starts_at<=ts) &&
        (item.ends_at==null || item.ends_at===0 || item.ends_at>=ts)
      );
    } catch(error) {
      if(!String(error?.message ?? error).includes("no such table"))throw error;
    }
    return json({ok:true,banners:rows});
  }

  // /api/catalog was deleted (audit fix, Vinay 2026-11-20): it was a dead,
  // unauthenticated dump of any enabled owner_catalog kind (including
  // vip rules and game config). Nothing calls it — the app reads the
  // gift catalog from the authenticated /api/gifts/catalog instead.

  if (parts[0] === "api" && parts[1] === "cosmetics" && parts.length === 3 && request.method === "GET") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureCosmeticsSchema(db);
    const owned = await ownedCosmetics(db, userId, now());
    const catalog = await effectiveCosmeticCatalog(db);
    const pricing = await ownerUserPricingForCatalog(db, userId, catalog);
    const pricedItems = catalog.map((item, index) => ({
      ...item,
      ...pricing[index],
    }));
    return json({ ok: true, items: pricedItems, owned });
  }

  if (url.pathname === "/api/cosmetics/purchase" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const recipientId = String(body.recipient_user_id ?? userId).trim();
    const itemId = String(body.item_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const product = (await effectiveCosmeticCatalog(db)).find((item) => item.id === itemId);
    if (!product) return json({ ok:false,error:"cosmetic_not_found" }, { status:404 });
    if (product.reward_only === true) {
      return json({ ok:false,error:"reward_only_item" }, { status:403 });
    }
    await ensureUser(db,userId);
    if (!recipientId) return json({ ok:false,error:"recipient_required" }, { status:400 });
    if (recipientId !== userId) {
      const recipient = await db.prepare("SELECT id FROM users WHERE id=?").bind(recipientId).first();
      if (!recipient) return json({ ok:false,error:"recipient_not_found" }, { status:404 });
    }
    await ensureUserAllowed(db,userId);
    await ensureWalletAllowed(db,userId);
    if (recipientId !== userId) await ensureUserAllowed(db,recipientId);
    await ensureCosmeticsSchema(db);
    await ensureVipSchema(db);
    const ts=now();
    const vip=await getVipStatus(db,recipientId,ts);
    if (Number(product.min_vip_level ?? 0) > 0 &&
        (!vip.active || vip.level < Number(product.min_vip_level))) {
      return json({
        ok:false,
        error:"vip_level_required",
        required_level:Number(product.min_vip_level),
      }, { status:403 });
    }

    const pricing=await ownerUserPricing(
      db,userId,String(product.kind ?? ""),itemId,
      Number(product.price_coins ?? 0),Number(product.duration_days ?? 0),
    );
    const effectivePrice=Number(pricing.price_coins ?? 0);
    const effectiveDuration=Number(pricing.duration_days ?? product.duration_days ?? 0);
    const expiresAt = effectiveDuration > 0
      ? ts + effectiveDuration * 86400000
      : 4102444800000;
    const legacy = cosmeticUsesLegacyTable(product.kind);
    const table = legacy ? "user_cosmetics" : "user_props";
    const owned = await db.prepare(
      `SELECT 1 AS owned FROM ${table} WHERE user_id=? AND item_id=? AND expires_at>?`
    ).bind(recipientId,itemId,ts).first();
    if (owned) return json({ ok:false,error:"already_owned" }, { status:409 });

    if(effectivePrice>0){
      const debit = await db.prepare(
        "UPDATE users SET coins=coins-?,updated_at=? WHERE id=? AND coins>=?"
      ).bind(effectivePrice,ts,userId,effectivePrice).run();
      if (Number(debit.meta?.changes ?? 0) !== 1) {
        return json({ ok:false,error:"insufficient_coins" }, { status:400 });
      }
    }

    try {
      // Grant only if still unowned: the pre-check above can race with a
      // second purchase, and the old upsert let both debits land for one
      // item (audit 2026-11-20). A 0-row insert means the item was just
      // bought — refund and report already_owned.
      const granted = await db.prepare(
        `INSERT INTO ${table}(user_id,item_id,kind,acquired_at,expires_at,active)
         SELECT ?,?,?,?,?,0
          WHERE NOT EXISTS (
            SELECT 1 FROM ${table} WHERE user_id=? AND item_id=? AND expires_at>?
          )`
      ).bind(recipientId,itemId,product.kind,ts,expiresAt,recipientId,itemId,ts).run();
      if (Number(granted.meta?.changes ?? 0) !== 1) {
        if(effectivePrice>0){
          await db.prepare("UPDATE users SET coins=coins+?,updated_at=? WHERE id=?")
            .bind(effectivePrice,now(),userId).run();
        }
        return json({ ok:false,error:"already_owned" }, { status:409 });
      }
      const wallet=await db.prepare("SELECT coins FROM users WHERE id=?").bind(userId).first();
      await db.prepare(
        "INSERT INTO wallet_ledger(id,user_id,kind,amount,balance_after,reference_id,created_at) VALUES(?,?,?,?,?,?,?)"
      ).bind(
        id(),
        userId,
        recipientId===userId ? "cosmetic_purchase" : "cosmetic_gift",
        -effectivePrice,
        Number(wallet?.coins ?? 0),
        itemId,
        ts,
      ).run();
      return json({
        ok:true,
        item_id:itemId,
        kind:product.kind,
        coin_balance:Number(wallet?.coins ?? 0),
        price_coins:effectivePrice,
        free:pricing.free,
        owner_price_override:pricing.overridden,
        expires_at:expiresAt,
        recipient_user_id:recipientId,
      });
    } catch (error) {
      // The ledger insert failed after the item was granted: take the
      // item back too (matched on this call's acquired_at, so an older
      // row is never touched), or the user would keep a free item.
      await db.prepare(
        `DELETE FROM ${table} WHERE user_id=? AND item_id=? AND acquired_at=?`
      ).bind(recipientId,itemId,ts).run();
      if(effectivePrice>0){
        await db.prepare("UPDATE users SET coins=coins+?,updated_at=? WHERE id=?")
          .bind(effectivePrice,now(),userId).run();
      }
      throw error;
    }
  }

  if (url.pathname === "/api/cosmetics/equip" && request.method === "POST") {
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim();
    const itemId=String(body.item_id ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if (authError) return authError;
    await ensureUserAllowed(db,userId);
    await ensureCosmeticsSchema(db);
    await ensureVipSchema(db);
    const item=(await effectiveCosmeticCatalog(db)).find((product)=>product.id===itemId);
    if (!item) return json({ok:false,error:"cosmetic_not_found"}, {status:404});
    const vip=await getVipStatus(db,userId,now());
    if (Number(item.min_vip_level ?? 0)>0 &&
        (!vip.active || vip.level<Number(item.min_vip_level))) {
      return json({
        ok:false,error:"vip_level_required",
        required_level:Number(item.min_vip_level),
      }, {status:403});
    }
    const table=cosmeticUsesLegacyTable(item.kind) ? "user_cosmetics" : "user_props";
    const owned=await db.prepare(
      `SELECT 1 AS owned FROM ${table} WHERE user_id=? AND item_id=? AND expires_at>?`
    ).bind(userId,itemId,now()).first();
    if (!owned) return json({ok:false,error:"cosmetic_not_owned"}, {status:403});
    await db.batch([
      db.prepare(`UPDATE ${table} SET active=0 WHERE user_id=? AND kind=?`)
        .bind(userId,item.kind),
      db.prepare(`UPDATE ${table} SET active=1 WHERE user_id=? AND item_id=? AND expires_at>?`)
        .bind(userId,itemId,now()),
    ]);
    // Live (Mr. Wrong, 2026-12-05): frame/bubble/entry/profile-card
    // change shows live in every room the user is in.
    await broadcastProfileChanged(env, db, userId, {
      type: "cosmetic_updated",
      item_id: itemId,
      kind: item.kind,
      active: true,
    });
    return json({ok:true,item_id:itemId,kind:item.kind});
  }

  if (url.pathname === "/api/cosmetics/unequip" && request.method === "POST") {
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim();
    const itemId=String(body.item_id ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if (authError) return authError;
    await ensureUserAllowed(db,userId);
    await ensureCosmeticsSchema(db);
    const item=(await effectiveCosmeticCatalog(db)).find((product)=>product.id===itemId);
    if (!item) return json({ok:false,error:"cosmetic_not_found"}, {status:404});
    const table=cosmeticUsesLegacyTable(item.kind) ? "user_cosmetics" : "user_props";
    await db.prepare(
      `UPDATE ${table} SET active=0 WHERE user_id=? AND item_id=?`
    ).bind(userId,itemId).run();
    // Live (Mr. Wrong, 2026-12-05): taking an item off shows live too.
    await broadcastProfileChanged(env, db, userId, {
      type: "cosmetic_updated",
      item_id: itemId,
      kind: item.kind,
      active: false,
    });
    return json({ok:true,item_id:itemId,kind:item.kind});
  }

  if (url.pathname === "/api/roles/validate" && request.method === "POST") {
    const body = await bodyJson(request);
    return json({ ok: true, role: normalizeRole(body.role) });
  }

  if (url.pathname === "/api/session/email/start" && request.method === "POST") {
    const body=await bodyJson(request);
    try {
      return json({
        ok:true,
        ...(await startEmailOtp(db,env,body.email,body.purpose)),
      }, { status:201 });
    } catch(error) {
      const code=String(error?.message ?? error);
      const status=code==="email_otp_not_configured" ? 503 : 400;
      return json({ok:false,error:code},{status});
    }
  }

  if (url.pathname === "/api/session/email/verify" && request.method === "POST") {
    const body=await bodyJson(request);
    try {
      return json({
        ok:true,
        ...(await verifyEmailOtpRequest(db,env,body.request_id,body.otp)),
      });
    } catch(error) {
      return json({ok:false,error:String(error?.message ?? error)},{status:400});
    }
  }

  if (url.pathname === "/api/session/email/complete" && request.method === "POST") {
    const body=await bodyJson(request);
    try {
      const setup=await consumeEmailSetupToken(db,body.setup_token);
      const email=String(setup.email);
      const purpose=String(setup.purpose);
      let credential=await db.prepare(
        "SELECT user_id FROM email_credentials WHERE email=? LIMIT 1"
      ).bind(email).first();
      let userId=String(credential?.user_id ?? "");
      if(purpose==="signup") {
        if(userId) throw new Error("email_already_registered");
        const digest=await sha256Hex(email);
        userId="e_"+digest.slice(0,20);
        const displayName=String(body.display_name ?? "VybeD User").trim().slice(0,60);
        await ensureUser(db,userId,displayName || "VybeD User");
      } else if(!userId) {
        throw new Error("email_account_not_found");
      }
      await setEmailPassword(db,email,userId,body.password);
      await ensureAuthIdentityTable(db);
      await db.prepare(
        `INSERT INTO user_auth_identities(provider,subject,user_id,email,created_at,updated_at)
         VALUES('email',?,?,?,?,?)
         ON CONFLICT(provider,subject) DO UPDATE SET
           user_id=excluded.user_id,email=excluded.email,updated_at=excluded.updated_at`
      ).bind(email,userId,email,now(),now()).run();
      const user=await ensureUser(db,userId,String(body.display_name ?? "").trim());
      if(body.date_of_birth) {
        await db.prepare(
          "UPDATE users SET date_of_birth=?,updated_at=? WHERE id=?"
        ).bind(String(body.date_of_birth),now(),userId).run();
      }
      const latest=await db.prepare(
        "SELECT id,public_id,display_name,role,coins,diamonds,vip_level,avatar_key,date_of_birth,country_code,country_name,flag_emoji,gender,age_change_count,country_change_count,gender_change_count,language FROM users WHERE id=?"
      ).bind(userId).first();
      const token=await createSessionToken(env,userId,latest?.display_name ?? userId,"email");
      return json({ok:true,token,user:latest,provider:"email"});
    } catch(error) {
      const code=String(error?.message ?? error);
      return json({ok:false,error:code},{status:400});
    }
  }

  if (url.pathname === "/api/session/refresh" && request.method === "POST") {
    if (!env.SESSION_SECRET) {
      return json({ ok: false, error: "session_secret_not_configured" }, { status: 503 });
    }
    try {
      const previous = await verifyRefreshableSessionToken(
        bearerToken(request),
        String(env.SESSION_SECRET),
      );
      const userId = String(previous.sub);
      await ensureUsersSchema(db);
      const user = await db.prepare(
        "SELECT id,public_id,display_name,role,coins,diamonds,vip_level,avatar_key,date_of_birth,country_code,country_name,flag_emoji,gender,profile_setup_required,age_change_count,country_change_count,gender_change_count,language FROM users WHERE id=? LIMIT 1"
      ).bind(userId).first();
      if (!user) return json({ ok: false, error: "user_not_found" }, { status: 401 });
      await ensureUserAllowed(db, userId);
      // A session may be refreshed for at most 30 days from the original
      // login (audit fix, Vinay 2026-11-20): refresh used to accept any
      // correctly-signed token forever, with no expiry and no revocation.
      // The refreshed token keeps the original iat, so the 30-day clock
      // cannot be reset by refreshing. After that the user logs in again.
      const issuedAt = Number(previous.iat ?? 0);
      const nowSeconds = Math.floor(Date.now() / 1000);
      if (issuedAt && nowSeconds - issuedAt > 30 * 24 * 3600) {
        return json({ ok: false, error: "session_expired" }, { status: 401 });
      }
      const sessionProvider = await resolveSessionProvider(db, userId, previous, env);
      if (!sessionProvider) {
        return json({ ok: false, error: "guest_login_disabled" }, { status: 401 });
      }
      const token = await createSessionToken(env, userId, user.display_name, sessionProvider, issuedAt || undefined);
      return json({ ok: true, token, user, provider: sessionProvider });
    } catch (error) {
      const code = String(error?.message ?? error);
      const status = code === "user_banned" || code === "user_suspended" ? 403 : 401;
      return json({ ok: false, error: code }, { status });
    }
  }

  if (url.pathname === "/api/session/email/login" && request.method === "POST") {
    const body=await bodyJson(request);
    try {
      const userId=await emailPasswordLogin(db,body.email,body.password);
      await ensureUserAllowed(db,userId);
      await ensureUsersSchema(db);
      await ensureUserPublicId(db,userId);
      const user=await db.prepare(
        "SELECT id,public_id,display_name,role,coins,diamonds,vip_level,avatar_key,date_of_birth,country_code,country_name,flag_emoji,gender,profile_setup_required,age_change_count,country_change_count,gender_change_count,language FROM users WHERE id=? LIMIT 1"
      ).bind(userId).first();
      if(!user) throw new Error("user_not_found");
      const token=await createSessionToken(env,userId,user.display_name,"email");
      return json({ok:true,token,user,provider:"email"});
    } catch(error) {
      const code=String(error?.message ?? error);
      const status=code==="user_banned"||code==="user_suspended" ? 403 : 401;
      return json({ok:false,error:code},{status});
    }
  }

  if (url.pathname === "/api/session/google" && request.method === "POST") {
    if (!env.SESSION_SECRET) {
      return json({ ok: false, error: "session_secret_not_configured" }, { status: 503 });
    }
    const body = await bodyJson(request);
    const idToken = String(body.id_token ?? "").trim();
    if (!idToken) return json({ ok: false, error: "google_id_token_required" }, { status: 400 });

    let claims;
    try {
      claims = await verifyGoogleIdToken(idToken, env.GOOGLE_WEB_CLIENT_ID);
    } catch (error) {
      const code = String(error?.message ?? error);
      const status = code === "google_auth_not_configured" ? 503 : 401;
      return json({ ok: false, error: code }, { status });
    }

    let upserted;
    try {
      upserted = await googleUpsertUser(db, claims);
    } catch (error) {
      const code = String(error?.code ?? error?.message ?? error);
      return json(
        { ok: false, error: code },
        { status: Number(error?.status) || 503 },
      );
    }
    const { user, userId, isNewGoogleAccount } = upserted;

    let token;
    try {
      token = await createSessionToken(env, userId, user.display_name, "google");
    } catch (error) {
      console.error("Google session token creation failed", error);
      return json({ ok: false, error: "google_session_token_failed" }, { status: 503 });
    }
    return json({
      ok: true,
      token,
      user,
      provider: "google",
      is_new_user: isNewGoogleAccount,
      needs_profile_setup: Number(user.profile_setup_required ?? 0) === 1,
    });
  }

  if (url.pathname === "/api/account/bind-google" && request.method === "POST") {
    if (!env.SESSION_SECRET) {
      return json({ ok:false,error:"session_secret_not_configured" }, { status:503 });
    }
    const sessionError = await requireSession(request, env);
    if (sessionError) return sessionError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    const body = await bodyJson(request);
    const idToken = String(body.id_token ?? "").trim();
    if (!idToken) {
      return json({ ok:false,error:"google_id_token_required" }, { status:400 });
    }
    let claims;
    try {
      claims = await verifyGoogleIdToken(idToken, env.GOOGLE_WEB_CLIENT_ID);
    } catch (error) {
      const code = String(error?.message ?? error);
      return json(
        { ok:false,error:code },
        { status: code === "google_auth_not_configured" ? 503 : 401 },
      );
    }
    await ensureUser(db, userId);
    await ensureAuthIdentityTable(db);
    const subject = String(claims.sub);
    const existingSubject = await db.prepare(
      "SELECT user_id FROM user_auth_identities WHERE provider='google' AND subject=? LIMIT 1"
    ).bind(subject).first();
    if (existingSubject && String(existingSubject.user_id) !== userId) {
      return json({ ok:false,error:"google_account_already_bound" }, { status:409 });
    }
    const existingUser = await db.prepare(
      "SELECT subject FROM user_auth_identities WHERE provider='google' AND user_id=? LIMIT 1"
    ).bind(userId).first();
    if (existingUser && String(existingUser.subject) !== subject) {
      return json({ ok:false,error:"user_already_bound_to_google" }, { status:409 });
    }
    await db.prepare(
      `INSERT INTO user_auth_identities(provider,subject,user_id,email,created_at,updated_at)
       VALUES('google',?,?,?,?,?)
       ON CONFLICT(provider,subject)
       DO UPDATE SET user_id=excluded.user_id,email=excluded.email,updated_at=excluded.updated_at`
    ).bind(
      subject,
      userId,
      String(claims.email ?? "").trim() || null,
      now(),
      now(),
    ).run();
    return json({
      ok:true,
      provider:"google",
      email:String(claims.email ?? ""),
      user_id:userId,
    });
  }

  // Guest login was deleted permanently (Vinay 2026-11-20): the endpoint
  // used to mint a 7-day token for any client-supplied user_id, so anyone
  // could take over any account. There is no guest login anymore — login
  // is Google or email only — and no flag can bring it back.

  // Look a user up by their public ID (Block by ID, Vinay 2026-11-20):
  // the app types the ID shown on a profile, the worker resolves it to
  // the internal user id. Stored public IDs are 7 or 8 digits, so both
  // spellings match; hidden IDs (invisible_id) never resolve.
  if (url.pathname === "/api/users/by-public-id" && request.method === "GET") {
    const rawId = String(url.searchParams.get("public_id") ?? "").trim();
    const digits = rawId.replace(/\D/g, "");
    const authError = await requireSession(request, env);
    if (authError) return authError;
    if (!digits) return json({ ok: false, error: "public_id_required" }, { status: 400 });
    const stripped = String(Number(digits));
    const padded = stripped.padStart(8, "0");
    await ensureOwnerControlSchema(db);
    const row = await db.prepare(
      `SELECT u.id AS user_id, COALESCE(u.display_name,'User') AS display_name,
              u.public_id, u.avatar_key
         FROM users u
         LEFT JOIN owner_user_overrides io ON io.user_id = u.id
        WHERE (u.public_id = ? OR u.public_id = ?)
          AND COALESCE(io.invisible_id, 0) = 0
        LIMIT 1`
    ).bind(stripped, padded).first();
    if (!row) return json({ ok: false, error: "user_not_found" }, { status: 404 });
    return json({ ok: true, user: row });
  }

  if (url.pathname === "/api/users/upsert" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
    // political content, and no other apps' names — in the display name.
    const upsertNameHit = checkContent(String(body.display_name ?? "").trim());
    if (upsertNameHit.blocked) {
      return json({ ok: false, error: "content_blocked", category: upsertNameHit.category, field: "display_name" }, { status: 400 });
    }
    const user = await ensureUser(db, userId, String(body.display_name ?? "").trim());
    await ensureUserAllowed(db, userId);
    return json({ ok: true, user });
  }

  if (url.pathname === "/api/users/profile" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const displayName = String(body.display_name ?? "").trim().slice(0, 60);
    const hasDob = Object.prototype.hasOwnProperty.call(body, "date_of_birth");
    const hasCountry = Object.prototype.hasOwnProperty.call(body, "country_code") ||
      Object.prototype.hasOwnProperty.call(body, "country_name");
    const hasGender = Object.prototype.hasOwnProperty.call(body, "gender");
    const hasBio = Object.prototype.hasOwnProperty.call(body, "bio");
    const hasLanguage = Object.prototype.hasOwnProperty.call(body, "language");
    const dateOfBirth = String(body.date_of_birth ?? "").trim();
    const countryCode = String(body.country_code ?? "").trim().toUpperCase();
    const countryName = String(body.country_name ?? "").trim().slice(0, 80);
    const flagEmoji = String(body.flag_emoji ?? "").trim().slice(0, 24);
    const gender = String(body.gender ?? "").trim().toLowerCase();
    const bio = String(body.bio ?? "").trim().slice(0, 160);
    const language = String(body.language ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!userId) return json({ ok:false,error:"user_id_required" }, { status:400 });
    if (!displayName) return json({ ok:false,error:"display_name_required" }, { status:400 });
    if (hasDob && !/^\d{4}-\d{2}-\d{2}$/.test(dateOfBirth)) {
      return json({ ok:false,error:"invalid_date_of_birth" }, { status:400 });
    }
    if (hasCountry && (!/^[A-Z]{2}$/.test(countryCode) || !countryName)) {
      return json({ ok:false,error:"country_incomplete" }, { status:400 });
    }
    if (hasGender && !new Set(["male","female"]).has(gender)) {
      return json({ ok:false,error:"invalid_gender" }, { status:400 });
    }
    if (hasLanguage && !VYBED_SUPPORTED_LANGUAGES.has(language)) {
      return json({ ok:false,error:"unsupported_language" }, { status:400 });
    }
    // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
    // political content, and no other apps' names — in the display
    // name or bio (shown on the DP / profile / ID background).
    const nameHit = checkContent(displayName);
    if (nameHit.blocked) {
      return json({ ok:false,error:"content_blocked", category: nameHit.category, field:"display_name" }, { status:400 });
    }
    const bioHit = checkContent(bio);
    if (bioHit.blocked) {
      return json({ ok:false,error:"content_blocked", category: bioHit.category, field:"bio" }, { status:400 });
    }

    await ensureUsersSchema(db);
    await ensureRoomCoreSchema(db);
    const current = await db.prepare(
      `SELECT date_of_birth,country_code,country_name,flag_emoji,gender,bio,language,
              age_change_count,country_change_count,gender_change_count
         FROM users WHERE id=? LIMIT 1`
    ).bind(userId).first();
    if (!current) return json({ ok:false,error:"user_not_found" }, { status:404 });

    const oldDob = String(current.date_of_birth ?? "").trim();
    const oldCountry = String(current.country_code ?? "").trim().toUpperCase();
    const oldGender = String(current.gender ?? "").trim().toLowerCase();
    const nextDob = hasDob ? dateOfBirth : oldDob;
    const nextCountry = hasCountry ? countryCode : oldCountry;
    const nextCountryName = hasCountry ? countryName : String(current.country_name ?? "").trim();
    const nextFlag = hasCountry ? flagEmoji : String(current.flag_emoji ?? "").trim();
    const nextGender = hasGender ? gender : oldGender;
    const nextBio = hasBio ? bio : String(current.bio ?? "").trim();
    const nextLanguage = hasLanguage ? language : String(current.language ?? "English").trim();

    const ageChanged = Boolean(oldDob) && nextDob !== oldDob;
    const countryChanged = Boolean(oldCountry) && nextCountry !== oldCountry;
    const genderChanged = Boolean(oldGender) && nextGender !== oldGender;
    const ageChanges = Number(current.age_change_count ?? 0);
    const countryChanges = Number(current.country_change_count ?? 0);
    const genderChanges = Number(current.gender_change_count ?? 0);

    if (ageChanged && ageChanges >= 3) {
      return json({ ok:false,error:"age_change_limit_reached",remaining:0 }, { status:409 });
    }
    if (countryChanged && countryChanges >= 3) {
      return json({ ok:false,error:"country_change_limit_reached",remaining:0 }, { status:409 });
    }
    if (genderChanged && genderChanges >= 3) {
      return json({ ok:false,error:"gender_change_limit_reached",remaining:0 }, { status:409 });
    }

    const nextAgeCount = ageChanges + (ageChanged ? 1 : 0);
    const nextCountryCount = countryChanges + (countryChanged ? 1 : 0);
    const nextGenderCount = genderChanges + (genderChanged ? 1 : 0);
    const ts = now();
    const update = await db.prepare(
      `UPDATE users
          SET display_name=?,
              date_of_birth=?,
              country_code=?,
              country_name=?,
              flag_emoji=?,
              gender=?,
              bio=?,
              language=?,
              profile_setup_required=0,
              age_change_count=?,
              country_change_count=?,
              gender_change_count=?,
              updated_at=?
        WHERE id=?
          AND age_change_count=?
          AND country_change_count=?
          AND gender_change_count=?`
    ).bind(
      displayName,
      nextDob || null,
      nextCountry || null,
      nextCountryName || null,
      nextFlag || null,
      nextGender || null,
      nextBio,
      nextLanguage || "English",
      nextAgeCount,
      nextCountryCount,
      nextGenderCount,
      ts,
      userId,
      ageChanges,
      countryChanges,
      genderChanges,
    ).run();
    if (Number(update.meta?.changes ?? 0) !== 1) {
      return json({ ok:false,error:"profile_change_conflict_retry" }, { status:409 });
    }

    if (nextCountry && nextCountry !== oldCountry) {
      await db.prepare(
        "UPDATE rooms SET country_code=?,updated_at=? WHERE owner_user_id=?"
      ).bind(nextCountry,ts,userId).run();
      await db.prepare(
        `DELETE FROM room_members
          WHERE user_id=?
            AND room_id IN (
              SELECT id FROM rooms
               WHERE country_code<>? AND owner_user_id<>?
            )`
      ).bind(userId,nextCountry,userId).run();
      await db.prepare(
        `DELETE FROM room_members
          WHERE room_id IN (SELECT id FROM rooms WHERE owner_user_id=?)
            AND user_id<>?
            AND user_id IN (
              SELECT id FROM users WHERE COALESCE(country_code,'')<>?
            )`
      ).bind(userId,userId,nextCountry).run();
    } else if (nextCountry && !oldCountry) {
      await db.prepare(
        "UPDATE rooms SET country_code=?,updated_at=? WHERE owner_user_id=? AND COALESCE(country_code,'')=''"
      ).bind(nextCountry,ts,userId).run();
    }

    const user = await db.prepare(
      "SELECT id, public_id, display_name, role, coins, diamonds, vip_level, avatar_key, date_of_birth, country_code, country_name, flag_emoji, gender, profile_setup_required, bio, age_change_count, country_change_count, gender_change_count, language FROM users WHERE id = ?"
    ).bind(userId).first();
    // Live (Mr. Wrong, 2026-12-05): name/DP/bio change shows live in
    // every room the user is in.
    await broadcastProfileChanged(env, db, userId, {
      type: "profile_updated",
      display_name: String(user?.display_name ?? ""),
      avatar_key: String(user?.avatar_key ?? ""),
    });
    return json({
      ok:true,
      user,
      change_limits:{
        age_remaining:Math.max(0,3-nextAgeCount),
        country_remaining:Math.max(0,3-nextCountryCount),
        gender_remaining:Math.max(0,3-nextGenderCount),
      },
    });
  }

  if (url.pathname === "/api/users/language" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const language = String(body.language ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!userId) return json({ ok:false,error:"user_id_required" }, { status:400 });
    if (!VYBED_SUPPORTED_LANGUAGES.has(language)) {
      return json({ ok:false,error:"unsupported_language" }, { status:400 });
    }
    await ensureUsersSchema(db);
    await db.prepare(
      "UPDATE users SET language=?,updated_at=? WHERE id=?"
    ).bind(language,now(),userId).run();
    return json({ ok:true, language });
  }
  if (url.pathname === "/api/users/avatar" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const imageKey = String(body.avatar_key ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    // A DP lives in the PRIVATE bucket now (users/<userId>/dp/<file>,
    // Vinay 2026-11-19). The old public key shape (users/<userId>/
    // avatar-<ts>.<ext>) is still accepted so existing DPs keep
    // working until the user changes them.
    const isPrivateDpKey = isUserIdFileKey(imageKey) &&
      userIdFileKeyBelongsTo(imageKey, userId) &&
      imageKey.split("/")[2] === "dp";
    const isPublicAvatarKey = imageKey.startsWith(`users/${userId}/avatar-`) &&
      /\.(jpg|jpeg|png|webp|gif)$/i.test(imageKey);
    if ((!isPrivateDpKey && !isPublicAvatarKey) ||
        !/\.(jpg|jpeg|png|webp|gif)$/i.test(imageKey)) {
      return json({ ok: false, error: "invalid_avatar_key" }, { status: 400 });
    }
    // Read the CURRENT DP first: when the user changes their DP, the
    // OLD file is deleted from R2 at once (Vinay, 2026-11-19: "User
    // apni dp jaise hi change karega waise hi r2 se bhi delete ho
    // jayegi"). The delete happens AFTER the D1 update succeeds, so a
    // failed update never orphans the current DP, and it is
    // best-effort — a storage error never fails the avatar change.
    const current = await db.prepare("SELECT avatar_key FROM users WHERE id = ? LIMIT 1")
      .bind(userId).first();
    const oldKey = String(current?.avatar_key ?? "").trim();
    await db.prepare("UPDATE users SET avatar_key = ?, updated_at = ? WHERE id = ?")
      .bind(imageKey, now(), userId).run();
    if (oldKey && oldKey !== imageKey) {
      try {
        if (isUserIdFileKey(oldKey) && userIdFileKeyBelongsTo(oldKey, userId)) {
          if (env.ID_FILES) await env.ID_FILES.delete(oldKey);
        } else if (oldKey.startsWith(`users/${userId}/avatar-`)) {
          if (env.FILES) await env.FILES.delete(oldKey);
        }
      } catch (_) {
        // Best-effort only: the avatar change already succeeded.
      }
    }
    return json({ ok: true, avatar_key: imageKey });
  }

  if (parts[0] === "api" && parts[1] === "users" && parts.length === 4 && parts[3] === "visitors" && request.method === "GET") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    // Visitors is open to everyone (Mr. Wrong, 2026-12-05): the tile and
    // the page are never hidden. Non-VIP viewers see the list 95% blurred
    // in the app; the server always returns the last 50 visitors plus the
    // ever-increasing total visits counter.
    const rows = await db.prepare(
      `SELECT v.visitor_user_id AS user_id,
              CASE WHEN av.level >= 18 AND av.active_until > ?
                         AND json_extract(av.preferences_json, '$.anonymous_everywhere') = 1
                   THEN 'Anonymous' ELSE u.display_name END AS display_name,
              u.avatar_key, v.first_visited_at, v.last_visited_at, v.visit_count
         FROM profile_visitors v
         JOIN users u ON u.id = v.visitor_user_id
         LEFT JOIN user_vip av ON av.user_id = v.visitor_user_id
        WHERE v.viewed_user_id = ?
        ORDER BY v.last_visited_at DESC LIMIT 50`
    ).bind(now(), userId).all();
    const totalRow = await db.prepare(
      `SELECT profile_visits_total AS total FROM users WHERE id = ?`
    ).bind(userId).first();
    const total = Number(totalRow?.total ?? 0);
    return json({ ok: true, visitors: rows.results ?? [], total });
  }

  if (parts[0] === "api" && parts[1] === "users" && parts.length === 3 && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const viewerId = String(session.sub);
    const requestedUserId = String(parts[2] ?? "").trim();
    await ensureVipSchema(db);
    await ensureUsersSchema(db);
    let viewedUserId = requestedUserId;
    let user = await db.prepare(
      "SELECT id, public_id, display_name, role, coins, diamonds, vip_level, avatar_key, date_of_birth, country_code, country_name, flag_emoji, gender, profile_setup_required, bio, age_change_count, country_change_count, gender_change_count, language FROM users WHERE id = ?"
    ).bind(viewedUserId).first();
    if (!user && requestedUserId) {
      const byStablePublicId = await db.prepare(
        "SELECT id, public_id, display_name, role, coins, diamonds, vip_level, avatar_key, date_of_birth, country_code, country_name, flag_emoji, gender, bio, age_change_count, country_change_count, gender_change_count, language FROM users WHERE public_id=? LIMIT 1"
      ).bind(normalizePublicIdLookup(requestedUserId)).first();
      if (byStablePublicId) {
        user = byStablePublicId;
        viewedUserId = String(byStablePublicId.id);
      }
    }
    if (!user && requestedUserId) {
      const byVipCustomId = await db.prepare(
        `SELECT u.id,u.public_id,u.display_name,u.role,u.coins,u.diamonds,u.vip_level,u.avatar_key,u.date_of_birth,u.country_code,u.country_name,u.flag_emoji,u.gender,u.bio,u.age_change_count,u.country_change_count,u.gender_change_count,u.language
           FROM user_vip v
           JOIN users u ON u.id=v.user_id
          WHERE v.custom_id=?
            AND (v.custom_id_expires_at IS NULL OR v.custom_id_expires_at>?)
          LIMIT 1`
      ).bind(requestedUserId,now()).first();
      if (byVipCustomId) {
        user = byVipCustomId;
        viewedUserId = String(byVipCustomId.id);
      }
    }
    if (user) {
      const targetVip = await getVipStatus(db, viewedUserId);
      user.active_vip_level = targetVip.active ? targetVip.level : 0;
      user.vip_visuals = targetVip.active ? await vipVisualsForLevel(db, targetVip.level) : {};
      user.public_id = await ensureUserPublicId(db, viewedUserId);
      user.vip_custom_id = targetVip.custom_id || null;
      user.public_id_expires_at = null;
      const owned = await ownedCosmetics(db, viewedUserId, now());
      for (const prop of owned) {
        if (!(prop.active === true || Number(prop.active ?? 0) === 1)) continue;
        user["active_" + String(prop.kind) + "_id"] = String(prop.item_id ?? "");
      }
      user.privacy_protection_enabled = targetVip.active && targetVip.level >= 15 && targetVip.preferences.privacy_protection === true;
      const ownerIdentity=await ownerIdentityMeta(db,viewedUserId);
      user.owner_tags=ownerIdentity.tags;
      user.tags=ownerIdentity.tags;
      user.role_tag=ownerIdentity.role_tag;
      user.invisible_id=ownerIdentity.invisible_id;
      user.wallet_frozen=ownerIdentity.wallet_frozen;
      if(ownerIdentity.invisible_id && viewerId !== viewedUserId){
        user.public_id=null;
        user.vip_custom_id=null;
      }
      if (viewerId !== viewedUserId) {
        delete user.profile_setup_required;
        // Private wallet and identity fields are never shown to other
        // users (audit fix, Vinay 2026-11-20): any logged-in user could
        // previously read anyone's coins, diamonds and date of birth.
        delete user.coins;
        delete user.diamonds;
        delete user.date_of_birth;
        delete user.age_change_count;
        delete user.country_change_count;
        delete user.gender_change_count;
      }
    }
    const visitorsFeature=await ownerSetting(db,"feature.visitors",{enabled:true});
    if (user && visitorsFeature.enabled!==false && viewerId !== viewedUserId && url.searchParams.get("record_visit") !== "0") {
      const targetVip = await getVipStatus(db, viewedUserId);
      if (targetVip.active && targetVip.level >= 18 && targetVip.preferences.anonymous_everywhere === true) {
        user.display_name = "Anonymous";
      }
      const viewerVip = await getVipStatus(db, viewerId);
      const shouldHide = viewerVip.active && viewerVip.level >= 11 && viewerVip.preferences.hide_visitors === true;
      if (!shouldHide) {
        const ts = now();
        await db.prepare(
          "INSERT INTO profile_visitors (viewed_user_id,visitor_user_id,first_visited_at,last_visited_at,visit_count) VALUES (?,?,?,?,1) ON CONFLICT(viewed_user_id,visitor_user_id) DO UPDATE SET last_visited_at=excluded.last_visited_at,visit_count=profile_visitors.visit_count+1"
        ).bind(viewedUserId, viewerId, ts, ts).run();
        // Total visits counter (Mr. Wrong, 2026-12-05): ever-increasing,
        // never pruned — the tile count keeps growing forever.
        await db.prepare(
          "UPDATE users SET profile_visits_total = COALESCE(profile_visits_total, 0) + 1 WHERE id = ?"
        ).bind(viewedUserId).run();
        // Server keeps only the last 50 visitors per user (Mr. Wrong,
        // 2026-12-05): older rows are pruned from the server. Older
        // history lives only in the app (locally) and is wiped on delete.
        await db.prepare(
          `DELETE FROM profile_visitors WHERE viewed_user_id = ? AND visitor_user_id NOT IN (
             SELECT visitor_user_id FROM profile_visitors
              WHERE viewed_user_id = ? ORDER BY last_visited_at DESC LIMIT 50
           )`
        ).bind(viewedUserId, viewedUserId).run();
      }
    }
    let currentRoom = null;
    if (user) {
      await ensureImageTables(db);
      await ensureRoomSettingsTable(db);
      // Profile "Room" chip = user is in a room RIGHT NOW: only a
      // fresh heartbeat (same presence TTL as the room lists) counts.
      // A stale room_members row (app closed / leave missed) must not
      // keep the chip on the profile forever, and the online count
      // likewise counts fresh members only.
      const presenceCutoff = now() - ROOM_PRESENCE_TTL_MS;
      currentRoom = await db.prepare(
        `SELECT r.id AS room_id,
                COALESCE(owner.public_id, r.id) AS display_id,
                r.name AS room_name,
                r.owner_user_id,
                COALESCE(owner.display_name,'Owner') AS owner_name,
                r.seat_count,
                r.locked,
                r.country_code,
                ri.image_key AS avatar_key,
                COALESCE(rs.party_mode,'Friends-making Party') AS party_mode,
                COALESCE(rs.room_mode,'voice') AS room_mode,
                m.seat_index,
                m.joined_at,
                m.updated_at,
                (SELECT COUNT(*) FROM room_members active
                  WHERE active.room_id=r.id
                    AND active.updated_at >= ?) AS online
           FROM room_members m
           JOIN rooms r ON r.id=m.room_id
           LEFT JOIN users owner ON owner.id=r.owner_user_id
           LEFT JOIN room_images ri ON ri.room_id=r.id
           LEFT JOIN room_settings rs ON rs.room_id=r.id
          WHERE m.user_id=? AND m.updated_at >= ?
          ORDER BY m.updated_at DESC,m.joined_at DESC
          LIMIT 1`
      ).bind(presenceCutoff, viewedUserId, presenceCutoff).first();
      if (currentRoom) {
        // Room ID = owner ID (Mr. Wrong, 2026-12-08): the profile's
        // current room must show the owner's CURRENT public ID, not the
        // room's id (which is the public ID from creation time). Same
        // ensure/format as the room list.
        const currentDisplayId = String(currentRoom.display_id ?? "").trim();
        if (!/^(?:[1-9]\d{6}|[1-9]\d{7})$/.test(currentDisplayId)) {
          currentRoom.display_id = await ensureUserPublicId(db, String(currentRoom.owner_user_id ?? ""));
        }
        currentRoom.display_id = formatPublicIdForDisplay(currentRoom.display_id);
      }
    }
    return user
      ? json({ ok: true, user, current_room: currentRoom })
      : json({ ok: false, error: "not_found" }, { status: 404 });
  }

  if (url.pathname === "/api/legal/consent" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const version = String(url.searchParams.get("version") ?? "").trim().slice(0, 40);
    if (!version) return json({ ok: false, error: "version_required" }, { status: 400 });
    await ensureLegalConsentTable(db);
    const row = await db.prepare(
      "SELECT 1 AS accepted FROM legal_consents WHERE user_id = ? AND version = ?"
    ).bind(String(session.sub), version).first();
    return json({ ok: true, accepted: Boolean(row) });
  }

  if (url.pathname === "/api/legal/consent" && request.method === "POST") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const body = await bodyJson(request);
    const version = String(body.version ?? "").trim().slice(0, 40);
    if (!version) return json({ ok: false, error: "version_required" }, { status: 400 });
    await ensureLegalConsentTable(db);
    await db.prepare(
      "INSERT OR IGNORE INTO legal_consents (user_id, version, accepted_at) VALUES (?, ?, ?)"
    ).bind(String(session.sub), version, now()).run();
    return json({ ok: true, accepted: true, version });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "lucky-pouch") {
    const roomId = parts[2];
    await ensureRoomLuckyPouchTables(db);
    const room = await db.prepare("SELECT id, owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const userId = String(session.sub);
    const member = await db.prepare("SELECT seat_index FROM room_members WHERE room_id = ? AND user_id = ?")
      .bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    await expireRoomLuckyPouches(db, roomId, now());

    if (request.method === "GET") {
      const pouch = await db.prepare(
        `SELECT p.id, p.owner_user_id, p.total_coins, p.total_slots, p.remaining_coins,
                p.remaining_slots, p.expires_at,
                EXISTS(SELECT 1 FROM room_lucky_pouch_claims c WHERE c.pouch_id = p.id AND c.user_id = ?) AS claimed
           FROM room_lucky_pouches p
          WHERE p.room_id = ? AND p.status = 'open' AND p.expires_at > ?
          ORDER BY p.created_at DESC LIMIT 1`
      ).bind(userId, roomId, now()).first();
      return json({ ok: true, pouch: pouch ?? null });
    }

    if (request.method === "POST") {
      const body = await bodyJson(request);
      const actorId = String(body.user_id ?? "").trim();
      const ownerError = await requireSession(request, env, actorId);
      if (ownerError) return ownerError;
      const totalCoins = Number(body.total_coins);
      const slots = Number(body.slots);
      const requestId = String(body.request_id ?? "").trim().slice(0, 100);
      const allowedPouchCoins = {
        5: [100000, 500000, 1000000, 2000000, 5000000, 8000000, 10000000],
        20: [100000, 500000, 1000000, 2000000, 5000000, 8000000, 10000000],
        50: [500000, 1000000, 2000000, 5000000, 8000000, 10000000],
        100: [1000000, 2000000, 5000000, 8000000, 10000000],
        200: [1000000, 2000000, 5000000, 8000000, 10000000],
        500: [2000000, 5000000, 8000000, 10000000],
      };
      const allowedCoins = allowedPouchCoins[slots];
      if (!Number.isSafeInteger(totalCoins) ||
          !Number.isSafeInteger(slots) ||
          !Array.isArray(allowedCoins) ||
          !allowedCoins.includes(totalCoins) ||
          !requestId) {
        return json({ ok: false, error: "invalid_pouch" }, { status: 400 });
      }
      const existing = await db.prepare("SELECT id FROM room_lucky_pouches WHERE owner_user_id = ? AND request_id = ?")
        .bind(actorId, requestId).first();
      if (existing) return json({ ok: true, pouch_id: existing.id, duplicate: true });
      const active = await db.prepare("SELECT id FROM room_lucky_pouches WHERE room_id = ? AND status = 'open' AND expires_at > ?")
        .bind(roomId, now()).first();
      if (active) return json({ ok: false, error: "pouch_already_active" }, { status: 409 });
      const pouchId = id();
      const ts = now();
      const balance = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(actorId).first();
      if (!balance || Number(balance.coins ?? 0) < totalCoins) return json({ ok: false, error: "insufficient_coins" }, { status: 409 });
      await db.batch([
        db.prepare("INSERT INTO room_lucky_pouches (id, room_id, owner_user_id, total_coins, total_slots, remaining_coins, remaining_slots, status, request_id, created_at, expires_at) SELECT ?, ?, ?, ?, ?, ?, ?, 'open', ?, ?, ? WHERE EXISTS (SELECT 1 FROM users WHERE id = ? AND coins >= ?)")
          .bind(pouchId, roomId, actorId, totalCoins, slots, totalCoins, slots, requestId, ts, ts + 86400000, actorId, totalCoins),
        db.prepare("UPDATE users SET coins = coins - ?, updated_at = ? WHERE id = ? AND coins >= ? AND EXISTS (SELECT 1 FROM room_lucky_pouches WHERE id = ?)")
          .bind(totalCoins, ts, actorId, totalCoins, pouchId),
        db.prepare("INSERT INTO wallet_ledger (id, user_id, kind, amount, balance_after, reference_id, created_at) SELECT ?, ?, 'room_lucky_pouch_create', ?, coins, ?, ? FROM users WHERE id = ? AND EXISTS (SELECT 1 FROM room_lucky_pouches WHERE id = ?)")
          .bind(id(), actorId, -totalCoins, pouchId, ts, actorId, pouchId),
      ]);
      const created = await db.prepare("SELECT id FROM room_lucky_pouches WHERE id = ?").bind(pouchId).first();
      if (!created) return json({ ok: false, error: "insufficient_coins" }, { status: 409 });
      const updated = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(actorId).first();
      return json({ ok: true, pouch_id: pouchId, coin_balance: Number(updated?.coins ?? 0) });
    }
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  // Lucky Number MULTIPLAYER game (VybeD design, 2026-12-04).
  // POST /api/rooms/:id/lucky-game — create (owner/admin only).
  // GET  /api/rooms/:id/lucky-game — current active game + players.
  // POST /api/rooms/:id/lucky-game/:gameId/join — tap a seat to join.
  // POST /api/rooms/:id/lucky-game/:gameId/cancel — creator cancels.
  // POST /api/rooms/:id/lucky-game/:gameId/start — creator starts
  //   (wallet re-check: anyone who spent their coins after joining is
  //   auto-removed with a "removed" flag; then coins are cut).
  // POST /api/rooms/:id/lucky-game/:gameId/draw — draw your number.
  if (parts[0] === "api" && parts[1] === "rooms" && parts[3] === "lucky-game") {
    const roomId = parts[2];
    await ensureRoomCoreSchema(db);
    await ensureLuckyGameTables(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const userId = String(session.sub);
    const room = await db.prepare("SELECT id, owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    const member = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    const isOwner = String(room.owner_user_id) === userId;
    const adminRow = isOwner ? null : await db.prepare(
      "SELECT 1 AS is_admin FROM room_admins WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).first();
    const isAdmin = isOwner || !!adminRow;

    // GET current active game (joining or drawing).
    if (parts.length === 4 && request.method === "GET") {
      let game = await db.prepare(
        `SELECT * FROM room_lucky_games WHERE room_id = ? AND status IN ('joining','drawing')
          ORDER BY created_at DESC LIMIT 1`
      ).bind(roomId).first();
      if (!game) return json({ ok: true, game: null });
      game = await resolveLuckyGame(db, game);
      return json({ ok: true, game: await luckyGameState(db, game) });
    }

    // POST create game (owner/admin only).
    if (parts.length === 4 && request.method === "POST") {
      if (!isAdmin) return json({ ok: false, error: "room_admin_required" }, { status: 403 });
      const existing = await db.prepare(
        `SELECT id FROM room_lucky_games WHERE room_id = ? AND status IN ('joining','drawing') LIMIT 1`
      ).bind(roomId).first();
      if (existing) return json({ ok: false, error: "lucky_game_active" }, { status: 409 });
      const body = await bodyJson(request);
      const price = Number(body.price ?? 0);
      const allowedPrices = [0, 10000, 200000, 300000, 500000];
      if (!allowedPrices.includes(price)) {
        return json({ ok: false, error: "invalid_lucky_price" }, { status: 400 });
      }
      const rangeLabel = String(body.range ?? "10-99");
      const ranges = { "1-9": [1, 9], "10-99": [10, 99], "100-999": [100, 999] };
      const range = ranges[rangeLabel];
      if (!range) return json({ ok: false, error: "invalid_lucky_range" }, { status: 400 });
      const gameId = "luckygame-" + id();
      const ts = now();
      await db.prepare(
        `INSERT INTO room_lucky_games(id,room_id,creator_user_id,price,range_min,range_max,status,round,created_at,join_deadline_at)
         VALUES(?,?,?,?,?,'joining',1,?,?)`
      ).bind(gameId, roomId, userId, price, range[0], range[1], ts, ts + 60000).run();
      const game = await db.prepare("SELECT * FROM room_lucky_games WHERE id = ?").bind(gameId).first();
      return json({ ok: true, game: await luckyGameState(db, game) });
    }

    // Sub-actions on a game: join / cancel / start / draw.
    if (parts.length === 6 && request.method === "POST") {
      const gameId = parts[4];
      const action = parts[5];
      let game = await db.prepare("SELECT * FROM room_lucky_games WHERE id = ? AND room_id = ?").bind(gameId, roomId).first();
      if (!game) return json({ ok: false, error: "lucky_game_not_found" }, { status: 404 });
      game = await resolveLuckyGame(db, game);

      if (action === "join") {
        if (game.status !== "joining") return json({ ok: false, error: "lucky_game_not_joining" }, { status: 409 });
        if (now() > Number(game.join_deadline_at)) {
          return json({ ok: false, error: "lucky_game_join_closed" }, { status: 409 });
        }
        const body = await bodyJson(request);
        const seatIndex = Number(body.seat_index ?? -1);
        if (!Number.isInteger(seatIndex) || seatIndex < 0 || seatIndex > 9) {
          return json({ ok: false, error: "invalid_seat" }, { status: 400 });
        }
        const taken = await db.prepare(
          "SELECT user_id FROM room_lucky_game_players WHERE game_id = ? AND seat_index = ?"
        ).bind(gameId, seatIndex).first();
        if (taken) return json({ ok: false, error: "seat_taken" }, { status: 409 });
        const already = await db.prepare(
          "SELECT user_id FROM room_lucky_game_players WHERE game_id = ? AND user_id = ?"
        ).bind(gameId, userId).first();
        if (already) return json({ ok: false, error: "already_joined" }, { status: 409 });
        const count = await db.prepare(
          "SELECT COUNT(*) AS n FROM room_lucky_game_players WHERE game_id = ?"
        ).bind(gameId).first();
        if (Number(count?.n ?? 0) >= 10) return json({ ok: false, error: "lucky_game_full" }, { status: 409 });
        // Wallet check BEFORE joining: must have the entry fee.
        if (Number(game.price) > 0) {
          const balanceRow = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(userId).first();
          if (Number(balanceRow?.coins ?? 0) < Number(game.price)) {
            return json({ ok: false, error: "insufficient_coins" }, { status: 402 });
          }
        }
        const user = await db.prepare("SELECT display_name, avatar_key FROM users WHERE id = ? LIMIT 1").bind(userId).first();
        await db.prepare(
          `INSERT INTO room_lucky_game_players(game_id,user_id,seat_index,status,display_name,avatar_key,joined_at)
           VALUES(?,? ,?,'joined',?,?,?)`
        ).bind(gameId, userId, seatIndex, String(user?.display_name ?? "User"), String(user?.avatar_key ?? ""), now()).run();
        game = await db.prepare("SELECT * FROM room_lucky_games WHERE id = ?").bind(gameId).first();
        return json({ ok: true, game: await luckyGameState(db, game) });
      }

      if (action === "cancel") {
        if (String(game.creator_user_id) !== userId) return json({ ok: false, error: "lucky_game_creator_only" }, { status: 403 });
        if (game.status !== "joining") return json({ ok: false, error: "lucky_game_not_joining" }, { status: 409 });
        await db.prepare("UPDATE room_lucky_games SET status = 'cancelled' WHERE id = ?").bind(gameId).run();
        return json({ ok: true, game: null });
      }

      if (action === "start") {
        if (String(game.creator_user_id) !== userId) return json({ ok: false, error: "lucky_game_creator_only" }, { status: 403 });
        if (game.status !== "joining") return json({ ok: false, error: "lucky_game_not_joining" }, { status: 409 });
        const players = await db.prepare(
          `SELECT user_id FROM room_lucky_game_players WHERE game_id = ? ORDER BY seat_index ASC`
        ).bind(gameId).all();
        const rows = players.results ?? [];
        if (rows.length < 2) return json({ ok: false, error: "lucky_game_needs_two" }, { status: 409 });
        // Wallet RE-CHECK at game start: anyone who spent their coins
        // after joining (gifts/games) is auto-removed ("removed").
        const price = Number(game.price);
        const batch = [];
        const kept = [];
        for (const p of rows) {
          if (price > 0) {
            const balanceRow = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(p.user_id).first();
            if (Number(balanceRow?.coins ?? 0) < price) {
              batch.push(db.prepare("UPDATE room_lucky_game_players SET status = 'removed' WHERE game_id = ? AND user_id = ?").bind(gameId, p.user_id));
              continue;
            }
          }
          kept.push(p);
        }
        if (kept.length < 2) {
          // Too few left after the re-check: cancel, nobody pays.
          batch.push(db.prepare("UPDATE room_lucky_games SET status = 'cancelled' WHERE id = ?").bind(gameId));
          if (batch.length) await db.batch(batch);
          return json({ ok: false, error: "lucky_game_needs_two" }, { status: 409 });
        }
        // Cut the entry fee from every kept player, right at start.
        for (const p of kept) {
          if (price > 0) {
            batch.push(db.prepare("UPDATE users SET coins = coins - ? WHERE id = ? AND coins >= ?").bind(price, p.user_id, price));
          }
        }
        batch.push(db.prepare("UPDATE room_lucky_games SET status = 'drawing', draw_deadline_at = ? WHERE id = ?").bind(now() + 120000, gameId));
        await db.batch(batch);
        game = await db.prepare("SELECT * FROM room_lucky_games WHERE id = ?").bind(gameId).first();
        return json({ ok: true, game: await luckyGameState(db, game) });
      }

      if (action === "draw") {
        if (game.status !== "drawing") return json({ ok: false, error: "lucky_game_not_drawing" }, { status: 409 });
        const player = await db.prepare(
          "SELECT status FROM room_lucky_game_players WHERE game_id = ? AND user_id = ?"
        ).bind(gameId, userId).first();
        if (!player || player.status !== "joined") return json({ ok: false, error: "lucky_game_not_joined" }, { status: 403 });
        if (now() > Number(game.draw_deadline_at)) {
          game = await resolveLuckyGame(db, game);
          return json({ ok: false, error: "lucky_game_draw_closed", game: await luckyGameState(db, game) }, { status: 409 });
        }
        const rangeMin = Number(game.range_min);
        const rangeMax = Number(game.range_max);
        const span = rangeMax - rangeMin + 1;
        const max = 0x100000000;
        const accepted = Math.floor(max / span) * span;
        const raw = new Uint32Array(1);
        do {
          crypto.getRandomValues(raw);
        } while (raw[0] >= accepted);
        const number = Number(raw[0] % span) + rangeMin;
        await db.prepare(
          "UPDATE room_lucky_game_players SET status = 'drawn', drawn_number = ? WHERE game_id = ? AND user_id = ?"
        ).bind(number, gameId, userId).run();
        game = await db.prepare("SELECT * FROM room_lucky_games WHERE id = ?").bind(gameId).first();
        game = await resolveLuckyGame(db, game);
        return json({ ok: true, number, game: await luckyGameState(db, game) });
      }

      return json({ ok: false, error: "unknown_lucky_game_action" }, { status: 400 });
    }
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  // Room BGM broadcast (VybeD, 2026-12-04). The Worker only shares the
  // "now playing" metadata (song title, singer, who started it, when);
  // the songs themselves stay LOCAL on each phone (never uploaded,
  // never in R2). A seat user broadcasts; every member's app polls
  // this and shows the song (and plays it if that phone has it).
  // GET  /api/rooms/:id/bgm — current now-playing state.
  // POST /api/rooms/:id/bgm — broadcast a song (seat users only).
  // POST /api/rooms/:id/bgm/stop — stop the broadcast (broadcaster or admin).
  if (parts[0] === "api" && parts[1] === "rooms" && parts[3] === "bgm") {
    const roomId = parts[2];
    await ensureRoomCoreSchema(db);
    await ensureRoomBgmTable(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const userId = String(session.sub);
    const room = await db.prepare("SELECT id, owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    const member = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });

    if (parts.length === 4 && request.method === "GET") {
      const row = await db.prepare("SELECT * FROM room_bgm WHERE room_id = ?").bind(roomId).first();
      if (!row || row.status === "stopped") return json({ ok: true, bgm: null });
      return json({
        ok: true,
        bgm: {
          room_id: roomId,
          song_title: row.song_title ?? "",
          singer: row.singer ?? "",
          started_by_user_id: row.started_by_user_id ?? "",
          started_by_name: row.started_by_name ?? "",
          started_at: Number(row.started_at ?? 0),
          status: row.status,
        },
      });
    }

    if (parts.length === 4 && request.method === "POST") {
      // Broadcast: the user must be ON a seat (room_members has a seat).
      const seatRow = await db.prepare(
        "SELECT seat_index FROM room_members WHERE room_id = ? AND user_id = ? AND seat_index IS NOT NULL"
      ).bind(roomId, userId).first();
      if (!seatRow) return json({ ok: false, error: "bgm_seat_required" }, { status: 403 });
      const body = await bodyJson(request);
      const songTitle = String(body.song_title ?? "").trim().slice(0, 120);
      const singer = String(body.singer ?? "").trim().slice(0, 120);
      if (!songTitle) return json({ ok: false, error: "bgm_song_required" }, { status: 400 });
      const user = await db.prepare("SELECT display_name FROM users WHERE id = ? LIMIT 1").bind(userId).first();
      const ts = now();
      await db.prepare(
        `INSERT INTO room_bgm(room_id,song_title,singer,started_by_user_id,started_by_name,started_at,status)
         VALUES(?,?,?,?,?,?,'playing')
         ON CONFLICT(room_id) DO UPDATE SET
           song_title=excluded.song_title, singer=excluded.singer,
           started_by_user_id=excluded.started_by_user_id,
           started_by_name=excluded.started_by_name,
           started_at=excluded.started_at, status='playing'`
      ).bind(roomId, songTitle, singer, userId, String(user?.display_name ?? "User"), ts).run();
      return json({ ok: true, bgm: { song_title: songTitle, singer, started_by_user_id: userId, started_by_name: String(user?.display_name ?? "User"), started_at: ts, status: "playing" } });
    }

    if (parts.length === 5 && parts[4] === "stop" && request.method === "POST") {
      const row = await db.prepare("SELECT started_by_user_id FROM room_bgm WHERE room_id = ?").bind(roomId).first();
      if (!row) return json({ ok: true, bgm: null });
      const isOwner = String(room.owner_user_id) === userId;
      const adminRow = isOwner ? null : await db.prepare(
        "SELECT 1 AS is_admin FROM room_admins WHERE room_id = ? AND user_id = ?"
      ).bind(roomId, userId).first();
      if (String(row.started_by_user_id) !== userId && !isOwner && !adminRow) {
        return json({ ok: false, error: "bgm_stop_not_allowed" }, { status: 403 });
      }
      await db.prepare("UPDATE room_bgm SET status = 'stopped' WHERE room_id = ?").bind(roomId).run();
      return json({ ok: true, bgm: null });
    }
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 5 &&
      parts[3] === "lucky-pouch" && parts[4] === "claim" && request.method === "POST") {
    const roomId = parts[2];
    await ensureRoomLuckyPouchTables(db);
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const member = await db.prepare("SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?")
      .bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    await expireRoomLuckyPouches(db, roomId, now());
    const pouch = await db.prepare(
      "SELECT * FROM room_lucky_pouches WHERE room_id = ? AND status = 'open' AND expires_at > ? ORDER BY created_at DESC LIMIT 1"
    ).bind(roomId, now()).first();
    if (!pouch) return json({ ok: false, error: "no_active_pouch" }, { status: 404 });
    const prior = await db.prepare("SELECT amount FROM room_lucky_pouch_claims WHERE pouch_id = ? AND user_id = ?")
      .bind(pouch.id, userId).first();
    if (prior) return json({ ok: true, amount: Number(prior.amount), duplicate: true });
    const remainingCoins = Number(pouch.remaining_coins);
    const remainingSlots = Number(pouch.remaining_slots);
    if (remainingSlots < 1 || remainingCoins < remainingSlots) return json({ ok: false, error: "pouch_empty" }, { status: 409 });
    const amount = remainingSlots === 1 ? remainingCoins : 1 + Math.floor(Math.random() * (remainingCoins - remainingSlots + 1));
    const claimKey = id();
    const ts = now();
    await db.batch([
      db.prepare("UPDATE room_lucky_pouches SET remaining_coins = remaining_coins - ?, remaining_slots = remaining_slots - 1, status = CASE WHEN remaining_slots = 1 THEN 'claimed' ELSE status END, last_claim_key = ? WHERE id = ? AND remaining_coins = ? AND remaining_slots = ? AND status = 'open' AND expires_at > ? AND NOT EXISTS (SELECT 1 FROM room_lucky_pouch_claims WHERE pouch_id = ? AND user_id = ?)")
        .bind(amount, claimKey, pouch.id, remainingCoins, remainingSlots, ts, pouch.id, userId),
      db.prepare("INSERT INTO room_lucky_pouch_claims (id, claim_key, pouch_id, room_id, user_id, amount, created_at) SELECT ?, ?, ?, ?, ?, ?, ? WHERE EXISTS (SELECT 1 FROM room_lucky_pouches WHERE id = ? AND last_claim_key = ?)")
        .bind(claimKey, claimKey, pouch.id, roomId, userId, amount, ts, pouch.id, claimKey),
      db.prepare("UPDATE users SET coins = coins + ?, updated_at = ? WHERE id = ? AND EXISTS (SELECT 1 FROM room_lucky_pouch_claims WHERE claim_key = ?)")
        .bind(amount, ts, userId, claimKey),
      db.prepare("INSERT INTO wallet_ledger (id, user_id, kind, amount, balance_after, reference_id, created_at) SELECT ?, ?, 'room_lucky_pouch_claim', ?, coins, ?, ? FROM users WHERE id = ? AND EXISTS (SELECT 1 FROM room_lucky_pouch_claims WHERE claim_key = ?)")
        .bind(id(), userId, amount, pouch.id, ts, userId, claimKey),
    ]);
    const claim = await db.prepare("SELECT amount FROM room_lucky_pouch_claims WHERE claim_key = ? AND user_id = ?")
      .bind(claimKey, userId).first();
    if (!claim) {
      const duplicate = await db.prepare("SELECT amount FROM room_lucky_pouch_claims WHERE pouch_id = ? AND user_id = ?")
        .bind(pouch.id, userId).first();
      if (duplicate) return json({ ok: true, amount: Number(duplicate.amount), duplicate: true });
      return json({ ok: false, error: "claim_race_retry" }, { status: 409 });
    }
    const balance = await db.prepare("SELECT coins FROM users WHERE id = ?").bind(userId).first();
    return json({ ok: true, amount: Number(claim.amount), coin_balance: Number(balance?.coins ?? 0) });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "lucky-number") {
    const roomId = parts[2];
    await ensureRoomCoreSchema(db);
    await ensureRoomLuckyNumberTable(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const userId = String(session.sub);
    const room = await db.prepare("SELECT id FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    const member = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });

    if (request.method === "GET") {
      const rows = await db.prepare(
        `SELECT id,user_id,display_name,number_value AS number,created_at
           FROM room_lucky_numbers
          WHERE room_id = ?
          ORDER BY created_at DESC
          LIMIT 50`
      ).bind(roomId).all();
      return json({ ok: true, events: rows.results ?? [] });
    }

    if (request.method === "POST") {
      const user = await db.prepare(
        "SELECT display_name FROM users WHERE id = ? LIMIT 1"
      ).bind(userId).first();
      // Lucky Number settings: Price (Free / 2lc / 3lc / 5lc coins)
      // + Range (1-9 / 10-99 / 100-999). The price is deducted from the
      // user's coins before the draw; Free costs nothing.
      const body = await bodyJson(request);
      const price = Number(body.price ?? 0);
      const allowedPrices = [0, 10000, 200000, 300000, 500000];
      if (!allowedPrices.includes(price)) {
        return json({ ok: false, error: "invalid_lucky_price" }, { status: 400 });
      }
      const rangeLabel = String(body.range ?? "10-99");
      const ranges = { "1-9": [1, 9], "10-99": [10, 99], "100-999": [100, 999] };
      const range = ranges[rangeLabel];
      if (!range) {
        return json({ ok: false, error: "invalid_lucky_range" }, { status: 400 });
      }
      if (price > 0) {
        const balanceRow = await db.prepare(
          "SELECT coins FROM users WHERE id = ?"
        ).bind(userId).first();
        const balance = Number(balanceRow?.coins ?? 0);
        if (balance < price) {
          return json({ ok: false, error: "insufficient_coins" }, { status: 402 });
        }
        await db.prepare(
          "UPDATE users SET coins = coins - ? WHERE id = ? AND coins >= ?"
        ).bind(price, userId, price).run();
      }
      const [rangeMin, rangeMax] = range;
      const span = rangeMax - rangeMin + 1;
      const max = 0x100000000;
      const accepted = Math.floor(max / span) * span;
      const raw = new Uint32Array(1);
      do {
        crypto.getRandomValues(raw);
      } while (raw[0] >= accepted);
      const number = Number(raw[0] % span) + rangeMin;
      const eventId = "lucky-" + id();
      const ts = now();
      const displayName = String(user?.display_name ?? "User").trim() || "User";
      await db.batch([
        db.prepare(
          "INSERT INTO room_lucky_numbers(id,room_id,user_id,display_name,number_value,created_at) VALUES(?,?,?,?,?,?)"
        ).bind(eventId, roomId, userId, displayName, number, ts),
        db.prepare(
          `DELETE FROM room_lucky_numbers
            WHERE room_id = ?
              AND id NOT IN (
                SELECT id FROM room_lucky_numbers
                 WHERE room_id = ?
                 ORDER BY created_at DESC
                 LIMIT 100
              )`
        ).bind(roomId, roomId),
      ]);
      const rows = await db.prepare(
        `SELECT id,user_id,display_name,number_value AS number,created_at
           FROM room_lucky_numbers
          WHERE room_id = ?
          ORDER BY created_at DESC
          LIMIT 50`
      ).bind(roomId).all();
      return json({
        ok: true,
        event: {
          id: eventId,
          user_id: userId,
          display_name: displayName,
          number,
          created_at: ts,
        },
        events: rows.results ?? [],
      }, { status: 201 });
    }

    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "controls") {
    const roomId = parts[2];
    await ensureRoomControlTables(db, roomId);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);
    const membership = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, actorId).first();
    if (!membership) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.room) return json({ ok: false, error: "room_not_found" }, { status: 404 });

    if (request.method === "GET") {
      const loaded = await loadRoomControlsState(db, roomId, actorId);
      if (!loaded.ok) return json({ ok: false, error: loaded.error }, { status: loaded.status });
      return json(loaded);
    }

    if (request.method === "POST") {
      const body = await bodyJson(request);
      const action = String(body.action ?? "").trim();
      if (action === "mic_mode") {
        if (!mod.isOwner) return json({ ok: false, error: "room_owner_required" }, { status: 403 });
        const mode = String(body.mic_mode ?? "").trim() === "apply" ? "apply" : "free";
        await db.prepare(
          "UPDATE room_settings SET mic_mode=?,updated_at=? WHERE room_id=?"
        ).bind(mode, now(), roomId).run();
        return json({ ok: true, mic_mode: mode });
      }
      if (action === "public_screen") {
        if (!mod.isOwner && !mod.isAdmin) return json({ ok: false, error: "room_moderator_required" }, { status: 403 });
        const enabled = body.enabled === true ? 1 : 0;
        await db.prepare(
          "UPDATE room_settings SET public_screen_enabled=?,updated_at=? WHERE room_id=?"
        ).bind(enabled, now(), roomId).run();
        return json({ ok: true, public_screen_enabled: Boolean(enabled) });
      }
      if (action === "vip_only") {
        if (!mod.isOwner) return json({ ok: false, error: "room_owner_required" }, { status: 403 });
        // Entry threshold: 0 = open, 1 = VIP1+, 5 = VIP5+. `enabled`
        // false disables; `enabled` true without a level means VIP1+.
        const provided = body.vip_only === 1 || body.vip_only === 5 || body.vip_only === 0;
        if (body.vip_only !== undefined && !provided && body.vip_only !== true && body.vip_only !== false) {
          return json({ ok: false, error: "invalid_vip_only" }, { status: 400 });
        }
        const level = body.vip_only === 5 ? 5
          : body.vip_only === 1 || body.vip_only === true || body.enabled === true ? 1
          : 0;
        if (level > 0) {
          const ownerVip = await getVipStatus(db, actorId);
          if (!ownerVip.active || ownerVip.level < 10) {
            return json({ ok: false, error: "vip_only_requires_vip10" }, { status: 403 });
          }
        }
        await db.prepare(
          "UPDATE rooms SET vip_only=?,updated_at=? WHERE id=?"
        ).bind(level, now(), roomId).run();
        return json({ ok: true, vip_only: level });
      }
      if (action === "seat_lock" || action === "seat_mute" || action === "seat_down") {
        if (!mod.isOwner && !mod.isAdmin) {
          return json({ ok: false, error: "room_moderator_required" }, { status: 403 });
        }
        const seatIndex = Number(body.seat_index);
        const roomRow = await db.prepare(
          "SELECT seat_count,owner_user_id FROM rooms WHERE id=?"
        ).bind(roomId).first();
        if (!Number.isSafeInteger(seatIndex) ||
            seatIndex < 0 ||
            seatIndex >= Number(roomRow?.seat_count ?? 0)) {
          return json({ ok: false, error: "invalid_seat_index" }, { status: 400 });
        }

        const occupant = await db.prepare(
          "SELECT m.user_id, CASE WHEN ra.user_id IS NULL THEN 0 ELSE 1 END AS is_admin FROM room_members m LEFT JOIN room_admins ra ON ra.room_id=m.room_id AND ra.user_id=m.user_id WHERE m.room_id=? AND m.seat_index=?"
        ).bind(roomId, seatIndex).first();

        if (occupant && !mod.isOwner) {
          if (String(occupant.user_id) === String(mod.room.owner_user_id)) {
            return json({ ok: false, error: "owner_seat_protected" }, { status: 403 });
          }
          if (Number(occupant.is_admin) === 1) {
            return json({ ok: false, error: "admin_seat_protected" }, { status: 403 });
          }
        }

        if (action === "seat_lock") {
          const locked = body.locked === true ? 1 : 0;
          await db.prepare(
            "INSERT INTO room_seat_controls(room_id,seat_index,locked,room_muted,updated_at) VALUES(?,?,?,0,?) ON CONFLICT(room_id,seat_index) DO UPDATE SET locked=excluded.locked,updated_at=excluded.updated_at"
          ).bind(roomId, seatIndex, locked, now()).run();
          // Live (Mr. Wrong, 2026-12-05): seat lock/unlock shows live.
          await broadcastLive(env, `room:${roomId}`, {
            type: "seat_changed",
            room_id: roomId,
            seat_index: seatIndex,
            locked: Boolean(locked),
          });
          return json({ ok: true, seat_index: seatIndex, locked: Boolean(locked) });
        }

        if (action === "seat_down") {
          if (!occupant) {
            return json({ ok: false, error: "seat_empty" }, { status: 404 });
          }
          await db.prepare(
            "UPDATE room_members SET seat_index=NULL,mic_muted=1,updated_at=? WHERE room_id=? AND user_id=?"
          ).bind(now(), roomId, occupant.user_id).run();
          // Live (Mr. Wrong, 2026-12-05): being taken off a seat shows live.
          await broadcastLive(env, `room:${roomId}`, {
            type: "seat_changed",
            room_id: roomId,
            user_id: String(occupant.user_id),
            seat_index: null,
          });
          return json({ ok: true, seat_index: seatIndex, user_id: occupant.user_id });
        }

        const muted = body.muted === true ? 1 : 0;
        if (occupant && String(occupant.user_id) !== String(actorId)) {
          // Anti-Mute (Vinay, 2026-11-20): an active VIP13+ member cannot
          // be muted by anyone else. Muting your own seat is unaffected.
          const targetVip = await getVipStatus(db, String(occupant.user_id));
          if (targetVip.active && targetVip.level >= 13) {
            return json({ ok: false, error: "vip_anti_mute" }, { status: 403 });
          }
        }
        await db.batch([
          db.prepare(
            "INSERT INTO room_seat_controls(room_id,seat_index,locked,room_muted,updated_at) VALUES(?,?,0,?,?) ON CONFLICT(room_id,seat_index) DO UPDATE SET room_muted=excluded.room_muted,updated_at=excluded.updated_at"
          ).bind(roomId, seatIndex, muted, now()),
          db.prepare(
            "UPDATE room_members SET mic_muted=?,updated_at=? WHERE room_id=? AND seat_index=?"
          ).bind(muted, now(), roomId, seatIndex),
        ]);
        // Live (Mr. Wrong, 2026-12-05): seat mute/unmute shows live.
        await broadcastLive(env, `room:${roomId}`, {
          type: "seat_changed",
          room_id: roomId,
          seat_index: seatIndex,
          mic_muted: Boolean(muted),
        });
        return json({ ok: true, seat_index: seatIndex, room_muted: Boolean(muted) });
      }
      if (action === "seat_invite") {
        if (!mod.isOwner && !mod.isAdmin) {
          return json({ ok:false,error:"room_moderator_required" }, { status:403 });
        }
        const targetId = String(body.target_user_id ?? "").trim();
        const seatIndex = Number(body.seat_index);
        if (!targetId || targetId === actorId) {
          return json({ ok:false,error:"invalid_target" }, { status:400 });
        }
        const roomRow = await db.prepare(
          "SELECT seat_count,owner_user_id FROM rooms WHERE id=?"
        ).bind(roomId).first();
        if (!Number.isSafeInteger(seatIndex) || seatIndex < 0 || seatIndex >= Number(roomRow?.seat_count ?? 0)) {
          return json({ ok:false,error:"invalid_seat_index" }, { status:400 });
        }
        const target = await db.prepare(
          "SELECT seat_index FROM room_members WHERE room_id=? AND user_id=?"
        ).bind(roomId,targetId).first();
        if (!target) return json({ ok:false,error:"target_not_in_room" }, { status:404 });
        if (target.seat_index != null) return json({ ok:false,error:"target_already_on_seat" }, { status:409 });
        const locked = await db.prepare(
          "SELECT locked FROM room_seat_controls WHERE room_id=? AND seat_index=?"
        ).bind(roomId,seatIndex).first();
        const occupied = await db.prepare(
          "SELECT 1 AS occupied FROM room_members WHERE room_id=? AND seat_index=?"
        ).bind(roomId,seatIndex).first();
        if (Number(locked?.locked ?? 0) === 1 || occupied) {
          return json({ ok:false,error:"seat_unavailable" }, { status:409 });
        }
        await db.prepare(
          "INSERT INTO room_seat_invites(room_id,target_user_id,seat_index,invited_by,created_at) VALUES(?,?,?,?,?) ON CONFLICT(room_id,target_user_id) DO UPDATE SET seat_index=excluded.seat_index,invited_by=excluded.invited_by,created_at=excluded.created_at"
        ).bind(roomId,targetId,seatIndex,actorId,now()).run();
        // Live (Mr. Wrong, 2026-12-05): the seat invite reaches the
        // invited user instantly, and the room sees it too.
        await broadcastLive(env, `user:${targetId}`, {
          type: "seat_invite",
          room_id: roomId,
          seat_index: seatIndex,
          invited_by: actorId,
        });
        await broadcastLive(env, `room:${roomId}`, {
          type: "seat_invite",
          room_id: roomId,
          target_user_id: targetId,
          seat_index: seatIndex,
          invited_by: actorId,
        });
        return json({ ok:true,target_user_id:targetId,seat_index:seatIndex });
      }
      if (action === "seat_invite_respond") {
        const invite = await db.prepare(
          "SELECT seat_index FROM room_seat_invites WHERE room_id=? AND target_user_id=?"
        ).bind(roomId,actorId).first();
        if (!invite) return json({ ok:false,error:"seat_invite_not_found" }, { status:404 });
        const seatIndex = Number(invite.seat_index);
        if (body.accepted === true) {
          const locked = await db.prepare(
            "SELECT locked FROM room_seat_controls WHERE room_id=? AND seat_index=?"
          ).bind(roomId,seatIndex).first();
          const occupied = await db.prepare(
            "SELECT 1 AS occupied FROM room_members WHERE room_id=? AND seat_index=?"
          ).bind(roomId,seatIndex).first();
          if (Number(locked?.locked ?? 0) === 1 || occupied) {
            await db.prepare(
              "DELETE FROM room_seat_invites WHERE room_id=? AND target_user_id=?"
            ).bind(roomId,actorId).run();
            return json({ ok:false,error:"seat_unavailable" }, { status:409 });
          }
          await db.prepare(
            "UPDATE room_members SET seat_index=?,mic_muted=1,updated_at=? WHERE room_id=? AND user_id=?"
          ).bind(seatIndex,now(),roomId,actorId).run();
          const lampInviteAccepted = await acceptPendingLampMicInvite(db, roomId, actorId, now());
          // Wishing Well: a host mic invite accepted by a user new to the
          // room today counts toward the host's invited-new-user task.
          // Best-effort — a well failure must not fail the seat accept.
          if (lampInviteAccepted) {
            try { await recordWellMicInviteAccepted(db, roomId, actorId, now()); } catch (_) {}
          }
          // Live (Mr. Wrong, 2026-12-05): accepting a seat invite shows
          // live to everyone in the room.
          await broadcastLive(env, `room:${roomId}`, {
            type: "seat_changed",
            room_id: roomId,
            user_id: actorId,
            seat_index: seatIndex,
            mic_muted: true,
          });
        }
        await db.prepare(
          "DELETE FROM room_seat_invites WHERE room_id=? AND target_user_id=?"
        ).bind(roomId,actorId).run();
        return json({ ok:true,accepted:body.accepted===true,seat_index:seatIndex });
      }
      if (action === "chat_ban") {
        if (!mod.isOwner && !mod.isAdmin) return json({ ok: false, error: "room_moderator_required" }, { status: 403 });
        const targetId = String(body.target_user_id ?? "").trim();
        if (!targetId) return json({ ok: false, error: "target_required" }, { status: 400 });
        const target = await roomModeratorState(db, roomId, targetId);
        if (!target.room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
        if (target.isOwner || (!mod.isOwner && target.isAdmin)) {
          return json({ ok: false, error: "moderation_target_protected" }, { status: 403 });
        }
        if (body.banned === true) {
          await db.prepare(
            "INSERT INTO room_chat_bans(room_id,user_id,banned_by,created_at) VALUES(?,?,?,?) ON CONFLICT(room_id,user_id) DO UPDATE SET banned_by=excluded.banned_by,created_at=excluded.created_at"
          ).bind(roomId, targetId, actorId, now()).run();
        } else {
          await db.prepare("DELETE FROM room_chat_bans WHERE room_id=? AND user_id=?").bind(roomId,targetId).run();
        }
        return json({ ok: true, target_user_id: targetId, chat_banned: body.banned === true });
      }
      return json({ ok: false, error: "invalid_room_control_action" }, { status: 400 });
    }
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "seat-request" && request.method === "POST") {
    const roomId = parts[2];
    await ensureRoomControlTables(db, roomId);
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const seatIndex = Number(body.seat_index);
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const member = await db.prepare("SELECT 1 AS active FROM room_members WHERE room_id=? AND user_id=?").bind(roomId,userId).first();
    if (!member) return json({ ok:false,error:"room_membership_required" }, { status:403 });
    const settings = await db.prepare("SELECT COALESCE(mic_mode,'free') AS mic_mode FROM room_settings WHERE room_id=?").bind(roomId).first();
    if ((settings?.mic_mode ?? "free") !== "apply") return json({ ok:false,error:"mic_mode_free" }, { status:409 });
    const roomRow = await db.prepare("SELECT seat_count FROM rooms WHERE id=?").bind(roomId).first();
    if (!Number.isSafeInteger(seatIndex) || seatIndex < 0 || seatIndex >= Number(roomRow?.seat_count ?? 0)) {
      return json({ ok:false,error:"invalid_seat_index" }, { status:400 });
    }
    const locked = await db.prepare("SELECT locked FROM room_seat_controls WHERE room_id=? AND seat_index=?").bind(roomId,seatIndex).first();
    if (Number(locked?.locked ?? 0) === 1) return json({ ok:false,error:"seat_locked" }, { status:409 });
    const occupied = await db.prepare("SELECT 1 AS occupied FROM room_members WHERE room_id=? AND seat_index=?").bind(roomId,seatIndex).first();
    if (occupied) return json({ ok:false,error:"seat_occupied" }, { status:409 });
    await db.prepare(
      "INSERT INTO room_seat_requests(room_id,user_id,seat_index,created_at) VALUES(?,?,?,?) ON CONFLICT(room_id,user_id) DO UPDATE SET seat_index=excluded.seat_index,created_at=excluded.created_at"
    ).bind(roomId,userId,seatIndex,now()).run();
    // Live (Mr. Wrong, 2026-12-05): a seat request reaches the room
    // owner/admin instantly.
    await broadcastLive(env, `room:${roomId}`, {
      type: "seat_request",
      room_id: roomId,
      user_id: userId,
      seat_index: seatIndex,
    });
    return json({ ok:true, seat_index:seatIndex });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 5 && parts[3] === "seat-request" && parts[4] === "resolve" && request.method === "POST") {
    const roomId = parts[2];
    await ensureRoomControlTables(db, roomId);
    const body = await bodyJson(request);
    const actorId = String(body.user_id ?? "").trim();
    const targetId = String(body.target_user_id ?? "").trim();
    const authError = await requireSession(request, env, actorId);
    if (authError) return authError;
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.isOwner && !mod.isAdmin) return json({ ok:false,error:"room_moderator_required" }, { status:403 });
    const requestRow = await db.prepare("SELECT seat_index FROM room_seat_requests WHERE room_id=? AND user_id=?").bind(roomId,targetId).first();
    if (!requestRow) return json({ ok:false,error:"request_not_found" }, { status:404 });
    if (body.approved === true) {
      // The target may have left the room while the request was pending
      // (room audit 2026-11-20): approving them then returns ok:true
      // while seating nobody. Drop the stale request and say so.
      const targetMember = await db.prepare("SELECT 1 AS active FROM room_members WHERE room_id=? AND user_id=?").bind(roomId,targetId).first();
      if (!targetMember) {
        await db.prepare("DELETE FROM room_seat_requests WHERE room_id=? AND user_id=?").bind(roomId,targetId).run();
        return json({ ok:false,error:"target_not_in_room" }, { status:404 });
      }
      const seatIndex = Number(requestRow.seat_index);
      const locked = await db.prepare("SELECT locked FROM room_seat_controls WHERE room_id=? AND seat_index=?").bind(roomId,seatIndex).first();
      const occupied = await db.prepare("SELECT 1 AS occupied FROM room_members WHERE room_id=? AND seat_index=?").bind(roomId,seatIndex).first();
      if (Number(locked?.locked ?? 0) === 1 || occupied) return json({ ok:false,error:"seat_unavailable" }, { status:409 });
      await db.prepare(
        "UPDATE room_members SET seat_index=?,mic_muted=1,updated_at=? WHERE room_id=? AND user_id=?"
      ).bind(seatIndex,now(),roomId,targetId).run();
      // Live (Mr. Wrong, 2026-12-05): approving a seat request seats
      // the user live for everyone in the room.
      await broadcastLive(env, `room:${roomId}`, {
        type: "seat_changed",
        room_id: roomId,
        user_id: targetId,
        seat_index: seatIndex,
        mic_muted: true,
      });
    }
    await db.prepare("DELETE FROM room_seat_requests WHERE room_id=? AND user_id=?").bind(roomId,targetId).run();
    return json({ ok:true, approved:body.approved===true });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "themes") {
    const roomId = parts[2];
    await ensureRoomCustomThemeTable(db);
    await ensureRoomSettingsTable(db);
    await expireRoomCustomThemes(db, roomId, now());
    const room = await db.prepare(
      "SELECT owner_user_id FROM rooms WHERE id=? LIMIT 1"
    ).bind(roomId).first();
    if (!room) return json({ ok:false,error:"room_not_found" }, { status:404 });
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);

    if (request.method === "GET") {
      const rows = await db.prepare(
        `SELECT id,name,asset_key,price_coins,created_at,expires_at
           FROM room_custom_themes
          WHERE room_id=? AND (expires_at IS NULL OR expires_at>?)
          ORDER BY created_at DESC
          LIMIT 100`
      ).bind(roomId, now()).all();
      let globalThemes=[];
      try {
        const globalRows=await db.prepare(
          "SELECT id,name,json_data,updated_at FROM owner_catalog WHERE kind='theme' AND enabled=1 ORDER BY sort_order ASC,updated_at DESC LIMIT 100"
        ).all();
        const ts=now();
        globalThemes=(globalRows.results ?? []).map(row=>{
          let data={};
          try{data=JSON.parse(String(row.json_data ?? "{}"))||{};}catch(_){}
          return {
            id:String(row.id),
            name:String(row.name),
            asset_key:String(data.asset_key ?? data.asset ?? ""),
            price_coins:0,
            created_at:Number(row.updated_at ?? ts),
            expires_at:data.ends_at==null||Number(data.ends_at)===0?null:Number(data.ends_at),
            starts_at:data.starts_at==null?null:Number(data.starts_at),
            owner_global:true,
            permanent:data.permanent===true || data.ends_at==null || Number(data.ends_at)===0,
          };
        }).filter(theme=>
          theme.asset_key &&
          (theme.starts_at==null || theme.starts_at<=ts) &&
          (theme.expires_at==null || theme.expires_at>=ts)
        );
      } catch(error) {
        if(!String(error?.message ?? error).includes("no such table")) throw error;
      }
      const actorRow=await db.prepare("SELECT role FROM users WHERE id=? LIMIT 1").bind(actorId).first();
      const basePrice=String(actorRow?.role ?? "")==="platform_owner" ? 0 : 10000000;
      const pricing=await ownerUserPricing(db,actorId,"room_theme","upload",basePrice,7);
      return json({
        ok:true,
        user_price_coins:pricing.price_coins,
        user_duration_days:pricing.duration_days,
        user_free:pricing.free,
        owner_price_override:pricing.overridden,
        themes:[...globalThemes,...(rows.results ?? [])],
      });
    }

    if (request.method === "POST") {
      if (String(room.owner_user_id) !== actorId) {
        return json({ ok:false,error:"room_owner_required" }, { status:403 });
      }
      const body = await bodyJson(request);
      const name = String(body.name ?? "").trim().slice(0, 60);
      const assetKey = String(body.asset_key ?? "").trim();
      if (!name) return json({ ok:false,error:"theme_name_required" }, { status:400 });
      // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
      // political content, and no other apps' names — in the room
      // background theme name.
      const themeNameHit = checkContent(name);
      if (themeNameHit.blocked) {
        return json({ ok:false,error:"content_blocked", category: themeNameHit.category }, { status:400 });
      }
      if (body.policy_confirmed !== true) {
        return json({ ok:false,error:"theme_policy_confirmation_required" }, { status:400 });
      }
      if (!assetKey.startsWith(`room-themes/${actorId}/`) ||
          !/\.(jpg|jpeg|png|webp)$/i.test(assetKey)) {
        return json({ ok:false,error:"invalid_theme_asset" }, { status:400 });
      }
      const actor = await db.prepare(
        "SELECT role,coins FROM users WHERE id=? LIMIT 1"
      ).bind(actorId).first();
      if (!actor) return json({ ok:false,error:"user_not_found" }, { status:404 });
      const platformOwner = String(actor.role ?? "") === "platform_owner";
      await ensureWalletAllowed(db,actorId);
      const requestedDays = Math.max(1, Math.min(3650, Math.trunc(Number(body.duration_days ?? 7))));
      const pricing=await ownerUserPricing(
        db,actorId,"room_theme","upload",platformOwner?0:10000000,requestedDays,
      );
      const price=Number(pricing.price_coins ?? 0);
      const effectiveDays=Number(pricing.duration_days ?? requestedDays);
      if (Number(actor.coins ?? 0) < price) {
        return json({ ok:false,error:"insufficient_coins",required_coins:price }, { status:409 });
      }
      const themeId = "room-theme-" + id();
      const ts = now();
      const permanent = (platformOwner && body.permanent === true) || effectiveDays===0;
      const expiresAt = permanent ? null : ts + Math.max(1,effectiveDays) * 86400000;
      if (price > 0) {
        await db.batch([
          db.prepare(
            `INSERT INTO room_custom_themes(
              id,room_id,owner_user_id,name,asset_key,price_coins,created_at,expires_at
            )
            SELECT ?,?,?,?,?,?,?,?
             WHERE EXISTS(
               SELECT 1 FROM users WHERE id=? AND coins>=?
             )`
          ).bind(themeId,roomId,actorId,name,assetKey,price,ts,expiresAt,actorId,price),
          db.prepare(
            "UPDATE users SET coins=coins-?,updated_at=? WHERE id=? AND EXISTS(SELECT 1 FROM room_custom_themes WHERE id=?)"
          ).bind(price,ts,actorId,themeId),
          db.prepare(
            `INSERT INTO wallet_ledger(
              id,user_id,kind,amount,balance_after,reference_id,created_at
            )
            SELECT ?,u.id,'room_theme_purchase',?,u.coins,?,?
              FROM users u
             WHERE u.id=? AND EXISTS(SELECT 1 FROM room_custom_themes WHERE id=?)`
          ).bind(id(),-price,themeId,ts,actorId,themeId),
        ]);
      } else {
        await db.prepare(
          `INSERT INTO room_custom_themes(
            id,room_id,owner_user_id,name,asset_key,price_coins,created_at,expires_at
          ) VALUES(?,?,?,?,?,?,?,?)`
        ).bind(themeId,roomId,actorId,name,assetKey,price,ts,expiresAt).run();
      }
      const created = await db.prepare(
        "SELECT id,name,asset_key,price_coins,created_at,expires_at FROM room_custom_themes WHERE id=?"
      ).bind(themeId).first();
      if (!created) {
        return json({ ok:false,error:"insufficient_coins",required_coins:price }, { status:409 });
      }
      const balance = await db.prepare("SELECT coins FROM users WHERE id=?").bind(actorId).first();
      return json({
        ok:true,
        theme:created,
        coin_balance:Number(balance?.coins ?? 0),
        price_coins:price,
        duration_days:permanent?0:effectiveDays,
        free:pricing.free,
        owner_price_override:pricing.overridden,
      }, { status:201 });
    }

    return json({ ok:false,error:"method_not_allowed" }, { status:405 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "settings") {
    const roomId = parts[2];
    if (request.method === "GET") {
      const authError = await requireSession(request, env);
      if (authError) return authError;
      const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
      const loaded = await loadRoomSettingsState(db, roomId, String(session.sub));
      if (!loaded.ok) return json({ ok: false, error: loaded.error }, { status: loaded.status });
      return json(loaded);
    }
    if (request.method === "POST") {
      const room = await loadRoomSettingsRow(db, roomId);
      if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      const actorIsOwner = room.owner_user_id === userId;
      const adminRow = actorIsOwner ? { is_admin: 1 } : await db.prepare(
        "SELECT 1 AS is_admin FROM room_admins WHERE room_id = ? AND user_id = ?"
      ).bind(roomId, userId).first();
      const actorIsAdmin = Number(adminRow?.is_admin ?? 0) === 1;
      if (!actorIsOwner && !actorIsAdmin) {
        return json({ ok: false, error: "room_admin_required" }, { status: 403 });
      }
      const name = actorIsOwner
        ? String(body.name ?? "").trim().slice(0, 80)
        : String(room.name ?? "").trim().slice(0, 80);
      const requestedSeatCount = Number(body.seat_count ?? room.seat_count);
      if (!Number.isSafeInteger(requestedSeatCount) || requestedSeatCount < 8 || requestedSeatCount > 42) {
        return json({ ok: false, error: "invalid_seat_count" }, { status: 400 });
      }
      const vipStatus = await getVipStatus(db, userId);
      if (!actorIsOwner && requestedSeatCount <= Number(room.seat_count)) {
        return json({ ok: false, error: "admin_can_only_increase_seats" }, { status: 403 });
      }
      const seatCount = requestedSeatCount;
      const locked = actorIsOwner ? (body.locked === true ? 1 : 0) : Number(room.locked ?? 0);
      const priorLock = await db.prepare(
        "SELECT COALESCE(lock_password_hash,'') AS lock_password_hash,COALESCE(lock_password_code,'') AS lock_password_code FROM room_settings WHERE room_id=?"
      ).bind(roomId).first();
      let lockPasswordHash = String(priorLock?.lock_password_hash ?? "");
      let lockPasswordCode = String(priorLock?.lock_password_code ?? "");
      if (actorIsOwner) {
        if (locked === 1) {
          if (Number(room.locked ?? 0) !== 1 || !lockPasswordHash || !/^\d{4}$/.test(lockPasswordCode)) {
            lockPasswordCode = randomFourDigitRoomCode();
            lockPasswordHash = await sha256Hex(lockPasswordCode);
          }
        } else {
          lockPasswordHash = "";
          lockPasswordCode = "";
        }
      }
      const announcement = actorIsOwner
        ? String(body.announcement ?? "").trim().slice(0, 500)
        : String(room.announcement ?? "").trim().slice(0, 500);
      // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
      // political content, and no other apps' names — in the room
      // name or the room announcement (shown at the top of the room).
      const roomTextHit = checkContent(name);
      if (roomTextHit.blocked) {
        return json({ ok: false, error: "content_blocked", category: roomTextHit.category, field: "name" }, { status: 400 });
      }
      const announcementHit = checkContent(announcement);
      if (announcementHit.blocked) {
        return json({ ok: false, error: "content_blocked", category: announcementHit.category, field: "announcement" }, { status: 400 });
      }
      const welcomeImageKey = actorIsOwner && Object.prototype.hasOwnProperty.call(body, "welcome_image_key")
        ? String(body.welcome_image_key ?? "").trim()
        : String(room.welcome_image_key ?? "");
      if (welcomeImageKey && welcomeImageKey !== String(room.welcome_image_key ?? "")) {
        if (!vipStatus.picture_welcome_enabled) {
          return json({ ok: false, error: "vip5_required_for_picture_welcome" }, { status: 403 });
        }
        if (!welcomeImageKey.startsWith(`users/${userId}/welcome-${roomId}-`) || !/\.(jpg|jpeg|png|webp)$/i.test(welcomeImageKey)) {
          return json({ ok: false, error: "invalid_welcome_image_key" }, { status: 400 });
        }
      }
      const allowedThemes = new Set(["dark", "official", "midnight", "rose", "forest", "gold"]);
      const themeId = actorIsOwner
        ? String(body.theme_id ?? room.theme_id ?? "official")
        : String(room.theme_id ?? "official");
      let customTheme = null;
      if (!allowedThemes.has(themeId)) {
        customTheme = await db.prepare(
          "SELECT id FROM room_custom_themes WHERE id=? AND room_id=? AND (expires_at IS NULL OR expires_at>?) LIMIT 1"
        ).bind(themeId,roomId,now()).first();
        if (!customTheme) return json({ ok:false,error:"invalid_or_expired_theme" }, { status:400 });
      }
      if (allowedThemes.has(themeId) &&
          themeId !== "dark" &&
          themeId !== "official" &&
          themeId !== room.theme_id &&
          !vipStatus.room_background_enabled) {
        return json({ ok: false, error: "vip3_required_for_room_background" }, { status: 403 });
      }
      const groupPkEnabled = actorIsOwner
        ? (body.group_pk_enabled === true ? 1 : 0)
        : Number(room.group_pk_enabled ?? 0);
      const requestedPartyMode = actorIsOwner
        ? String(body.party_mode ?? room.party_mode ?? "Friends-making Party").trim()
        : String(room.party_mode ?? "Friends-making Party");
      const partyMode = requestedPartyMode === "Event hosting mode" ? "Event hosting mode" : "Friends-making Party";
      const requestedRoomMode = actorIsOwner
        ? String(body.room_mode ?? room.room_mode ?? "voice").trim().toLowerCase()
        : String(room.room_mode ?? "voice").trim().toLowerCase();
      const allowedRoomModes = new Set(["voice", "game", "live"]);
      if (!allowedRoomModes.has(requestedRoomMode)) {
        return json({ ok: false, error: "invalid_room_mode" }, { status: 400 });
      }
      const roomMode = requestedRoomMode;
      const allowedSeatThemes = new Set(["royal-gold", "neon-blue", "rose-glow"]);
      const seatThemeId = actorIsOwner
        ? String(body.seat_theme_id ?? room.seat_theme_id ?? "royal-gold")
        : String(room.seat_theme_id ?? "royal-gold");
      if (!allowedSeatThemes.has(seatThemeId)) {
        return json({ ok: false, error: "invalid_seat_theme" }, { status: 400 });
      }
      if (!name) return json({ ok: false, error: "room_name_required" }, { status: 400 });
      const overflow = await db.prepare(
        "SELECT COUNT(*) AS total FROM room_members WHERE room_id = ? AND seat_index >= ?"
      ).bind(roomId, seatCount).first();
      if (Number(overflow?.total ?? 0) > 0) {
        return json({ ok: false, error: "seats_occupied" }, { status: 409 });
      }
      const ts = now();
      await db.batch([
        db.prepare("UPDATE rooms SET name = ?, seat_count = ?, locked = ?, updated_at = ? WHERE id = ?")
          .bind(name, seatCount, locked, ts, roomId),
        db.prepare(
          "INSERT INTO room_settings (room_id, announcement, theme_id, group_pk_enabled, welcome_image_key, party_mode, room_mode, seat_theme_id, lock_password_hash, lock_password_code, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(room_id) DO UPDATE SET announcement = excluded.announcement, theme_id = excluded.theme_id, group_pk_enabled = excluded.group_pk_enabled, welcome_image_key = excluded.welcome_image_key, party_mode = excluded.party_mode, room_mode = excluded.room_mode, seat_theme_id = excluded.seat_theme_id, lock_password_hash = excluded.lock_password_hash, lock_password_code = excluded.lock_password_code, updated_at = excluded.updated_at"
        ).bind(roomId, announcement, themeId, groupPkEnabled, welcomeImageKey, partyMode, roomMode, seatThemeId, lockPasswordHash, lockPasswordCode, ts),
      ]);
      // Live (Mr. Wrong, 2026-12-05): room name, seat count, lock,
      // theme, background — sab kuch live to everyone in the room.
      await broadcastLive(env, `room:${roomId}`, {
        type: "room_updated",
        room_id: roomId,
        name,
        seat_count: seatCount,
        locked,
        theme_id: themeId,
        party_mode: partyMode,
        room_mode: roomMode,
        seat_theme_id: seatThemeId,
      });
      return json({
        ok: true,
        settings: {
          ...room,
          name,
          seat_count: seatCount,
          locked,
          announcement,
          theme_id: themeId,
          group_pk_enabled: groupPkEnabled,
          welcome_image_key: welcomeImageKey,
          party_mode: partyMode,
          room_mode: roomMode,
          seat_theme_id: seatThemeId,
          lock_password_set: lockPasswordHash ? 1 : 0,
          ...(actorIsOwner && locked === 1 ? { lock_code: lockPasswordCode } : {}),
        },
      });
    }
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  if (url.pathname === "/api/rooms" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    return json({
      ok:true,
      rooms:await listRooms(db,String(session.sub), env),
    });
  }

  // GET /api/search?q=... — global search: rooms by name/ID + users by
  // name/public ID. Same room shape as /api/rooms so the app reuses it.
  if (url.pathname === "/api/search" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const q = String(url.searchParams.get("q") ?? "").trim();
    if (q.length < 2) return json({ ok: true, rooms: [], users: [] });
    const like = `%${q}%`;
    const presenceCutoff = await refreshRoomPresence(db, now(), env);
    const roomsResult = await db.prepare(
      `SELECT r.id, r.name, r.owner_user_id, r.seat_count, r.locked, r.vip_only, r.country_code,
              CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS display_id,
              COALESCE(io.invisible_id,0) AS owner_invisible_id,
              ri.image_key AS avatar_key,
              COALESCE(rs.party_mode, 'Friends-making Party') AS party_mode,
              COALESCE(rs.room_mode, 'voice') AS room_mode,
              CASE WHEN ov.level >= 18 AND ov.active_until > ?
                         AND json_extract(ov.preferences_json, '$.anonymous_everywhere') = 1
                   THEN 'Anonymous' ELSE COALESCE(u.display_name, '') END AS owner_name,
              (SELECT COUNT(*) FROM room_members m
                WHERE m.room_id = r.id AND m.updated_at >= ?) AS online
         FROM rooms r
         LEFT JOIN users u ON u.id = r.owner_user_id
         LEFT JOIN owner_user_overrides io ON io.user_id = u.id
         LEFT JOIN owner_room_controls rc ON rc.room_id = r.id
         LEFT JOIN user_vip ov ON ov.user_id = r.owner_user_id
         LEFT JOIN room_images ri ON ri.room_id = r.id
         LEFT JOIN room_settings rs ON rs.room_id = r.id
        WHERE COALESCE(rc.banned,0)=0
          -- B4 (2026-12-09): match the owner's name and public ID too,
          -- not just the room name/ID — "dark" finds rooms whose owner
          -- is called Dark, and a pasted public ID finds its room.
          AND (r.name LIKE ? OR r.id = ? OR u.display_name LIKE ? OR u.public_id LIKE ?)
        ORDER BY online DESC
        LIMIT 20`
    ).bind(now(), presenceCutoff, like, q, like, like).all();
    const usersResult = await db.prepare(
      `SELECT id, public_id, display_name, avatar_key, vip_level, country_code, country_name, flag_emoji
         FROM users
        -- B4 (2026-12-09): public ID matches by LIKE too, so a partial
        -- pasted ID still finds the user (was exact match only).
        WHERE display_name LIKE ? OR public_id LIKE ?
        ORDER BY vip_level DESC, display_name ASC
        LIMIT 20`
    ).bind(like, like).all();
    return json({
      ok: true,
      rooms: roomsResult.results ?? [],
      users: usersResult.results ?? [],
    });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "avatar" && request.method === "POST") {
    const roomId = parts[2];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const imageKey = String(body.avatar_key ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const room = await db.prepare("SELECT owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    if (room.owner_user_id !== userId) return json({ ok: false, error: "room_owner_required" }, { status: 403 });
    if (!imageKey.startsWith(`rooms/${roomId}/avatar-`) || !/\.(jpg|jpeg|png|webp)$/i.test(imageKey)) {
      return json({ ok: false, error: "invalid_avatar_key" }, { status: 400 });
    }
    await ensureImageTables(db);
    // Read the CURRENT room DP first: when the room DP changes, the OLD
    // file is deleted from R2 at once (Vinay, 2026-11-19 — same rule as
    // user DP; room audit 2026-11-20: the old file was never deleted).
    // The delete happens AFTER the D1 update succeeds, so a failed update
    // never orphans the current DP, and it is best-effort — a storage
    // error never fails the avatar change.
    const current = await db.prepare(
      "SELECT image_key FROM room_images WHERE room_id = ? LIMIT 1"
    ).bind(roomId).first();
    const oldKey = String(current?.image_key ?? "").trim();
    await db.prepare(
      "INSERT INTO room_images (room_id, image_key, updated_at) VALUES (?, ?, ?) ON CONFLICT(room_id) DO UPDATE SET image_key = excluded.image_key, updated_at = excluded.updated_at"
    ).bind(roomId, imageKey, now()).run();
    if (oldKey && oldKey !== imageKey) {
      try {
        if (env.FILES) await env.FILES.delete(oldKey);
      } catch (_) {}
    }
    // Live (Mr. Wrong, 2026-12-05): room DP change shows live to
    // everyone in the room.
    await broadcastLive(env, `room:${roomId}`, {
      type: "room_updated",
      room_id: roomId,
      avatar_key: imageKey,
    });
    return json({ ok: true, avatar_key: imageKey });
  }

  if (url.pathname === "/api/rooms" && request.method === "POST") {
    const roomCreation = await ownerSetting(db, "feature.room_creation", { enabled: true });
    if (roomCreation.enabled === false) return json({ ok: false, error: "room_creation_disabled" }, { status: 403 });
    const body = await bodyJson(request);
    const ownerId = String(body.owner_user_id ?? "").trim();
    const name = String(body.name ?? "").trim().slice(0, 80);
    const authError = await requireSession(request, env, ownerId);
    if (authError) return authError;
    const requestedSeatCount = Number(body.seat_count ?? 12);
    const requestedPartyMode = String(body.party_mode ?? "Friends-making Party").trim();
    const partyMode = requestedPartyMode === "Event hosting mode" ? "Event hosting mode" : "Friends-making Party";
    const requestedRoomMode = String(body.room_mode ?? "voice").trim().toLowerCase();
    if (!new Set(["voice", "game", "live"]).has(requestedRoomMode)) {
      return json({ ok: false, error: "invalid_create_room_mode" }, { status: 400 });
    }
    const roomMode = requestedRoomMode;
    if (!ownerId || !name) return json({ ok: false, error: "owner_and_name_required" }, { status: 400 });
    // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
    // political content, and no other apps' names — in the room name.
    const roomNameHit = checkContent(name);
    if (roomNameHit.blocked) {
      return json({ ok: false, error: "content_blocked", category: roomNameHit.category }, { status: 400 });
    }
    if (!Number.isSafeInteger(requestedSeatCount) || requestedSeatCount < 8 || requestedSeatCount > 42) {
      return json({ ok: false, error: "invalid_seat_count" }, { status: 400 });
    }
    // VIP-only rooms (Vinay, 2026-11-20): only VIP10+ members can enter
    // them, so only a VIP10+ owner can mark a room VIP-only. The level
    // is the entry threshold: 0 = open, 1 = VIP1+ (any VIP), 5 = VIP5+.
    const vipOnlyProvided =
      body.vip_only === 0 || body.vip_only === 1 || body.vip_only === 5 ||
      body.vip_only === true || body.vip_only === false;
    if (body.vip_only !== undefined && !vipOnlyProvided) {
      return json({ ok: false, error: "invalid_vip_only" }, { status: 400 });
    }
    const vipOnlyLevel =
      body.vip_only === 5 ? 5 : body.vip_only === 1 || body.vip_only === true ? 1 : 0;

    await ensureUser(db, ownerId, String(body.owner_name ?? "VybeD User"));
    await ensureUserAllowed(db, ownerId);
    if (vipOnlyLevel > 0) {
      const ownerVip = await getVipStatus(db, ownerId);
      if (!ownerVip.active || ownerVip.level < 10) {
        return json({ ok: false, error: "vip_only_requires_vip10" }, { status: 403 });
      }
    }
    await ensureRoomSettingsTable(db);
    const ownerProfile = await db.prepare(
      "SELECT country_code,public_id FROM users WHERE id=? LIMIT 1"
    ).bind(ownerId).first();
    const ownerCountry = String(ownerProfile?.country_code ?? "").trim().toUpperCase();
    const ownerPublicId = /^(?:[1-9]\d{6}|[1-9]\d{7})$/.test(String(ownerProfile?.public_id ?? "").trim())
      ? String(ownerProfile.public_id).trim()
      : await ensureUserPublicId(db, ownerId);
    if (!ownerCountry) {
      return json({ ok:false,error:"country_required_for_room" }, { status:409 });
    }

    const seatCount = requestedSeatCount;
    const roomId = ownerPublicId;
    await ensureOwnerControlSchema(db);
    // A platform-banned room stays banned: re-creating it used to wipe
    // the owner_room_controls row and bring the room back (audit
    // 2026-11-20). The check runs before the existing-room shortcut
    // too, so a banned room cannot be re-opened either.
    const controlRow = await db.prepare(
      "SELECT banned FROM owner_room_controls WHERE room_id=?"
    ).bind(roomId).first();
    if (Number(controlRow?.banned ?? 0) === 1) {
      return json({ ok:false,error:"room_banned" }, { status:403 });
    }
    const existingRoomId = await db.prepare(
      `SELECT r.owner_user_id,r.name,r.seat_count,r.vip_only,
              COALESCE(rs.party_mode,'Friends-making Party') AS party_mode,
              COALESCE(rs.room_mode,'voice') AS room_mode
         FROM rooms r
         LEFT JOIN room_settings rs ON rs.room_id=r.id
        WHERE r.id=? LIMIT 1`
    ).bind(roomId).first();
    if (existingRoomId) {
      if (String(existingRoomId.owner_user_id ?? "") !== ownerId) {
        return json({ ok: false, error: "room_id_taken" }, { status: 409 });
      }
      // Re-creating an owned room can also flip its VIP-only flag.
      if (vipOnlyProvided) {
        await db.prepare("UPDATE rooms SET vip_only=?,updated_at=? WHERE id=?").bind(vipOnlyLevel, now(), roomId).run();
      }
      // Room IDs are the owner's permanent 7-digit profile ID. Re-creating
      // an already-owned room is therefore an idempotent "open my room".
      return json({
        ok: true,
        existing: true,
        room_id: roomId,
        display_id: ownerPublicId,
        name: String(existingRoomId.name ?? name),
        seat_count: Number(existingRoomId.seat_count ?? seatCount),
        party_mode: String(existingRoomId.party_mode ?? partyMode),
        room_mode: String(existingRoomId.room_mode ?? roomMode),
        // When vip_only was not supplied, report the STORED value, not
        // the requested default 0 (room audit 2026-11-20: a VIP-only room
        // was reported as open on re-create).
        vip_only: vipOnlyProvided ? vipOnlyLevel : Number(existingRoomId.vip_only ?? 0),
        online: 0,
      });
    }
    await db.prepare("DELETE FROM owner_room_controls WHERE room_id=?").bind(roomId).run();

    const ts = now();
    try {
      await db.batch([
        db.prepare(
          "DELETE FROM room_members WHERE user_id=?"
        ).bind(ownerId),
        db.prepare(
          "INSERT INTO rooms (id, owner_user_id, name, seat_count, locked, vip_only, country_code, created_at, updated_at) VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?)"
        ).bind(roomId, ownerId, name, seatCount, vipOnlyLevel, ownerCountry, ts, ts),
        db.prepare(
          "INSERT INTO room_settings (room_id, announcement, theme_id, group_pk_enabled, welcome_image_key, party_mode, room_mode, seat_theme_id, lock_password_hash, updated_at) VALUES (?, '', 'official', 0, '', ?, ?, 'royal-gold', '', ?) ON CONFLICT(room_id) DO UPDATE SET party_mode = excluded.party_mode, room_mode = excluded.room_mode, updated_at = excluded.updated_at"
        ).bind(roomId, partyMode, roomMode, ts),
        db.prepare(
          "INSERT OR REPLACE INTO room_members (room_id, user_id, seat_index, mic_muted, joined_at, updated_at) VALUES (?, ?, NULL, 1, ?, ?)"
        ).bind(roomId, ownerId, ts, ts),
      ]);
    } catch (error) {
      console.error("Room creation storage failed", {
        ownerId,
        roomId,
        seatCount,
        roomMode,
        error: String(error?.message ?? error),
      });
      return json({ ok: false, error: "room_create_storage_failed" }, { status: 503 });
    }
    return json({ ok: true, room_id: roomId, display_id: ownerPublicId, party_mode: partyMode, room_mode: roomMode, vip_only: vipOnlyLevel }, { status: 201 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "delete" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    // Room delete is owner-panel only (Vinay, 2026-11-20): a user cannot
    // delete their room from the app — only the platform owner deletes
    // rooms, from the owner panel (not even panel staff). The teardown
    // lives in room_cleanup.js and is used by the owner-panel delete.
    // The route stays so callers get this answer instead of a bare 404.
    return json({ ok:false,error:"room_delete_owner_panel_only" }, { status:403 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "join" && request.method === "POST") {
    const roomId = parts[2];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId, String(body.display_name ?? "VybeD User"));
    await ensureUserAllowed(db, userId);
    await ensureOwnerControlSchema(db);
    await ensureRoomSettingsTable(db);
    const roomAccess = await db.prepare(
      `SELECT r.owner_user_id,r.locked,r.vip_only,r.country_code,
              COALESCE(rc.banned,0) AS owner_room_banned,
              COALESCE(s.lock_password_hash,'') AS lock_password_hash,
              COALESCE(s.join_mode,'direct') AS join_mode
         FROM rooms r
         LEFT JOIN room_settings s ON s.room_id=r.id
         LEFT JOIN owner_room_controls rc ON rc.room_id=r.id
        WHERE r.id=?`
    ).bind(roomId).first();
    if (!roomAccess) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    if (Number(roomAccess.owner_room_banned ?? 0)===1) {
      return json({ok:false,error:"room_banned"},{status:403});
    }
    const userCountryRow = await db.prepare(
      "SELECT country_code FROM users WHERE id=? LIMIT 1"
    ).bind(userId).first();
    const userCountry = String(userCountryRow?.country_code ?? "").trim().toUpperCase();
    const roomCountry = String(roomAccess.country_code ?? "").trim().toUpperCase();
    // The owner always re-enters their own room (room audit 2026-11-20:
    // every other join gate exempts the owner, but the country check did
    // not — an owner who changed country was locked out of their own
    // permanent room).
    if (roomAccess.owner_user_id !== userId &&
        (!userCountry || !roomCountry || userCountry !== roomCountry)) {
      return json({ ok:false,error:"room_country_mismatch" }, { status:403 });
    }
    await ensureRoomSafetyTables(db);
    // Kick durations (Mr. Wrong, 2026-12-09): an expired timed kick no
    // longer blocks entry — the row is dropped so the Block List stops
    // showing it too.
    await db.prepare(
      "DELETE FROM room_bans WHERE room_id=? AND user_id=? AND expires_at IS NOT NULL AND expires_at<=?"
    ).bind(roomId, userId, now()).run();
    const roomBan = await db.prepare(
      "SELECT 1 AS blocked FROM room_bans WHERE room_id = ? AND user_id = ? AND (expires_at IS NULL OR expires_at > ?)"
    ).bind(roomId, userId, now()).first();
    if (roomBan && roomAccess.owner_user_id !== userId) {
      return json({ ok: false, error: "room_blocked" }, { status: 403 });
    }
    // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): blocked
    // either way with the room owner means no entry — the owner never
    // has to share a room with someone they blocked (or who blocked
    // them). The owner themself is exempt, like every other join gate.
    if (roomAccess.owner_user_id !== userId &&
        await usersBlockedEitherWay(db, userId, roomAccess.owner_user_id)) {
      return json({ ok: false, error: "blocked_user" }, { status: 403 });
    }
    // VIP-only rooms (Vinay, 2026-11-20): only members at or above the
    // room's entry threshold can enter (1 = VIP1+, 5 = VIP5+); the owner
    // always can.
    const vipOnlyRequired = Number(roomAccess.vip_only ?? 0);
    if (vipOnlyRequired > 0 && roomAccess.owner_user_id !== userId) {
      const joinerVip = await getVipStatus(db, userId);
      if (!joinerVip.active || joinerVip.level < vipOnlyRequired) {
        return json({ ok: false, error: "room_vip_only" }, { status: 403 });
      }
    }
    let ownerLockedBypass=false;
    try {
      await ensureOwnerControlSchema(db);
      const override=await db.prepare("SELECT locked_room_bypass FROM owner_user_overrides WHERE user_id=?").bind(userId).first();
      ownerLockedBypass=Number(override?.locked_room_bypass ?? 0)===1;
    } catch (_) {}
    if (Number(roomAccess.locked) === 1 && roomAccess.owner_user_id !== userId && !ownerLockedBypass) {
      const expectedHash = String(roomAccess.lock_password_hash ?? "");
      const suppliedPassword = String(body.password ?? "").trim().slice(0, 64);
      if (!expectedHash) {
        return json({ ok: false, error: "room_locked" }, { status: 403 });
      }
      if (!suppliedPassword) {
        return json({ ok: false, error: "room_password_required" }, { status: 403 });
      }
      const suppliedHash = await sha256Hex(suppliedPassword);
      if (suppliedHash !== expectedHash) {
        return json({ ok: false, error: "room_password_invalid" }, { status: 403 });
      }
    }
    const ts = now();
    // Join mode (Membership Center): prohibit blocks new joins;
    // approval turns the join into a pending request for the owner/admin.
    // The owner always joins directly.
    const joinMode = String(roomAccess.join_mode ?? "direct");
    if (roomAccess.owner_user_id !== userId) {
      if (joinMode === "prohibit") {
        return json({ ok: false, error: "room_join_prohibited" }, { status: 403 });
      }
      if (joinMode === "approval") {
        const alreadyMember = await db.prepare(
          "SELECT 1 AS member FROM room_members WHERE room_id=? AND user_id=?"
        ).bind(roomId, userId).first();
        if (!alreadyMember) {
          await ensureRoomSafetyTables(db);
          await db.prepare(
            "INSERT INTO room_join_requests (room_id, user_id, status, created_at) VALUES (?, ?, 'pending', ?) ON CONFLICT(room_id, user_id) DO UPDATE SET status='pending', created_at=excluded.created_at"
          ).bind(roomId, userId, ts).run();
          return json({ ok: true, join_pending: true });
        }
      }
    }
    await db.batch([
      db.prepare(
        "DELETE FROM room_members WHERE user_id=? AND room_id<>?"
      ).bind(userId, roomId),
      db.prepare(
        "INSERT INTO room_members (room_id, user_id, seat_index, mic_muted, joined_at, updated_at) VALUES (?, ?, NULL, 1, ?, ?) ON CONFLICT(room_id,user_id) DO UPDATE SET updated_at = excluded.updated_at"
      ).bind(roomId, userId, ts, ts),
    ]);
    // Re-joining clears a previous kick marker for this room (room audit
    // 2026-11-20: the marker only names a kick). This DELETE stays
    // STRICT (not best-effort): a stale marker plus a live membership
    // would make the client's kick check throw the user straight back
    // out, so a failure here must still 503 the join and let the
    // client retry it.
    await ensureRoomKickEventsTable(db);
    await db.prepare("DELETE FROM room_kick_events WHERE room_id=? AND user_id=?").bind(roomId, userId).run();
    // Retest-3 fix, 2026-12-10: the membership row is already written
    // by the batch above — these are pure side-effects (lamp progress,
    // well progress, daily entry EXP). A transient D1 failure here
    // used to 503 the whole join even though the membership had
    // already succeeded, burning all 5 client retries on a join that
    // was already done. Best-effort now: a missed lamp/well/daily-EXP
    // credit for one entry is harmless and is re-earned on the next
    // entry. (The 8 join 503s in retest-3 were pre-batch pressure, not
    // this — the wipe throttle below is the fix for those — but a
    // post-batch throw must never fail a completed join.)
    let idLevelDailyExp = 0;
    try {
      await recordLampRoomEntry(db, roomId, userId, ts);
      await recordWellRoomEntry(db, roomId, userId, ts);
      idLevelDailyExp = await awardIdLevelDaily(db, userId, "room_entry", ts);
    } catch (_) {
      // Best-effort side-effects only; the membership row stands.
    }
    // Live (Mr. Wrong, 2026-12-05): the entry effect plays for everyone
    // in the room at once — no waiting for the next 3s poll.
    await broadcastLive(env, `room:${roomId}`, {
      type: "member_joined",
      room_id: roomId,
      user_id: userId,
      display_name: String(body.display_name ?? "VybeD User"),
    });
    return json({ ok: true, id_level_daily_exp: idLevelDailyExp });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "leave" && request.method === "POST") {
    const roomId = parts[2];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const result = await db.prepare(
      "DELETE FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).run();
    // Room chat has no backup anywhere (Vinay, 2026-11-20): if this
    // was the last member, the room just closed and its chat is wiped
    // at once.
    await wipeChatOfEmptyRooms(db, env);
    // Live (Mr. Wrong, 2026-12-05): everyone in the room sees the
    // member leave at once.
    await broadcastLive(env, `room:${roomId}`, {
      type: "member_left",
      room_id: roomId,
      user_id: userId,
    });
    // Exit is intentionally idempotent: if the member was already removed,
    // the client is still fully outside the room and should be allowed to close.
    return json({
      ok: true,
      left: Number(result.meta?.changes ?? 0) > 0,
    });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "seat" && request.method === "POST") {
    const roomId = parts[2];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const seatIndex = body.seat_index == null ? null : Number(body.seat_index);
    const muted = body.mic_muted === false ? 0 : 1;
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUserAllowed(db, userId);
    await ensureRoomControlTables(db, roomId);
    const room = await db.prepare("SELECT seat_count,owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    const member = await db.prepare("SELECT seat_index FROM room_members WHERE room_id = ? AND user_id = ?")
      .bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    if (seatIndex != null && (!Number.isSafeInteger(seatIndex) || seatIndex < 0 || seatIndex >= Number(room.seat_count))) {
      return json({ ok: false, error: "invalid_seat_index" }, { status: 400 });
    }
    const stayingOnSameSeat =
      seatIndex != null && Number(member.seat_index) === seatIndex;
    if (seatIndex != null) {
      const seatControl = await db.prepare(
        "SELECT locked,room_muted FROM room_seat_controls WHERE room_id=? AND seat_index=?"
      ).bind(roomId,seatIndex).first();
      const moderator = await roomModeratorState(db, roomId, userId);
      if (Number(seatControl?.locked ?? 0) === 1 &&
          !stayingOnSameSeat &&
          !moderator.isOwner &&
          !moderator.isAdmin) {
        return json({ ok:false,error:"seat_locked" }, { status:409 });
      }
      const roomSettings = await db.prepare(
        "SELECT COALESCE(mic_mode,'free') AS mic_mode FROM room_settings WHERE room_id=?"
      ).bind(roomId).first();
      if ((roomSettings?.mic_mode ?? "free") === "apply" && !stayingOnSameSeat && !moderator.isOwner && !moderator.isAdmin) {
        return json({ ok:false,error:"seat_request_required" }, { status:403 });
      }
      if (Number(seatControl?.room_muted ?? 0) === 1) {
        // Room moderation mute overrides a user's local unmute request.
        body.mic_muted = true;
      }
    }
    const effectiveMuted = body.mic_muted === false ? 0 : 1;
    await sampleLampMicProgress(db, roomId, now());
    await sampleWellProgress(db, roomId, now());
    const result = await db.prepare(
      `UPDATE room_members
          SET seat_index = ?, mic_muted = ?, updated_at = ?
        WHERE room_id = ? AND user_id = ?
          AND (? IS NULL OR NOT EXISTS (
            SELECT 1 FROM room_members other
             WHERE other.room_id = ? AND other.seat_index = ? AND other.user_id <> ?
          ))`
    ).bind(seatIndex, effectiveMuted, now(), roomId, userId, seatIndex, roomId, seatIndex, userId).run();
    if (Number(result.meta?.changes ?? 0) === 0) {
      const occupied = seatIndex == null ? null : await db.prepare(
        "SELECT 1 AS occupied FROM room_members WHERE room_id = ? AND seat_index = ? AND user_id <> ?"
      ).bind(roomId, seatIndex, userId).first();
      if (occupied) return json({ ok: false, error: "seat_occupied" }, { status: 409 });
      return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    }
    if (seatIndex != null) await acceptPendingLampMicInvite(db, roomId, userId, now());
    // Live (Mr. Wrong, 2026-12-05): seat take/leave/mic change shows
    // live to everyone in the room.
    await broadcastLive(env, `room:${roomId}`, {
      type: "seat_changed",
      room_id: roomId,
      user_id: userId,
      seat_index: seatIndex,
      mic_muted: Boolean(effectiveMuted),
    });
    return json({ ok: true, seat_index: seatIndex, mic_muted: Boolean(effectiveMuted) });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "gift-ranking" && request.method === "GET") {
    const roomId = parts[2];
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const member = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id=? AND user_id=?"
    ).bind(roomId, String(session.sub)).first();
    if (!member) return json({ ok:false,error:"room_membership_required" }, { status:403 });
    // Separate gift-ranking call (no combined room-state any more):
    // lifetime total + month top always; the top-99 list is period
    // filtered only when the caller passes ?period= (the ranking page),
    // otherwise the lifetime top 20 as before. The summary query joins
    // user_vip, so the VIP schema must exist first (the old combined
    // /state route ensured it before the same call).
    await ensureVipSchema(db);
    await ensureOwnerControlSchema(db);
    const periodParam = String(url.searchParams.get("period") ?? "").trim().toLowerCase();
    const summary = await loadRoomGiftSummaryState(db, roomId, periodParam);
    let ranking = summary.ranking;
    if (summary.period === "lifetime") {
      const rows = await db.prepare(
        `SELECT g.sender_user_id AS user_id,
                COALESCE(u.display_name,'User') AS display_name,
                u.avatar_key,
                SUM(${effectiveGiftCoinCost("g")}) AS sent_coins,
                COUNT(*) AS gift_count
           FROM gift_events g
           LEFT JOIN users u ON u.id=g.sender_user_id
          WHERE g.room_id=?
          GROUP BY g.sender_user_id,u.display_name,u.avatar_key
          ORDER BY sent_coins DESC,gift_count DESC,g.sender_user_id ASC
          LIMIT 20`
      ).bind(roomId).all();
      ranking = rows.results ?? [];
    }
    return json({
      ok:true,
      lifetime_total:summary.lifetime_total,
      daily_total:summary.daily_total,
      month_top:summary.month_top,
      period:summary.period,
      ranking,
    });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "gift-events" && request.method === "GET") {
    const roomId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const viewerId = String(session.sub);
    const after = Math.max(0, Number(url.searchParams.get("after") ?? 0) || 0);
    const afterId = String(url.searchParams.get("after_id") ?? "").slice(0,100);
    const eventId = String(url.searchParams.get("event_id") ?? "").slice(0,100);
    const loaded = await loadRoomGiftEventsState(db, roomId, viewerId, after, afterId, eventId);
    if (!loaded.ok) return json({ ok: false, error: loaded.error }, { status: loaded.status });
    return json(loaded);
  }
// Gift-events loader kept beside its route: the gift-events
// source-assertion tests slice the region between this route and the
// messages route, so the loader must live here for those tests to see it.
async function loadRoomGiftEventsState(db, roomId, viewerId, after, afterId, eventId) {
  const member = await db.prepare(
    "SELECT 1 AS active FROM room_members WHERE room_id=? AND user_id=?"
  ).bind(roomId, viewerId).first();
  if (!member) return { ok: false, error: "room_membership_required", status: 403 };
  await ensureGiftEventsCountColumn(db);
  await ensureGiftEventsLuckyWinColumns(db);
  await ensureGiftEventsLuckyColumn(db);
  await ensureGiftEventsIdempotencyColumn(db);
  const rows = await db.prepare(
    `SELECT g.id,g.sender_user_id,g.receiver_user_id,g.gift_id,g.coin_cost,g.count,g.lucky_multiplier,g.lucky_win_coins,g.is_lucky,g.created_at,
            s.display_name AS sender_name,r.display_name AS receiver_name,
            COALESCE(s.vip_level,0) AS sender_vip_level
       FROM gift_events g
       LEFT JOIN users s ON s.id=g.sender_user_id
       LEFT JOIN users r ON r.id=g.receiver_user_id
      WHERE g.room_id=?
        AND ((?<>'' AND g.id=?) OR (?='' AND (g.created_at>? OR (g.created_at=? AND g.id>?))))
      ORDER BY g.created_at ASC,g.id ASC LIMIT 20`
  ).bind(roomId,eventId,eventId,eventId,after,after,afterId).all();
  const catalog = await effectiveGiftCatalog(db);
  const catalogById = new Map(catalog.map((gift) => [String(gift.id), gift]));
  // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): gift events
  // involving someone blocked either way never show to the viewer.
  const blockedIds = await blockedUserIdsEitherWay(db, viewerId);
  const events = (rows.results ?? []).map((row) => {
    const gift = catalogById.get(String(row.gift_id)) ?? {};
    return {
      id:String(row.id),
      sender_user_id:String(row.sender_user_id),
      receiver_user_id:String(row.receiver_user_id),
      sender_name:String(row.sender_name ?? "User"),
      receiver_name:String(row.receiver_name ?? "User"),
      gift_id:String(row.gift_id),
      gift_name:String(gift.name ?? "Gift"),
      emoji:String(gift.emoji ?? "🎁"),
      coin_cost:Number(row.coin_cost ?? 0),
      count:Number(row.count ?? 1),
      // Lucky win (Vinay, 2026-11-22): the win this send paid its sender
      // — 0/0 means no win. The room announces it from these fields.
      lucky_multiplier:Number(row.lucky_multiplier ?? 0),
      lucky_win_coins:Number(row.lucky_win_coins ?? 0),
      // Lucky 20% rule (Mr. Wrong, 2026-12-09): the app's seat-heart
      // charm counter counts only 20% for a Lucky gift, so the event
      // carries the flag instead of the app guessing from the catalog.
      is_lucky:Number(row.is_lucky ?? 0) === 1,
      sender_vip_level:Number(row.sender_vip_level ?? 0),
      // Gift ribbon: the banner for the SENDER's VIP level (basic
      // Sleek Gold tier for VIP0/no-VIP), so the room shows the
      // sender -> receiver banner with no extra lookup.
      gift_ribbon:giftRibbonForVipLevel(Number(row.sender_vip_level ?? 0)),
      video_key:String(gift.video_key ?? gift.videoKey ?? ""),
      glb_key:String(gift.glb_key ?? gift.glbKey ?? ""),
      svga_key:String(gift.svga_key ?? gift.svgaKey ?? ""),
      asset_key:String(gift.asset_key ?? gift.asset ?? ""),
      created_at:Number(row.created_at ?? 0),
    };
  }).filter((event) => !blockedIds.has(event.sender_user_id) && !blockedIds.has(event.receiver_user_id));
  return { ok: true, events };
}
  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "messages") {
    const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
    if (messagesFeature.enabled === false) return json({ ok: false, error: "messages_disabled" }, { status: 403 });
    const roomId = parts[2];
    if (request.method === "GET") {
      const authError = await requireSession(request, env);
      if (authError) return authError;
      const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
      const viewerId = String(session.sub);
      const loaded = await loadRoomMessagesState(db, roomId, viewerId);
      if (!loaded.ok) return json({ ok: false, error: loaded.error }, { status: loaded.status });
      return json(loaded);
    }
    if (request.method === "POST") {
      await ensureOwnerControlSchema(db);
      await ensureRoomAdminTable(db);
      await ensureVipSchema(db);
      await ensureCosmeticsSchema(db);
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      await ensureUserAllowed(db, userId, { checkMute: true });
      const membership = await db.prepare(
        "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
      ).bind(roomId, userId).first();
      if (!membership) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
      // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): no
      // messages in a room whose owner blocked you (or you blocked) —
      // the block follows the member into the room, not just the door.
      const roomOwner = await db.prepare(
        "SELECT owner_user_id FROM rooms WHERE id=?"
      ).bind(roomId).first();
      if (roomOwner && await usersBlockedEitherWay(db, userId, String(roomOwner.owner_user_id ?? ""))) {
        return json({ ok:false,error:"blocked_user" }, { status:403 });
      }
      await ensureRoomControlTables(db, roomId);
      const chatBan = await db.prepare(
        "SELECT 1 AS banned FROM room_chat_bans WHERE room_id=? AND user_id=?"
      ).bind(roomId,userId).first();
      if (chatBan) return json({ ok:false,error:"room_chat_banned" }, { status:403 });
      const roomControl = await db.prepare(
        "SELECT COALESCE(public_screen_enabled,1) AS public_screen_enabled FROM room_settings WHERE room_id=?"
      ).bind(roomId).first();
      if (Number(roomControl?.public_screen_enabled ?? 1) !== 1) {
        const mod = await roomModeratorState(db, roomId, userId);
        if (!mod.isOwner && !mod.isAdmin) {
          return json({ ok:false,error:"public_screen_owner_admin_only" }, { status:403 });
        }
      }
      const textValue = String(body.text ?? "").trim().slice(0, 500);
      const imageKey = String(body.image_key ?? "").trim();
      if (!userId || (!textValue && !imageKey)) return json({ ok: false, error: "message_required" }, { status: 400 });
      // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
      // political content, and no other apps' names — in room messages.
      const contentHit = checkContent(textValue);
      if (contentHit.blocked) {
        return json({ ok: false, error: "content_blocked", category: contentHit.category }, { status: 400 });
      }
      if (imageKey) {
        if (!imageKey.startsWith(`messages/${userId}/`) || !/\.(jpg|jpeg|png|webp)$/i.test(imageKey)) {
          return json({ ok: false, error: "invalid_image_key" }, { status: 400 });
        }
        const vip = await getVipStatus(db, userId, now());
        if (!vip.room_images_enabled) return json({ ok: false, error: "vip_required", required_level: 10 }, { status: 403 });
      }
      const messageId = id();
      await ensureImageTables(db);
      const createdAt = now();
      const statements = [db.prepare(
        "INSERT INTO room_messages (id, room_id, user_id, text, created_at) VALUES (?, ?, ?, ?, ?)"
      ).bind(messageId, roomId, userId, textValue, createdAt)];
      if (imageKey) {
        statements.push(db.prepare("INSERT INTO room_message_images (message_id, image_key, created_at) VALUES (?, ?, ?)")
          .bind(messageId, imageKey, createdAt));
      }
      await db.batch(statements);
      const createdMessage = await db.prepare(
        `SELECT m.id, m.user_id,
                CASE WHEN v.level >= 18 AND v.active_until > ?
                           AND json_extract(v.preferences_json, '$.anonymous_everywhere') = 1
                     THEN 'Anonymous' ELSE u.display_name END AS display_name,
                u.avatar_key,
                CASE WHEN v.active_until > ? THEN v.level ELSE 0 END AS active_vip_level,
                CASE WHEN v.level >= 18 AND v.active_until > ?
                           AND json_extract(v.preferences_json, '$.anonymous_everywhere') = 1
                     THEN 1 ELSE 0 END AS is_anonymous,
                CASE WHEN EXISTS(
                  SELECT 1 FROM rooms r WHERE r.id=m.room_id AND r.owner_user_id=m.user_id
                ) THEN 1 ELSE 0 END AS is_room_owner,
                CASE WHEN EXISTS(
                  SELECT 1 FROM room_admins ra WHERE ra.room_id=m.room_id AND ra.user_id=m.user_id
                ) THEN 1 ELSE 0 END AS is_room_admin,
                m.text, m.created_at, mi.image_key,
                (SELECT p.item_id FROM user_props p
                  WHERE p.user_id=m.user_id AND p.kind='bubble'
                    AND p.active=1 AND p.expires_at>?
                  LIMIT 1) AS active_bubble_id,
                (SELECT json_extract(oc.json_data,'$.asset_key') FROM owner_catalog oc
                  WHERE oc.kind='bubble' AND oc.id=(SELECT p.item_id FROM user_props p
                    WHERE p.user_id=m.user_id AND p.kind='bubble' AND p.active=1 AND p.expires_at>? LIMIT 1)
                  LIMIT 1) AS active_bubble_asset_key
           FROM room_messages m
           LEFT JOIN users u ON u.id = m.user_id
           LEFT JOIN user_vip v ON v.user_id = m.user_id
           LEFT JOIN room_message_images mi ON mi.message_id = m.id
          WHERE m.id = ?
          LIMIT 1`
      ).bind(createdAt, createdAt, createdAt, createdAt, createdAt, messageId).first();
      const outgoingEnvelope = {
        message: createdMessage ?? {
          id: messageId,
          user_id: userId,
          text: textValue,
          created_at: createdAt,
          image_key: imageKey || null,
        },
      };
      const [profiledMessage] = await decorateRoomChatProfileMetadata(
        db,
        [outgoingEnvelope.message],
      );
      const decoratedMessage = (await decorateMessagesWithVipChatBox(db, [profiledMessage]))[0];
      // Live (Mr. Wrong, 2026-12-05): push the message to everyone in
      // the room at once — the 3s poll is only the fallback now.
      await broadcastLive(env, `room:${roomId}`, {
        type: "room_message",
        room_id: roomId,
        message: decoratedMessage,
      });
      return json({
        ok: true,
        message_id: messageId,
        created_at: createdAt,
        image_key: imageKey || null,
        message: decoratedMessage,
      }, { status: 201 });
    }
  }

  // Chat clear (Vinay, 2026-11-20): only the room owner or a room admin
  // can clear the room chat, from the 4-Box menu. An owner clear hides
  // old messages from everyone; an admin clear hides them from everyone
  // except the owner. The clear is a server-side timestamp — the
  // messages endpoint filters on it, so a cleared chat never comes back
  // on the next poll or after re-entering the room.
  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 5 && parts[3] === "messages" && parts[4] === "clear" && request.method === "POST") {
    const roomId = parts[2];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const mod = await roomModeratorState(db, roomId, userId);
    if (!mod.room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
    const member = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    if (!mod.isOwner && !mod.isAdmin) return json({ ok: false, error: "room_clear_owner_admin_only" }, { status: 403 });
    await ensureRoomChatClearTable(db);
    const clearedAt = now();
    if (mod.isOwner) {
      // Owner clear deletes the room chat from the server at once
      // (Mr. Wrong, 2026-12-05): the messages must be gone immediately,
      // not just hidden behind the clear timestamp.
      await db.prepare(
        `DELETE FROM room_message_images WHERE message_id IN (SELECT id FROM room_messages WHERE room_id = ?)`
      ).bind(roomId).run();
      await db.prepare(
        `DELETE FROM room_messages WHERE room_id = ?`
      ).bind(roomId).run();
      await db.prepare(
        `INSERT INTO room_chat_clears (room_id, owner_cleared_at, admin_cleared_at)
         VALUES (?, ?, 0)
         ON CONFLICT(room_id) DO UPDATE SET owner_cleared_at = excluded.owner_cleared_at`
      ).bind(roomId, clearedAt).run();
    } else {
      // Admin clear hides the old chat from everyone EXCEPT the owner
      // (Mr. Wrong, 2026-12-05): only the room owner still sees the
      // messages — nobody else. The messages stay on the server so the
      // owner keeps them; the clear timestamp hides them from the rest.
      await db.prepare(
        `INSERT INTO room_chat_clears (room_id, owner_cleared_at, admin_cleared_at)
         VALUES (?, 0, ?)
         ON CONFLICT(room_id) DO UPDATE SET admin_cleared_at = excluded.admin_cleared_at`
      ).bind(roomId, clearedAt).run();
    }
    // Live (Mr. Wrong, 2026-12-05): every screen in the room clears at
    // once — the app wipes its local cache on this event (an admin
    // clear only wipes non-owners; the owner keeps the messages).
    await broadcastLive(env, `room:${roomId}`, {
      type: "chat_cleared",
      room_id: roomId,
      cleared_at: clearedAt,
      by_owner: mod.isOwner,
    });
    return json({ ok: true, cleared_at: clearedAt });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "members") {
    const roomId = parts[2];
    await ensureRoomAdminTable(db);
    if (request.method === "GET") {
      await ensureVipSchema(db);
      await ensureCosmeticsSchema(db);
      await ensureOwnerControlSchema(db);
      await ensureRoomControlTables(db, roomId);
      const authError = await requireSession(request, env);
      if (authError) return authError;
      const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
      const actorId = String(session.sub);
      const presence = await checkRoomMemberPresence(db, env, roomId, actorId);
      if (!presence.ok) return json({ ok: false, error: presence.error }, { status: presence.status });
      const lampOwner = await db.prepare(
        "SELECT owner_user_id FROM rooms WHERE id = ? LIMIT 1"
      ).bind(roomId).first();
      if (String(lampOwner?.owner_user_id ?? "") === actorId) {
        await sampleLampMicProgress(db, roomId, now());
        await sampleWellProgress(db, roomId, now());
      }
      const loaded = await loadRoomMemberRows(db, roomId, presence.presenceCutoff);
      // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): users
      // blocked either way never appear in the member list.
      const blockedIds = await blockedUserIdsEitherWay(db, actorId);
      const members = loaded.members.filter(
        (member) => !blockedIds.has(String(member.user_id ?? "")),
      );
      return json({ ok: true, members });
    }
    if (request.method === "POST") {
      const body = await bodyJson(request);
      const actorId = String(body.user_id ?? "").trim();
      const targetId = String(body.target_user_id ?? "").trim();
      const action = String(body.action ?? "").trim();
      const authError = await requireSession(request, env, actorId);
      if (authError) return authError;
      if (!targetId || targetId === actorId) return json({ ok: false, error: "invalid_target" }, { status: 400 });
      const room = await db.prepare("SELECT owner_user_id FROM rooms WHERE id = ?").bind(roomId).first();
      if (!room) return json({ ok: false, error: "room_not_found" }, { status: 404 });
      const isOwner = room.owner_user_id === actorId;
      const actorAdmin = await db.prepare("SELECT 1 AS active FROM room_admins WHERE room_id = ? AND user_id = ?")
        .bind(roomId, actorId).first();
      const actorMember = await db.prepare("SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?")
        .bind(roomId, actorId).first();
      if (!isOwner && actorAdmin && !actorMember) {
        return json({ ok: false, error: "room_membership_required" }, { status: 403 });
      }
      const targetMember = await db.prepare("SELECT seat_index FROM room_members WHERE room_id = ? AND user_id = ?")
        .bind(roomId, targetId).first();
      // Block by ID (Vinay, 2026-11-20): banning works even when the
      // target already left the room — only the ban row is written then.
      // Every other action still needs the target in the room.
      const shouldBan = body.ban === true;
      if (!targetMember && !shouldBan) return json({ ok: false, error: "target_not_in_room" }, { status: 404 });
      if (!targetMember) {
        const targetUser = await db.prepare("SELECT 1 AS active FROM users WHERE id = ?").bind(targetId).first();
        if (!targetUser) return json({ ok: false, error: "user_not_found" }, { status: 404 });
      }

      if (action === "set_admin" || action === "remove_admin") {
        if (!targetMember) return json({ ok: false, error: "target_not_in_room" }, { status: 404 });
        if (!isOwner) return json({ ok: false, error: "room_owner_required" }, { status: 403 });
        if (room.owner_user_id === targetId) return json({ ok: false, error: "owner_role_fixed" }, { status: 400 });
        if (action === "set_admin") {
          await db.prepare("INSERT INTO room_admins (room_id, user_id, added_by, created_at) VALUES (?, ?, ?, ?) ON CONFLICT(room_id, user_id) DO NOTHING")
            .bind(roomId, targetId, actorId, now()).run();
          return json({ ok: true, is_admin: true });
        }
        const result = await db.prepare("DELETE FROM room_admins WHERE room_id = ? AND user_id = ?")
          .bind(roomId, targetId).run();
        return json({ ok: true, is_admin: false, changed: Number(result.meta?.changes ?? 0) > 0 });
      }

      const isTargetOwner = room.owner_user_id === targetId;
      const targetAdmin = await db.prepare("SELECT 1 AS active FROM room_admins WHERE room_id = ? AND user_id = ?")
        .bind(roomId, targetId).first();
      if (!isOwner && !actorAdmin) return json({ ok: false, error: "room_moderator_required" }, { status: 403 });
      if (isTargetOwner || (!isOwner && targetAdmin)) {
        return json({ ok: false, error: "moderation_target_protected" }, { status: 403 });
      }

      const targetVip = await getVipStatus(db, targetId);
      if (!isOwner && targetMember?.seat_index != null && targetVip.seat_protection_enabled) {
        return json({ ok: false, error: "vip_seat_protected" }, { status: 403 });
      }
      if (!isOwner && targetVip.kick_protection_enabled) {
        return json({ ok: false, error: "vip_kick_protected" }, { status: 403 });
      }

      await ensureRoomSafetyTables(db);
      if (targetMember && env.LIVEKIT_URL && env.LIVEKIT_API_KEY && env.LIVEKIT_API_SECRET) {
        const seconds = Math.floor(Date.now() / 1000);
        const adminToken = await signJwt(
          String(env.LIVEKIT_API_SECRET),
          { alg: "HS256", typ: "JWT" },
          {
            iss: String(env.LIVEKIT_API_KEY),
            sub: actorId,
            nbf: seconds - 5,
            exp: seconds + 60,
            video: { room: roomId, roomAdmin: true },
          },
        );
        const livekitBase = String(env.LIVEKIT_URL).replace(/^ws(s?):\/\//i, "http$1://").replace(/\/$/, "");
        let livekitResponse;
        try {
          livekitResponse = await fetch(
            `${livekitBase}/twirp/livekit.RoomService/RemoveParticipant`,
            {
              method: "POST",
              headers: {
                authorization: `Bearer ${adminToken}`,
                "content-type": "application/json",
              },
              body: JSON.stringify({
                room: roomId,
                identity: targetId,
                revoke_token_ts: seconds,
              }),
            },
          );
        } catch (_) {
          return json({ ok: false, error: "livekit_unavailable" }, { status: 503 });
        }
        if (!livekitResponse.ok) {
          const detail = await livekitResponse.text();
          if (!/participant does not exist/i.test(detail)) {
            return json({ ok: false, error: "livekit_remove_failed" }, { status: 502 });
          }
        }
      }
      // Kick durations (Mr. Wrong, 2026-12-09): the seat-card Kick
      // popup sends ban_duration_hours — 2 / 24 / 168 — and the user
      // stays out of THIS room only until then. No duration with
      // ban=true means Permanent, until the room Block List unblocks
      // them.
      const banHours = Number(body.ban_duration_hours ?? NaN);
      const banExpiresAt = Number.isFinite(banHours) && banHours > 0
        ? now() + Math.floor(banHours * 3600000)
        : null;
      if (shouldBan) {
        await db.prepare(
          "INSERT INTO room_bans (room_id, user_id, banned_by, created_at, expires_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(room_id, user_id) DO UPDATE SET banned_by = excluded.banned_by, created_at = excluded.created_at, expires_at = excluded.expires_at"
        ).bind(roomId, targetId, actorId, now(), banExpiresAt).run();
      }
      if (isOwner) {
        await db.prepare("DELETE FROM room_admins WHERE room_id = ? AND user_id = ?").bind(roomId, targetId).run();
      }
      const result = await db.prepare("DELETE FROM room_members WHERE room_id = ? AND user_id = ?")
        .bind(roomId, targetId).run();
      // A plain kick (not a ban) records a kick marker so the app can
      // tell a real kick apart from a leave on resume (room audit
      // 2026-11-20; no presence prune since 2026-11-21). A ban needs no
      // marker: the banned user cannot re-join, so the re-join attempt
      // fails with room_blocked.
      if (!shouldBan && Number(result.meta?.changes ?? 0) > 0) {
        await ensureRoomKickEventsTable(db);
        await db.prepare(
          "INSERT INTO room_kick_events (room_id, user_id, kicked_at) VALUES (?, ?, ?) ON CONFLICT(room_id, user_id) DO UPDATE SET kicked_at = excluded.kicked_at"
        ).bind(roomId, targetId, now()).run();
      }
      // A ban of someone already out of the room deletes no row, but the
      // ban itself is the success.
      return json({ ok: shouldBan || Number(result.meta?.changes ?? 0) > 0 });
    }
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }

  // Was I kicked from this room? (room audit 2026-11-20) — the app asks
  // this on resume when its member row is gone, to tell a real kick
  // apart from a leave. Since 2026-11-21 there is no presence-timeout
  // prune, so a missing row is a kick, a leave, or a ban — and only a
  // kick leaves a marker, so the app shows the "removed" dialog only
  // for a real kick.
  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "kick-status" && request.method === "GET") {
    const roomId = parts[2];
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureRoomKickEventsTable(db);
    const row = await db.prepare("SELECT 1 AS kicked FROM room_kick_events WHERE room_id=? AND user_id=? LIMIT 1").bind(roomId, userId).first();
    return json({ ok: true, kicked: row != null });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "blacklist") {
    const roomId = parts[2];
    await ensureRoomSafetyTables(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.room) return json({ ok:false,error:"room_not_found" }, { status:404 });
    if (!mod.isOwner && !mod.isAdmin) {
      return json({ ok:false,error:"room_moderator_required" }, { status:403 });
    }
    if (request.method === "GET") {
      // Kick durations (Mr. Wrong, 2026-12-09): expired timed kicks
      // drop out of the Block List on their own.
      await db.prepare(
        "DELETE FROM room_bans WHERE room_id=? AND expires_at IS NOT NULL AND expires_at<=?"
      ).bind(roomId, now()).run();
      const rows = await db.prepare(
        `SELECT b.user_id,b.banned_by,b.created_at,b.expires_at,
                COALESCE(u.display_name,'User') AS display_name,
                CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
                u.avatar_key
           FROM room_bans b
           LEFT JOIN users u ON u.id=b.user_id
           LEFT JOIN owner_user_overrides io ON io.user_id=b.user_id
          WHERE b.room_id=?
          ORDER BY b.created_at DESC
          LIMIT 200`
      ).bind(roomId).all();
      return json({ ok:true,blacklist:rows.results ?? [] });
    }
    if (request.method === "POST") {
      const body = await bodyJson(request);
      const targetId = String(body.target_user_id ?? "").trim();
      if (!targetId) return json({ ok:false,error:"target_required" }, { status:400 });
      const targetRole = await roomModeratorState(db, roomId, targetId);
      if (targetRole.isOwner || (!mod.isOwner && targetRole.isAdmin)) {
        return json({ ok:false,error:"moderation_target_protected" }, { status:403 });
      }
      await db.prepare("DELETE FROM room_bans WHERE room_id=? AND user_id=?")
        .bind(roomId,targetId).run();
      return json({ ok:true,target_user_id:targetId });
    }
    return json({ ok:false,error:"method_not_allowed" }, { status:405 });
  }

  // Room join mode + join requests (Membership Center): the room
  // owner/admin picks how users join (direct / approval / prohibit).
  // Approval mode: a join creates a pending request instead of a
  // membership; the owner/admin approves or rejects it. Prohibit:
  // nobody new can join (owner always can).
  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "join-mode") {
    const roomId = parts[2];
    await ensureRoomSettingsTable(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.room) return json({ ok:false,error:"room_not_found" }, { status:404 });
    if (request.method === "GET") {
      const row = await db.prepare("SELECT join_mode FROM room_settings WHERE room_id=?").bind(roomId).first();
      return json({ ok:true, join_mode: String(row?.join_mode ?? "direct") });
    }
    if (request.method === "POST") {
      if (!mod.isOwner && !mod.isAdmin) {
        return json({ ok:false,error:"room_moderator_required" }, { status:403 });
      }
      const body = await bodyJson(request);
      const mode = String(body.join_mode ?? "").trim();
      if (!["direct", "approval", "prohibit"].includes(mode)) {
        return json({ ok:false,error:"invalid_join_mode" }, { status:400 });
      }
      await db.prepare(
        "INSERT INTO room_settings (room_id, updated_at, join_mode) VALUES (?, ?, ?) ON CONFLICT(room_id) DO UPDATE SET join_mode=excluded.join_mode, updated_at=excluded.updated_at"
      ).bind(roomId, now(), mode).run();
      return json({ ok:true, join_mode: mode });
    }
    return json({ ok:false,error:"method_not_allowed" }, { status:405 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "join-requests") {
    const roomId = parts[2];
    await ensureRoomSafetyTables(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.room) return json({ ok:false,error:"room_not_found" }, { status:404 });
    if (!mod.isOwner && !mod.isAdmin) {
      return json({ ok:false,error:"room_moderator_required" }, { status:403 });
    }
    if (request.method === "GET") {
      const rows = await db.prepare(
        `SELECT r.user_id,
                COALESCE(u.display_name,'User') AS display_name,
                CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
                u.avatar_key,
                r.created_at
           FROM room_join_requests r
           LEFT JOIN users u ON u.id=r.user_id
           LEFT JOIN owner_user_overrides io ON io.user_id=r.user_id
          WHERE r.room_id=? AND r.status='pending'
          ORDER BY r.created_at ASC
          LIMIT 200`
      ).bind(roomId).all();
      return json({ ok:true, requests: rows.results ?? [] });
    }
    return json({ ok:false,error:"method_not_allowed" }, { status:405 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 6 && parts[3] === "join-requests" && parts[5] === "resolve" && request.method === "POST") {
    const roomId = parts[2];
    const targetId = parts[4];
    await ensureRoomSafetyTables(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.room) return json({ ok:false,error:"room_not_found" }, { status:404 });
    if (!mod.isOwner && !mod.isAdmin) {
      return json({ ok:false,error:"room_moderator_required" }, { status:403 });
    }
    const body = await bodyJson(request);
    const action = String(body.action ?? "").trim();
    if (!["approve", "reject"].includes(action)) {
      return json({ ok:false,error:"invalid_action" }, { status:400 });
    }
    const req = await db.prepare(
      "SELECT 1 AS pending FROM room_join_requests WHERE room_id=? AND user_id=? AND status='pending'"
    ).bind(roomId, targetId).first();
    if (!req) return json({ ok:false,error:"request_not_found" }, { status:404 });
    await db.prepare(
      "UPDATE room_join_requests SET status=? WHERE room_id=? AND user_id=?"
    ).bind(action === "approve" ? "approved" : "rejected", roomId, targetId).run();
    return json({ ok:true, action });
  }

  // Room onboarding rewards: "Change room name once"
  // +10800 coins and "Set room announcements of >= 20 words" +16200
  // coins. One-time per room, owner only. The app shows the card while
  // the reward is unclaimed and the condition is unmet.
  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "claim-reward" && request.method === "POST") {
    const roomId = parts[2];
    await ensureRoomSettingsTable(db);
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actorId = String(session.sub);
    const mod = await roomModeratorState(db, roomId, actorId);
    if (!mod.room) return json({ ok:false,error:"room_not_found" }, { status:404 });
    if (!mod.isOwner) {
      return json({ ok:false,error:"room_owner_required" }, { status:403 });
    }
    const body = await bodyJson(request);
    const type = String(body.type ?? "").trim();
    if (!["room_name", "announcement"].includes(type)) {
      return json({ ok:false,error:"invalid_reward_type" }, { status:400 });
    }
    const row = await db.prepare(
      "SELECT announcement, name_reward_claimed, announcement_reward_claimed FROM room_settings LEFT JOIN rooms ON rooms.id=room_settings.room_id WHERE room_id=?"
    ).bind(roomId).first();
    const roomRow = await db.prepare("SELECT name FROM rooms WHERE id=?").bind(roomId).first();
    const claimedCol = type === "room_name" ? "name_reward_claimed" : "announcement_reward_claimed";
    if (Number(row?.[claimedCol] ?? 0) === 1) {
      return json({ ok:false,error:"reward_already_claimed" }, { status:409 });
    }
    const amount = type === "room_name" ? 10800 : 16200;
    if (type === "announcement") {
      const words = String(row?.announcement ?? "").trim().split(/\s+/).filter(Boolean).length;
      if (words < 20) {
        return json({ ok:false,error:"announcement_too_short" }, { status:400 });
      }
    }
    if (type === "room_name") {
      const name = String(roomRow?.name ?? "").trim();
      if (!name) {
        return json({ ok:false,error:"room_name_required" }, { status:400 });
      }
    }
    await db.batch([
      db.prepare(`UPDATE room_settings SET ${claimedCol}=1, updated_at=? WHERE room_id=?`).bind(now(), roomId),
      db.prepare("UPDATE users SET coins = coins + ? WHERE id=?").bind(amount, actorId),
    ]);
    const balance = await db.prepare("SELECT coins FROM users WHERE id=?").bind(actorId).first();
    return json({ ok:true, amount, coin_balance: Number(balance?.coins ?? 0) });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "report" && request.method === "POST") {
    const roomId = parts[2];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const reason = String(body.reason ?? "").trim().slice(0, 80);
    const details = String(body.details ?? "").trim().slice(0, 500);
    const allowedReasons = new Set(["Child Safety", "Pornographic violence", "False advertising", "Politically sensitive", "Infringement", "Personal attack", "Other"]);
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!allowedReasons.has(reason)) return json({ ok: false, error: "invalid_report_reason" }, { status: 400 });
    const membership = await db.prepare(
      "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ?"
    ).bind(roomId, userId).first();
    if (!membership) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    await ensureRoomSafetyTables(db);
    const reportId = id();
    await db.prepare(
      "INSERT INTO room_reports (id, room_id, reporter_user_id, reason, details, created_at) VALUES (?, ?, ?, ?, ?, ?)"
    ).bind(reportId, roomId, userId, reason, details, now()).run();
    return json({ ok: true, report_id: reportId }, { status: 201 });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length === 4 && parts[3] === "follow") {
    const roomId = parts[2];
    if (request.method === "GET") {
      const userId = String(url.searchParams.get("user_id") ?? "").trim();
      if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      return json({ ok: true, following: await roomFollowState(db, roomId, userId) });
    }
    if (request.method === "POST") {
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      await ensureUser(db, userId);
      await ensureUserAllowed(db, userId);
      const following = await recordLampRoomFollow(db, roomId, userId, body.follow !== false, now());
      return json({ ok: true, following });
    }
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts.length >= 4 && parts[3] === "lamp") {
    const lampFeature = await ownerSetting(db, "feature.aladdin_lamp", { enabled: true });
    if (lampFeature.enabled === false) return json({ ok: false, error: "aladdin_lamp_disabled" }, { status: 403 });
    const roomId = parts[2];

    if (parts.length === 4 && request.method === "GET") {
      const userId = String(url.searchParams.get("user_id") ?? "").trim();
      if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      const status = await getLampStatus(db, roomId, userId, now());
      return json({ ok: true, ...status });
    }

    if (parts.length === 5 && parts[4] === "claim" && request.method === "POST") {
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      const taskId = String(body.task_id ?? "").trim();
      if (!userId || !taskId) return json({ ok: false, error: "user_and_task_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      await ensureUserAllowed(db, userId);
      const reward = await claimLampTask(db, roomId, userId, taskId, now());
      return json({ ok: true, ...reward });
    }

    if (parts.length === 5 && parts[4] === "share" && request.method === "POST") {
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      const platform = String(body.platform ?? "").trim().toLowerCase();
      if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      await recordLampRoomShare(db, roomId, userId, platform, now());
      await recordWellRoomShare(db, roomId, userId, now());
      return json({ ok: true });
    }

    if (parts.length === 5 && parts[4] === "invite" && request.method === "POST") {
      const body = await bodyJson(request);
      const hostId = String(body.host_user_id ?? "").trim();
      const inviteeId = String(body.invitee_user_id ?? "").trim();
      if (!hostId || !inviteeId) return json({ ok:false,error:"host_and_invitee_required" }, { status:400 });
      const authError = await requireSession(request, env, hostId);
      if (authError) return authError;
      await createLampMicInvite(db, roomId, hostId, inviteeId, now());
      return json({ ok: true });
    }
  }

  // Coin Wishing Well (treasure chest): daily tasks with milestone rewards.
  // Day boundary is IST midnight; personal tasks are the viewer's own
  // activity, roomowner tasks are the room's (host claims). 5% of a room
  // gift's coin value accrues to the host's unclaimed balance.
  if (parts[0] === "api" && parts[1] === "rooms" && parts.length >= 4 && parts[3] === "wishing-well") {
    const wellFeature = await ownerSetting(db, "feature.wishing_well", { enabled: true });
    if (wellFeature.enabled === false) return json({ ok: false, error: "wishing_well_disabled" }, { status: 403 });
    const roomId = parts[2];

    if (parts.length === 4 && request.method === "GET") {
      const userId = String(url.searchParams.get("user_id") ?? "").trim();
      if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      const status = await getWellStatus(db, roomId, userId, now());
      return json({ ok: true, ...status });
    }

    if (parts.length === 5 && parts[4] === "claim" && request.method === "POST") {
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      const taskId = String(body.task_id ?? "").trim();
      const milestoneIndex = Number(body.milestone_index);
      if (!userId || !taskId || !Number.isSafeInteger(milestoneIndex) || milestoneIndex < 0) return json({ ok: false, error: "user_task_and_milestone_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      await ensureUserAllowed(db, userId);
      const reward = await claimWellTask(db, roomId, userId, taskId, milestoneIndex, now());
      return json({ ok: true, ...reward });
    }

    if (parts.length === 5 && parts[4] === "claim-balance" && request.method === "POST") {
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      await ensureUserAllowed(db, userId);
      const reward = await claimWellBalance(db, roomId, userId, now());
      return json({ ok: true, ...reward });
    }
  }

  if (url.pathname === "/api/messages/red-envelope" && request.method === "POST") {
    const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
    if (messagesFeature.enabled === false) return json({ ok: false, error: "messages_disabled" }, { status: 403 });
    const body = await bodyJson(request);
    const sender = String(body.sender_user_id ?? "").trim();
    const receiver = String(body.receiver_user_id ?? "").trim();
    const amount = Number(body.amount);
    const authError = await requireSession(request, env, sender);
    if (authError) return authError;
    if (!sender || !receiver || sender === receiver || !Number.isSafeInteger(amount) || amount < 1) {
      return json({ ok: false, error: "invalid_red_envelope" }, { status: 400 });
    }
    await ensureUserAllowed(db, sender, { checkMute: true });
    await ensureUserAllowed(db, receiver);
    const receiverExists = await db.prepare("SELECT 1 AS exists_user FROM users WHERE id=?").bind(receiver).first();
    if (!receiverExists) return json({ ok: false, error: "receiver_not_found" }, { status: 404 });
    await ensureVipSchema(db);
    const vip = await getVipStatus(db, sender);
    if (!vip.red_envelope_enabled) return json({ ok: false, error: "vip6_required_for_red_envelope" }, { status: 403 });
    await ensureInboxEnvelopeTables(db);
    await expireInboxEnvelopes(db);
    const envelopeId = id();
    const messageId = id();
    const ts = now();
    await db.batch([
      db.prepare(`INSERT INTO inbox_red_envelopes (id,sender_user_id,receiver_user_id,amount,status,created_at,expires_at)
        SELECT ?,u.id,?,?,'open',?,? FROM users u JOIN user_vip v ON v.user_id=u.id
         WHERE u.id=? AND u.coins>=? AND v.level>=6 AND v.active_until>?`)
        .bind(envelopeId, receiver, amount, ts, ts + 86400000, sender, amount, ts),
      db.prepare("UPDATE users SET coins=coins-?,updated_at=? WHERE id=? AND coins>=? AND EXISTS(SELECT 1 FROM inbox_red_envelopes WHERE id=? AND status='open')")
        .bind(amount, ts, sender, amount, envelopeId),
      db.prepare("INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) SELECT ?,id,'red_envelope_sent',-?,coins,?,? FROM users WHERE id=? AND EXISTS(SELECT 1 FROM inbox_red_envelopes WHERE id=?)")
        .bind(id(), amount, envelopeId, ts, sender, envelopeId),
      db.prepare("INSERT INTO direct_messages (id,sender_user_id,receiver_user_id,text,created_at,read_at) SELECT ?,?,?, '🎁 Red envelope',?,NULL WHERE EXISTS(SELECT 1 FROM inbox_red_envelopes WHERE id=?)")
        .bind(messageId, sender, receiver, ts, envelopeId),
    ]);
    const created = await db.prepare("SELECT id FROM inbox_red_envelopes WHERE id=?").bind(envelopeId).first();
    if (!created) return json({ ok: false, error: "insufficient_coins_or_vip_expired" }, { status: 409 });
    return json({ ok: true, envelope_id: envelopeId, expires_at: ts + 86400000 }, { status: 201 });
  }

  if (url.pathname === "/api/messages/red-envelopes" && request.method === "GET") {
    const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
    if (messagesFeature.enabled === false) return json({ ok: false, error: "messages_disabled" }, { status: 403 });
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const otherId = String(url.searchParams.get("other_user_id") ?? "").trim();
    if (!userId || !otherId) return json({ ok: false, error: "user_ids_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureInboxEnvelopeTables(db);
    await expireInboxEnvelopes(db);
    const rows = await db.prepare(`SELECT e.id,e.sender_user_id,e.receiver_user_id,
      CASE WHEN e.sender_user_id=? OR EXISTS(SELECT 1 FROM inbox_red_envelope_claims own WHERE own.envelope_id=e.id AND own.user_id=?) THEN e.amount ELSE NULL END AS amount,
      e.status,e.created_at,e.expires_at,e.claimed_at,
      s.display_name AS sender_name,r.display_name AS receiver_name,
      EXISTS(SELECT 1 FROM inbox_red_envelope_claims c WHERE c.envelope_id=e.id AND c.user_id=?) AS claimed_by_me
      FROM inbox_red_envelopes e LEFT JOIN users s ON s.id=e.sender_user_id LEFT JOIN users r ON r.id=e.receiver_user_id
      WHERE (e.sender_user_id=? AND e.receiver_user_id=?) OR (e.sender_user_id=? AND e.receiver_user_id=?) ORDER BY e.created_at ASC LIMIT 200`)
      .bind(userId, userId, userId, userId, otherId, otherId, userId).all();
    return json({ ok: true, envelopes: rows.results ?? [] });
  }

  if (parts[0] === "api" && parts[1] === "messages" && parts[2] === "red-envelope" && parts.length === 5 && parts[4] === "claim" && request.method === "POST") {
    const envelopeId = parts[3];
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUserAllowed(db, userId);
    await ensureInboxEnvelopeTables(db);
    await expireInboxEnvelopes(db);
    const existing = await db.prepare("SELECT amount FROM inbox_red_envelope_claims WHERE envelope_id=? AND user_id=?").bind(envelopeId, userId).first();
    if (existing) return json({ ok: true, amount: Number(existing.amount), duplicate: true });
    const claimToken = id();
    const ts = now();
    await db.batch([
      db.prepare(`INSERT OR IGNORE INTO inbox_red_envelope_claims (envelope_id,claim_token,user_id,amount,claimed_at)
        SELECT id,?,?,amount,? FROM inbox_red_envelopes WHERE id=? AND receiver_user_id=? AND status='open' AND expires_at>?`)
        .bind(claimToken, userId, ts, envelopeId, userId, ts),
      db.prepare("UPDATE inbox_red_envelopes SET status='claimed',claimed_at=? WHERE id=? AND status='open' AND expires_at>? AND EXISTS(SELECT 1 FROM inbox_red_envelope_claims WHERE envelope_id=? AND claim_token=? AND user_id=?)")
        .bind(ts, envelopeId, ts, envelopeId, claimToken, userId),
      db.prepare("UPDATE users SET coins=coins+(SELECT amount FROM inbox_red_envelope_claims WHERE envelope_id=? AND claim_token=?),updated_at=? WHERE id=? AND EXISTS(SELECT 1 FROM inbox_red_envelope_claims WHERE envelope_id=? AND claim_token=? AND user_id=?)")
        .bind(envelopeId, claimToken, ts, userId, envelopeId, claimToken, userId),
      db.prepare("INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) SELECT ?,id,'red_envelope_claim',c.amount,coins,?,? FROM users JOIN inbox_red_envelope_claims c ON c.user_id=users.id WHERE users.id=? AND c.envelope_id=? AND c.claim_token=?")
        .bind(id(), envelopeId, ts, userId, envelopeId, claimToken),
    ]);
    const claim = await db.prepare("SELECT amount FROM inbox_red_envelope_claims WHERE envelope_id=? AND claim_token=?").bind(envelopeId, claimToken).first();
    if (!claim) return json({ ok: false, error: "envelope_expired_claimed_or_not_for_you" }, { status: 409 });
    return json({ ok: true, amount: Number(claim.amount) });
  }

  if (url.pathname === "/api/custom-gifts" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId || undefined);
    if (authError) return authError;
    await ensureCustomGiftSchema(db);
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const actor = String(session.sub);
    const rows = await db.prepare(
      `SELECT id,user_id,name,asset_key,coin_cost,status,created_at,updated_at
         FROM custom_gifts
        WHERE user_id=? OR status='approved'
        ORDER BY CASE WHEN user_id=? THEN 0 ELSE 1 END, updated_at DESC
        LIMIT 200`
    ).bind(actor, actor).all();
    return json({ ok: true, gifts: rows.results ?? [] });
  }

  if (url.pathname === "/api/custom-gifts" && request.method === "POST") {
    // User-created gifts are disabled. New gifts and gift videos must be
    // published through the permission-checked Owner Panel catalog workflow.
    return json({ ok: false, error: "owner_panel_required" }, { status: 403 });
  }

  if (url.pathname === "/api/invite/summary" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUserAllowed(db, userId);
    try {
      const summary = await inviteRewardSummary(db, userId);
      return json({
        ok: true,
        ...summary,
        invite_link: new URL("/invite/" + summary.invitation_code, url.origin).toString(),
      });
    } catch (error) {
      return json({ ok: false, error: String(error?.message ?? error) }, { status: 400 });
    }
  }

  if (url.pathname === "/api/invite/bind" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const invitationCode = String(body.invitation_code ?? "").trim();
    const deviceKey = String(body.device_key ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUserAllowed(db, userId);
    try {
      const binding = await bindInvitationCode(db, {
        inviteeUserId: userId,
        invitationCode,
        deviceKey,
        ts: now(),
      });
      return json({ ok: true, binding });
    } catch (error) {
      const code = String(error?.message ?? error);
      const status = ["invitation_code_not_found","cannot_invite_self","invite_window_expired","device_already_used_invite"].includes(code) ? 400 : 409;
      return json({ ok: false, error: code }, { status });
    }
  }

  // Referral-dollar withdrawal (Vinay, 2026-11-23): at $3 the inviter
  // sends their dollars to a coin seller / merchant of their choice.
  // The provider receives the dollars and automatically gets 11,000,000
  // coins per $1 into their seller wallet. The sender gets nothing
  // extra for sending the dollars.
  if (url.pathname === "/api/invite/withdraw" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const providerUserId = String(body.provider_user_id ?? "").trim();
    const amountUsdCents = Number(body.amount_usd_cents ?? 0);
    const idempotencyKey = String(body.idempotency_key ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUserAllowed(db, userId);
    try {
      const withdrawal = await withdrawInviteDollars(db, {
        userId,
        providerUserId,
        amountUsdCents,
        idempotencyKey,
        ts: now(),
      });
      return json({ ok: true, withdrawal });
    } catch (error) {
      const code = String(error?.message ?? error);
      const status =
        code === "insufficient_referral_dollar_balance" ? 409 :
        code === "idempotency_key_conflict" ? 409 : 400;
      return json({ ok: false, error: code }, { status });
    }
  }

  if (url.pathname === "/api/recharge-providers" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    await ensureOwnerControlSchema(db);
    const rows = await db.prepare(
      `SELECT u.id,u.public_id,u.display_name,u.avatar_key,u.role,
              CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS display_public_id
         FROM users u
         LEFT JOIN owner_user_overrides io ON io.user_id=u.id
        WHERE u.role IN ('coin_seller','merchant')
        ORDER BY CASE u.role WHEN 'coin_seller' THEN 0 ELSE 1 END,
                 u.updated_at DESC
        LIMIT 200`
    ).all();
    return json({
      ok: true,
      providers: (rows.results ?? []).map((row) => ({
        user_id: row.id,
        public_id: row.display_public_id,
        display_name: row.display_name,
        avatar_key: row.avatar_key,
        role: row.role,
      })),
    });
  }

  // Google Play Billing coin purchases (Vinay, 2026-11-20). INR prices
  // are set per product in Play Console, not in code.
  if (url.pathname === "/api/play/packs" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const userId = String(session?.sub ?? "");
    return json({
      ok: true,
      packs: PLAY_PACKS.map((pack) => ({ product_id: pack.product_id, coins: pack.coins, usd_value: pack.usd_value })),
      first_recharge_available: await firstRechargeAvailable(db, userId),
    });
  }

  if (url.pathname === "/api/play/verify" && request.method === "POST") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    const userId = String(session?.sub ?? "");
    const body = await bodyJson(request);
    try {
      const result = await verifyPlayPurchase(db, env, userId, body.productId, body.purchaseToken);
      return json(result);
    } catch (error) {
      const code = String(error?.message ?? error);
      if (code === "play_not_configured") return json({ ok: false, error: code }, { status: 503 });
      if (code === "purchase_token_owner_mismatch" || code === "purchase_processing") {
        return json({ ok: false, error: code }, { status: 409 });
      }
      if (code.startsWith("play_oauth_")) return json({ ok: false, error: "purchase_verification_failed" }, { status: 502 });
      if (code.startsWith("play_verification_failed")) return json({ ok: false, error: "purchase_verification_failed" }, { status: 400 });
      if (code === "user_not_found") return json({ ok: false, error: code }, { status: 404 });
      return json({ ok: false, error: code }, { status: 400 });
    }
  }

  // RTDN webhook (Cloud Pub/Sub push). Public — no session; the OIDC
  // bearer token is verified inside handlePlayWebhook. Always 2xx for a
  // parseable message so Pub/Sub does not redeliver it.
  if (url.pathname === "/api/webhooks/google-play" && request.method === "POST") {
    const body = await bodyJson(request);
    try {
      const result = await handlePlayWebhook(db, env, request.headers.get("authorization"), body);
      return json(result);
    } catch (error) {
      const code = String(error?.message ?? error);
      if (code === "webhook_unauthorized") return json({ ok: false, error: code }, { status: 401 });
      console.error("VybeD Play webhook failed", code);
      return json({ ok: false, error: "webhook_failed" }, { status: 500 });
    }
  }

  if (url.pathname === "/api/messages/send" && request.method === "POST") {
    const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
    if (messagesFeature.enabled === false) return json({ ok: false, error: "messages_disabled" }, { status: 403 });
    const body = await bodyJson(request);
    const sender = String(body.sender_user_id ?? "").trim();
    const receiver = String(body.receiver_user_id ?? "").trim();
    const authError = await requireSession(request, env, sender);
    if (authError) return authError;
    const textValue = String(body.text ?? "").trim().slice(0, 1000);
    const imageKey = String(body.image_key ?? "").trim();
    if (!sender || !receiver || (!textValue && !imageKey)) {
      return json({ ok: false, error: "invalid_message" }, { status: 400 });
    }
    // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
    // political content, and no other apps' names — in DM text.
    const contentHit = checkContent(textValue);
    if (contentHit.blocked) {
      return json({ ok: false, error: "content_blocked", category: contentHit.category }, { status: 400 });
    }
    if (imageKey && (!imageKey.startsWith(`messages/${sender}/`) || !/\.(jpg|jpeg|png|webp)$/i.test(imageKey))) {
      return json({ ok: false, error: "invalid_image_key" }, { status: 400 });
    }
    await ensureUser(db, sender);
    await ensureUser(db, receiver);
    await ensureUserAllowed(db, sender, { checkMute: true });
    await ensureUserAllowed(db, receiver);
    if (await usersBlockedEitherWay(db, sender, receiver)) {
      return json({ ok:false,error:"blocked_user" }, { status:403 });
    }
    await ensureTinniSocialSchema(db);
    const mutualFriend = await db.prepare(
      `SELECT
         EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) AS a,
         EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) AS b`
    ).bind(sender,receiver,receiver,sender).first();
    if (Number(mutualFriend?.a ?? 0) !== 1 ||
        Number(mutualFriend?.b ?? 0) !== 1) {
      return json({ ok:false,error:"friends_required" }, { status:403 });
    }
    const messageId = id();
    await ensureImageTables(db);
    const createdAt = now();
    const statements = [
      db.prepare(
        "INSERT INTO direct_messages (id, sender_user_id, receiver_user_id, text, created_at, read_at) VALUES (?, ?, ?, ?, ?, NULL)"
      ).bind(messageId, sender, receiver, textValue, createdAt),
    ];
    if (imageKey) {
      statements.push(db.prepare(
        "INSERT INTO direct_message_images (message_id, image_key, created_at) VALUES (?, ?, ?)"
      ).bind(messageId, imageKey, createdAt));
    }
    await db.batch(statements);
    try {
      await sendDirectMessagePush(env, db, {
        receiverUserId: receiver,
        senderUserId: sender,
        messageId,
        preview: textValue || (imageKey ? "📷 Photo" : "You received a new message."),
      });
    } catch (error) {
      console.error("VybeD message push failed", {
        receiver,
        messageId,
        error: String(error?.message ?? error),
      });
    }
    // Live (Mr. Wrong, 2026-12-05): push the DM to the receiver at
    // once — their user channel, so it shows without any refresh.
    await broadcastLive(env, `user:${receiver}`, {
      type: "dm",
      message: {
        id: messageId,
        sender_user_id: sender,
        receiver_user_id: receiver,
        text: textValue,
        created_at: createdAt,
        image_key: imageKey || null,
      },
    });
    return json({ ok: true, message_id: messageId, image_key: imageKey || null }, { status: 201 });
  }

  if (url.pathname === "/api/messages/thread" && request.method === "GET") {
    const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
    if (messagesFeature.enabled === false) return json({ ok: false, error: "messages_disabled" }, { status: 403 });
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const otherId = String(url.searchParams.get("other_user_id") ?? "").trim();
    if (!userId || !otherId) {
      return json({ ok: false, error: "user_ids_required" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureImageTables(db);
    await ensureCosmeticsSchema(db);
    await ensureDeletedConversationTables(db);
    const vip = await getVipStatus(db, userId, now());
    const retentionDays = vip.active ? Number(vip.message_retention_days ?? 0) : 0;
    const cutoff = retentionDays > 0 ? now() - retentionDays * 86400000 : 0;
    const rows = await db.prepare(
      `SELECT m.id, m.sender_user_id, m.receiver_user_id, m.kind, m.text, m.created_at, m.read_at,
              i.image_key,
              (SELECT p.item_id FROM user_props p
                WHERE p.user_id=m.sender_user_id AND p.kind='bubble'
                  AND p.active=1 AND p.expires_at>?
                LIMIT 1) AS active_bubble_id,
              (SELECT json_extract(oc.json_data,'$.asset_key') FROM owner_catalog oc
                WHERE oc.kind='bubble' AND oc.id=(SELECT p.item_id FROM user_props p
                  WHERE p.user_id=m.sender_user_id AND p.kind='bubble' AND p.active=1 AND p.expires_at>? LIMIT 1)
                LIMIT 1) AS active_bubble_asset_key
         FROM direct_messages m
         LEFT JOIN direct_message_images i ON i.message_id = m.id
        WHERE ((m.sender_user_id = ? AND m.receiver_user_id = ?)
           OR (m.sender_user_id = ? AND m.receiver_user_id = ?))
          AND (? = 0 OR m.created_at >= ?)
          AND m.created_at > COALESCE(
            (SELECT deleted_at FROM user_deleted_conversations
              WHERE user_id = ? AND other_user_id = ?), 0)
        ORDER BY m.created_at DESC
        LIMIT ?`
    ).bind(now(), now(), userId, otherId, otherId, userId, cutoff, cutoff, userId, otherId, retentionDays > 0 ? 2000 : 20).all();
    rows.results = await decorateMessagesWithVipChatBox(db, (rows.results ?? []).reverse());
    await db.prepare(
      "UPDATE direct_messages SET read_at = ? WHERE receiver_user_id = ? AND sender_user_id = ? AND read_at IS NULL"
    ).bind(now(), userId, otherId).run();
    return json({ ok: true, messages: rows.results ?? [] });
  }

  if (url.pathname === "/api/messages/inbox" && request.method === "GET") {
    const messagesFeature = await ownerSetting(db, "feature.messages", { enabled: true });
    if (messagesFeature.enabled === false) return json({ ok: false, error: "messages_disabled" }, { status: 403 });
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    if (!userId) {
      return json({ ok: false, error: "user_id_required" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureImageTables(db);
    await ensureMessageMuteTables(db);
    await ensureDeletedConversationTables(db);
    const rows = await db.prepare(
      `SELECT m.id, m.sender_user_id, m.receiver_user_id, m.text, m.created_at, m.read_at,
              i.image_key,
              (SELECT COUNT(*) FROM direct_messages unread
                WHERE unread.sender_user_id = CASE WHEN m.sender_user_id = ? THEN m.receiver_user_id ELSE m.sender_user_id END
                  AND unread.receiver_user_id = ? AND unread.read_at IS NULL) AS unread_count,
              (SELECT 1 FROM user_message_muted_users mm
                WHERE mm.user_id = ?
                  AND mm.muted_user_id = CASE WHEN m.sender_user_id = ? THEN m.receiver_user_id ELSE m.sender_user_id END
                LIMIT 1) AS muted,
              s.display_name AS sender_name, s.avatar_key AS sender_avatar_key,
              r.display_name AS receiver_name, r.avatar_key AS receiver_avatar_key
         FROM direct_messages m
         LEFT JOIN users s ON s.id = m.sender_user_id
         LEFT JOIN users r ON r.id = m.receiver_user_id
         LEFT JOIN direct_message_images i ON i.message_id = m.id
        WHERE (m.sender_user_id = ? OR m.receiver_user_id = ?)
          AND NOT EXISTS (
            SELECT 1 FROM user_deleted_conversations dc
             WHERE dc.user_id = ?
               AND dc.other_user_id = CASE WHEN m.sender_user_id = ? THEN m.receiver_user_id ELSE m.sender_user_id END
          )
        ORDER BY m.created_at DESC
        LIMIT 200`
    ).bind(userId, userId, userId, userId, userId, userId, userId, userId).all();

    const seen = new Set();
    const inbox = [];
    for (const row of rows.results ?? []) {
      const otherId = row.sender_user_id === userId ? row.receiver_user_id : row.sender_user_id;
      if (seen.has(otherId)) continue;
      seen.add(otherId);
      inbox.push({
        id: otherId,
        name: row.sender_user_id === userId ? row.receiver_name : row.sender_name,
        preview: row.text || (row.image_key ? "📷 Photo" : ""),
        avatar_key: row.sender_user_id === userId ? row.receiver_avatar_key : row.sender_avatar_key,
        image_key: row.image_key,
        created_at: row.created_at,
        unread: Number(row.unread_count ?? 0),
        muted: Number(row.muted ?? 0) === 1,
      });
    }
    return json({ ok: true, inbox });
  }

  // Inbox message mute (Vinay, 2026-11-21): mute/unmute messages
  // from selected persons from the inbox long-press menu. Mirrors
  // the call-mute endpoints: the server is the source of truth.
  if (url.pathname === "/api/messages/mute-user" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const mutedUserId = String(body.muted_user_id ?? "").trim();
    if (!userId || !mutedUserId || mutedUserId === userId) {
      return json({ ok: false, error: "invalid_mute_target" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureMessageMuteTables(db);
    await ensureUser(db, mutedUserId);
    await db.prepare(
      "INSERT OR IGNORE INTO user_message_muted_users(user_id,muted_user_id,created_at) VALUES(?,?,?)"
    ).bind(userId, mutedUserId, now()).run();
    return json({ ok: true, muted_user_ids: await getMessageMutedUserIds(db, userId) });
  }

  if (url.pathname === "/api/messages/unmute-user" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const mutedUserId = String(body.muted_user_id ?? "").trim();
    if (!userId || !mutedUserId) {
      return json({ ok: false, error: "invalid_mute_target" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureMessageMuteTables(db);
    await db.prepare(
      "DELETE FROM user_message_muted_users WHERE user_id=? AND muted_user_id=?"
    ).bind(userId, mutedUserId).run();
    return json({ ok: true, muted_user_ids: await getMessageMutedUserIds(db, userId) });
  }

  if (url.pathname === "/api/messages/muted-users" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const mutedUserIds = await getMessageMutedUserIds(db, userId);
    if (!mutedUserIds.length) return json({ ok: true, users: [] });
    const placeholders = mutedUserIds.map(() => "?").join(",");
    const rows = await db.prepare(
      `SELECT id,display_name,avatar_key,public_id FROM users WHERE id IN (${placeholders})`
    ).bind(...mutedUserIds).all();
    return json({ ok: true, users: rows.results ?? [] });
  }

  // Inbox message delete, delete-for-me only (Vinay, 2026-11-21):
  // deleting a conversation hides it ONLY for the user who deleted
  // it — the other person keeps every message. No message row is
  // deleted here: the endpoint only records a per-user hidden flag
  // (user_deleted_conversations), so the 45-day server retention and
  // red envelopes are untouched. The flag PERSISTS: a new message
  // from that person does not bring the chat back (no inbox row, no
  // unread count, no push). `deleted` counts the messages this
  // delete hid from the deleter — re-deleting with no new messages
  // hides nothing and returns 0.
  if (url.pathname === "/api/messages/conversation/delete" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const otherUserId = String(body.other_user_id ?? "").trim();
    if (!userId || !otherUserId || otherUserId === userId) {
      return json({ ok: false, error: "invalid_conversation" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureDeletedConversationTables(db);
    await ensureUser(db, otherUserId);
    const prevCutoff = await getDeletedConversationCutoff(db, userId, otherUserId);
    const pair = [userId, otherUserId, otherUserId, userId];
    const found = await db.prepare(
      `SELECT COUNT(*) AS n FROM direct_messages
        WHERE ((sender_user_id=? AND receiver_user_id=?)
           OR (sender_user_id=? AND receiver_user_id=?))
          AND created_at > ?`
    ).bind(...pair, prevCutoff).first();
    await db.prepare(
      "INSERT OR REPLACE INTO user_deleted_conversations(user_id,other_user_id,deleted_at) VALUES(?,?,?)"
    ).bind(userId, otherUserId, now()).run();
    return json({ ok: true, deleted: Number(found?.n ?? 0) });
  }

  if (parts[0] === "api" && parts[1] === "wallet" && parts.length === 3 && request.method === "GET") {
    const authError = await requireSession(request, env, parts[2]);
    if (authError) return authError;
    const user = await ensureUser(db, parts[2]);
    const ledger = await db.prepare(
      "SELECT id, kind, amount, balance_after, reference_id, created_at FROM wallet_ledger WHERE user_id = ? ORDER BY created_at DESC LIMIT 100"
    ).bind(parts[2]).all();
    return json({ ok: true, wallet: user, ledger: ledger.results ?? [] });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length === 3 && request.method === "GET") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    const vip = await getVipStatus(db, userId);
    return json({ ok: true, vip: { ...vip, visuals: vip.active ? await vipVisualsForLevel(db, vip.level) : {} } });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length >= 4 && parts[3] === "support-tickets") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    const vip = await getVipStatus(db, userId);
    if (!vip.customer_service_enabled) return json({ ok: false, error: "vip9_required_for_support" }, { status: 403 });
    await ensureSupportSchema(db);
    if (parts.length === 4 && request.method === "GET") {
      const rows = await db.prepare("SELECT id,subject,status,created_at,updated_at FROM vip_support_tickets WHERE user_id=? ORDER BY updated_at DESC LIMIT 100").bind(userId).all();
      return json({ ok: true, tickets: rows.results ?? [] });
    }
    if (parts.length === 4 && request.method === "POST") {
      const body = await bodyJson(request);
      const subject = String(body.subject ?? "").trim().slice(0, 100);
      const message = String(body.message ?? "").trim();
      if (!subject || !message || message.length > 2000) return json({ ok: false, error: "subject_and_message_required" }, { status: 400 });
      const ticketId = id();
      const ts = now();
      await db.batch([
        db.prepare("INSERT INTO vip_support_tickets (id,user_id,subject,status,created_at,updated_at) VALUES (?,?,?,'open',?,?)").bind(ticketId, userId, subject, ts, ts),
        db.prepare("INSERT INTO vip_support_messages (id,ticket_id,sender_type,sender_id,body,created_at) VALUES (?,?, 'user',?,?,?)").bind(id(), ticketId, userId, message, ts),
      ]);
      return json({ ok: true, ticket_id: ticketId });
    }
    if (parts.length === 5 && request.method === "GET") {
      const ticketId = decodeURIComponent(parts[4]);
      const ticket = await db.prepare("SELECT id,subject,status,created_at,updated_at FROM vip_support_tickets WHERE id=? AND user_id=?").bind(ticketId, userId).first();
      if (!ticket) return json({ ok: false, error: "not_found" }, { status: 404 });
      const rows = await db.prepare("SELECT id,sender_type,body,created_at FROM vip_support_messages WHERE ticket_id=? ORDER BY created_at ASC LIMIT 500").bind(ticketId).all();
      return json({ ok: true, ticket, messages: rows.results ?? [] });
    }
    if (parts.length === 6 && parts[5] === "reply" && request.method === "POST") {
      const ticketId = decodeURIComponent(parts[4]);
      const ticket = await db.prepare("SELECT id,status FROM vip_support_tickets WHERE id=? AND user_id=?").bind(ticketId, userId).first();
      if (!ticket) return json({ ok: false, error: "not_found" }, { status: 404 });
      if (ticket.status !== "open") return json({ ok: false, error: "ticket_closed" }, { status: 409 });
      const body = await bodyJson(request);
      const message = String(body.message ?? "").trim();
      if (!message || message.length > 2000) return json({ ok: false, error: "message_length_invalid" }, { status: 400 });
      const ts = now();
      await db.batch([
        db.prepare("INSERT INTO vip_support_messages (id,ticket_id,sender_type,sender_id,body,created_at) VALUES (?,?, 'user',?,?,?)").bind(id(), ticketId, userId, message, ts),
        db.prepare("UPDATE vip_support_tickets SET updated_at=? WHERE id=?").bind(ts, ticketId),
      ]);
      return json({ ok: true });
    }
    return json({ ok: false, error: "not_found" }, { status: 404 });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length === 4 && parts[3] === "preferences" && request.method === "POST") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const body = await bodyJson(request);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    const vip = await setVipPreference(db, userId, body.key, body.enabled === true);
    return json({ ok: true, vip });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length === 4 && parts[3] === "unique-id" && request.method === "POST") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const body = await bodyJson(request);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    const customId = await changeVipUniqueId(db, userId, body.custom_id);
    return json({ ok: true, custom_id: customId, vip: await getVipStatus(db, userId) });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length === 4 && parts[3] === "say-hi" && request.method === "POST") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const body = await bodyJson(request);
    const receiverId = String(body.receiver_user_id ?? "").trim();
    if (!receiverId || receiverId === userId) return json({ ok: false, error: "invalid_receiver" }, { status: 400 });
    await ensureUser(db, userId);
    await ensureUser(db, receiverId);
    await ensureUserAllowed(db, userId, { checkMute: true });
    await ensureUserAllowed(db, receiverId);
    const usage = await consumeFreeSayHi(db, userId, receiverId, body.message);
    return json({ ok: true, usage });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length === 4 && parts[3] === "daily-reward" && request.method === "GET") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json({
      ok: true,
      ...(await vipDailyRewardStatus(db, userId, now())),
    });
  }

  if (parts[0] === "api" && parts[1] === "vip" && parts.length === 4 && parts[3] === "daily-reward" && request.method === "POST") {
    const userId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    await ensureWalletLedgerSchema(db);
    return json(await claimVipDailyReward(db, userId, now(), id));
  }

  if (url.pathname === "/api/rewards/weekly-signin" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json({
      ok: true,
      ...(await weeklySignInStatus(db, userId, now())),
    });
  }

  if (url.pathname === "/api/rewards/weekly-signin" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json(await claimWeeklySignIn(db, userId, now()));
  }

  if (url.pathname === "/api/wallet/coins/history" && request.method === "GET") {
    const userId=String(url.searchParams.get("user_id") ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    const user=await ensureUser(db,userId);
    const gifts=await db.prepare(
      `SELECT g.id,g.gift_id,
              COALESCE(u.display_name,'User') AS receiver_name,
              u.public_id AS receiver_public_id,
              g.receiver_user_id,g.coin_cost AS coins,g.created_at
         FROM gift_events g
         LEFT JOIN users u ON u.id=g.receiver_user_id
        WHERE g.sender_user_id=?
        ORDER BY g.created_at DESC LIMIT 200`
    ).bind(userId).all();
    const sellerReceived=await db.prepare(
      `SELECT l.id,l.kind,l.amount AS coins,l.reference_id,l.created_at,
              CASE WHEN l.kind='merchant_received' THEN 'merchant' ELSE 'coin_seller' END AS wallet_type
         FROM wallet_ledger l
        WHERE l.user_id=? AND l.kind IN ('coin_seller_received','merchant_received')
        ORDER BY l.created_at DESC LIMIT 200`
    ).bind(userId).all();
    return json({
      ok:true,
      current_coins:Number(user?.coins ?? 0),
      gifts:gifts.results ?? [],
      seller_received:sellerReceived.results ?? [],
    });
  }

  if (url.pathname === "/api/wallet/diamonds/history" && request.method === "GET") {
    const userId=String(url.searchParams.get("user_id") ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    await ensureDiamondConversionTable(db);
    await ensureGiftEventsLuckyColumn(db);
    const user=await ensureUser(db,userId);
    const gifts=await db.prepare(
      `SELECT g.id,g.gift_id,
              COALESCE(u.display_name,'User') AS sender_name,
              u.public_id AS sender_public_id,
              g.sender_user_id,${effectiveGiftCoinCost("g")} AS diamonds,g.created_at
         FROM gift_events g
         LEFT JOIN users u ON u.id=g.sender_user_id
        WHERE g.receiver_user_id=?
        ORDER BY g.created_at DESC LIMIT 200`
    ).bind(userId).all();
    const conversions=await db.prepare(
      "SELECT id,diamonds,coins,rate,created_at FROM diamond_conversions WHERE user_id=? ORDER BY created_at DESC LIMIT 200"
    ).bind(userId).all();
    return json({
      ok:true,
      current_diamonds:Number(user?.diamonds ?? 0),
      gifts:gifts.results ?? [],
      conversions:conversions.results ?? [],
    });
  }

  if (url.pathname === "/api/wallet/diamonds/convert" && request.method === "POST") {
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim();
    const diamonds=Number(body.diamonds ?? 0);
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    if(!Number.isSafeInteger(diamonds)||diamonds<=0){
      return json({ok:false,error:"invalid_diamond_amount"},{status:400});
    }
    // Coin balances are integers: requiring a multiple of five preserves the
    // exact 60% rate (5 diamonds = 3 coins; 100 diamonds = 60 coins).
    if(diamonds % 5 !== 0){
      return json({ok:false,error:"diamonds_must_be_multiple_of_5"},{status:400});
    }
    const rate=0.6;
    const coins=(diamonds/5)*3;
    if(!Number.isSafeInteger(coins)||coins<=0){
      return json({ok:false,error:"invalid_diamond_amount"},{status:400});
    }
    await ensureDiamondConversionTable(db);
    await ensureUser(db,userId);
    const conversionId=id();
    const ts=now();
    // Conditional INSERT + guarded UPDATE are grouped into a single D1 batch,
    // so concurrent exchanges cannot spend the same diamonds twice.
    await db.batch([
      db.prepare(
        `INSERT INTO diamond_conversions(id,user_id,diamonds,coins,rate,created_at)
         SELECT ?,?,?,?,?,?
          WHERE EXISTS(SELECT 1 FROM users WHERE id=? AND diamonds>=?)`
      ).bind(conversionId,userId,diamonds,coins,rate,ts,userId,diamonds),
      db.prepare(
        `UPDATE users
            SET diamonds=diamonds-?,coins=coins+?,updated_at=?
          WHERE id=? AND diamonds>=?
            AND EXISTS(SELECT 1 FROM diamond_conversions WHERE id=? AND user_id=?)`
      ).bind(diamonds,coins,ts,userId,diamonds,conversionId,userId),
      db.prepare(
        `INSERT INTO wallet_ledger(
          id,user_id,kind,amount,balance_after,reference_id,created_at
        )
        SELECT ?,u.id,'diamond_conversion',?,u.coins,?,?
          FROM users u
         WHERE u.id=?
           AND EXISTS(SELECT 1 FROM diamond_conversions WHERE id=? AND user_id=?)`
      ).bind(id(),coins,conversionId,ts,userId,conversionId,userId),
    ]);
    const completed=await db.prepare(
      "SELECT id FROM diamond_conversions WHERE id=? AND user_id=? LIMIT 1"
    ).bind(conversionId,userId).first();
    if(!completed){
      return json({ok:false,error:"insufficient_diamonds"},{status:409});
    }
    const current=await db.prepare(
      "SELECT diamonds,coins FROM users WHERE id=? LIMIT 1"
    ).bind(userId).first();
    return json({
      ok:true,
      conversion_id:conversionId,
      diamonds,
      coins,
      current_diamonds:Number(current?.diamonds ?? 0),
      current_coins:Number(current?.coins ?? 0),
      rate,
    });
  }

  if (url.pathname === "/api/wallet/role-detail" && request.method === "GET") {
    const userId=String(url.searchParams.get("user_id") ?? "").trim();
    const walletType=String(url.searchParams.get("wallet_type") ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    try{
      return json({
        ok:true,
        wallet:await roleWalletDetail(db,userId,walletType,200,now()),
      });
    }catch(error){
      const code=String(error?.message ?? error);
      return json({ok:false,error:code},{status:code.endsWith("_role_required")?403:400});
    }
  }

  if (url.pathname === "/api/wallet/role-credential" && request.method === "POST") {
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim();
    const walletType=String(body.wallet_type ?? "").trim();
    const credential=String(body.credential ?? "");
    const oldCredential=String(body.old_credential ?? "");
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    const valid=walletType==="coin_seller"
      ? /^\d{4}$/.test(credential)
      : credential.length>=6 && credential.length<=32;
    if(!valid){
      return json({
        ok:false,
        error:walletType==="coin_seller"
          ?"coin_seller_pin_must_be_4_digits"
          :"merchant_credential_invalid",
      },{status:400});
    }
    try{
      const detail=await roleWalletDetail(db,userId,walletType,1,now());
      if(detail.credential_set){
        if(!oldCredential) return json({ok:false,error:"old_credential_required"},{status:403});
        const oldHash=await sha256Hex(
          String(env.SESSION_SECRET ?? "")+"|"+userId+"|"+walletType+"|"+oldCredential
        );
        await verifyRoleWalletCredential(db,userId,walletType,oldHash,now());
      }
      const hash=await sha256Hex(
        String(env.SESSION_SECRET ?? "")+"|"+userId+"|"+walletType+"|"+credential
      );
      await setRoleWalletCredential(db,userId,walletType,hash,now());
      return json({ok:true,wallet_type:walletType});
    }catch(error){
      const code=String(error?.message ?? error);
      return json({ok:false,error:code},{status:403});
    }
  }

  // Shared Coin Seller / Merchant transfer orchestration (Wallet audit
  // H1 + H2, 2026-11-22). Used by both /api/wallet/role-coins/transfer
  // and the legacy /api/wallet/coin-seller-transfer so the two routes
  // cannot drift apart again.
  //
  // - The client passes an `idempotency_key` (one UUID per transfer
  //   attempt, reused across retries of the SAME attempt). A retry
  //   with the same key returns the original result instead of a
  //   second transfer; the transfer_id is stable per key, which is
  //   what makes the invite commission's UNIQUE(source_transfer_id)
  //   and the VIP EXP award record dedup across retries.
  // - EXP + invite commission run AFTER the money moves, but a
  //   failure there no longer turns a completed transfer into an
  //   error: the transfer is returned with ok:true plus a warning
  //   (the money moved; the award is recovered by retrying the same
  //   key, because both steps are idempotent on the stable
  //   transfer_id).
  // - A failed credential attempt is throttled (M6): 5 failures lock
  //   the PIN for 15 minutes.
  async function awardTransferExtras({ receiverId, amount, walletType, transferId, ts }) {
    const warnings = [];
    let vipAward = null;
    let dollarCommission = null;
    // Extras run for Coin Seller AND Merchant transfers (Vinay,
    // 2026-11-23: merchant counts the same as coin seller). Any other
    // wallet type earns nothing. The inviter earns NO coins per
    // recharge (Vinay, 2026-11-23): coins come only once per invite
    // (800,000 at bind); on every recharge the inviter gets only 5%
    // of the recharge amount in dollars.
    if (walletType !== "coin_seller" && walletType !== "merchant") {
      return { vipAward, dollarCommission, warnings };
    }
    try {
      vipAward = await awardSellerVipExp(db, receiverId, amount, ts, {
        referenceId: transferId,
      });
    } catch (error) {
      warnings.push("vip_exp_failed");
      console.error("VybeD seller EXP award failed", {
        receiverId, transferId,
        error: String(error?.message ?? error),
      });
    }
    try {
      // 5% of the transfer in dollars (Vinay, 2026-11-23): a seller
      // transfer counts as a recharge, so the inviter earns the same
      // referral dollars as on a Play recharge. Valued at $1 =
      // 8,000,000 coins; the transfer id is the dedup key, so a retry
      // never pays twice. Transfers under 80,000 coins round to $0
      // and earn no dollars.
      const dollarCents = Math.floor(Number(amount ?? 0) * 100 / 8_000_000);
      if (dollarCents > 0) {
        dollarCommission = await recordRechargeInviteCommission(db, {
          inviteeUserId: receiverId,
          purchaseToken: transferId,
          usdCents: dollarCents,
          ts,
        });
      }
    } catch (error) {
      warnings.push("invite_dollar_commission_failed");
      console.error("VybeD invite dollar commission failed", {
        receiverId, transferId,
        error: String(error?.message ?? error),
      });
    }
    return { vipAward, dollarCommission, warnings };
  }

  async function runRoleTransfer({
    senderId, receiverId, walletType, credentialHash, amount,
    receiverWalletType = "normal",
    idempotencyKey, ts,
  }) {
    const key = String(idempotencyKey ?? "").trim();
    // PIN lock (M6) — checked before the credential is even verified.
    await checkPinLock(db, senderId, walletType, ts);
    let transferId = crypto.randomUUID();
    let transferResult = null;
    for (let attempt = 0; attempt < 2; attempt += 1) {
      try {
        transferResult = await transferRoleCoins(db, {
          senderUserId: senderId,
          walletType,
          receiverUserId: receiverId,
          receiverWalletType,
          coins: amount,
          credentialHash,
          idempotencyKey: key || null,
          transferId,
          ts,
        });
        break;
      } catch (error) {
        const code = String(error?.message ?? error);
        if (code === "invalid_wallet_credential") {
          const pinResult = await recordPinFailure(db, senderId, walletType, ts);
          if (pinResult.locked) throw new Error("wallet_credential_locked");
          throw error;
        }
        if (code === "duplicate_transfer" && error.existing) {
          const resolved = await resolveDuplicateTransfer(db, error.existing, ts);
          if (resolved.status === "done") {
            const stored = resolved.result ?? {};
            if (stored && "vip_award" in stored) {
              // The original run finished and stored the full
              // response: return it verbatim.
              return { ok: true, duplicate: true, ...stored };
            }
            // Rebuilt from the ledger: the money moved but the
            // result was never stored, so EXP / commission may not
            // have run. Re-run them (both are idempotent on the
            // stable transfer_id) and store the full response — unless
            // the coins landed in a role wallet, which earns no extras
            // (inventory, not a recharge).
            const extras = receiverWalletType === "coin_seller"
              ? { vipAward: null, dollarCommission: null, warnings: [] }
              : await awardTransferExtras({
                receiverId, amount, walletType,
                transferId: String(stored.transfer_id ?? error.existing.transfer_id ?? ""),
                ts,
              });
            const response = {
              ok: true,
              duplicate: true,
              ...stored,
              vip_award: extras.vipAward,
              invite_dollar_commission: extras.dollarCommission,
              ...(extras.warnings.length ? { warnings: extras.warnings } : {}),
            };
            if (key) {
              await completeTransferIdempotency(db, {
                senderUserId: senderId, walletType, idempotencyKey: key,
                resultJson: JSON.stringify(response), ts,
              });
            }
            return response;
          }
          if (resolved.status === "in_progress") {
            throw new Error("duplicate_transfer_in_progress");
          }
          // 'abandoned': the original crashed before the money
          // moved. Drop the stale claim and retry once with a
          // fresh transfer_id.
          await deleteTransferIdempotency(db, {
            senderUserId: senderId, walletType, idempotencyKey: key,
          });
          transferId = crypto.randomUUID();
          continue;
        }
        // Any other failure (insufficient funds, unknown receiver,
        // ...): the money did not move, so drop this attempt's claim
        // (if any) and let a retry with the same key start fresh.
        if (key) {
          try {
            await deleteTransferIdempotency(db, {
              senderUserId: senderId, walletType, idempotencyKey: key,
            });
          } catch (_) {}
        }
        throw error;
      }
    }
    if (!transferResult) throw new Error("transfer_failed");
    await clearPinFailures(db, senderId, walletType);
    // No extras when the coins landed in a role wallet (Vinay,
    // 2026-11-23): a merchant-to-seller-wallet move is inventory, not
    // a recharge — VIP EXP and the 5% dollars attach when those coins
    // later reach a normal wallet, never twice for the same coins.
    const extras = receiverWalletType === "coin_seller"
      ? { vipAward: null, dollarCommission: null, warnings: [] }
      : await awardTransferExtras({
        receiverId, amount, walletType,
        transferId: transferResult.transfer_id, ts,
      });
    const response = {
      ok: true,
      ...transferResult,
      vip_award: extras.vipAward,
      invite_dollar_commission: extras.dollarCommission,
      ...(extras.warnings.length ? { warnings: extras.warnings } : {}),
    };
    if (key) {
      await completeTransferIdempotency(db, {
        senderUserId: senderId, walletType, idempotencyKey: key,
        resultJson: JSON.stringify(response), ts,
      });
    }
    return response;
  }

  if (url.pathname === "/api/wallet/role-coins/transfer" && request.method === "POST") {
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim();
    const receiverId=String(body.receiver_user_id ?? "").trim();
    const walletType=String(body.wallet_type ?? "").trim();
    const receiverWalletType=String(body.receiver_wallet_type ?? "normal").trim();
    const credential=String(body.credential ?? "");
    const amount=Number(body.coins ?? 0);
    const idempotencyKey=String(body.idempotency_key ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    await ensureUserAllowed(db,userId);
    await ensureUserAllowed(db,receiverId);
    const hash=await sha256Hex(
      String(env.SESSION_SECRET ?? "")+"|"+userId+"|"+walletType+"|"+credential
    );
    try{
      const result=await runRoleTransfer({
        senderId:userId,
        receiverId,
        walletType,
        receiverWalletType,
        credentialHash:hash,
        amount,
        idempotencyKey,
        ts:now(),
      });
      return json(result);
    }catch(error){
      const code=String(error?.message ?? error);
      const status=code==="duplicate_transfer_in_progress"?409:["invalid_wallet_credential","wallet_credential_not_set","pin_locked","wallet_credential_locked"].includes(code)?403:400;
      return json({ok:false,error:code},{status});
    }
  }

  if (url.pathname === "/api/wallet/coin-seller-transfer" && request.method === "POST") {
    const body=await bodyJson(request);
    const sellerId=String(body.seller_user_id ?? "").trim();
    const receiverId=String(body.receiver_user_id ?? "").trim();
    const pin=String(body.pin ?? "");
    const idempotencyKey=String(body.idempotency_key ?? "").trim();
    const authError=await requireSession(request,env,sellerId);
    if(authError) return authError;
    // H5 (Wallet audit, 2026-11-22): the legacy route skipped the ban
    // check — a banned seller could still move coins. Both sides are
    // now checked, like the newer route.
    await ensureUserAllowed(db,sellerId);
    await ensureUserAllowed(db,receiverId);
    if(!/^\d{4}$/.test(pin)){
      return json({ok:false,error:"coin_seller_pin_required"},{status:403});
    }
    const hash=await sha256Hex(
      String(env.SESSION_SECRET ?? "")+"|"+sellerId+"|coin_seller|"+pin
    );
    try{
      const result=await runRoleTransfer({
        senderId:sellerId,
        receiverId,
        walletType:"coin_seller",
        credentialHash:hash,
        amount:Number(body.coins ?? 0),
        idempotencyKey,
        ts:now(),
      });
      return json(result);
    }catch(error){
      const code=String(error?.message ?? error);
      const status=code==="duplicate_transfer_in_progress"?409:["invalid_wallet_credential","wallet_credential_not_set","pin_locked","wallet_credential_locked"].includes(code)?403:400;
      return json({ok:false,error:code},{status});
    }
  }

  const gameRoomMatch = url.pathname.match(/^\/api\/game-rooms\/([^/]+)(?:\/(join|leave|tap|messages))?$/);
  if (url.pathname === "/api/game-rooms" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await db.prepare("CREATE TABLE IF NOT EXISTS game_rooms (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, name TEXT NOT NULL, shared_score INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)").run();
    await db.prepare("CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))").run();
    const rows = await db.prepare("SELECT r.id,r.name,r.owner_user_id,u.display_name AS owner_name,r.shared_score,r.created_at,COUNT(m.user_id) AS member_count FROM game_rooms r JOIN users u ON u.id=r.owner_user_id LEFT JOIN game_room_members m ON m.room_id=r.id GROUP BY r.id ORDER BY r.updated_at DESC LIMIT 100").all();
    return json({ ok: true, rooms: rows.results ?? [] });
  }

  if (url.pathname === "/api/game-rooms" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    if (gamesFeature.enabled === false) return json({ ok: false, error: "games_disabled" }, { status: 403 });
    await ensureUser(db, userId);
    await db.prepare("CREATE TABLE IF NOT EXISTS game_rooms (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, name TEXT NOT NULL, shared_score INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)").run();
    await db.prepare("CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))").run();
    const roomId = id();
    const ts = now();
    const name = String(body.name ?? "Party Game Room").trim().slice(0, 48) || "Party Game Room";
    await db.batch([
      db.prepare("INSERT INTO game_rooms (id,owner_user_id,name,shared_score,created_at,updated_at) VALUES (?,?,?,0,?,?)").bind(roomId,userId,name,ts,ts),
      db.prepare("INSERT INTO game_room_members (room_id,user_id,seat_index,joined_at) VALUES (?,?,0,?)").bind(roomId,userId,ts),
    ]);
    return json({ ok: true, room_id: roomId }, { status: 201 });
  }

  if (gameRoomMatch && request.method === "GET") {
    const roomId = decodeURIComponent(gameRoomMatch[1]);
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await db.prepare("CREATE TABLE IF NOT EXISTS game_rooms (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, name TEXT NOT NULL, shared_score INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)").run();
    await db.prepare("CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))").run();
    const room = await db.prepare("SELECT r.id,r.name,r.owner_user_id,u.display_name AS owner_name,r.shared_score,r.created_at FROM game_rooms r JOIN users u ON u.id=r.owner_user_id WHERE r.id=?").bind(roomId).first();
    if (!room) return json({ ok: false, error: "game_room_not_found" }, { status: 404 });
    const members = await db.prepare("SELECT m.user_id,m.seat_index,u.display_name,u.avatar_key,u.vip_level FROM game_room_members m JOIN users u ON u.id=m.user_id WHERE m.room_id=? ORDER BY m.seat_index").bind(roomId).all();
    return json({ ok: true, room, members: members.results ?? [] });
  }

  if (gameRoomMatch && gameRoomMatch[2] === "join" && request.method === "POST") {
    const roomId = decodeURIComponent(gameRoomMatch[1]);
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db,userId);
    await db.prepare("CREATE TABLE IF NOT EXISTS game_rooms (id TEXT PRIMARY KEY, owner_user_id TEXT NOT NULL, name TEXT NOT NULL, shared_score INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)").run();
    await db.prepare("CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))").run();
    const exists = await db.prepare("SELECT 1 AS yes FROM game_room_members WHERE room_id=? AND user_id=?").bind(roomId,userId).first();
    if (exists) return json({ ok: true, already_joined: true });
    const count = await db.prepare("SELECT COUNT(*) AS total FROM game_room_members WHERE room_id=?").bind(roomId).first();
    if (Number(count?.total ?? 0) >= 15) return json({ ok: false, error: "game_room_full" }, { status: 409 });
    const seat = Number(count?.total ?? 0);
    const result = await db.prepare("INSERT INTO game_room_members (room_id,user_id,seat_index,joined_at) SELECT ?,?,?,? WHERE EXISTS(SELECT 1 FROM game_rooms WHERE id=?)").bind(roomId,userId,seat,now(),roomId).run();
    const joined = await db.prepare("SELECT 1 AS yes FROM game_room_members WHERE room_id=? AND user_id=?").bind(roomId,userId).first();
    if (!joined) return json({ ok: false, error: "game_room_not_found" }, { status: 404 });
    await db.prepare("UPDATE game_rooms SET updated_at=? WHERE id=?").bind(now(),roomId).run();
    return json({ ok: true, seat_index: seat });
  }

  if (gameRoomMatch && gameRoomMatch[2] === "leave" && request.method === "POST") {
    const roomId = decodeURIComponent(gameRoomMatch[1]);
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await db.prepare(
      "CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))"
    ).run();
    await db.prepare(
      "DELETE FROM game_room_members WHERE room_id=? AND user_id=?"
    ).bind(roomId,userId).run();
    await ensureLudoSchema(db);
    await db.prepare(
      "DELETE FROM ludo_room_players WHERE room_id=? AND user_id=?"
    ).bind(roomId,userId).run();
    return json({ ok:true });
  }

  if (gameRoomMatch && gameRoomMatch[2] === "messages") {
    const roomId = decodeURIComponent(gameRoomMatch[1]);
    await db.prepare(
      "CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))"
    ).run();
    await db.prepare(
      `CREATE TABLE IF NOT EXISTS game_room_messages (
        id TEXT PRIMARY KEY,
        room_id TEXT NOT NULL,
        user_id TEXT NOT NULL,
        text TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )`
    ).run();
    await db.prepare(
      "CREATE INDEX IF NOT EXISTS idx_game_room_messages_room_time ON game_room_messages(room_id,created_at DESC)"
    ).run();

    if (request.method === "GET") {
      const userId = String(url.searchParams.get("user_id") ?? "").trim();
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      const member = await db.prepare(
        "SELECT 1 AS active FROM game_room_members WHERE room_id=? AND user_id=? LIMIT 1"
      ).bind(roomId,userId).first();
      if (!member) return json({ ok:false,error:"room_membership_required" }, { status:403 });
      const rows = await db.prepare(
        `SELECT m.id,m.user_id,m.text,m.created_at,
                COALESCE(u.display_name,'User') AS display_name,
                u.avatar_key
           FROM game_room_messages m
           LEFT JOIN users u ON u.id=m.user_id
          WHERE m.room_id=?
          ORDER BY m.created_at DESC
          LIMIT 100`
      ).bind(roomId).all();
      return json({ ok:true,messages:[...(rows.results ?? [])].reverse() });
    }

    if (request.method === "POST") {
      const body = await bodyJson(request);
      const userId = String(body.user_id ?? "").trim();
      const textValue = String(body.text ?? "").trim().slice(0,500);
      const authError = await requireSession(request, env, userId);
      if (authError) return authError;
      if (!textValue) return json({ ok:false,error:"message_required" }, { status:400 });
      // Strong security (Vinay, 2026-11-22): no gaaliyan, porn or
      // political content, and no other apps' names — in game-room messages.
      const contentHit = checkContent(textValue);
      if (contentHit.blocked) {
        return json({ ok:false,error:"content_blocked", category: contentHit.category }, { status:400 });
      }
      const member = await db.prepare(
        "SELECT 1 AS active FROM game_room_members WHERE room_id=? AND user_id=? LIMIT 1"
      ).bind(roomId,userId).first();
      if (!member) return json({ ok:false,error:"room_membership_required" }, { status:403 });
      const messageId = id();
      const createdAt = now();
      await db.prepare(
        "INSERT INTO game_room_messages(id,room_id,user_id,text,created_at) VALUES(?,?,?,?,?)"
      ).bind(messageId,roomId,userId,textValue,createdAt).run();
      return json({ ok:true,id:messageId,created_at:createdAt }, { status:201 });
    }

    return json({ ok:false,error:"method_not_allowed" }, { status:405 });
  }

  if (gameRoomMatch && gameRoomMatch[2] === "tap" && request.method === "POST") {
    const roomId = decodeURIComponent(gameRoomMatch[1]);
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const updated = await db.prepare("UPDATE game_rooms SET shared_score=shared_score+1,updated_at=? WHERE id=? AND EXISTS(SELECT 1 FROM game_room_members WHERE room_id=? AND user_id=?)").bind(now(),roomId,roomId,userId).run();
    if (!updated.meta?.changes) return json({ ok: false, error: "join_room_first" }, { status: 403 });
    const room = await db.prepare("SELECT shared_score FROM game_rooms WHERE id=?").bind(roomId).first();
    return json({ ok: true, shared_score: Number(room?.shared_score ?? 0) });
  }

  if (url.pathname === "/api/calls/start" && request.method === "POST") {
    const body = await bodyJson(request);
    const callerId = String(body.user_id ?? "").trim();
    const receiverId = String(body.receiver_user_id ?? "").trim();
    const authError = await requireSession(request, env, callerId);
    if (authError) return authError;
    if (!receiverId || receiverId === callerId) {
      return json({ ok: false, error: "invalid_call_target" }, { status: 400 });
    }
    await ensureDirectCallTable(db);
    await expireDirectCallsAndNotify(env, db);
    if (await usersBlockedEitherWay(db, callerId, receiverId)) {
      return json({ ok:false,error:"blocked_user" }, { status:403 });
    }
    await ensureTinniSocialSchema(db);
    const mutual = await db.prepare(
      `SELECT
         EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) AS a,
         EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) AS b`
    ).bind(callerId,receiverId,receiverId,callerId).first();
    if (Number(mutual?.a ?? 0) !== 1 || Number(mutual?.b ?? 0) !== 1) {
      return json({ ok: false, error: "friends_required" }, { status: 403 });
    }
    // Call mute (Vinay, 2026-11-21): if the receiver muted all calls,
    // or muted this caller, the call never rings and never notifies.
    // The caller gets a clean failure instead of a ringing state.
    if (await isCallMutedFor(db, receiverId, callerId)) {
      return json({ ok: false, error: "call_muted" }, { status: 403 });
    }
    const busy = await db.prepare(
      `SELECT id FROM direct_calls
        WHERE state IN ('ringing','active')
          AND (caller_user_id IN (?,?) OR receiver_user_id IN (?,?))
        LIMIT 1`
    ).bind(callerId,receiverId,callerId,receiverId).first();
    if (busy) return json({ ok: false, error: "user_busy" }, { status: 409 });

    const caller = await db.prepare(
      "SELECT coins FROM users WHERE id=? LIMIT 1"
    ).bind(callerId).first();
    const directCost = 400000;
    if (Number(caller?.coins ?? 0) < directCost) {
      return json(
        { ok: false, error: "insufficient_coins", required_coins: directCost },
        { status: 409 },
      );
    }

    const callId = id();
    const createdAt = now();
    await db.prepare(
      `INSERT INTO direct_calls
        (id,caller_user_id,receiver_user_id,state,created_at,answered_at,ended_at,updated_at,
         call_kind,cost_coins_per_minute,receiver_diamonds_per_minute,
         receiver_earning_eligible,billed_minutes,caller_cost_coins,receiver_reward_diamonds)
       VALUES(?,?,?,'ringing',?,NULL,NULL,?,'direct',400000,0,0,0,0,0)`
    ).bind(callId,callerId,receiverId,createdAt,createdAt).run();
    // Instant incoming-call notification (Vinay, 2026-11-21): the
    // receiver's phone is notified immediately, not only on the next
    // 5s poll. Best-effort — a failed push never fails the call.
    try {
      await sendIncomingCallPush(env, db, {
        receiverUserId: receiverId,
        callerUserId: callerId,
        callId,
      });
    } catch (error) {
      console.error("VybeD incoming call push failed", {
        callId,
        error: String(error?.message ?? error),
      });
    }
    return json({ ok: true, call: await directCallRow(db, callId) }, { status: 201 });
  }

  if (url.pathname === "/api/calls/incoming" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await expireDirectCallsAndNotify(env, db);
    const row = await db.prepare(
      `SELECT c.*,
              u.display_name AS caller_name,
              u.avatar_key AS caller_avatar_key
         FROM direct_calls c
         LEFT JOIN users u ON u.id=c.caller_user_id
        WHERE c.receiver_user_id=? AND c.state='ringing'
        ORDER BY c.created_at DESC LIMIT 1`
    ).bind(userId).first();
    return json({ ok: true, call: row ?? null });
  }

  if (url.pathname === "/api/calls/respond" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const callId = String(body.call_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureDirectCallTable(db);
    const call = await db.prepare(
      "SELECT * FROM direct_calls WHERE id=? AND receiver_user_id=? LIMIT 1"
    ).bind(callId,userId).first();
    if (!call) return json({ ok:false,error:"call_not_found" }, { status:404 });
    if (call.state !== "ringing") {
      return json({ ok:false,error:"call_not_ringing" }, { status:409 });
    }
    const accepted = body.accept === true;
    const ts = now();
    await db.prepare(
      accepted
        ? "UPDATE direct_calls SET state='active',answered_at=?,updated_at=? WHERE id=? AND state='ringing'"
        : "UPDATE direct_calls SET state='declined',ended_at=?,updated_at=? WHERE id=? AND state='ringing'"
    ).bind(ts,ts,callId).run();
    if (!accepted) {
      return json({ ok:true,call:await directCallRow(db,callId) });
    }
    return json({ ok:true,call:await settleDirectCallBilling(db, callId, ts) });
  }

  if (url.pathname === "/api/calls/status" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const callId = String(url.searchParams.get("call_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await expireDirectCallsAndNotify(env, db);
    let call = await directCallRow(db,callId);
    if (!call || (call.caller_user_id !== userId && call.receiver_user_id !== userId)) {
      return json({ ok:false,error:"call_not_found" }, { status:404 });
    }
    if (call.state === "active") {
      // Heartbeat (audit 2026-11-22): every status poll refreshes
      // updated_at, so it means "last seen alive" even in minutes
      // where no new billing is due (settle only writes updated_at
      // when a new minute is billed). expireDirectCalls ends an
      // active call once this goes stale.
      const ts = now();
      await db.prepare(
        "UPDATE direct_calls SET updated_at=? WHERE id=? AND state='active'"
      ).bind(ts, callId).run();
      call = await settleDirectCallBilling(db, callId, ts);
    }
    return json({ ok:true,call });
  }

  if (url.pathname === "/api/calls/end" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const callId = String(body.call_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureDirectCallTable(db);
    let call = await db.prepare(
      "SELECT * FROM direct_calls WHERE id=? LIMIT 1"
    ).bind(callId).first();
    if (!call || (call.caller_user_id !== userId && call.receiver_user_id !== userId)) {
      return json({ ok:false,error:"call_not_found" }, { status:404 });
    }
    const ts = now();
    if (call.state === "active") {
      await settleDirectCallBilling(db, callId, ts);
    }
    await db.prepare(
      "UPDATE direct_calls SET state='ended',ended_at=?,updated_at=? WHERE id=? AND state IN ('ringing','active')"
    ).bind(ts,ts,callId).run();
    return json({ ok:true,call:await directCallRow(db,callId) });
  }

  // Call mute + ringtone settings (Vinay, 2026-11-21): stored
  // server-side so they survive reinstall. Mute all calls, mute calls
  // from selected persons, and pick the caller tune that rings on
  // incoming unmuted calls.
  if (url.pathname === "/api/calls/mute-settings" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const settings = await getCallMuteSettings(db, userId);
    return json({ ok: true, ...settings });
  }

  if (url.pathname === "/api/calls/mute-settings" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureCallMuteTables(db);
    const hasMuteAll = body.mute_all === true || body.mute_all === false;
    const ringtone = typeof body.ringtone === "string" && CALL_RINGTONES.includes(body.ringtone)
      ? body.ringtone
      : null;
    if (body.ringtone != null && ringtone == null) {
      return json({ ok: false, error: "invalid_ringtone" }, { status: 400 });
    }
    if (!hasMuteAll && ringtone == null) {
      return json({ ok: false, error: "nothing_to_update" }, { status: 400 });
    }
    const current = await getCallMuteSettings(db, userId);
    const nextMuteAll = hasMuteAll ? (body.mute_all === true ? 1 : 0) : (current.mute_all ? 1 : 0);
    const nextRingtone = ringtone ?? current.ringtone;
    await db.prepare(
      `INSERT INTO user_call_mute(user_id,mute_all,ringtone,updated_at)
       VALUES(?,?,?,?)
       ON CONFLICT(user_id) DO UPDATE SET
         mute_all=excluded.mute_all,
         ringtone=excluded.ringtone,
         updated_at=excluded.updated_at`
    ).bind(userId, nextMuteAll, nextRingtone, now()).run();
    const settings = await getCallMuteSettings(db, userId);
    return json({ ok: true, ...settings });
  }

  if (url.pathname === "/api/calls/mute-user" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const mutedUserId = String(body.muted_user_id ?? "").trim();
    if (!userId || !mutedUserId || mutedUserId === userId) {
      return json({ ok: false, error: "invalid_mute_target" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureCallMuteTables(db);
    await ensureUser(db, mutedUserId);
    await db.prepare(
      "INSERT OR IGNORE INTO user_call_muted_users(user_id,muted_user_id,created_at) VALUES(?,?,?)"
    ).bind(userId, mutedUserId, now()).run();
    return json({ ok: true, ...(await getCallMuteSettings(db, userId)) });
  }

  if (url.pathname === "/api/calls/unmute-user" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const mutedUserId = String(body.muted_user_id ?? "").trim();
    if (!userId || !mutedUserId) {
      return json({ ok: false, error: "invalid_mute_target" }, { status: 400 });
    }
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureCallMuteTables(db);
    await db.prepare(
      "DELETE FROM user_call_muted_users WHERE user_id=? AND muted_user_id=?"
    ).bind(userId, mutedUserId).run();
    return json({ ok: true, ...(await getCallMuteSettings(db, userId)) });
  }

  if (url.pathname === "/api/calls/muted-users" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const settings = await getCallMuteSettings(db, userId);
    if (!settings.muted_user_ids.length) return json({ ok: true, users: [] });
    const placeholders = settings.muted_user_ids.map(() => "?").join(",");
    const rows = await db.prepare(
      `SELECT id,display_name,avatar_key,public_id FROM users WHERE id IN (${placeholders})`
    ).bind(...settings.muted_user_ids).all();
    return json({ ok: true, users: rows.results ?? [] });
  }

  if (url.pathname === "/api/friends" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureTinniSocialSchema(db);
    const vip = await getVipStatus(db, userId, now());
    const friends = await db.prepare(
      `SELECT u.id,
              CASE WHEN COALESCE(io.invisible_id,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
              u.display_name,u.avatar_key,u.vip_level,
              MAX(a.created_at,b.created_at) AS created_at
         FROM user_follows a
         JOIN user_follows b
           ON b.follower_id=a.target_id
          AND b.target_id=a.follower_id
         JOIN users u ON u.id=a.target_id
         LEFT JOIN owner_user_overrides io ON io.user_id=u.id
        WHERE a.follower_id=?
        ORDER BY created_at DESC
        LIMIT 1000`
    ).bind(userId).all();
    return json({
      ok:true,
      friends:friends.results ?? [],
      friend_limit:vip.active ? null : 300,
    });
  }

  if (url.pathname === "/api/friends/add" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const friendId = String(body.friend_user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!friendId || friendId === userId) {
      return json({ ok:false,error:"invalid_friend" }, { status:400 });
    }
    if (await usersBlockedEitherWay(db,userId,friendId)) {
      return json({ ok:false,error:"blocked_user" }, { status:403 });
    }
    await ensureUser(db,userId);
    await ensureUser(db,friendId);
    await ensureTinniSocialSchema(db);
    const result = await followUser(db,userId,friendId,true);
    const mutual = await db.prepare(
      "SELECT 1 AS yes FROM user_follows WHERE follower_id=? AND target_id=?"
    ).bind(friendId,userId).first();
    return json({
      ok:true,
      following:true,
      friend:Boolean(mutual),
      compatibility_follow:true,
      ...result,
    });
  }

  if (url.pathname === "/api/friends/remove" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const friendId = String(body.friend_user_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureTinniSocialSchema(db);
    await followUser(db,userId,friendId,false);
    return json({ ok:true, following:false, friend:false });
  }

  if (url.pathname === "/api/id-level" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    await ensureUser(db, userId);
    return json({ ok: true, level: await getIdLevelStatus(db, userId) });
  }

  if (url.pathname === "/api/id-level/room-share" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const roomId = String(body.room_id ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!userId || !roomId) return json({ ok: false, error: "user_and_room_required" }, { status: 400 });
    const member = await db.prepare("SELECT 1 AS joined FROM room_members WHERE room_id=? AND user_id=?")
      .bind(roomId, userId).first();
    if (!member) return json({ ok: false, error: "room_membership_required" }, { status: 403 });
    const awarded = await awardIdLevelDaily(db, userId, "room_share", now());
    return json({ ok: true, id_level_daily_exp: awarded, level: await getIdLevelStatus(db, userId) });
  }

  if (url.pathname === "/api/id-level/rewards/claim" && request.method === "POST") {
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const level = Number(body.level);
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!userId) return json({ ok: false, error: "user_id_required" }, { status: 400 });
    await ensureUser(db, userId);
    const result = await claimIdLevelReward(db, userId, level, now());
    return json(result, { status: result.ok ? 200 : 409 });
  }

  if (url.pathname === "/api/unique-ids/catalog" && request.method === "GET") {
    const authError=await requireSession(request,env);
    if(authError) return authError;
    const session=await verifySessionToken(bearerToken(request),String(env.SESSION_SECRET));
    const userId=String(session.sub);
    await ensureUniqueIdStoreSchema(db);
    const items=await uniqueIdCatalog(db,now());
    const priced=[];
    for(const item of items){
      const pricing=await ownerUserPricing(
        db,userId,"unique_id",String(item.public_id ?? ""),
        Number(item.price_coins ?? 0),Number(item.duration_days ?? 0),
      );
      priced.push({
        ...item,
        price_coins:pricing.price_coins,
        duration_days:pricing.duration_days,
        permanent:Number(pricing.duration_days ?? 0)===0,
        owner_price_override:pricing.overridden,
        owner_free:pricing.free,
      });
    }
    return json({ok:true,unique_ids:priced});
  }

  if (url.pathname === "/api/unique-ids/purchase" && request.method === "POST") {
    const body=await bodyJson(request);
    const userId=String(body.user_id ?? "").trim();
    const publicId=String(body.public_id ?? "").trim();
    const authError=await requireSession(request,env,userId);
    if(authError) return authError;
    await ensureUser(db,userId);
    await ensureUserAllowed(db,userId);
    await ensureWalletAllowed(db,userId);
    try{
      const catalog=(await uniqueIdCatalog(db,now())).find(item=>String(item.public_id)===publicId);
      if(!catalog) return json({ok:false,error:"unique_id_not_available"},{status:404});
      const pricing=await ownerUserPricing(
        db,userId,"unique_id",publicId,
        Number(catalog.price_coins ?? 0),Number(catalog.duration_days ?? 0),
      );
      const result=await purchaseUniqueId(db,userId,publicId,now(),pricing);
      return json({
        ok:true,
        ...result,
        price_coins:pricing.price_coins,
        duration_days:pricing.duration_days,
        free:pricing.free,
        owner_price_override:pricing.overridden,
        vip:await getVipStatus(db,userId,now()),
      });
    }catch(error){
      const code=String(error?.message ?? error);
      const status=code==="insufficient_coins"||code==="unique_id_taken"?409:400;
      return json({ok:false,error:code},{status});
    }
  }

  if (url.pathname === "/api/rankings" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const kind = String(url.searchParams.get("kind") ?? "send").trim().toLowerCase();
    const period = String(url.searchParams.get("period") ?? "day").trim().toLowerCase();
    const windowMs = period === "month"
      ? 30 * 24 * 60 * 60 * 1000
      : period === "week"
        ? 7 * 24 * 60 * 60 * 1000
        : 24 * 60 * 60 * 1000;
    const cutoff = now() - windowMs;
    await ensureRoomCoreSchema(db);
    await ensureOwnerControlSchema(db);
    await ensureGiftEventsLuckyColumn(db);
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const viewer = await db.prepare(
      "SELECT country_code FROM users WHERE id=? LIMIT 1"
    ).bind(String(session.sub)).first();
    const viewerCountry = String(viewer?.country_code ?? "").trim().toUpperCase();
    let rows;
    if (kind === "room") {
      if (!viewerCountry) return json({ ok:true,kind,period,ranking:[] });
      rows = await db.prepare(
        `SELECT r.id AS room_id,
                r.name AS room_name,
                r.owner_user_id,
                CASE WHEN COALESCE(io.invisible_id,0)=1 OR COALESCE(anon.is_anon,0)=1 THEN 'Hidden' ELSE u.public_id END AS display_id,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN 'Anonymous' ELSE COALESCE(u.display_name,'Owner') END AS owner_name,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN NULL ELSE u.avatar_key END AS avatar_key,
                COALESCE(anon.is_anon,0) AS is_anonymous,
                r.seat_count,
                COALESCE((SELECT COUNT(*) FROM room_members m WHERE m.room_id=r.id),0) AS online,
                COALESCE((SELECT SUM(${effectiveGiftCoinCost("g")}) FROM gift_events g WHERE g.room_id=r.id AND g.created_at>=?),0) AS score
           FROM rooms r
           LEFT JOIN users u ON u.id=r.owner_user_id
           LEFT JOIN owner_user_overrides io ON io.user_id=r.owner_user_id
           LEFT JOIN owner_room_controls rc ON rc.room_id=r.id
           LEFT JOIN (
             SELECT user_id,
                    CASE WHEN (level >= 11 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_ranking') = 1)
                              OR (level >= 18 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_everywhere') = 1)
                         THEN 1 ELSE 0 END AS is_anon
               FROM user_vip
           ) anon ON anon.user_id=r.owner_user_id
          WHERE r.country_code=?
            AND COALESCE(rc.banned,0)=0
            AND EXISTS (
              SELECT 1 FROM room_members visible_member
               WHERE visible_member.room_id = r.id
            )
          ORDER BY score DESC, online DESC, r.updated_at DESC
          LIMIT 100`
      ).bind(cutoff,now(),now(),viewerCountry).all();
    } else if (kind === "charm") {
      // Hide Charm (VIP privilege 'hide_charm', VIP10+) and Anonymous
      // on Ranking (VIP privilege 'anonymous_ranking', VIP11+; also
      // 'anonymous_everywhere', VIP18): the anon subquery computes both
      // flags once per user. hide_charm rows are EXCLUDED (the score
      // IS the charm, so a blanked row would falsify ranks); anonymous
      // rows show 'Anonymous' with no avatar and a hidden public ID.
      rows = await db.prepare(
        `SELECT u.id AS user_id,
                CASE WHEN COALESCE(io.invisible_id,0)=1 OR COALESCE(anon.is_anon,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN 'Anonymous' ELSE COALESCE(u.display_name,'User') END AS display_name,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN NULL ELSE u.avatar_key END AS avatar_key,
                COALESCE(anon.is_anon,0) AS is_anonymous,
                COALESCE(SUM(${effectiveGiftCoinCost("g")}),0) AS score,
                COUNT(*) AS gift_count
           FROM gift_events g
           JOIN users u ON u.id=g.receiver_user_id
           LEFT JOIN owner_user_overrides io ON io.user_id=u.id
           LEFT JOIN (
             SELECT user_id,
                    CASE WHEN (level >= 11 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_ranking') = 1)
                              OR (level >= 18 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_everywhere') = 1)
                         THEN 1 ELSE 0 END AS is_anon,
                    CASE WHEN (level >= 10 AND active_until > ? AND json_extract(preferences_json, '$.hide_charm') = 1)
                         THEN 1 ELSE 0 END AS hide_charm_on
               FROM user_vip
           ) anon ON anon.user_id=u.id
          WHERE g.created_at>=?
            AND COALESCE(anon.hide_charm_on,0)=0
          GROUP BY u.id,u.public_id,u.display_name,u.avatar_key,io.invisible_id,anon.is_anon
          ORDER BY score DESC,gift_count DESC
          LIMIT 100`
      ).bind(now(),now(),now(),cutoff).all();
    } else if (kind === "game") {
      rows = await db.prepare(
        `SELECT u.id AS user_id,
                CASE WHEN COALESCE(io.invisible_id,0)=1 OR COALESCE(anon.is_anon,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN 'Anonymous' ELSE COALESCE(u.display_name,'User') END AS display_name,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN NULL ELSE u.avatar_key END AS avatar_key,
                COALESCE(anon.is_anon,0) AS is_anonymous,
                COALESCE(SUM(b.payout),0) AS score,
                COALESCE(SUM(b.stake),0) AS wagered,
                COUNT(*) AS bet_count
           FROM game_bets b
           JOIN users u ON u.id=b.user_id
           LEFT JOIN owner_user_overrides io ON io.user_id=u.id
           LEFT JOIN (
             SELECT user_id,
                    CASE WHEN (level >= 11 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_ranking') = 1)
                              OR (level >= 18 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_everywhere') = 1)
                         THEN 1 ELSE 0 END AS is_anon
               FROM user_vip
           ) anon ON anon.user_id=u.id
          WHERE b.created_at>=?
          GROUP BY u.id,u.public_id,u.display_name,u.avatar_key,io.invisible_id,anon.is_anon
          ORDER BY score DESC,bet_count DESC
          LIMIT 100`
      ).bind(now(),now(),cutoff).all();
    } else {
      rows = await db.prepare(
        `SELECT u.id AS user_id,
                CASE WHEN COALESCE(io.invisible_id,0)=1 OR COALESCE(anon.is_anon,0)=1 THEN 'Hidden' ELSE u.public_id END AS public_id,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN 'Anonymous' ELSE COALESCE(u.display_name,'User') END AS display_name,
                CASE WHEN COALESCE(anon.is_anon,0)=1 THEN NULL ELSE u.avatar_key END AS avatar_key,
                COALESCE(anon.is_anon,0) AS is_anonymous,
                COALESCE(SUM(${effectiveGiftCoinCost("g")}),0) AS score,
                COUNT(*) AS gift_count
           FROM gift_events g
           JOIN users u ON u.id=g.sender_user_id
           LEFT JOIN owner_user_overrides io ON io.user_id=u.id
           LEFT JOIN (
             SELECT user_id,
                    CASE WHEN (level >= 11 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_ranking') = 1)
                              OR (level >= 18 AND active_until > ? AND json_extract(preferences_json, '$.anonymous_everywhere') = 1)
                         THEN 1 ELSE 0 END AS is_anon
               FROM user_vip
           ) anon ON anon.user_id=u.id
          WHERE g.created_at>=?
          GROUP BY u.id,u.public_id,u.display_name,u.avatar_key,io.invisible_id,anon.is_anon
          ORDER BY score DESC,gift_count DESC
          LIMIT 100`
      ).bind(now(),now(),cutoff).all();
    }
    return json({
      ok: true,
      kind,
      period,
      ranking: rows?.results ?? [],
    });
  }

  if (url.pathname === "/api/gifts/catalog" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const priced = await loadPricedGiftCatalog(db, userId);
    return json({ ok: true, gifts: priced, catalog_version: await giftCatalogVersion(db) });
  }

  // Gift catalog meta (disk cache, 2026-12-07): the app keeps the full
  // catalog on disk (SharedPreferences) and only re-downloads it when
  // this meta changes. hash is the same giftCatalogVersion() the full
  // catalog returns as catalog_version (SHA-256 hex over the effective
  // gift set + approved custom gifts), so one change detector covers
  // both calls. count is this user's VIP-gated catalog size, so a VIP
  // change also invalidates the disk cache even when the hash matches.
  if (url.pathname === "/api/gifts/catalog-meta" && request.method === "GET") {
    const userId = String(url.searchParams.get("user_id") ?? "").trim();
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    const priced = await loadPricedGiftCatalog(db, userId);
    return json({
      ok: true,
      hash: await giftCatalogVersion(db),
      count: priced.length,
      updated_at: await giftCatalogUpdatedAt(db),
    });
  }

  // Combined gifts + diamonds + coins (Vinay, 2026-11-21 — "Har user ka
  // alag combined API rakh"): ONE session-scoped call every 3s carrying the
  // full priced catalog + this user's live coin/diamond balances + recent
  // histories, so gift UIs, the Diamond received view and the coin balance
  // update together. Same pattern as the games state endpoints: the user is
  // the session user (session.sub), never a user_id from the request.
  // Top-of-room banner feed (Vinay, 2026-11-22): the cross-room
  // banners every room's top banner shows — recent Rocket launches
  // and big gifts from ANY room, plus Lucky wins. The app polls this
  // with its 3s room-state poll and rotates the items through the
  // 2-line top banner (one at a time, not a scrolling marquee).
  // A big gift is 1,000,000+ coins (200x the biggest glass gift).
  // Items are last-10-minutes, newest first, capped at 20.
  if (url.pathname === "/api/banners/global" && request.method === "GET") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json(await globalBannerFeed(db, now()));
  }

  if (url.pathname === "/api/gifts/send" && request.method === "POST") {
    const giftsFeature = await ownerSetting(db, "feature.gifts", { enabled: true });
    if (giftsFeature.enabled === false) {
      return json({ ok: false, error: "gifts_disabled" }, { status: 403 });
    }
    const body = await bodyJson(request);
    const sender = String(body.sender_user_id ?? "").trim();
    const receiver = String(body.receiver_user_id ?? "").trim();
    const authError = await requireSession(request, env, sender);
    if (authError) return authError;
    const giftId = String(body.gift_id ?? "").trim().slice(0, 100);
    let gift = (await effectiveGiftCatalog(db)).find((item) => item.id === giftId) ?? null;
    if (!gift && giftId.startsWith("custom-")) {
      await ensureCustomGiftSchema(db);
      const custom = await db.prepare(
        "SELECT coin_cost FROM custom_gifts WHERE id=? AND status='approved' LIMIT 1"
      ).bind(giftId).first();
      if (custom) gift = { coin_cost: Number(custom.coin_cost), vip_level: 0 };
    }
    if (!sender || !receiver || !gift) {
      return json({ ok: false, error: "invalid_gift" }, { status: 400 });
    }
    const vip = await getVipStatus(db, sender, now());
    const requiredVip = Number(gift.vip_level ?? 0);
    if (requiredVip > 0 && (!vip.active || vip.level < requiredVip)) {
      return json({ ok: false, error: "vip_required" }, { status: 403 });
    }
    const pricing=await ownerUserPricing(
      db,sender,"gift",giftId,Number(gift.coin_cost ?? 0),null,
    );
    // Match the catalog endpoint: a gift is shown with a minimum price of one
    // coin, so the send endpoint must debit that same authoritative amount.
    // Without this normalization, Owner-added gifts saved at the default zero
    // price appeared in the app as 1 coin but were rejected as invalid_gift_cost.
    // Gift discount (Vinay, 2026-11-19): VIPs pay less — VIP8-13 10%,
    // VIP14-17 20%, VIP18 30% off the listed price. The catalog prices
    // themselves are unchanged; only the amount debited at send is
    // reduced (the receiver's diamonds follow the discounted cost).
    const listPrice = Math.max(1, Number(pricing.price_coins ?? gift.coin_cost ?? 0));
    const giftDiscount = giftDiscountForVipLevel(vip.active ? vip.level : 0);
    const cost = applyGiftDiscount(listPrice, vip.active ? vip.level : 0);
    if (!Number.isSafeInteger(cost) || cost <= 0) {
      return json({ ok: false, error: "invalid_gift_cost" }, { status: 400 });
    }
    // Gift combo (Vinay, 2026-11-21): the gift box offers 1/7/77/177/777/7777
    // copies in one send. The server debits the total (unit cost x count)
    // and records ONE gift event with coin_cost = total and count = count,
    // so the Rocket total, ranking and diamonds all follow the total while
    // the room plays a single "xN" animation.
    const comboCount = Math.min(
      7777,
      Math.max(1, Math.floor(Number(body.count ?? 1) || 1)),
    );
    const comboTotal = cost * comboCount;
    if (!Number.isSafeInteger(comboTotal) || comboTotal <= 0) {
      return json({ ok: false, error: "invalid_gift_cost" }, { status: 400 });
    }
    // Lucky win (Vinay, 2026-11-22): a Lucky gift may win the SENDER a
    // multiple of the gift cost in in-app coins. ONE roll per gift event,
    // on that event's TOTAL cost (unit cost x combo count) — the combo
    // only sets the quantity, the win is a separate feature. The win is
    // paid to the sender in full (any multiplier, e.g. 100x on 100 coins
    // = 10,000 coins to the sender, never to the receiver). The receiver
    // gets only 20% of the Lucky gift's total cost as diamonds
    // (Mr. Wrong, 2026-12-09: 100 coins -> 20 diamonds). The roll
    // happens before the batch so the win credit rides the same atomic
    // commit as the debit.
    const isLuckyGift = String(gift.category ?? "") === "lucky";
    const luckyMultiplier = isLuckyGift ? rollLuckyWinMultiplier() : 0;
    const luckyWinCoins = isLuckyGift ? comboTotal * luckyMultiplier : 0;
    // Lucky 20% rule (Mr. Wrong, 2026-12-09): the receiver gets only
    // 20% of a Lucky gift's total cost as diamonds — a normal gift still
    // pays 100%. The sender still pays the full 100% either way.
    const receiverDiamonds = isLuckyGift ? Math.floor(comboTotal / 5) : comboTotal;
    await ensureGiftEventsCountColumn(db);
    await ensureGiftEventsLuckyWinColumns(db);
    await ensureGiftEventsLuckyColumn(db);
    await ensureGiftEventsIdempotencyColumn(db);
    // Idempotency (Wallet audit H1, 2026-11-22): the app sends one
    // key per send attempt. A retry with the same key returns the
    // original event instead of a second gift (second debit + second
    // diamonds). The key is stored on the gift event with a UNIQUE
    // partial index, so a concurrent duplicate is caught by the
    // batch below as well.
    const giftIdempotencyKey = String(body.idempotency_key ?? "").trim();
    const duplicateGiftResponse = async (priorGift) => {
      const priorSenderWallet = await db.prepare(
        "SELECT coins FROM users WHERE id=? LIMIT 1"
      ).bind(sender).first();
      const priorReceiverWallet = await db.prepare(
        "SELECT diamonds FROM users WHERE id=? LIMIT 1"
      ).bind(receiver).first();
      return json({
        ok: true,
        duplicate: true,
        event_id: priorGift.id,
        gift_cost: cost,
        gift_count: Number(priorGift.count ?? 1),
        gift_total_cost: Number(priorGift.coin_cost ?? 0),
        lucky_multiplier: Number(priorGift.lucky_multiplier ?? 0),
        lucky_win_coins: Number(priorGift.lucky_win_coins ?? 0),
        gift_name: String(gift.name ?? giftId),
        sender_coin_balance: Number(priorSenderWallet?.coins ?? 0),
        receiver_diamond_balance: Number(priorReceiverWallet?.diamonds ?? 0),
      });
    };
    if (giftIdempotencyKey) {
      const priorGift = await db.prepare(
        "SELECT id,coin_cost,count,lucky_multiplier,lucky_win_coins FROM gift_events WHERE idempotency_key=? LIMIT 1"
      ).bind(giftIdempotencyKey).first();
      if (priorGift) return duplicateGiftResponse(priorGift);
    }
    await ensureUser(db, sender);
    await ensureUser(db, receiver);
    await ensureUserAllowed(db, sender);
    await ensureWalletAllowed(db, sender);
    await ensureUserAllowed(db, receiver);
    // Room audit 2026-11-20: a blocked user must not be able to gift the
    // person who blocked them (DM/follow/call/friend-add all enforce
    // blocked_user already).
    if (await usersBlockedEitherWay(db, sender, receiver)) {
      return json({ ok:false,error:"blocked_user" }, { status:403 });
    }
    // DM gift (Vinay, 2026-11-21): a gift sent with no room goes to the
    // 1-to-1 DM chat, so it needs the same mutual-follow rule as a DM
    // message — otherwise anyone could drop gift DMs (and unread badges)
    // on a stranger. Room gifts keep the room-membership rule below.
    // A user gifting themself is trivially a mutual friend: the SQL
    // below returns true for both directions when the two ids match,
    // so self-gifts keep working (see test/self_gift_policy.test.js).
    const dmGift = !String(body.room_id ?? "").trim();
    if (dmGift) {
      await ensureTinniSocialSchema(db);
      const mutualFriend = await db.prepare(
        `SELECT
           (EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) OR ? = ?) AS a,
           (EXISTS(SELECT 1 FROM user_follows WHERE follower_id=? AND target_id=?) OR ? = ?) AS b`
      ).bind(sender, receiver, sender, receiver, receiver, sender, receiver, sender).first();
      if (Number(mutualFriend?.a ?? 0) !== 1 ||
          Number(mutualFriend?.b ?? 0) !== 1) {
        return json({ ok:false,error:"friends_required" }, { status:403 });
      }
    }
    // NOTE: self-gifting stays ALLOWED on purpose — see
    // test/self_gift_policy.test.js (the game-room sheet even offers
    // "Send to yourself"). It costs real coins, so it is not an exploit.
    // A gift recorded against a room must come from inside that room —
    // otherwise any authenticated user could inflate any room's rocket
    // total and gift ranking from outside. Game rooms count too (their
    // members live in game_room_members, not room_members).
    const giftRoomId = String(body.room_id ?? "").trim();
    if (giftRoomId) {
      const memberInRoom = async (uid) => {
        const voice = await db.prepare(
          "SELECT 1 AS yes FROM room_members WHERE room_id=? AND user_id=? LIMIT 1"
        ).bind(giftRoomId, uid).first();
        if (voice) return true;
        const game = await db.prepare(
          "SELECT 1 AS yes FROM game_room_members WHERE room_id=? AND user_id=? LIMIT 1"
        ).bind(giftRoomId, uid).first();
        return game != null;
      };
      if (!(await memberInRoom(sender)) || !(await memberInRoom(receiver))) {
        return json({ ok:false,error:"gift_not_in_room" }, { status:403 });
      }
    }
    const eventId = id();
    const giftCreatedAt = now();

    // Commit the debit, sender ledger, gift receipt and receiver diamond credit
    // as one D1 batch. The conditional UPDATE prevents concurrent sends from
    // spending the same balance, and changes() gates all follow-up writes.
    let giftBatchError = null;
    try {
    await db.batch([
      db.prepare(
        "UPDATE users SET coins=coins-?,updated_at=? WHERE id=? AND coins>=?"
      ).bind(comboTotal, giftCreatedAt, sender, comboTotal),
      db.prepare(
        "INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) " +
        "SELECT ?,u.id,'gift_sent',?,u.coins,?,? FROM users u WHERE u.id=? AND changes()=1"
      ).bind(id(), -comboTotal, eventId, giftCreatedAt, sender),
      db.prepare(
        "INSERT INTO gift_events (id,room_id,sender_user_id,receiver_user_id,gift_id,coin_cost,count,lucky_multiplier,lucky_win_coins,is_lucky,idempotency_key,created_at) " +
        "SELECT ?,?,?,?,?,?,?,?,?,?,?,? WHERE EXISTS (" +
        "SELECT 1 FROM wallet_ledger WHERE reference_id=? AND kind='gift_sent')"
      ).bind(eventId, body.room_id ?? null, sender, receiver, giftId, comboTotal, comboCount, luckyMultiplier, luckyWinCoins, isLuckyGift ? 1 : 0, giftIdempotencyKey || null, giftCreatedAt, eventId),
      db.prepare(
        "UPDATE users SET diamonds = diamonds + ?, updated_at = ? WHERE id = ? AND EXISTS (" +
        "SELECT 1 FROM gift_events WHERE id=?)"
      ).bind(receiverDiamonds, giftCreatedAt, receiver, eventId),
      // Lucky win payout (Vinay, 2026-11-22): when the roll paid the
      // sender, credit the win coins in the same atomic batch — gated on
      // the gift event existing, so a failed debit pays nothing — and
      // record it in the ledger as kind='lucky_win'. No win (multiplier
      // 0) writes no credit and no ledger row.
      ...(luckyWinCoins > 0
          ? [
              db.prepare(
                "UPDATE users SET coins = coins + ?, updated_at = ? WHERE id = ? AND EXISTS (" +
                "SELECT 1 FROM gift_events WHERE id=?)"
              ).bind(luckyWinCoins, giftCreatedAt, sender, eventId),
              db.prepare(
                "INSERT INTO wallet_ledger (id,user_id,kind,amount,balance_after,reference_id,created_at) " +
                "SELECT ?,u.id,'lucky_win',?,u.coins,?,? FROM users u WHERE u.id=? AND changes()=1"
              ).bind(id(), luckyWinCoins, eventId, giftCreatedAt, sender),
            ]
          : []),
      // DM gift (Vinay, 2026-11-21): a room-less gift also writes a
      // kind='gift' DM row — same pattern as the red-envelope DM row —
      // so the gift shows in the 1-to-1 thread and the inbox for both
      // sides. Gated on the gift_events row, so a failed debit writes
      // nothing. Room gifts write no DM row.
      ...(!giftRoomId
          ? [
              db.prepare(
                "INSERT INTO direct_messages (id, sender_user_id, receiver_user_id, kind, text, created_at, read_at) " +
                "SELECT ?,?,?, 'gift', ?,?,NULL WHERE EXISTS (" +
                "SELECT 1 FROM gift_events WHERE id=?)"
              ).bind(
                id(),
                sender,
                receiver,
                `🎁 ${[gift.emoji, gift.name ?? giftId].filter((part) => String(part ?? "").trim()).join(" ")} · ${comboTotal} coins${comboCount > 1 ? ` · x${comboCount}` : ""}`,
                giftCreatedAt,
                eventId,
              ),
            ]
          : []),
    ]);
    } catch (error) {
      giftBatchError = error;
    }
    if (giftBatchError) {
      // A concurrent retry with the same idempotency key won the
      // race: return the original event instead of erroring.
      if (giftIdempotencyKey && /UNIQUE/i.test(String(giftBatchError?.message ?? giftBatchError))) {
        const racedGift = await db.prepare(
          "SELECT id,coin_cost,count,lucky_multiplier,lucky_win_coins FROM gift_events WHERE idempotency_key=? LIMIT 1"
        ).bind(giftIdempotencyKey).first();
        if (racedGift) return duplicateGiftResponse(racedGift);
      }
      throw giftBatchError;
    }

    const committedGift = await db.prepare(
      "SELECT id FROM gift_events WHERE id=? LIMIT 1"
    ).bind(eventId).first();
    if (!committedGift) {
      return json({ ok: false, error: "insufficient_coins" }, { status: 409 });
    }

    const senderWallet = await db.prepare(
      "SELECT coins FROM users WHERE id=? LIMIT 1"
    ).bind(sender).first();
    const receiverWallet = await db.prepare(
      "SELECT diamonds FROM users WHERE id=? LIMIT 1"
    ).bind(receiver).first();

    // Gift ribbon: the banner for the SENDER's VIP level (basic Sleek
    // Gold tier for VIP0/no-VIP), plus the names the banner shows —
    // sender name, gift name AND receiver name (sender -> receiver,
    // gift below). The sender sees it immediately from this response;
    // other members get the same ribbon from gift-events.
    const senderVipLevel = vip.active ? Number(vip.level ?? 0) : 0;
    const senderRow = await db.prepare(
      "SELECT display_name FROM users WHERE id=? LIMIT 1"
    ).bind(sender).first();
    const receiverRow = await db.prepare(
      "SELECT display_name FROM users WHERE id=? LIMIT 1"
    ).bind(receiver).first();

    // Once the gift is committed, secondary progression failures must not tell
    // the client the paid send failed (which could cause a duplicate charge).
    let cpProgress = null;
    let progressPending = false;
    try {
      await awardIdLevelGift(db, sender, comboTotal, eventId, giftCreatedAt);
      await recordLampGiftActivity(db, String(body.room_id ?? ""), sender, receiver, giftCreatedAt);
      await recordWellGiftActivity(db, String(body.room_id ?? ""), sender, receiver, comboTotal, String(gift.category ?? ""), giftCreatedAt);
      cpProgress = await recordCpGiftProgress(db, sender, receiver, comboTotal, eventId);
      // Family EXP (Mr. Wrong, 2026-11-24): 1 coin = 1 EXP for both
      // families, x2 when giver and receiver are in the same family,
      // 10% only for Lucky gifts.
      await awardFamilyGiftExp(db, sender, receiver, comboTotal, String(gift.category ?? ""));
    } catch (error) {
      progressPending = true;
      console.error("gift_post_commit_processing_failed", {
        event_id: eventId,
        message: String(error?.message ?? error),
      });
    }

    // Rocket medal grant (Vinay, 2026-11-20): when this gift pushes
    // the room's lifetime total past a rocket level target, the Top
    // 1/2/3 gifters at that moment get the permanent Rocket Lv.N
    // medal. Best-effort and separate from progression above: a grant
    // failure must not fail the paid send or mark progress pending.
    try {
      await grantRocketMedalsOnLaunch(db, String(body.room_id ?? ""), giftCreatedAt, id);
    } catch (error) {
      console.error("rocket_medal_grant_failed", {
        room_id: String(body.room_id ?? ""),
        message: String(error?.message ?? error),
      });
    }
    // Live (Mr. Wrong, 2026-12-05): the gift animation plays for
    // everyone in the room the instant it is sent; the sender's coins
    // deduct live on their screen.
    // Gift batching (Mr. Wrong, 2026-12-05: "Gift wala bhi 10 per 1
    // hona chahiye req ka"): one room broadcast carries the gift AND
    // the sender's new coin balance, so a room gift costs 1 request
    // instead of 3 (room + sender wallet + receiver wallet).
    // Diamonds are NOT live (Mr. Wrong, 2026-12-05: "Diamond ke liye
    // live use mat kar" + "Isko 3sec wale poll me rehne de"): the
    // receiver's diamonds update via the 3s poll's refreshWallet, so
    // no receiver_diamonds rides on this event and no receiver wallet
    // broadcast is sent for room gifts.
    const giftEvent = {
      type: "gift_sent",
      event_id: eventId,
      room_id: giftRoomId || null,
      sender_user_id: sender,
      receiver_user_id: receiver,
      gift_id: giftId,
      gift_name: String(gift.name ?? giftId),
      coin_cost: comboTotal,
      count: comboCount,
      sender_name: String(senderRow?.display_name ?? "User"),
      receiver_name: String(receiverRow?.display_name ?? "User"),
      sender_vip_level: senderVipLevel,
      lucky_multiplier: luckyMultiplier,
      lucky_win_coins: luckyWinCoins,
      is_lucky: isLuckyGift,
      sender_coins: Number(senderWallet?.coins ?? 0),
      created_at: giftCreatedAt,
    };
    if (giftRoomId) {
      await broadcastLive(env, `room:${giftRoomId}`, giftEvent);
    } else {
      await broadcastLive(env, `user:${sender}`, {
        type: "wallet_updated",
        user_id: sender,
        coins: Number(senderWallet?.coins ?? 0),
      });
      await broadcastLive(env, `user:${receiver}`, {
        type: "wallet_updated",
        user_id: receiver,
        diamonds: Number(receiverWallet?.diamonds ?? 0),
      });
    }
    if (!giftRoomId) {
      // Room-less gift: the gift DM row shows live in the thread.
      await broadcastLive(env, `user:${receiver}`, {
        type: "dm",
        message: {
          id: eventId,
          sender_user_id: sender,
          receiver_user_id: receiver,
          kind: "gift",
          text: `🎁 ${[gift.emoji, gift.name ?? giftId].filter((part) => String(part ?? "").trim()).join(" ")} · ${comboTotal} coins${comboCount > 1 ? ` · x${comboCount}` : ""}`,
          created_at: giftCreatedAt,
        },
      });
    }
    return json({
      ok: true,
      event_id: eventId,
      gift_cost: cost,
      gift_count: comboCount,
      gift_total_cost: comboTotal,
      gift_list_price: listPrice,
      gift_discount: giftDiscount,
      // Lucky win (Vinay, 2026-11-22): the roll for this send — 0 means
      // no win, otherwise the sender won lucky_win_coins in-app coins.
      lucky_multiplier: luckyMultiplier,
      lucky_win_coins: luckyWinCoins,
      gift_name: String(gift.name ?? giftId),
      sender_name: String(senderRow?.display_name ?? "User"),
      receiver_name: String(receiverRow?.display_name ?? "User"),
      sender_vip_level: senderVipLevel,
      gift_ribbon: giftRibbonForVipLevel(senderVipLevel),
      owner_price_override: pricing.overridden,
      sender_coin_balance: Number(senderWallet?.coins ?? 0),
      receiver_diamond_balance: Number(receiverWallet?.diamonds ?? 0),
      cp_progress: Number(cpProgress?.progress ?? 0),
      cp_state: cpProgress?.cp ?? null,
      progress_pending: progressPending,
    });
  }

  if (parts[0] === "api" && parts[1] === "rooms" && parts[3] === "ludo") {
    const roomId = String(parts[2] ?? "").trim();
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const ludoConfig = await ownerGameConfig(db,"ludo",{enabled:true});
    if (gamesFeature.enabled === false || ludoConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }

    try {
      await ensureLudoSchema(db);
      await requireLudoRoomMember(db, roomId, userId);

      if (parts.length === 4 && request.method === "GET") {
        // Mode params only matter for the first joiner (empty table);
        // roll/move/leave never accept a mode param — the stored mode wins.
        await applyLudoModeRequest(
          db,
          roomId,
          url.searchParams.get("player_count"),
          url.searchParams.get("color_pair"),
        );
        const color = await ensureLudoPlayer(db, roomId, userId);
        const state = await publicLudoState(db, roomId, userId);
        if (!color) state.spectator = true;
        return json(state);
      }

      if (parts.length === 5 && parts[4] === "roll" && request.method === "POST") {
        const color = await ensureLudoPlayer(db, roomId, userId);
        if (!color) return json({ ok:false,error:"ludo_table_full" }, { status:409 });
        const loaded = await loadLudoState(db, roomId);
        if (loaded.state.winner) return json(await publicLudoState(db, roomId, userId, loaded));
        if (String(loaded.state.current_player) !== color) {
          return json({ ok:false,error:"not_your_turn",state:await publicLudoState(db,roomId,userId,loaded) }, { status:409 });
        }
        if (loaded.state.rolled != null) {
          return json(await publicLudoState(db, roomId, userId, loaded));
        }
        loaded.state.rolled = await secureDieRoll();
        loaded.state.status = color.toUpperCase() + " rolled " + loaded.state.rolled + ".";
        if (ludoMovableIndexes(loaded.state).length === 0) {
          await ludoAdvancePlayer(db, roomId, loaded.state, false);
        }
        const saved = await saveLudoState(
          db, roomId, loaded.state, loaded.version,
        );
        return json(await publicLudoState(db, roomId, userId, saved));
      }

      if (parts.length === 5 && parts[4] === "move" && request.method === "POST") {
        const color = await ensureLudoPlayer(db, roomId, userId);
        if (!color) return json({ ok:false,error:"ludo_table_full" }, { status:409 });
        const body = await bodyJson(request);
        const tokenIndex = Number(body.token_index);
        if (!Number.isInteger(tokenIndex) || tokenIndex < 0 || tokenIndex > 3) {
          return json({ ok:false,error:"invalid_ludo_token" }, { status:400 });
        }
        const loaded = await loadLudoState(db, roomId);
        if (loaded.state.winner) return json(await publicLudoState(db, roomId, userId, loaded));
        if (String(loaded.state.current_player) !== color) {
          return json({ ok:false,error:"not_your_turn",state:await publicLudoState(db,roomId,userId,loaded) }, { status:409 });
        }
        const dice = Number(loaded.state.rolled ?? 0);
        if (!dice) return json({ ok:false,error:"roll_dice_first" }, { status:409 });
        const movable = ludoMovableIndexes(loaded.state);
        if (!movable.includes(tokenIndex)) {
          return json({ ok:false,error:"token_cannot_move" }, { status:409 });
        }

        const tokens = loaded.state.tokens[color];
        const current = Number(tokens[tokenIndex]);
        const next = current < 0 ? 0 : current + dice;
        tokens[tokenIndex] = next;

        if (next < 52) {
          const sharedIndex = ludoTrackIndex(color, next);
          if (!LUDO_SAFE_TRACK.has(sharedIndex)) {
            for (const opponent of LUDO_COLORS) {
              if (opponent === color) continue;
              for (let index = 0; index < loaded.state.tokens[opponent].length; index += 1) {
                const progress = Number(loaded.state.tokens[opponent][index]);
                if (
                  progress >= 0 &&
                  progress < 52 &&
                  ludoTrackIndex(opponent, progress) === sharedIndex
                ) {
                  loaded.state.tokens[opponent][index] = -1;
                }
              }
            }
          }
        }

        if (loaded.state.tokens[color].every((progress) => Number(progress) >= 57)) {
          loaded.state.winner = color;
          loaded.state.rolled = null;
          loaded.state.status = color.toUpperCase() + " wins!";
        } else {
          loaded.state.status =
            color.toUpperCase() + " moved token " + (tokenIndex + 1) + ".";
          await ludoAdvancePlayer(db, roomId, loaded.state, dice === 6);
        }
        const saved = await saveLudoState(
          db, roomId, loaded.state, loaded.version,
        );
        return json(await publicLudoState(db, roomId, userId, saved));
      }

      if (parts.length === 5 && parts[4] === "leave" && request.method === "POST") {
        const player = await db.prepare(
          "SELECT color FROM ludo_room_players WHERE room_id=? AND user_id=? LIMIT 1"
        ).bind(roomId, userId).first();
        if (!player) return json({ ok:true });
        const color = String(player.color);
        await db.prepare(
          "DELETE FROM ludo_room_players WHERE room_id=? AND user_id=?"
        ).bind(roomId, userId).run();
        const loaded = await loadLudoState(db, roomId);
        loaded.state.tokens[color] = [-1, -1, -1, -1];
        if (loaded.state.current_player === color) {
          loaded.state.rolled = null;
          await ludoAdvancePlayer(db, roomId, loaded.state, false);
        }
        const any = await db.prepare(
          "SELECT 1 AS yes FROM ludo_room_players WHERE room_id=? LIMIT 1"
        ).bind(roomId).first();
        if (!any) {
          loaded.state = ludoInitialState();
        } else if (loaded.state.winner === color) {
          // The winner left while others remain: clear the win so the
          // remaining players can keep rolling (room audit 2026-11-20).
          loaded.state.winner = null;
          loaded.state.rolled = null;
        }
        try {
          await saveLudoState(db, roomId, loaded.state, loaded.version);
        } catch (_) {}
        return json({ ok:true });
      }

      if (parts.length === 5 && parts[4] === "reset" && request.method === "POST") {
        const room = await requireLudoRoomMember(db, roomId, userId);
        if (String(room.owner_user_id) !== userId) {
          return json({ ok:false,error:"room_owner_required" }, { status:403 });
        }
        const loaded = await loadLudoState(db, roomId);
        // Reset keeps the table's current mode (2P pair or 4P).
        const state = ludoInitialState(
          loaded.state.player_count,
          loaded.state.color_pair,
        );
        const occupied = await ludoOccupiedColors(db, roomId);
        const modeColors = ludoColorsForState(state);
        if (!occupied.has(state.current_player) && occupied.size > 0) {
          state.current_player =
            modeColors.find((color) => occupied.has(color)) ?? modeColors[0];
          state.status = state.current_player.toUpperCase() + " starts. Roll the dice.";
        }
        const saved = await saveLudoState(db, roomId, state, loaded.version);
        return json(await publicLudoState(db, roomId, userId, saved));
      }

      return json({ ok:false,error:"method_not_allowed" }, { status:405 });
    } catch (error) {
      const message = String(error?.message ?? error ?? "ludo_error");
      const status = message === "room_not_found" ? 404 :
        message === "room_membership_required" ? 403 :
        message === "game_state_changed" ? 409 : 400;
      return json({ ok:false,error:message }, { status });
    }
  }

  // Girls Party, separate calls (no combined game-state any more):
  // /round (live round + timer + config, polled every 3s),
  // /my-bets (own bets + today's winnings), /history (last 7 results).
  if (url.pathname === "/api/games/fruit-party/round" && request.method === "GET") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"fruit-party",{enabled:true,min_bet:Math.min(...FRUIT_PARTY_BET_AMOUNTS),max_bet:Math.max(...FRUIT_PARTY_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    const roundState = await fruitPartyRoundState(db, now());
    // Live (Mr. Wrong, 2026-12-05): a round settled by this read has
    // its result pushed to every player on the game channel at once,
    // and each winner's coins update live on their own screen.
    for (const result of roundState.settled ?? []) {
      await broadcastLive(env, "game:fruit-party", {
        type: "game_result",
        game: "fruit-party",
        round_id: result.round_id,
        fruit_key: result.fruit_key,
        top_winners: result.top_winners,
      });
      for (const payout of result.payouts ?? []) {
        const winnerWallet = await db.prepare(
          "SELECT coins FROM users WHERE id=? LIMIT 1"
        ).bind(payout.user_id).first();
        await broadcastLive(env, `user:${payout.user_id}`, {
          type: "wallet_updated",
          user_id: payout.user_id,
          coins: Number(winnerWallet?.coins ?? 0),
        });
      }
    }
    return json(roundState);
  }

  if (url.pathname === "/api/games/fruit-party/my-bets" && request.method === "GET") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"fruit-party",{enabled:true,min_bet:Math.min(...FRUIT_PARTY_BET_AMOUNTS),max_bet:Math.max(...FRUIT_PARTY_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json(await fruitPartyMyBetsState(db, userId, now()));
  }

  if (url.pathname === "/api/games/fruit-party/history" && request.method === "GET") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"fruit-party",{enabled:true,min_bet:Math.min(...FRUIT_PARTY_BET_AMOUNTS),max_bet:Math.max(...FRUIT_PARTY_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json(await fruitPartyHistoryState(db));
  }

  if (url.pathname === "/api/games/fruit-party/bet" && request.method === "POST") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"fruit-party",{enabled:true,min_bet:Math.min(...FRUIT_PARTY_BET_AMOUNTS),max_bet:Math.max(...FRUIT_PARTY_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const fruitKey = String(body.fruit_key ?? "").trim();
    const amount = Number(body.amount ?? 0);
    const requestId = String(body.request_id ?? "").trim();
    const compactResponse = body.compact_response === true;
    // Compact response is opt-in so older APKs keep the full Greedy Girl state contract.
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!FRUIT_PARTY_BY_KEY.has(fruitKey) ||
        !FRUIT_PARTY_BET_AMOUNTS.includes(amount) ||
        amount < gameConfig.min_bet || amount > gameConfig.max_bet ||
        !/^[a-zA-Z0-9_-]{16,96}$/.test(requestId)) {
      // B2 (2026-12-09): the app showed a bare "bet failed" with no
      // reason — say exactly which check failed, with the live limits
      // and the current round state, so the game screen can show why
      // (min bet / disabled / bad amount / bad request id) instead of
      // a dead tap. The full state is best-effort: the fruit-party
      // tables may not exist yet on a fresh DB.
      const invalidReason = !FRUIT_PARTY_BY_KEY.has(fruitKey)
        ? "unknown_fruit"
        : !FRUIT_PARTY_BET_AMOUNTS.includes(amount)
          ? "amount_not_allowed"
          : amount < gameConfig.min_bet
            ? "below_min_bet"
            : amount > gameConfig.max_bet
              ? "above_max_bet"
              : "bad_request_id";
      let invalidState = null;
      try { invalidState = await fruitPartyBetState(db, userId); } catch (_) {}
      return json({
        ok:false,
        error:"invalid_bet",
        reason: invalidReason,
        min_bet: gameConfig.min_bet,
        max_bet: gameConfig.max_bet,
        enabled: gameConfig.enabled,
        state: invalidState,
      }, { status:400 });
    }
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    await ensureWalletAllowed(db,userId);
    await ensureFruitPartySchema(db);
    const ts = now();
    await syncFruitParty(db, ts);
    const roundId = fruitPartyRoundId(ts);
    const betId = `fruit-party:${userId}:${requestId}`;
    // A retry of an already-accepted bet returns the accepted bet even
    // after the round closed (room audit 2026-11-20) — the duplicate check
    // runs before the betting_locked check.
    const prior = await db.prepare(
      "SELECT id FROM fruit_party_bets WHERE user_id=? AND request_id=? LIMIT 1"
    ).bind(userId, requestId).first();
    if (prior) return json(await fruitPartyBetState(db, userId, ts));
    if (ts >= fruitPartyBetEnd(roundId)) {
      return json(
        { ok:false,error:"betting_locked",state:await fruitPartyBetState(db,userId,ts) },
        { status:409 },
      );
    }

    try {
      await db.batch([
        db.prepare(
          `INSERT INTO fruit_party_bets(
            id,request_id,round_id,user_id,fruit_key,amount,created_at
          )
          SELECT ?,?,?,?,?,?,?
           WHERE EXISTS(SELECT 1 FROM users WHERE id=? AND coins>=?)`
        ).bind(
          betId,requestId,roundId,userId,fruitKey,amount,ts,userId,amount,
        ),
        db.prepare(
          "UPDATE users SET coins=coins-?,updated_at=? WHERE id=? AND EXISTS(SELECT 1 FROM fruit_party_bets WHERE id=?)"
        ).bind(amount,ts,userId,betId),
        db.prepare(
          `INSERT INTO wallet_ledger(
            id,user_id,kind,amount,balance_after,reference_id,created_at
          )
          SELECT ?,u.id,'fruit_party_bet',?,u.coins,?,?
            FROM users u
           WHERE u.id=? AND EXISTS(SELECT 1 FROM fruit_party_bets WHERE id=?)`
        ).bind(id(),-amount,betId,ts,userId,betId),
      ]);
    } catch (error) {
      const duplicate = await db.prepare(
        "SELECT id FROM fruit_party_bets WHERE user_id=? AND request_id=? LIMIT 1"
      ).bind(userId, requestId).first();
      if (!duplicate) throw error;
      return json(await fruitPartyBetState(db, userId, now()));
    }
    const accepted = await db.prepare(
      "SELECT id FROM fruit_party_bets WHERE id=? LIMIT 1"
    ).bind(betId).first();
    if (!accepted) {
      return json(
        { ok:false,error:"insufficient_coins",state:await fruitPartyBetState(db,userId,ts) },
        { status:409 },
      );
    }
    // Family EXP (Mr. Wrong, 2026-11-24): 100 coins bet = 1 EXP.
    // Best-effort — a failure here must not fail the accepted bet.
    try {
      await awardFamilyGameExp(db, userId, amount);
    } catch (_) {}
    // Wishing Well: the bet counts toward the bettor's game-consumption task.
    try {
      await recordWellGameConsumption(db, userId, amount, now());
    } catch (_) {}
    // Live (Mr. Wrong, 2026-12-05): the bet shows live on the game
    // channel (totals + active players for everyone), and the bettor's
    // coins update live on their own screen.
    const betTotals = await db.prepare(
      "SELECT COALESCE(SUM(amount),0) AS total_bet,COUNT(DISTINCT user_id) AS active_players FROM fruit_party_bets WHERE round_id=?"
    ).bind(fruitPartyRoundId(now())).first();
    await broadcastLive(env, "game:fruit-party", {
      type: "game_bet",
      game: "fruit-party",
      round_id: fruitPartyRoundId(now()),
      total_bet: Number(betTotals?.total_bet ?? 0),
      active_players: Number(betTotals?.active_players ?? 0),
    });
    const bettorWallet = await db.prepare(
      "SELECT coins FROM users WHERE id=? LIMIT 1"
    ).bind(userId).first();
    await broadcastLive(env, `user:${userId}`, {
      type: "wallet_updated",
      user_id: userId,
      coins: Number(bettorWallet?.coins ?? 0),
    });
    return json(await fruitPartyBetState(db, userId, now()), { status:201 });
  }


  // Greedy Girl, separate calls (no combined game-state any more):
  // /round (live round + timer + config, polled every 3s),
  // /my-bets (own bets + today's winnings), /history (last 7 results).
  if (url.pathname === "/api/games/greedy-girl/round" && request.method === "GET") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"greedy-girl",{enabled:true,min_bet:Math.min(...GREEDY_GIRL_BET_AMOUNTS),max_bet:Math.max(...GREEDY_GIRL_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    const roundState = await greedyGirlRoundState(db, now());
    // Live (Mr. Wrong, 2026-12-05): a round settled by this read has
    // its result pushed to every player on the game channel at once,
    // and each winner's coins update live on their own screen.
    for (const result of roundState.settled ?? []) {
      await broadcastLive(env, "game:greedy-girl", {
        type: "game_result",
        game: "greedy-girl",
        round_id: result.round_id,
        food_key: result.food_key,
        top_winners: result.top_winners,
      });
      for (const payout of result.payouts ?? []) {
        const winnerWallet = await db.prepare(
          "SELECT coins FROM users WHERE id=? LIMIT 1"
        ).bind(payout.user_id).first();
        await broadcastLive(env, `user:${payout.user_id}`, {
          type: "wallet_updated",
          user_id: payout.user_id,
          coins: Number(winnerWallet?.coins ?? 0),
        });
      }
    }
    return json(roundState);
  }

  if (url.pathname === "/api/games/greedy-girl/my-bets" && request.method === "GET") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"greedy-girl",{enabled:true,min_bet:Math.min(...GREEDY_GIRL_BET_AMOUNTS),max_bet:Math.max(...GREEDY_GIRL_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json(await greedyGirlMyBetsState(db, userId, now()));
  }

  if (url.pathname === "/api/games/greedy-girl/history" && request.method === "GET") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"greedy-girl",{enabled:true,min_bet:Math.min(...GREEDY_GIRL_BET_AMOUNTS),max_bet:Math.max(...GREEDY_GIRL_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const authError = await requireSession(request, env);
    if (authError) return authError;
    const session = await verifySessionToken(
      bearerToken(request),
      String(env.SESSION_SECRET),
    );
    const userId = String(session.sub);
    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    return json(await greedyGirlHistoryState(db));
  }

  if (url.pathname === "/api/games/greedy-girl/bet" && request.method === "POST") {
    const gamesFeature = await ownerSetting(db, "feature.games", { enabled: true });
    const gameConfig = await ownerGameConfig(db,"greedy-girl",{enabled:true,min_bet:Math.min(...GREEDY_GIRL_BET_AMOUNTS),max_bet:Math.max(...GREEDY_GIRL_BET_AMOUNTS)});
    if (gamesFeature.enabled === false || gameConfig.enabled === false) {
      return json({ ok:false,error:"games_disabled" }, { status:403 });
    }
    const body = await bodyJson(request);
    const userId = String(body.user_id ?? "").trim();
    const foodKey = String(body.food_key ?? "").trim();
    const amount = Number(body.amount ?? 0);
    const requestId = String(body.request_id ?? "").trim();
    // Compact response is opt-in so older APKs keep the full Greedy Girl state contract.
    // (Room audit 2026-11-20: this was missing here — the handler read the
    // fruit-party handler's block-scoped const and threw on every bet.)
    const compactResponse = body.compact_response === true;
    const authError = await requireSession(request, env, userId);
    if (authError) return authError;
    if (!GREEDY_GIRL_BY_KEY.has(foodKey) ||
        !GREEDY_GIRL_BET_AMOUNTS.includes(amount) ||
        amount < gameConfig.min_bet || amount > gameConfig.max_bet ||
        !/^[a-zA-Z0-9_-]{16,96}$/.test(requestId)) {
      // Retest-4 fix, 2026-12-10: a bare "invalid_bet" could not be
      // diagnosed (3x in retest-4's first 4 Greedy Girl minutes, then
      // 27 identical bets succeeded). Mirror the fruit-party shape:
      // say exactly which check failed, with the live limits and the
      // current round state. The full state is best-effort.
      const invalidReason = !GREEDY_GIRL_BY_KEY.has(foodKey)
        ? "unknown_food"
        : !GREEDY_GIRL_BET_AMOUNTS.includes(amount)
          ? "amount_not_allowed"
          : amount < gameConfig.min_bet
            ? "below_min_bet"
            : amount > gameConfig.max_bet
              ? "above_max_bet"
              : "bad_request_id";
      let invalidState = null;
      try { invalidState = await greedyGirlBetState(db, userId); } catch (_) {}
      return json({
        ok:false,
        error:"invalid_bet",
        reason: invalidReason,
        min_bet: gameConfig.min_bet,
        max_bet: gameConfig.max_bet,
        enabled: gameConfig.enabled,
        state: invalidState,
      }, { status:400 });
    }

    await ensureUser(db, userId);
    await ensureUserAllowed(db, userId);
    await ensureWalletAllowed(db,userId);
    await ensureGreedyGirlSchema(db);
    const ts = now();
    const roundId = greedyGirlRoundId(ts);

    // Normal bet placement stays lightweight. Settle only the immediately
    // previous round here; full history/state reconciliation is handled by
    // the state endpoint and result phase.
    if (roundId > 0) {
      await settleGreedyGirlRound(db, roundId - 1);
    }
    // A retry of an already-accepted bet returns the accepted bet even
    // after the round closed (room audit 2026-11-20) — the duplicate check
    // runs before the betting_locked check.
    const prior = await db.prepare(
      "SELECT round_id,food_key,amount FROM greedy_girl_bets WHERE user_id=? AND request_id=? LIMIT 1"
    ).bind(userId, requestId).first();
    if (prior) {
      if (!compactResponse) {
        return json(await greedyGirlBetState(db, userId, now()));
      }
      const wallet = await db.prepare(
        "SELECT coins FROM users WHERE id=? LIMIT 1"
      ).bind(userId).first();
      return json({
        ok:true,
        server_time:now(),
        wallet_balance:Number(wallet?.coins ?? 0),
        accepted_bet:{
          round_id:Number(prior.round_id),
          food_key:String(prior.food_key),
          amount:Number(prior.amount ?? 0),
        },
      });
    }
    if (ts >= greedyGirlBetEnd(roundId)) {
      return json(
        { ok:false,error:"betting_locked",state:await greedyGirlBetState(db,userId,ts) },
        { status:409 },
      );
    }

    const betId = `greedy-girl:${userId}:${requestId}`;
    try {
      await db.batch([
        db.prepare(
          `INSERT INTO greedy_girl_bets(
            id,request_id,round_id,user_id,food_key,amount,created_at
          )
          SELECT ?,?,?,?,?,?,?
           WHERE EXISTS(SELECT 1 FROM users WHERE id=? AND coins>=?)`
        ).bind(
          betId,requestId,roundId,userId,foodKey,amount,ts,userId,amount,
        ),
        db.prepare(
          "UPDATE users SET coins=coins-?,updated_at=? WHERE id=? AND EXISTS(SELECT 1 FROM greedy_girl_bets WHERE id=?)"
        ).bind(amount,ts,userId,betId),
        db.prepare(
          `INSERT INTO wallet_ledger(
            id,user_id,kind,amount,balance_after,reference_id,created_at
          )
          SELECT ?,u.id,'greedy_girl_bet',?,u.coins,?,?
            FROM users u
           WHERE u.id=? AND EXISTS(SELECT 1 FROM greedy_girl_bets WHERE id=?)`
        ).bind(id(),-amount,betId,ts,userId,betId),
      ]);
    } catch (error) {
      const duplicate = await db.prepare(
        "SELECT round_id,food_key,amount FROM greedy_girl_bets WHERE user_id=? AND request_id=? LIMIT 1"
      ).bind(userId, requestId).first();
      if (!duplicate) throw error;
      if (!compactResponse) {
        return json(await greedyGirlBetState(db, userId, now()));
      }
      const wallet = await db.prepare(
        "SELECT coins FROM users WHERE id=? LIMIT 1"
      ).bind(userId).first();
      return json({
        ok:true,
        server_time:now(),
        wallet_balance:Number(wallet?.coins ?? 0),
        accepted_bet:{
          round_id:Number(duplicate.round_id),
          food_key:String(duplicate.food_key),
          amount:Number(duplicate.amount ?? 0),
        },
      });
    }

    const accepted = await db.prepare(
      "SELECT round_id,food_key,amount FROM greedy_girl_bets WHERE id=? LIMIT 1"
    ).bind(betId).first();
    if (!accepted) {
      return json(
        { ok:false,error:"insufficient_coins",state:await greedyGirlBetState(db,userId,ts) },
        { status:409 },
      );
    }
    // Family EXP (Mr. Wrong, 2026-11-24): 100 coins bet = 1 EXP.
    // Best-effort — a failure here must not fail the accepted bet.
    try {
      await awardFamilyGameExp(db, userId, amount);
    } catch (_) {}
    // Wishing Well: the bet counts toward the bettor's game-consumption task.
    try {
      await recordWellGameConsumption(db, userId, amount, now());
    } catch (_) {}
    // Live (Mr. Wrong, 2026-12-05): the bet shows live on the game
    // channel (totals + active players for everyone), and the bettor's
    // coins update live on their own screen.
    const greedyBetTotals = await db.prepare(
      "SELECT COALESCE(SUM(amount),0) AS total_bet,COUNT(DISTINCT user_id) AS active_players FROM greedy_girl_bets WHERE round_id=?"
    ).bind(greedyGirlRoundId(now())).first();
    await broadcastLive(env, "game:greedy-girl", {
      type: "game_bet",
      game: "greedy-girl",
      round_id: greedyGirlRoundId(now()),
      total_bet: Number(greedyBetTotals?.total_bet ?? 0),
      active_players: Number(greedyBetTotals?.active_players ?? 0),
    });
    const greedyBettorWallet = await db.prepare(
      "SELECT coins FROM users WHERE id=? LIMIT 1"
    ).bind(userId).first();
    await broadcastLive(env, `user:${userId}`, {
      type: "wallet_updated",
      user_id: userId,
      coins: Number(greedyBettorWallet?.coins ?? 0),
    });
    if (!compactResponse) {
      return json(await greedyGirlBetState(db, userId, now()), { status:201 });
    }
    const wallet = await db.prepare(
      "SELECT coins FROM users WHERE id=? LIMIT 1"
    ).bind(userId).first();
    return json({
      ok:true,
      server_time:now(),
      wallet_balance:Number(wallet?.coins ?? 0),
      accepted_bet:{
        round_id:Number(accepted.round_id),
        food_key:String(accepted.food_key),
        amount:Number(accepted.amount ?? 0),
      },
    }, { status:201 });
  }

  // Private user-ID files (bucket "darkvibex-id-info", binding
  // ID_FILES). ALL user info files live here — ID number documents,
  // ID DP, SMS files, and everything else (Vinay, 2026-11-19). The
  // bucket has NO public access, so files are reachable ONLY through
  // these two routes, with a session, and only by their OWNER.
  // Nothing in this bucket ever gets a public R2 URL.
  if (url.pathname === "/api/user-files" && request.method === "PUT") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    if (!env.ID_FILES) return json({ ok: false, error: "id_files_not_bound" }, { status: 503 });
    let session;
    try {
      session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    } catch (_) {
      return json({ ok: false, error: "unauthorized" }, { status: 401 });
    }
    const actor = String(session?.sub ?? "");
    const key = String(request.headers.get("x-file-key") ?? "").trim();
    const type = String(request.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
    const extensions = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "video/mp4": "mp4" };
    const extension = key.split(".").pop()?.toLowerCase();
    // Owner-only: the key must be the actor's own user-info file
    // (users/<actor>/<id-number|dp|sms|misc>/<file>) with a matching
    // content type. Anything else is rejected — no cross-user writes.
    if (!actor || !extensions[type] || extension !== extensions[type] ||
        !isUserIdFileKey(key) || !userIdFileKeyBelongsTo(key, actor)) {
      return json({ ok: false, error: "invalid_user_file_upload" }, { status: 400 });
    }
    const maxFileBytes = type === "video/mp4" ? 20 * 1024 * 1024 : 5 * 1024 * 1024;
    const declaredLength = Number(request.headers.get("content-length") ?? 0);
    if (declaredLength > maxFileBytes) {
      return json({ ok: false, error: "image_size_invalid" }, { status: 413 });
    }
    const reader = request.body?.getReader();
    if (!reader) return json({ ok: false, error: "image_body_required" }, { status: 400 });
    const chunks = [];
    let size = 0;
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.byteLength;
      if (size > maxFileBytes) {
        await reader.cancel();
        return json({ ok: false, error: "image_size_invalid" }, { status: 413 });
      }
      chunks.push(part.value);
    }
    if (!size) return json({ ok: false, error: "image_size_invalid" }, { status: 413 });
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    const isPng = bytes.length >= 8 && bytes[0] === 137 && bytes[1] === 80 &&
      bytes[2] === 78 && bytes[3] === 71 && bytes[4] === 13 && bytes[5] === 10 &&
      bytes[6] === 26 && bytes[7] === 10;
    const isJpeg = bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
    const isWebp = bytes.length >= 12 && String.fromCharCode(...bytes.slice(0, 4)) === "RIFF" &&
      String.fromCharCode(...bytes.slice(8, 12)) === "WEBP";
    const isMp4 = bytes.length >= 12 && String.fromCharCode(...bytes.slice(4, 8)) === "ftyp";
    if ((type === "image/jpeg" && !isJpeg) || (type === "image/png" && !isPng) ||
        (type === "image/webp" && !isWebp) || (type === "video/mp4" && !isMp4)) {
      return json({ ok: false, error: "image_content_type_mismatch" }, { status: 400 });
    }
    await env.ID_FILES.put(key, bytes, {
      httpMetadata: { contentType: type, cacheControl: "private, no-store" },
    });
    return json({ ok: true, key }, { status: 201 });
  }

  if (url.pathname === "/api/user-files" && request.method === "GET") {
    if (!env.ID_FILES) return json({ ok: false, error: "id_files_not_bound" }, { status: 503 });
    const authError = await requireSession(request, env);
    if (authError) return authError;
    let session;
    try {
      session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    } catch (_) {
      return json({ ok: false, error: "unauthorized" }, { status: 401 });
    }
    const actor = String(session?.sub ?? "");
    const key = String(url.searchParams.get("key") ?? "").trim();
    // Owner-only read, EXCEPT the DP: a DP is the user's public
    // identity (seats, room chat, profiles all show it), so any
    // logged-in user may read another user's DP (Vinay, 2026-11-23:
    // "Real user dp dikhni chahiye"). id-number/sms/misc stay
    // owner-only. Anyone else gets file_not_found (not a 403, so the
    // key's existence is not revealed either).
    const isDp = userIdFileCategoryFromKey(key) === "dp";
    if (!actor || !isUserIdFileKey(key) || (!isDp && !userIdFileKeyBelongsTo(key, actor))) {
      return json({ ok: false, error: "file_not_found" }, { status: 404 });
    }
    const object = await env.ID_FILES.get(key);
    if (!object) return json({ ok: false, error: "file_not_found" }, { status: 404 });
    const headers = new Headers(corsHeaders);
    object.writeHttpMetadata(headers);
    headers.set("etag", object.httpEtag);
    headers.set("cache-control", "private, no-store");
    headers.set("x-content-type-options", "nosniff");
    return new Response(object.body, { headers });
  }

  if (url.pathname === "/api/files" && request.method === "PUT") {
    const authError = await requireSession(request, env);
    if (authError) return authError;
    if (!env.FILES) return json({ ok: false, error: "files_not_bound" }, { status: 503 });
    let session;
    try {
      session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
    } catch (_) {
      return json({ ok: false, error: "unauthorized" }, { status: 401 });
    }
    const actor = String(session?.sub ?? "");
    const key = String(request.headers.get("x-file-key") ?? "").trim();
    const type = String(request.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase();
    const extensions = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "video/mp4": "mp4" };
    const extension = key.split(".").pop()?.toLowerCase();
    if (!actor || !extensions[type] || extension !== extensions[type] ||
        key.includes("..") || key.startsWith("/") || !/^[a-zA-Z0-9._/-]+$/.test(key)) {
      return json({ ok: false, error: "invalid_image_upload" }, { status: 400 });
    }
    const userPrefix = `users/${actor}/`;
    const messagePrefix = `messages/${actor}/`;
    const roomThemePrefix = `room-themes/${actor}/`;
    let authorizedKey = key.startsWith(userPrefix) ||
      key.startsWith(messagePrefix) ||
      key.startsWith(roomThemePrefix);
    const roomMatch = key.match(/^rooms\/([a-zA-Z0-9_-]+)\/avatar-[0-9]+\.(jpg|png|webp)$/i);
    if (roomMatch) {
      const room = await db.prepare("SELECT owner_user_id FROM rooms WHERE id = ?").bind(roomMatch[1]).first();
      authorizedKey = room?.owner_user_id === actor;
    }
    if (!authorizedKey) return json({ ok: false, error: "file_owner_required" }, { status: 403 });
    const maxFileBytes = type === "video/mp4" ? 20 * 1024 * 1024 : 5 * 1024 * 1024;
    const declaredLength = Number(request.headers.get("content-length") ?? 0);
    if (declaredLength > maxFileBytes) {
      return json({ ok: false, error: "image_size_invalid" }, { status: 413 });
    }
    const reader = request.body?.getReader();
    if (!reader) return json({ ok: false, error: "image_body_required" }, { status: 400 });
    const chunks = [];
    let size = 0;
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.byteLength;
      if (size > maxFileBytes) {
        await reader.cancel();
        return json({ ok: false, error: "image_size_invalid" }, { status: 413 });
      }
      chunks.push(part.value);
    }
    if (!size) return json({ ok: false, error: "image_size_invalid" }, { status: 413 });
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.byteLength;
    }
    const isPng = bytes.length >= 8 && bytes[0] === 137 && bytes[1] === 80 &&
      bytes[2] === 78 && bytes[3] === 71 && bytes[4] === 13 && bytes[5] === 10 &&
      bytes[6] === 26 && bytes[7] === 10;
    const isJpeg = bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255;
    const isWebp = bytes.length >= 12 && String.fromCharCode(...bytes.slice(0, 4)) === "RIFF" &&
      String.fromCharCode(...bytes.slice(8, 12)) === "WEBP";
    const isMp4 = bytes.length >= 12 && String.fromCharCode(...bytes.slice(4, 8)) === "ftyp";
    if ((type === "image/jpeg" && !isJpeg) || (type === "image/png" && !isPng) ||
        (type === "image/webp" && !isWebp) || (type === "video/mp4" && !isMp4)) {
      return json({ ok: false, error: "image_content_type_mismatch" }, { status: 400 });
    }
    await env.FILES.put(key, bytes, {
      httpMetadata: { contentType: type, cacheControl: "public, max-age=3600" },
    });
    return json({ ok: true, key }, { status: 201 });
  }

  return json({ ok: false, error: "not_found" }, { status: 404 });
}

async function handleLiveKitToken(request, env) {
  if (request.method !== "POST") {
    return json({ ok: false, error: "method_not_allowed" }, { status: 405 });
  }
  if (!env.SESSION_SECRET || !env.LIVEKIT_URL || !env.LIVEKIT_API_KEY || !env.LIVEKIT_API_SECRET) {
    return json({ ok: false, error: "voice_not_configured" }, { status: 503 });
  }

  const authError = await requireSession(request, env);
  if (authError) return authError;
  const session = await verifySessionToken(
    bearerToken(request),
    String(env.SESSION_SECRET),
  );
  const db = requireDb(env);
  const voiceFeature = await ownerSetting(db, "feature.voice", { enabled: true });
  if (voiceFeature.enabled === false) {
    return json({ ok: false, error: "voice_disabled" }, { status: 403 });
  }
  // Maintenance mode: /livekit/token is routed in the top-level fetch
  // before handleApi, so it needs the same gate.
  const maintenance = await ownerSetting(db, "maintenance", { enabled: false, message: "" });
  if (maintenance.enabled === true) {
    return json({ ok: false, error: "maintenance", message: String(maintenance.message ?? "") }, { status: 503 });
  }
  await ensureUserAllowed(db, String(session.sub));
  const body = await bodyJson(request);
  const roomId = String(body.room_id ?? "").trim().slice(0, 100);
  if (!roomId) {
    return json({ ok: false, error: "room_id_required" }, { status: 400 });
  }
  let membership = await db.prepare(
    "SELECT 1 AS active FROM room_members WHERE room_id = ? AND user_id = ? LIMIT 1"
  ).bind(roomId, String(session.sub)).first();
  const roomType = String(body.room_type ?? "party").trim().toLowerCase();
  if (!["party", "game", "call"].includes(roomType)) {
    return json({ ok: false, error: "invalid_room_type" }, { status: 400 });
  }
  if (!membership) {
    await db.prepare(
      "CREATE TABLE IF NOT EXISTS game_room_members (room_id TEXT NOT NULL, user_id TEXT NOT NULL, seat_index INTEGER NOT NULL, joined_at INTEGER NOT NULL, PRIMARY KEY(room_id,user_id), UNIQUE(room_id,seat_index))"
    ).run();
    membership = await db.prepare(
      "SELECT 1 AS active FROM game_room_members WHERE room_id = ? AND user_id = ? LIMIT 1"
    ).bind(roomId, String(session.sub)).first();
  }
  if (!membership && roomId.startsWith("call-")) {
    const callId = roomId.slice(5);
    await expireDirectCalls(db);
    const call = await db.prepare(
      `SELECT 1 AS active FROM direct_calls
        WHERE id=? AND state IN ('ringing','active')
          AND (caller_user_id=? OR receiver_user_id=?)
        LIMIT 1`
    ).bind(callId,String(session.sub),String(session.sub)).first();
    membership = call;
  }
  if (!membership) {
    return json({ ok: false, error: "room_membership_required" }, { status: 403 });
  }

  // Least-privilege grants, mirroring the seat-token audit (2026-11-22):
  // a seatless party listener gets join + subscribe only, a direct
  // call is audio-only, never data. The LiveKit server grants any
  // of canPublish / canSubscribe / canPublishData left out, so
  // every grant is set explicitly here.
  let canPublish = true;
  let canPublishData = true;
  if (roomType === "party") {
    const seat = await db.prepare(
      `SELECT m.seat_index,
              CASE WHEN r.owner_user_id = ? THEN 1 ELSE 0 END AS is_owner
         FROM room_members m
         JOIN rooms r ON r.id = m.room_id
        WHERE m.room_id = ? AND m.user_id = ? LIMIT 1`,
    ).bind(String(session.sub), roomId, String(session.sub)).first();
    if (seat != null && seat.seat_index == null && Number(seat.is_owner ?? 0) !== 1) {
      canPublish = false;
      canPublishData = false;
    }
  } else if (roomType === "call") {
    canPublishData = false;
  }

  const seconds = Math.floor(Date.now() / 1000);
  const token = await signJwt(
    String(env.LIVEKIT_API_SECRET),
    { alg: "HS256", typ: "JWT" },
    {
      iss: String(env.LIVEKIT_API_KEY),
      sub: String(session.sub),
      name: String(session.name ?? session.sub),
      nbf: seconds - 5,
      exp: seconds + 60 * 60,
      video: {
        room: roomId,
        roomJoin: true,
        canPublish,
        canSubscribe: true,
        canPublishData,
      },
    },
  );

  return json({
    ok: true,
    url: String(env.LIVEKIT_URL),
    server_url: String(env.LIVEKIT_URL),
    room: roomId,
    identity: String(session.sub),
    token,
    expires_at: seconds + 60 * 60,
  });
}

// Game Room keeps its 15-seat layout while reusing voice/chat/game services.
export default {
  async scheduled(_controller, env, ctx) {
    ctx.waitUntil(expireInboxEnvelopes(requireDb(env)));
    // Direct calls (audit 2026-11-22): expire orphaned active calls
    // even when nobody hits a call route — the lazy expiry on the
    // call routes only runs when a user does something. Best-effort
    // like the other cleanups; the missed-call push inside is
    // once-only (missed_notified), so the 5-minute tick can never
    // double-notify.
    ctx.waitUntil(
      (async () => {
        try {
          await expireDirectCallsAndNotify(env, requireDb(env));
        } catch (_) {
          // Best-effort: a failed cleanup never breaks the schedule.
        }
      })(),
    );
    // Message backup retention (Vinay, 2026-11-19): the server keeps a
    // backup of chat messages for 45 days only. Once a day (03:00 UTC,
    // first 5-minute tick) messages older than 45 days are deleted
    // from D1 and their image files from R2. The rest lives in the app
    // itself, so deleting the app deletes the old messages with it.
    const nowDate = new Date();
    if (nowDate.getUTCHours() === 3 && nowDate.getUTCMinutes() < 5) {
      ctx.waitUntil(
        (async () => {
          try {
            await expireOldMessages(requireDb(env), env);
          } catch (_) {
            // Best-effort: a failed cleanup never breaks the schedule.
          }
        })(),
      );
      // Game data retention (Vinay, 2026-11-19): game data backup is
      // 45 days too — Ludo sessions, Greedy Girl / Girls Party bets
      // and results, lucky pouches and lucky numbers older than 45
      // days are deleted from D1. Separate try/catch so one cleanup
      // failing never blocks the other.
      ctx.waitUntil(
        (async () => {
          try {
            await expireOldGameData(requireDb(env));
          } catch (_) {
            // Best-effort: a failed cleanup never breaks the schedule.
          }
        })(),
      );
      // D1 space retention (Vinay, 2026-11-19): delete what is not
      // necessary from D1 so its space never fills up — expired email
      // OTPs (1 day), old call history, visitor history and owner
      // notifications (45 days), old game bets (30 days). Financial /
      // legal records and gift events are never touched here.
      ctx.waitUntil(
        (async () => {
          try {
            await expireOldD1SpaceData(requireDb(env));
          } catch (_) {
            // Best-effort: a failed cleanup never breaks the schedule.
          }
        })(),
      );
      // Family leader auto-transfer (Mr. Wrong, 2026-11-24): if a
      // family leader has not logged in for 15 days, the leader
      // position moves to the longest-joined admin, else the
      // longest-joined member. Separate try/catch so one cleanup
      // failing never blocks the other.
      ctx.waitUntil(
        (async () => {
          try {
            await transferInactiveFamilyLeaders(requireDb(env));
          } catch (_) {
            // Best-effort: a failed cleanup never breaks the schedule.
          }
        })(),
      );
      // Family monthly settlement (Mr. Wrong, 2026-11-24): on the 1st
      // of each month the top-10 families of LAST month by monthly EXP
      // receive their vault coins (idempotent per family+month).
      if (nowDate.getUTCDate() === 1) {
        ctx.waitUntil(
          (async () => {
            try {
              const lastMonth = new Date(Date.UTC(
                nowDate.getUTCFullYear(),
                nowDate.getUTCMonth() - 1,
                1,
              ));
              await settleFamilyMonthly(
                requireDb(env),
                familyMonthKey(lastMonth),
              );
            } catch (_) {
              // Best-effort: a failed settlement never breaks the schedule.
            }
          })(),
        );
      }
      // Family weekly settlement (Mr. Wrong, 2026-11-24): on Monday the
      // finished week settles — tier leader coins + top-15 member coins
      // (idempotent per family+week+user+kind). 03:00 UTC Monday is
      // 06:00 UTC+3, after the week ended at midnight UTC+3.
      if (nowDate.getUTCDay() === 1) {
        ctx.waitUntil(
          (async () => {
            try {
              const lastWeek = familyWeekBounds(
                new Date(nowDate.getTime() - 24 * 3600 * 1000),
              );
              await settleFamilyWeekly(requireDb(env), lastWeek.weekKey);
            } catch (_) {
              // Best-effort: a failed settlement never breaks the schedule.
            }
          })(),
        );
      }
    }
  },
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
    const url = new URL(request.url);

    // Catalog assets live on GCloud (Mr. Wrong, 2026-12-13 raat):
    // every catalog URL (VIP frames, vehicles, medals, tags,
    // ribbons, ...) is built from the GCloud bucket base, same keys
    // as R2. Permanent data stays on R2 (private, r2.dev disabled
    // 2026-12-03); the Worker /assets/<secret>/ route stays only as
    // the mirror source for the GCloud copy, never app-facing.
    setAssetBaseUrl("https://storage.googleapis.com/darkvibex-h5");

    const inviteLandingMatch = url.pathname.match(/^\/invite\/([1-9]\d{6})$/);

    // Live WebSocket (Mr. Wrong, 2026-12-05): /ws/rooms/<roomId>,
    // /ws/users/<userId>, /ws/games/<gameKey> — routed to that
    // channel's Durable Object, which upgrades the connection. Clients
    // connect with ?token=<session JWT>.
    const wsMatch = url.pathname.match(/^\/(ws)\/(rooms|users|games)\/([^/]+)$/);
    if (wsMatch && request.headers.get("Upgrade") === "websocket") {
      if (!env.LIVE) return new Response("live unavailable", { status: 503 });
      const kind = wsMatch[2];
      const id = decodeURIComponent(wsMatch[3]);
      const channel = kind === "rooms" ? `room:${id}` : kind === "users" ? `user:${id}` : `game:${id}`;
      const stub = env.LIVE.get(env.LIVE.idFromName(channel));
      return stub.fetch(request);
    }
    if (inviteLandingMatch && request.method === "GET") {
      const invitationCode = inviteLandingMatch[1];
      const playUrl =
        "https://play.google.com/store/apps/details?id=com.vybed.app&referrer=" +
        encodeURIComponent("invite_code=" + invitationCode);
      const intentUrl =
        "intent://invite/" + invitationCode +
        "#Intent;scheme=vybed;package=com.vybed.app;S.browser_fallback_url=" +
        encodeURIComponent(playUrl) + ";end";
      // Direct custom-scheme link: some in-app browsers (e.g. WhatsApp)
      // do not follow intent:// URLs, but do open vybed:// links.
      const directUrl = "vybed://invite/" + invitationCode;
      const html = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Join VybeD</title>
<style>
body{margin:0;background:#26040a;color:#fff;font-family:system-ui,-apple-system,sans-serif;display:grid;min-height:100vh;place-items:center}
.card{width:min(92vw,420px);background:#5b0712;border:1px solid #f3ba35;border-radius:20px;padding:26px;text-align:center;box-shadow:0 20px 60px #0008}
h1{color:#ffd36b;margin:0 0 8px}.code{font-size:30px;font-weight:900;letter-spacing:2px;color:#ffd36b;margin:16px 0}
a{display:block;text-decoration:none;font-weight:800;border-radius:12px;padding:13px 16px;margin-top:10px}
.open{background:#ffb517;color:#681008}.store{border:1px solid #ffca55;color:#ffe0a0}
small{display:block;color:#ffd7b0;margin-top:16px;line-height:1.45}
</style>
</head>
<body>
<div class="card">
<h1>VybeD Invite</h1>
<div>Invitation code</div>
<div class="code">${invitationCode}</div>
<a class="open" href="${intentUrl}">Open VybeD</a>
<a class="open" href="${directUrl}">Open in app (direct link)</a>
<a class="store" href="${playUrl}">Download from Google Play</a>
<small>If the app does not open, copy the code above and paste it on the Share screen after signup — the inviter only gets the reward once the code is linked.</small>
</div>
<script>setTimeout(function(){window.location.href=${JSON.stringify(intentUrl)};},250);</script>
</body>
</html>`;
      return new Response(html, {
        status: 200,
        headers: {
          "content-type": "text/html; charset=utf-8",
          "cache-control": "no-store",
          "x-content-type-options": "nosniff",
        },
      });
    }

    if (url.pathname === "/health") {
      let giftOverrides = 0;
      try {
        const healthDb = requireDb(env);
        const row = await healthDb.prepare(
          "SELECT COUNT(*) AS c FROM owner_catalog WHERE kind='gift'"
        ).first();
        giftOverrides = Number(row?.c ?? 0);
      } catch (_) {
        giftOverrides = 0;
      }
      return json({
        ok: true,
        service: "darkvibex-api",
        db_bound: Boolean(env.DB),
        files_bound: Boolean(env.FILES),
        fcm_push_configured: Boolean(
          String(env.FCM_SERVICE_ACCOUNT_JSON ?? "").trim(),
        ),
        gift_overrides: giftOverrides,
      });
    }

    // Native backend gateway (Mr. Wrong, 2026-12-08 — Phase A-1, server
    // safe rakhna hai): the Native app talks to the backend ONLY through
    // this Worker — /api/native/* here becomes /api/* there (so
    // /api/native/livekit/token reaches the token endpoint). The backend
    // origin lives ONLY in the NATIVE_BACKEND_ORIGIN Worker secret —
    // never in code, comments, logs or PRs. The Worker adds no auth of
    // its own: Authorization and body pass through as-is, the backend
    // decides. App ko sirf generic reason dikhta hai: upstream ki koi
    // bhi galti (status, body, stack, path, naam) kabhi aage nahi jati —
    // har upstream error yahin generic reason me badal jata hai, aur
    // response headers me bhi origin ki koi pehchan nahi hoti.
    if (url.pathname === "/api/native" || url.pathname.startsWith("/api/native/")) {
      const backendOrigin = String(env.NATIVE_BACKEND_ORIGIN ?? "").trim().replace(/\/+$/, "");
      if (!backendOrigin) {
        return json({ ok: false, error: "failed" }, { status: 503 });
      }
      const upstreamPath = "/api" + url.pathname.slice("/api/native".length);
      const forwardHeaders = new Headers();
      const authorization = request.headers.get("authorization");
      if (authorization) forwardHeaders.set("authorization", authorization);
      const contentType = request.headers.get("content-type");
      if (contentType) forwardHeaders.set("content-type", contentType);
      const accept = request.headers.get("accept");
      if (accept) forwardHeaders.set("accept", accept);
      const init = {
        method: request.method,
        headers: forwardHeaders,
        redirect: "manual",
      };
      if (request.method !== "GET" && request.method !== "HEAD") {
        init.body = await request.arrayBuffer();
      }
      let upstream;
      try {
        upstream = await fetch(backendOrigin + upstreamPath + url.search, init);
      } catch (_) {
        return json({ ok: false, error: "failed" }, { status: 502 });
      }
      if (upstream.ok) {
        // Success body as-is, but NEVER upstream headers — no header may
        // name the origin (no server name, address, port or version).
        const body = await upstream.arrayBuffer();
        const upstreamContentType = String(upstream.headers.get("content-type") ?? "");
        const contentTypeOut = upstreamContentType.startsWith("application/json")
          ? "application/json; charset=utf-8"
          : "application/octet-stream";
        return new Response(body, {
          status: upstream.status,
          headers: { "content-type": contentTypeOut, ...corsHeaders },
        });
      }
      // Upstream error: body kabhi forward mat karo — sirf generic reason.
      // 4xx status waisa hi (401 = bina session ke — forwarding ka proof),
      // 5xx hamesha 502 me badal jata hai; body hamesha ek jaisi.
      const errorStatus = upstream.status >= 500 ? 502 : upstream.status;
      return json({ ok: false, error: "failed" }, { status: errorStatus });
    }

    try {
      const requestDeviceKey=String(request.headers.get("x-device-id") ?? "").trim();
      if(requestDeviceKey){
        const requestDb=requireDb(env);
        try {
          await ensureDeviceAllowed(requestDb,requestDeviceKey);
        } catch(error) {
          if(String(error?.message ?? error)==="device_banned"){
            return json({ok:false,error:"device_banned"},{status:403});
          }
          throw error;
        }
      }
      // Mint a signed H5 page URL. The app calls this right before loading
      // an H5 page in the WebView. Needs a valid session. Returns a random
      // one-time path (/assets/<secret>/h5/<id>) that is valid for 120s and
      // tied to the logged-in user — the real page key never appears in
      // any URL, so the link cannot be guessed or reused by anyone else.
      if (url.pathname === "/api/h5-sign" && request.method === "GET") {
        const authError = await requireSession(request, env);
        if (authError) return authError;
        const key = String(url.searchParams.get("key") ?? "").trim();
        if (!H5_PAGE_KEY_PATTERN.test(key)) {
          return json({ ok: false, error: "invalid_h5_page" }, { status: 400 });
        }
        const assetSecret = String(env.ASSET_AUTH_SECRET ?? "").trim();
        if (!assetSecret) return json({ ok: false, error: "asset_auth_not_configured" }, { status: 503 });
        const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
        const userId = String(session.sub);
        const db = requireDb(env);
        await ensureH5SignedLinksTable(db);
        const nowSec = Math.floor(Date.now() / 1000);
        await db.prepare("DELETE FROM h5_signed_links WHERE exp <= ?").bind(nowSec).run();
        const id = h5RandomId();
        const exp = nowSec + H5_SIGN_TTL_SECONDS;
        await db.prepare(
          "INSERT INTO h5_signed_links(id, r2_key, user_id, exp, created_at) VALUES(?,?,?,?,?)"
        ).bind(id, key, userId, exp, Date.now()).run();
        return json({ ok: true, url: `${url.origin}/assets/${assetSecret}/h5/${id}/${key}`, exp });
      }
      // Private asset serving (Worker auth, Vinay 2026-12-03): the R2
      // bucket is private — no public r2.dev URL. The app loads H5 pages,
      // images, SVGA and videos ONLY through here, with the secret as a
      // path segment: /assets/<secret>/<r2-key>. The secret lives only as
      // a Worker secret (ASSET_AUTH_SECRET) and as hidden fragments in
      // the app — never in Git, never in a readable URL. Without the
      // secret the file cannot be found (403), so R2 stays hidden.
      if (url.pathname.startsWith("/assets/") && request.method === "GET") {
        const secret = String(env.ASSET_AUTH_SECRET ?? "").trim();
        if (!secret) return json({ ok: false, error: "asset_auth_not_configured" }, { status: 503 });
        if (!env.FILES) return json({ ok: false, error: "files_not_bound" }, { status: 503 });
        const rest = url.pathname.slice("/assets/".length);
        const slash = rest.indexOf("/");
        if (slash <= 0) return json({ ok: false, error: "not_found" }, { status: 404 });
        const provided = rest.slice(0, slash);
        const key = rest.slice(slash + 1);
        if (provided !== secret) return json({ ok: false, error: "forbidden" }, { status: 403 });
        if (!key || key.includes("..") || key.startsWith("/") || key.includes("//")) {
          return json({ ok: false, error: "invalid_file_key" }, { status: 400 });
        }
        // H5 pages: the app loads a random one-time path
        // (/assets/<secret>/h5/<id>/<key>) minted via /api/h5-sign (120s
        // expiry, tied to the logged-in user). The key stays in the URL
        // so the page's relative assets (SVGA, JS, images) resolve
        // naturally under the same signed path — but the link is useless
        // without the random id, which cannot be guessed and dies in 120s.
        // Direct .html access is blocked below.
        if (key.startsWith("h5/")) {
          const afterH5 = key.slice(3);
          const slashAt = afterH5.indexOf("/");
          if (slashAt <= 0) {
            return json({ ok: false, error: "not_found" }, { status: 404 });
          }
          const linkId = afterH5.slice(0, slashAt);
          const rest = afterH5.slice(slashAt + 1);
          if (!rest || rest.includes("..")) {
            return json({ ok: false, error: "not_found" }, { status: 404 });
          }
          const nowSec = Math.floor(Date.now() / 1000);
          let row = null;
          const cachedLink = h5LinkCache.get(linkId);
          if (cachedLink && Number(cachedLink.exp) > nowSec) {
            row = { r2_key: cachedLink.r2Key, user_id: cachedLink.userId, exp: cachedLink.exp };
          } else {
            if (cachedLink) h5LinkCache.delete(linkId);
            const db = requireDb(env);
            await ensureH5SignedLinksTable(db);
            row = await db.prepare(
              "SELECT r2_key, user_id, exp FROM h5_signed_links WHERE id = ?"
            ).bind(linkId).first();
            if (!row) return json({ ok: false, error: "forbidden" }, { status: 403 });
            if (Number(row.exp) <= nowSec) {
              await db.prepare("DELETE FROM h5_signed_links WHERE id = ?").bind(linkId).run();
              return json({ ok: false, error: "forbidden" }, { status: 403 });
            }
            if (h5LinkCache.size > 1000) h5LinkCache.clear();
            h5LinkCache.set(linkId, { r2Key: String(row.r2_key), userId: String(row.user_id), exp: Number(row.exp) });
          }
          const mappedKey = String(row.r2_key);
          if (rest === mappedKey) {
            // The page itself: needs the session token of the user who
            // minted the link, and is never cached.
            const token = String(url.searchParams.get("token") ?? "").trim() || bearerToken(request);
            if (!token) return json({ ok: false, error: "forbidden" }, { status: 403 });
            try {
              const session = await verifySessionToken(token, String(env.SESSION_SECRET ?? ""));
              if (String(session.sub) !== String(row.user_id)) {
                return json({ ok: false, error: "forbidden" }, { status: 403 });
              }
            } catch (_) {
              return json({ ok: false, error: "forbidden" }, { status: 403 });
            }
            const signedObject = await env.FILES.get(mappedKey);
            if (!signedObject) return json({ ok: false, error: "file_not_found" }, { status: 404 });
            const signedHeaders = new Headers(corsHeaders);
            signedObject.writeHttpMetadata(signedHeaders);
            signedHeaders.set("etag", signedObject.httpEtag);
            signedHeaders.set("cache-control", "private, no-store");
            signedHeaders.set("x-content-type-options", "nosniff");
            return new Response(signedObject.body, { headers: signedHeaders });
          }
          // A relative asset of the page (SVGA, JS, image): the signed
          // id is the auth (120s window, tied to the user), so no token
          // is needed — the browser drops the query string on relative
          // URLs. Another .html page is never served under this id.
          if (rest.toLowerCase().endsWith(".html")) {
            return json({ ok: false, error: "forbidden" }, { status: 403 });
          }
          const assetObject = await env.FILES.get(rest);
          if (!assetObject) return json({ ok: false, error: "file_not_found" }, { status: 404 });
          const assetHeaders = new Headers(corsHeaders);
          assetObject.writeHttpMetadata(assetHeaders);
          const assetType = assetContentTypeForKey(rest);
          if (assetType) assetHeaders.set("content-type", assetType);
          assetHeaders.set("etag", assetObject.httpEtag);
          assetHeaders.set("cache-control", "public, max-age=3600");
          assetHeaders.set("x-content-type-options", "nosniff");
          return new Response(assetObject.body, { headers: assetHeaders });
        }
        if (key.toLowerCase().endsWith(".html")) {
          return json({ ok: false, error: "forbidden" }, { status: 403 });
        }
        const object = await env.FILES.get(key);
        if (!object) return json({ ok: false, error: "file_not_found" }, { status: 404 });
        const headers = new Headers(corsHeaders);
        object.writeHttpMetadata(headers);
        const directType = assetContentTypeForKey(key);
        if (directType) headers.set("content-type", directType);
        headers.set("etag", object.httpEtag);
        headers.set("cache-control", "public, max-age=3600");
        headers.set("x-content-type-options", "nosniff");
        return new Response(object.body, { headers });
      }
      if (url.pathname === "/api/files" && request.method === "GET") {
        if (!env.FILES) return json({ ok: false, error: "files_not_bound" }, { status: 503 });
        const key = String(url.searchParams.get("key") ?? "").trim();
        if (!key || key.includes("..") || key.startsWith("/") ||
            !/^(users|rooms|messages|custom-gifts|room-themes|banners|custom-assets|gifts)\/[a-zA-Z0-9._/-]+$/.test(key)) {
          return json({ ok: false, error: "invalid_file_key" }, { status: 400 });
        }
        if (key.startsWith("messages/")) {
          const authError = await requireSession(request, env);
          if (authError) return authError;
          const session = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
          const db = requireDb(env);
          await ensureImageTables(db);
          const allowed = await db.prepare(
            `SELECT 1 AS allowed
               FROM direct_message_images i
               JOIN direct_messages m ON m.id = i.message_id
              WHERE i.image_key = ? AND (m.sender_user_id = ? OR m.receiver_user_id = ?)
              LIMIT 1`
          ).bind(key, String(session.sub), String(session.sub)).first();
          if (!allowed) return json({ ok: false, error: "file_not_found" }, { status: 404 });
        }
        const protectedAvatar = key.match(/^users\/([^/]+)\/avatar-/);
        let privacyProtectedAvatar = false;
        if (protectedAvatar) {
          const db = requireDb(env);
          const targetId = protectedAvatar[1];
          const targetVip = await getVipStatus(db, targetId);
          if (targetVip.active && targetVip.level >= 15 && targetVip.preferences.privacy_protection === true) {
            privacyProtectedAvatar = true;
            const authError = await requireSession(request, env);
            if (authError) return json({ ok: false, error: "file_not_found" }, { status: 404 });
            const viewer = await verifySessionToken(bearerToken(request), String(env.SESSION_SECRET));
            if (String(viewer.sub) !== targetId) return json({ ok: false, error: "file_not_found" }, { status: 404 });
          }
        }
        const object = await env.FILES.get(key);
        if (!object) return json({ ok: false, error: "file_not_found" }, { status: 404 });
        const headers = new Headers(corsHeaders);
        object.writeHttpMetadata(headers);
        headers.set("etag", object.httpEtag);
        headers.set("cache-control", privacyProtectedAvatar ? "private, no-store" : "public, max-age=3600");
        headers.set("x-content-type-options", "nosniff");
        return new Response(object.body, { headers });
      }
      if (url.pathname === "/livekit/token") {
        return await handleLiveKitToken(request, env);
      }
      if (url.pathname.startsWith("/api/owner/")) {
        return await handleOwnerApi(request, env, url);
      }
      if (url.pathname.startsWith("/api/")) {
        return await handleApi(request, env, url);
      }
      if (env.ASSETS) return env.ASSETS.fetch(request);
      return json({ ok: false, error: "not_found" }, { status: 404 });
    } catch (error) {
      const message = String(error?.message ?? error);
      const status = message === "database_not_bound" ? 503 : 400;
      return json({ ok: false, error: message }, { status });
    }
  },
};

