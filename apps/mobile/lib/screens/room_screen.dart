import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:file_picker/file_picker.dart';
import 'package:on_audio_query_pluse/on_audio_query.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svga/flutter_svga.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:image_picker/image_picker.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart' as gift_video;

import '../utils/nav_guard.dart';
import '../utils/public_user_id.dart';
import '../utils/room_kick_tracker.dart';
import '../app/app_state.dart';
import '../h5/h5_page.dart';
import '../background/room_foreground_service.dart';
import '../background/room_permission_bridge.dart';
import '../infra/backend_api.dart';
import '../infra/gift_media_cache.dart';
import '../infra/live_socket.dart';
import '../infra/livekit_rtc.dart';
import '../infra/voice_factory.dart';
import '../infra/local_message_cache.dart';
import '../infra/realtime.dart';
import '../room/seat_layout.dart';
import '../room/month_top_gifter.dart';
import '../room/ktv_service.dart';
import '../vip/vip_policy.dart';
import '../vip/vip_visual_assets.dart';
import '../widgets/vip_animated_frame.dart';
import '../widgets/seat_panda_emote.dart';
import '../widgets/vip_entry_effect_banner.dart';
import '../widgets/top_room_banner.dart';
import '../widgets/level_medal.dart';
import '../widgets/vip_tag_image.dart';
import '../widgets/role_tag_image.dart';
import '../widgets/vip_name_text.dart';
import '../widgets/vip_priority_message_banner.dart';
import '../widgets/vip_show_id_text.dart';
import '../widgets/profile_card_anim_background.dart';
import '../ui/tinni_style.dart';
import '../widgets/gift_media_preview.dart';
import '../widgets/cosmetic_store_previews.dart';
import '../widgets/vip_chat_bubble.dart';
import '../widgets/room_chat_sender_header.dart';
import '../widgets/mention_autocomplete.dart';
import '../widgets/custom_asset_effect_playback.dart';
import '../widgets/vehicle_entry_effect.dart';
import '../widgets/vehicle_entry_effect_v2.dart';
import '../widgets/room_floating_logos.dart';
import 'legal_policy_screen.dart';
import 'games_screen.dart';
import 'home_shell.dart';
import 'mine_social_screens.dart';
import 'top_families_screen.dart';
import 'profile_screen.dart';
import 'messages_screen.dart';
import '../utils/rocket_progress.dart';
import '../utils/rocket_reward_frames.dart';
import '../widgets/rocket_reward_frame_preview.dart';
import 'conversation_screen.dart';
import 'rocket_room_screen.dart';
import 'room_gift_ranking_screen.dart';
import 'gift_jeevant.dart';

class RoomScreen extends StatefulWidget {
  const RoomScreen({super.key, required this.state, required this.room});

  final AppState state;
  final RoomSummary room;

  @override
  State<RoomScreen> createState() => _RoomScreenState();
}

/// Top banner slide tween (Mr. Wrong, 2026-12-08 13:35-13:37 IST): the
/// banner slides in from the right, holds for 2s, then slides out to
/// the left. Total 2.7s (0.35s in + 2.0s hold + 0.35s out) — the same
/// timing as a TweenSequence of those three phases. A Tween subclass
/// (not a TweenSequence) so it works with TweenAnimationBuilder, which
/// takes a Tween<Offset>. Applies to every banner (Lucky, rocket,
/// game) — they share one slot, one at a time, never stacked.
class _TopBannerSlideTween extends Tween<Offset> {
  _TopBannerSlideTween()
    : super(begin: const Offset(1, 0), end: const Offset(-1, 0));

  @override
  Offset lerp(double t) {
    if (t < 35 / 270) {
      return Offset(1 - t / (35 / 270), 0);
    }
    if (t < 235 / 270) {
      return Offset.zero;
    }
    return Offset(-(t - 235 / 270) / (35 / 270), 0);
  }
}

class _RoomScreenState extends State<RoomScreen> with WidgetsBindingObserver {
  static final Set<String> _acceptedLegalInSession = <String>{};
  static const List<int> _rocketStageTargets = rocketStageTargets;
  int? mySeat;
  // Seat whose profile/panel is being fetched after a tap: the seat
  // tile shows a spinner until the sheet opens, so the tap never
  // looks dead while the network answers.
  int? _seatTapLoadingSeat;
  // Seats the server confirmed occupied (409 seat_occupied) while the
  // members list was failing (retest fix, 2026-12-10): the members
  // endpoint 403s when my own membership row is gone, so membersBySeat
  // is empty and every seat renders "+" — a lie. A 409 proves the seat
  // is taken; remember it locally so the seat stops showing "+" until
  // a successful members load proves it empty again.
  final Set<int> _knownOccupiedSeats = <int>{};

  // Gift-box selection (retest fix, 2026-12-10): these used to live as
  // locals inside the showSheet builder closure, so every rebuild of
  // the sheet (keyboard open/close changes MediaQuery and re-runs the
  // builder) reset the gift, the recipients, the category and the combo
  // to defaults — the selection vanished after ~30–60s. On the State
  // they survive any sheet rebuild; they are (re)initialised once per
  // sheet open in _sendGiftToSeatUser.
  var selectedGiftCategory = 'Normal';
  var selectedComboCount = 1;
  final Set<String> selectedReceiverIds = <String>{};
  final Set<String> selectedGiftIds = <String>{};
  // Gift catalog cache (speed, 2026-12-17): pehli baar server se,
  // uske baad Gift Box turant khulta hai; fresh catalog background
  // me aakar cache update kar deta hai.
  List<Map<String, dynamic>> _giftCatalogCache = <Map<String, dynamic>>[];
  bool muted = true;
  // Stale-poll guard: a members poll carrying the old mic_muted=1
  // must not auto-mute right after a local unmute.
  DateTime? _lastLocalUnmuteAt;
  String voiceStatus = 'Connecting…';
  RtcAdapter? rtc;
  VoidCallback? _rtcMediaListener;
  StreamSubscription<LiveKitGiftEvent>? _rtcGiftSubscription;
  bool cameraPublished = false;
  bool speakerphoneOn = true;
  bool followingRoom = false;
  bool followBusy = false;
  // Room chat, newest last. The welcome row is NOT a static system
  // message any more: it goes by the ROOM OWNER's name and shows the
  // owner's DP (Vinay, 2026-11-23), applied by _applyWelcomeOwner
  // when the members load. The old VybeD way (logo DP, "VybeD"
  // name) is permanently removed — it never appears again.
  final List<Map<String, dynamic>> chat = <Map<String, dynamic>>[];

  /// Welcome row suppressed after a chat clear (Mr. Wrong, 2026-12-05):
  /// clear ke baad welcome note wapas nahi aana chahiye — 3s members
  /// poll _applyWelcomeOwner ko dobara bulata hai, ye flag use rokta
  /// hai. Room se nikal kar dobara aane par naya state banta hai, flag
  /// phir false ho jata hai aur welcome row normal dikhta hai.
  bool _welcomeSuppressed = false;

  /// Priority message the user dismissed with the banner's X. The
  /// banner stays hidden until a newer priority message arrives.
  Map<String, dynamic>? _dismissedPriorityMessage;

  /// The priority message pinned at the top of the room chat (VIP9+),
  /// or null when there is none or it was dismissed.
  Map<String, dynamic>? get _pinnedPriorityMessage {
    final latest = latestPriorityMessage(chat);
    if (latest == null || identical(latest, _dismissedPriorityMessage)) {
      return null;
    }
    return latest;
  }

  final TextEditingController roomChatController = TextEditingController();
  final ScrollController roomChatScrollController = ScrollController();
  // @mention autocomplete (Mr. Wrong, 2026-12-06): "@" type karne par
  // room me maujood users ki list aati hai, select karke tag karo.
  final FocusNode _roomChatFocusNode = FocusNode();
  String? _mentionQuery;
  int _mentionStart = -1;
  bool roomMessageSending = false;
  bool uploadingRoomImage = false;
  final Map<int, Map<String, dynamic>> membersBySeat =
      <int, Map<String, dynamic>>{};
  List<Map<String, dynamic>> roomMembers = <Map<String, dynamic>>[];
  int roomGiftLifetimeTotal = 0;
  // Today's (IST day) room gift total — the rocket level/progress runs
  // on this, so it returns to 1st on the new day (Vinay, 2026-11-23).
  // Unlike the lifetime total it MAY move backwards at midnight: that
  // drop IS the reset.
  int roomGiftDailyTotal = 0;
  int _giftEventCursorMs = DateTime.now().millisecondsSinceEpoch;
  String _giftEventCursorId = '';
  final Set<String> _seenGiftEventIds = <String>{};
  List<Map<String, dynamic>> roomGiftRanking = <Map<String, dynamic>>[];
  bool _roomGiftRankingInitialized = false;
  // Month's top gifter for the header chip, from the 6s state poll
  // (gift_month_top). Shown only while they are in the room.
  Map<String, dynamic>? roomMonthTopGifter;
  int _lastObservedRocketCompleted = 0;
  OverlayEntry? _rocketLaunchOverlay;
  bool _rocketRewardDialogShowing = false;
  final Set<String> knownRoomMembers = <String>{};
  bool memberListInitialized = false;
  // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): users I
  // blocked never show in this room — no chat, no arrival effect, no
  // member tile, no gift animation. The server filters the polls; this
  // set filters the live broadcasts + local cache between polls.
  Set<String> _blockedUserIds = <String>{};
  // Smooth room (Mr. Wrong, 2026-12-05): last room-settings payload, so
  // the 6s settings poll can skip its setState when nothing changed.
  String _lastRoomSettingsPayload = '';
  // Chat clear (Mr. Wrong, 2026-12-05): last clear timestamps the room
  // has seen, so a fresh owner/admin clear wipes the local cache too —
  // otherwise the cleared messages come right back from the cache.
  int _lastSeenOwnerClearedAt = 0;
  int _lastSeenAdminClearedAt = 0;
  // Room chat is live only (Mr. Wrong, 2026-12-05): a user entering the
  // room from outside — including the owner — must not see old messages,
  // so the room's local cache is wiped once on entry and only messages
  // sent after entry (from the server) show.
  bool _roomMessagesCacheClearedOnEntry = false;
  // Rules banner (audit fix, 2026-12-09): the "Be respectful" card used
  // to sit at the top of the chat list forever, overlapping the theme
  // text. It now auto-dismisses 10s after entering the room, and the
  // X dismisses it sooner.
  bool _rulesBannerVisible = true;
  Timer? _rulesBannerTimer;
  // Retest-2 fix, 2026-12-10: whether the 10s dismiss timer was
  // restarted once the room actually became visible (first successful
  // members load). Slow entries under D1 overload used to burn the
  // initState timer before the room was even interactive.
  bool _rulesBannerTimerRestarted = false;
  // Self-kick detection (Vinay, 2026-11-20): the worker 403s the member
  // list when my own membership row is gone (kicked), so consecutive
  // failed fetches mean I was removed — mic off, leave the channel,
  // exit the room. Set when I leave on purpose so a voluntary exit is
  // never mistaken for a kick.
  final RoomKickTracker _kickTracker = RoomKickTracker();
  bool _leavingRoom = false;
  // Retest-4 fix, 2026-12-10: the room polls must not fire before the
  // membership row exists. initState used to fire the join POST and
  // all six room loaders at once, so the first seconds of every entry
  // sprayed ~10-14x `room_membership_required` 403s (the row is
  // created by the join). _roomJoined turns true only when the join
  // POST returns ok (and not join_pending); every room loader checks
  // it before touching the server. The server side is healthy (0
  // 503s in retest-4) — this was purely the client racing its own
  // join.
  bool _roomJoined = false;
  // A removal confirmation is already running (kick-status + maybe a
  // silent re-join): the 6s poll keeps firing while it runs, so a
  // second confirmation must not start on top of it.
  bool _confirmingRemoval = false;
  // Room polling is split by data freshness needs. Polling every 4 seconds
  // for all four resources multiplied Worker requests for every connected user.
  Timer? roomPollTimer;
  Timer? _familyTaskTimer;
  Timer? arrivalEffectTimer;
  Map<String, dynamic>? arrivalEffectMember;
  // Half-screen game overlay (Vinay, 2026-12-03): Girls Party / Greedy
  // Girl open as a bottom-half panel OVER the live room — the room
  // (header + seats) stays visible in the top half. Null = no game open.
  H5Page? _overlayGamePage;
  // Measured top (px from the overlay top) of the open game page's
  // topbar (Mr. Wrong, 2026-12-06: X button game se bohot uper tha) —
  // the game content is bottom-anchored inside the WebView, so on a tall
  // phone the overlay top sits far above the game. The X parks just
  // above the topbar (directly above 'Profits Today'). Null = not
  // measured yet, X falls back to the overlay top.
  double? _overlayGameTop;
  // Raw H5 page URL open in the same overlay (lamp page). Null = none.
  String? _overlayUrl;
  // Live game channel (Mr. Wrong, 2026-12-05): the game result is pushed
  // into the WebView the instant the round settles.
  final GlobalKey<H5WebViewState> _gameWebViewKey = GlobalKey<H5WebViewState>();
  String? roomAvatarKey;
  String? roomAnnouncement;
  // Lucky Number MULTIPLAYER game state (VybeD design, 2026-12-04).
  // The current active game (null when none), refreshed from the server.
  Map<String, dynamic>? luckyGame;
  // Room BGM broadcast state (VybeD, 2026-12-04): the room's "now
  // playing" song, shared via the Worker. Songs stay LOCAL on each
  // phone; only the song info is shared.
  Map<String, dynamic>? roomBgm;

  Future<void> _refreshRoomBgm() async {
    // Retest-4 fix, 2026-12-10: gated on _roomJoined / _leavingRoom
    // (see _loadRoomMembers) — the bgm endpoint 403s without a
    // membership row.
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final result = await widget.state.backend.getRoomBgm(
      roomId: widget.room.id,
    );
    if (!mounted) return;
    final bgm = result?['bgm'] as Map<String, dynamic>?;
    if (bgm == null && roomBgm == null) return;
    setState(() => roomBgm = bgm);
  }

  void _applyLpPouch(Map<String, dynamic>? pouch) {
    final claimed =
        pouch?['claimed'] == true || pouch?['claimed']?.toString() == '1';
    final slots =
        int.tryParse(pouch?['remaining_slots']?.toString() ?? '0') ?? 0;
    final next = (pouch != null && !claimed && slots > 0) ? pouch : null;
    if (next?.toString() == _lpPouch?.toString()) return;
    if (mounted) {
      setState(() => _lpPouch = next);
    } else {
      _lpPouch = next;
    }
  }

  Future<void> _refreshLpPouch() async {
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final response = await widget.state.backend.roomLuckyPouch(
      roomId: widget.room.id,
    );
    if (!mounted) return;
    final pouch = response?['pouch'];
    _applyLpPouch(pouch is Map ? Map<String, dynamic>.from(pouch) : null);
  }

  /// Pouch touch = screen ke beech me popup, sirf Open button
  /// (Mr. Wrong, 2026-12-15). Bahar touch/back par popup band,
  /// pouch waisa hi rahe. Open par server claim se coins wallet
  /// me automatic add (exactly-once, duplicate nahi).
  Future<void> _openLpPopup() async {
    if (_lpPouch == null || _lpClaiming) return;
    await NavGuard.showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Center(
        child: GestureDetector(
          key: const Key('room-lp-open-button'),
          onTap: () async {
            if (_lpClaiming) return;
            _lpClaiming = true;
            try {
              final result = await widget.state.backend.claimRoomLuckyPouch(
                roomId: widget.room.id,
                userId: widget.state.userId,
              );
              final amount = int.tryParse(result?['amount']?.toString() ?? '');
              final balance = int.tryParse(
                result?['coin_balance']?.toString() ?? '',
              );
              if (balance != null) {
                widget.state.setCoinBalance(balance);
              }
              if (dialogContext.mounted) {
                Navigator.pop(dialogContext);
              }
              if (!mounted) return;
              if (amount != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Red Pocket (LP): +$amount coins')),
                );
              }
              await _refreshLpPouch();
            } finally {
              _lpClaiming = false;
            }
          },
          child: Container(
            width: 110,
            height: 110,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFE53935), Color(0xFFB71C1C)],
              ),
              border: Border.all(color: const Color(0xFFFFD76A), width: 3),
              boxShadow: const [
                BoxShadow(color: Colors.black54, blurRadius: 16),
              ],
            ),
            alignment: Alignment.center,
            child: const Text(
              'Open',
              style: TextStyle(
                color: Color(0xFFFFD76A),
                fontSize: 24,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Room onboarding rewards (, one-time, owner only):
  // "Change room name once" +10800 coins, "Set room announcements of
  // >= 20 words" +16200 coins.
  bool nameRewardClaimed = false;
  bool announcementRewardClaimed = false;
  // Launch event preview: a pink "Previewing" tag shows at the room
  // bottom-right while an event is launched (preview mode).
  bool eventPreviewing = false;
  String? roomWelcomeImageKey;
  late String roomName;
  late int roomSeatCount;
  bool roomLocked = false;
  bool roomPasswordSet = false;
  String? roomLockCode;
  bool amRoomAdmin = false;
  // Official room theme is the default for new rooms (Mr. Wrong,
  // 2026-12-06): 3D black dragon, red eyes, purple-gold. The server
  // theme_id (if any) overrides this via _applyRoomSettings.
  String roomThemeId = 'official';
  String? roomThemeAssetKey;
  String roomSeatThemeId = 'royal-gold';
  late String roomPartyMode;
  late String roomMode;
  bool groupPkEnabled = false;
  String roomMicMode = 'free';
  bool publicScreenEnabled = true;
  bool chatBanned = false;
  // Room sound (Room sound): self-mute of the room's voice + music.
  bool roomSoundMuted = false;
  // Calculator heart is ON from room entry (Mr. Wrong, 2026-12-16):
  // heart + count show under every occupied seat name and gifts
  // calculate without first opening Counter. Counter tool can
  // still reset / turn it off.
  bool charmCounterEnabled = true;
  // 'all' = Unlimited (count every gift), 'coin' = Coin gifts only.
  String charmCounterScope = 'all';
  final Map<String, int> charmCountsByUserId = <String, int>{};
  int roomVipOnly = 0;
  final Set<int> lockedSeats = <int>{};
  final Set<int> roomMutedSeats = <int>{};
  List<Map<String, dynamic>> seatRequests = <Map<String, dynamic>>[];
  Map<String, dynamic>? pendingSeatInvite;
  bool seatInviteDialogVisible = false;
  bool effectsEnabled = true;
  bool roomNoticesEnabled = true;
  bool giftEffectsEnabled = true;
  bool giftSoundEnabled = true;
  bool giftFlyInEnabled = true;
  bool carEffectsEnabled = true;
  bool giftBubbleEnabled = true;
  bool rocketBannerEnabled = true;
  // Per-effect toggles (Vinay, 2026-11-22): every animation has its own
  // off switch. Each one is per-user (local prefs) — turning it off hides
  // that effect only for this user; everyone else in the room still sees it.
  bool giftBannerEnabled = true;
  bool gameBannerEnabled = true;
  // Block effects (4 toggles): block = only my own effects play.
  bool blockCarEffects = false;
  bool blockGiftEffects = false;
  bool blockGameplayEffects = false;
  bool blockGifAvatarEffects = false;
  // Jeevant big-gift effects (Mr. Wrong, 2026-12-17): a LIST, so a
  // second gift plays alongside the first — never queued, never
  // overwriting it. Each entry: gift, receiverIds, senderId, seq,
  // startedAt, timer. One gift to N users splits into N copies, one
  // flying to each receiver's seat. Capped at 4 for a low-end phone.
  // The big gift renders in a screen-level overlay (62% of screen
  // width); inside a seat tile it was clamped to the seat size.
  final List<Map<String, dynamic>> _giftEffects = [];
  final Map<int, GlobalKey> _seatKeys = {};
  int giftEffectSequence = 0;
  // Jeevant gift show (Mr. Wrong, 2026-12-17): parallel gift effects,
  // each with its own small counting strip; a second gift never
  // overwrites or queues behind the first. Capped at 4 strips so a
  // low-end phone stays smooth.
  final List<Map<String, dynamic>> _jeevantEffects = [];
  int _jeevantSeq = 0;
  int _jeevantHighestWinCoins = 0;
  // Top-of-room banner (Vinay, 2026-11-22): ONE 2-line banner at the
  // top, gift-banner style, for every event — gift sends (incl. Lucky
  // Bag), Lucky wins, big gifts, Rocket launches, VIP entries,
  // event/ranking announcements. One message at a time (NOT a
  // continuously scrolling marquee): the queue rotates every 4s, and
  // the banner hides when the queue is empty. A message that names
  // another room (a Rocket launch or big gift elsewhere) carries that
  // room's id, so tapping it takes the user into that room.
  final List<Map<String, dynamic>> _topBannerQueue = [];
  Map<String, dynamic>? _currentTopBanner;
  // Jeevant (Mr. Wrong, 2026-12-17): the blue send strip and the big
  // counting gola are gone — the small counting strip carries sender,
  // receiver, xN and +coins. The win orb shows only above 5x; the
  // flower/coin rain is light and runs with every gift effect.
  Map<String, dynamic>? _winOrb;
  Timer? _winOrbTimer;
  bool _showGoldCoinRain = false;
  Timer? _goldCoinRainTimer;
  bool _showLuckyPackagesBanner = false;
  Timer? _luckyPackagesBannerTimer;
  // Press-level Lucky win total: each gift×recipient pair of one press
  // rolls separately; the strip shows the press total once, after the
  // press lands (not one strip per pair).
  int _pressLuckyWinCoins = 0;
  // Press-level Lucky win multiplier: the max multiplier of this press
  // (each gift×recipient pair rolls separately; the celebration shows
  // the press's best multiplier). Reset with _pressLuckyWinCoins.
  int _pressLuckyWinMultiplier = 0;
  Map<String, dynamic>? _pressLuckyWinGift;
  Timer? _topBannerTimer;
  // Room events banner (Mr. Wrong, 2026-12-10): one floating box below
  // the Game Center button — Weekly CP, VIP Celebration, Family Party —
  // auto-changes every 2s like the Party page top banners.
  final PageController _roomEventsPageController = PageController();
  Timer? _roomEventsAutoSlideTimer;
  int _roomEventsCurrentPage = 0;
  // Room events banner H5 (Mr. Wrong, 2026-12-10): true once the H5
  // carousel fails to load — the native PageView fallback shows then.
  bool _roomEventsH5Failed = false;
  static const List<String> _roomEventLabels = <String>[
    'Weekly CP',
    'VIP Celebration',
    'Family Party',
  ];
  final Set<String> _seenTopBannerKeys = <String>{};
  // Gift combo (Vinay, 2026-11-21): after a gift-box send, a combo button
  // appears below the Rocket so the same gift can be sent again to the
  // same users. _giftComboTotal counts every copy sent in this combo
  // (4 users x combo 7 = 28 per send). The button hides by itself after
  // 5s without a touch; every touch restarts the 5s timer.
  List<Map<String, dynamic>>? _giftComboGifts;
  List<String>? _giftComboRecipientIds;
  int _giftComboCount = 1;
  int _giftComboTotal = 0;
  // Combo timer (Vinay, 2026-11-21): the ring around the button drains
  // over 5s; a new key restarts it. Changing the key rebuilds the ring
  // animation from full — no periodic timer, no whole-screen rebuild.
  int _giftComboTimerKey = 0;
  // Repeat sahi time par ruke (Mr. Wrong, 2026-12-17): ring animation
  // har rebuild par duration dobara gin sakti hai (room poll se rebuild
  // hota rehta hai), isliye asli 5s hide ek Timer se hota hai — ring
  // sirf dikhawa hai, rukna Timer se pakka hai.
  Timer? _giftComboHideTimer;
  // A combo send is in flight (Vinay, 2026-11-22): the 5s ring is
  // wall-clock, but a multi-recipient send takes longer than 5s, so the
  // ring firing mid-send must not hide the button — and a second tap
  // must not start a second loop (it would send, and charge, the batch
  // twice).
  bool _giftComboSending = false;
  // Fast + continuous combo (Mr. Wrong, 2026-12-07): taps that land
  // while a send runs are queued, not dropped — the driver runs them
  // back-to-back, so rapid taps each send a batch with no gap.
  int _giftComboQueuedPresses = 0;
  // Coins already committed by queued combo taps whose server confirm
  // has not landed yet — immediate effect sirf tab jab wallet pending
  // taps ke baad bhi is tap ko cover kare.
  int _giftComboPendingCost = 0;
  final Map<String, String> activeSeatReactions = <String, String>{};
  final Map<String, String> activeSeatReactionMessageIds = <String, String>{};
  final Set<String> seenSeatReactionMessageIds = <String>{};
  final Map<String, Timer> seatReactionTimers = <String, Timer>{};
  // Panda seat emotes (userId -> emote name, e.g. "happy"). A panda
  // emote plays its VAP video on the sender's seat, above the DP, for
  // 5 seconds — the big animated reaction, not a text emoji. Cleared
  // by its own timer (and by the video's onDone).
  final Map<String, String> activeSeatPandaEmotes = <String, String>{};
  final Map<String, String> activeSeatPandaEmoteMessageIds = <String, String>{};
  final Map<String, Timer> seatPandaEmoteTimers = <String, Timer>{};
  final ValueNotifier<Map<String, double>> _silentSpeakingLevels =
      ValueNotifier<Map<String, double>>(const <String, double>{});
  final KtvService roomMusic = KtvService();
  // Chota music panel (Mr. Wrong, 2026-12-15): song play ke baad back
  // karne par panel screen se hat jaye, continue na dikhe. Dubara
  // Basic tools > BGM touch karte hi chota panel show ho (pause +
  // stop/off usi me). Default band rehta hai.
  bool _musicPanelVisible = false;
  final GlobalKey _bottomBarKey = GlobalKey();
  // LP pouch events ke niche (Mr. Wrong, 2026-12-15): LP lagne ke
  // baad lal pouch events banner ke niche show ho; touch par beech
  // me sirf Open button popup; Open par coins wallet me automatic.
  Map<String, dynamic>? _lpPouch;
  bool _lpClaiming = false;
  final RoomForegroundServiceBridge roomForegroundService =
      const RoomForegroundServiceBridge();
  final RoomPermissionBridge roomPermissions = const RoomPermissionBridge();
  bool roomForegroundServiceStarted = false;

  bool get isRoomHost => widget.room.ownerUserId == widget.state.userId;
  bool get isRoomAdmin => isRoomHost || amRoomAdmin;

  int? _roomMessageTimestampMs(dynamic value) {
    if (value is num) {
      final timestamp = value.toInt();
      return timestamp < 100000000000 ? timestamp * 1000 : timestamp;
    }
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return null;
    final numeric = int.tryParse(raw);
    if (numeric != null) {
      return numeric < 100000000000 ? numeric * 1000 : numeric;
    }
    return DateTime.tryParse(raw)?.toLocal().millisecondsSinceEpoch;
  }

  // "Room chat clear" note (Mr. Wrong, 2026-12-05): chat clear hone
  // par chat area me ye note dikhta hai — sirf unko jo clear se PEHLE
  // room me the (baad me aane walon ko nahi, kyunki ye note server par
  // save nahi hota, sirf local dikhta hai). Welcome row bhi clear ho
  // jata hai aur wapas nahi aata (_welcomeSuppressed). Duplicate note
  // na bane isliye purana note hata kar naya daalte hain.
  void _showChatClearedNote() {
    if (!mounted) return;
    setState(() {
      chat.removeWhere(
        (row) => row['system_note'] == true && row['text'] == 'Room chat clear',
      );
      // Sabse uper (Mr. Wrong, 2026-12-05: "Bech me nhi sabse uper
      // dikhega") — index 0 par daalo, aur created_at '0' rakho taaki
      // 6s poll ka merge (created_at se sort) bhi ise sabse uper rakhe.
      chat.insert(0, <String, dynamic>{
        'system_note': true,
        'text': 'Room chat clear',
        'created_at': '0',
      });
      _welcomeSuppressed = true;
    });
  }

  // Chat clear (Vinay, 2026-11-20): the room owner/admin clears the chat
  // on the server from the 4-Box menu. An owner clear hides the old chat
  // from everyone; an admin clear hides it from everyone except the
  // owner. The server filters on the clear, so a cleared chat never
  // comes back on the next poll or after re-entering the room.
  // Direct clear (Mr. Wrong, 2026-12-05: "Itna bada likha nhi dikhna
  // chahiye direct chat clear ho jaye") — koi confirm pop-up nahi,
  // tap karte hi chat clear ho jaye.
  Future<void> _clearRoomChat() async {
    bool ok;
    try {
      ok = await widget.state.backend.clearRoomChat(
        roomId: widget.room.id,
        userId: widget.state.userId,
      );
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not clear the chat. Please try again.'),
        ),
      );
      return;
    }

    // Clear the local cache too (Mr. Wrong, 2026-12-05): without this,
    // the 6s poll reloads the old messages from LocalMessageCache and
    // the chat never actually clears — they come right back.
    await LocalMessageCache.clear(LocalMessageCache.roomKey(widget.room.id));
    setState(() {
      chat.clear();
      _dismissedPriorityMessage = null;
      for (final timer in seatReactionTimers.values) {
        timer.cancel();
      }
      seatReactionTimers.clear();
      activeSeatReactions.clear();
      activeSeatReactionMessageIds.clear();
      seenSeatReactionMessageIds.clear();
      for (final timer in seatPandaEmoteTimers.values) {
        timer.cancel();
      }
      seatPandaEmoteTimers.clear();
      activeSeatPandaEmotes.clear();
      activeSeatPandaEmoteMessageIds.clear();
    });
    _scrollChatToLatest();
    // Chat area me "Room chat clear" note dikhe (Mr. Wrong, 2026-12-05).
    _showChatClearedNote();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    roomChatController.addListener(_onRoomChatTextChanged);
    _roomChatFocusNode.addListener(_onRoomChatFocusChanged);
    roomAvatarKey = widget.room.avatarKey;
    roomName = widget.room.name;
    roomSeatCount = widget.room.seatCount;
    roomPartyMode = widget.room.partyMode;
    roomMode = widget.room.roomMode;
    unawaited(roomMusic.loadLocalSongs());
    unawaited(_loadBlockedUserIds());
    unawaited(_loadRoomEffectPreferences());
    unawaited(_connectVoice());
    unawaited(_loadRoomFollow());
    // Retest-4 fix, 2026-12-10: the room loaders used to fire here,
    // in parallel with the join POST in _connectVoice — every entry
    // sprayed ~10-14x room_membership_required 403s before the row
    // existed. They now fire from _connectVoice after the join
    // succeeds (see _roomJoined), and the 6s timer's loaders are
    // gated the same way. _loadRoomFollow / _loadBlockedUserIds /
    // _loadRoomEffectPreferences need no membership, so they still
    // fire here.

    // Live (Mr. Wrong, 2026-12-05): room messages, chat clear, member
    // join/leave (entry effect), DP, name, frame, bubble — jo jo live ho
    // sakta hai, sab live. The 6s poll stays as a fallback.
    unawaited(_connectLive());

    // Separate 6s polls for members + messages + controls + gift events +
    // settings + gift ranking (no combined room-state any more): each area
    // calls its own endpoint, so one failing area never blanks the whole
    // room. Any room setting change (room DP, background, name, lock,
    // room chat off) still shows to everyone within 6s. User actions
    // still refresh data immediately through the same loaders.
    bool appIsActive() =>
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    var roomPollTick = 0;
    roomPollTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      roomPollTick++;
      // Live socket connected ho to poll fallback 12s (2026-12-13
      // perf): live events already push changes instantly, the poll
      // only catches misses — half the requests, D1 limit bachta hai.
      final liveConnected = LiveSocket.instance.isConnected(
        'room:${widget.room.id}',
      );
      if (liveConnected && roomPollTick.isOdd) return;
      if (appIsActive()) _loadRoomSeparate();
      if (appIsActive()) unawaited(_refreshRoomBgm());
      if (appIsActive()) unawaited(_refreshLpPouch());
    });

    // Rules banner auto-dismiss (audit fix, 2026-12-09).
    _rulesBannerTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) setState(() => _rulesBannerVisible = false);
    });

    // Room events banner auto-slide (Mr. Wrong, 2026-12-10): every 2s,
    // same 420ms slide as the Party page top banners.
    _roomEventsAutoSlideTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted || !_roomEventsPageController.hasClients) return;
      final nextPage = (_roomEventsCurrentPage + 1) % _roomEventLabels.length;
      _roomEventsPageController.animateToPage(
        nextPage,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeInOutCubic,
      );
    });

    // Family daily tasks (Mr. Wrong, 2026-11-24): staying in a family
    // room 20 minutes and mic on 10 minutes each award EXP + coins once
    // a day. Report one minute at a time; the worker only counts minutes
    // while this room is a family room (its owner is a member of my
    // family) and ignores the rest, so this is safe in any room.
    // Best-effort: a failed report never shows an error in the room.
    _familyTaskTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!appIsActive()) return;
      unawaited(_reportFamilyTaskMinutes());
    });
  }

  Future<void> _reportFamilyTaskMinutes() async {
    try {
      await widget.state.backend.familyTaskProgress(
        userId: widget.state.userId,
        kind: 'stay',
        minutes: 1,
      );
      if (mySeat != null && !muted) {
        await widget.state.backend.familyTaskProgress(
          userId: widget.state.userId,
          kind: 'mic',
          minutes: 1,
        );
      }
    } catch (_) {
      // Best-effort: task reporting never breaks the room.
    }
  }

  /// Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): the users I
  /// blocked, so live broadcasts + the local chat cache can hide them
  /// at once — the server filter only covers fresh polls. Messages
  /// already on screen from a now-blocked user are purged too.
  Future<void> _loadBlockedUserIds() async {
    if (!widget.state.backendConnected) return;
    final rows = await widget.state.backend.blockedUsers(
      userId: widget.state.userId,
    );
    if (!mounted) return;
    _blockedUserIds = rows
        .map((row) => row['user_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (_blockedUserIds.isEmpty) return;
    final purged = chat
        .where(
          (row) => !_blockedUserIds.contains(row['user_id']?.toString() ?? ''),
        )
        .toList();
    if (purged.length == chat.length) return;
    setState(() {
      chat
        ..clear()
        ..addAll(purged);
    });
    unawaited(
      LocalMessageCache.save(LocalMessageCache.roomKey(widget.room.id), purged),
    );
  }

  Future<void> _loadRoomMembers() async {
    // Retest-4 fix, 2026-12-10: no room poll before the join (see
    // _roomJoined) and none after leaving starts — both windows used
    // to spray room_membership_required 403s.
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final rows = await widget.state.backend.roomMembersOrNull(
      roomId: widget.room.id,
    );
    if (rows == null) {
      // The members list failed — the worker 403s it when my own
      // membership row is gone (kicked), but a network drop, a 500 or
      // an exhausted free tier fail it exactly the same way. One
      // failure is transient; two in a row confirm with the server
      // (kick marker + silent re-join) instead of assuming a kick —
      // a bare failure must never throw the user out on its own
      // (Vinay, 2026-11-22).
      if (_leavingRoom) return;
      if (_kickTracker.noteFetch(ok: false)) {
        await _handleFailedRoomFetch();
      }
      return;
    }
    _kickTracker.noteFetch(ok: true);
    // Retest-2 fix, 2026-12-10: restart the 10s rules-banner dismiss
    // timer once, on the first members load that proves the room is
    // actually visible. The initState timer still applies if members
    // never loads. (FAIL 6 was a false FAIL — r2-75 shows the banner —
    // but this keeps it visible a full 10s on slow entries, and the
    // retest must verify by screenshot, not XML text search.)
    if (!_rulesBannerTimerRestarted) {
      _rulesBannerTimerRestarted = true;
      _rulesBannerTimer?.cancel();
      _rulesBannerTimer = Timer(const Duration(seconds: 10), () {
        if (mounted) {
          setState(() {
            _rulesBannerVisible = false;
          });
        }
      });
    }
    await _applyRoomMembers(rows);
  }

  /// Applies a members list to the same state fields [_loadRoomMembers]
  /// sets (seat map, my seat/admin, mic-mute sync, arrival effects).
  /// Shared by the old members loader and the combined state loader so
  /// both paths render identically. Does NOT touch the kick tracker —
  /// the caller records the fetch outcome.
  Future<void> _applyRoomMembers(List<Map<String, dynamic>> rows) async {
    // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): a blocked
    // user never renders as a member tile or seat, even if a stale
    // poll still carries them.
    if (_blockedUserIds.isNotEmpty) {
      rows = rows
          .where(
            (member) =>
                !_blockedUserIds.contains(member['user_id']?.toString() ?? ''),
          )
          .toList();
    }
    final next = <int, Map<String, dynamic>>{};
    final presentIds = rows
        .map((member) => member['user_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    final arrivals = memberListInitialized
        ? rows
              .where(
                (member) => !knownRoomMembers.contains(
                  member['user_id']?.toString() ?? '',
                ),
              )
              .toList()
        : const <Map<String, dynamic>>[];
    knownRoomMembers.removeWhere((id) => !presentIds.contains(id));
    knownRoomMembers.addAll(presentIds);
    memberListInitialized = true;
    for (final member in rows) {
      final seat = int.tryParse(member['seat_index']?.toString() ?? '');
      if (seat != null) next[seat] = member;
    }
    if (!mounted) return;
    // Whether I was on a seat BEFORE the setState below: the server may
    // have seat-downed me (mySeat becomes null), and the mute sync after
    // it must still fire on that transition — otherwise a seat-downed
    // user's live mic can never be stopped (the mic toggle is disabled
    // off-seat and _toggleMic early-returns when mySeat is null).
    final wasOnSeat = mySeat != null;
    // Smooth room (Mr. Wrong, 2026-12-05): the 6s members poll must NOT
    // rebuild the whole room when nothing changed — an identical list
    // used to setState on every poll, making the screen blink and the
    // seats look like they re-entered. Same guard _applyRoomMessages
    // already uses for the chat list.
    final nextMembers = rows
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    final membersChanged = nextMembers.toString() != roomMembers.toString();
    if (membersChanged) {
      setState(() {
        roomMembers = nextMembers;
        membersBySeat
          ..clear()
          ..addAll(next);
        // Retest-2 fix, 2026-12-10: do NOT prune _knownOccupiedSeats
        // from a members load. The members list is presence-filtered
        // (server: loadRoomMemberRows keeps only m.updated_at >=
        // presenceCutoff), so a seat occupant whose heartbeat went
        // stale is missing from the list even though their room_members
        // row still holds the seat — the seat endpoint still 409s it.
        // Absence from this list proves nothing about occupancy; the
        // 409 is the stronger signal. A mark clears only when the user
        // takes that seat themself (_takeSeatDirect success) or leaves
        // the room (state disposed). Tapping a marked seat re-POSTs and
        // the server decides, so a stale mark self-corrects.
        // Charm counter: a user who left the room loses their count at
        // once; if they return, they start again from 0.
        charmCountsByUserId.removeWhere((id, _) => !presentIds.contains(id));
        final own = rows.where(
          (member) => member['user_id']?.toString() == widget.state.userId,
        );
        if (own.isNotEmpty) {
          mySeat = int.tryParse(own.first['seat_index']?.toString() ?? '');
          amRoomAdmin =
              own.first['is_admin'] == true ||
              own.first['is_admin']?.toString() == '1';
        }
      });
    }
    // Welcome row (Vinay, 2026-11-23): it goes by the room owner's
    // name and shows the owner's DP — applied here, on every members
    // refresh, so it appears as soon as the owner is known.
    _applyWelcomeOwner();
    // Seat change (seat-token audit 2026-11-22): the server mints
    // listener-tier (join-only) tokens for seatless members and full
    // tokens for seated members and the owner, so the token must
    // follow the seat — however the seat was taken (direct tap, or an
    // approved seat request arriving through the poll). A failed
    // re-mint keeps the old token; the hourly renewal retries.
    if (wasOnSeat != (mySeat != null)) {
      unawaited(rtc?.refreshToken());
    }
    // Moderator mute must silence the voice, not just the icon: if the
    // server says my seat is muted but my mic is still live, mute it now.
    // (Audit fix, Vinay 2026-11-20 — the mic-off icon flipped but the
    // voice kept transmitting.)
    final ownRow = rows.where(
      (member) => member['user_id']?.toString() == widget.state.userId,
    );
    final ownMuted =
        ownRow.isNotEmpty &&
        (ownRow.first['mic_muted'] == 1 ||
            ownRow.first['mic_muted']?.toString() == '1');
    final recentLocalUnmute =
        _lastLocalUnmuteAt != null &&
        DateTime.now().difference(_lastLocalUnmuteAt!) <
            const Duration(seconds: 10);
    if (ownMuted &&
        (mySeat != null || wasOnSeat) &&
        !muted &&
        !recentLocalUnmute) {
      try {
        await rtc?.setMicPublished(false);
      } catch (_) {
        // The mic adapter throws when not joined (StateError); a failed
        // mute must not break the member refresh.
      }
      if (!mounted) return;
      setState(() => muted = true);
    }
    // Prefetch animal vehicle videos on room join / member refresh so
    // the first frames are buffered before an entry plays.
    _prefetchArrivalVehicleVideos(rows);
    for (final member in arrivals) {
      final level =
          int.tryParse(member['active_vip_level']?.toString() ?? '') ?? 0;
      final invisible =
          member['invisible_entry'] == true ||
          member['invisible_entry']?.toString() == '1';
      final entryId = member['active_entry_id']?.toString() ?? '';
      final hasVipNameplate = entryId.startsWith('entrance-vip-');
      final hasEquippedVehicle =
          member['active_vehicle_id']?.toString().trim().isNotEmpty == true;
      final hasBuiltInEntry = entryId.isNotEmpty && !hasVipNameplate;
      if (invisible ||
          (!hasVipNameplate &&
              !hasEquippedVehicle &&
              !hasBuiltInEntry &&
              level < 4)) {
        continue;
      }
      _prefetchArrivalVehicleVideos([member]);
      _showArrivalEffect(member);
    }
  }

  /// Welcome row (Vinay, 2026-11-23): the welcome message goes by the
  /// ROOM OWNER's name and shows the owner's DP — the old VybeD
  /// system row (logo DP, "VybeD" name) is permanently removed.
  /// The owner member row carries the DP + VIP level; until the members
  /// load, there is no welcome row at all (never the logo, never the
  /// grey fallback). Idempotent: a matching row is left alone, so the
  /// 6s members poll does not churn setState.
  void _applyWelcomeOwner() {
    if (!mounted) return;
    // Chat clear ke baad welcome row wapas nahi aana chahiye (Mr. Wrong,
    // 2026-12-05) — clear ke baad chat area pura clear dikhna chahiye.
    if (_welcomeSuppressed) return;
    final ownerRows = roomMembers.where(
      (member) => member['user_id']?.toString() == widget.room.ownerUserId,
    );
    if (ownerRows.isEmpty) return;
    final owner = ownerRows.first;
    final name = owner['display_name']?.toString().trim() ?? '';
    final avatarKey = owner['avatar_key']?.toString().trim() ?? '';
    final vipLevel =
        int.tryParse(owner['active_vip_level']?.toString() ?? '') ?? 0;
    final displayName = name.isEmpty ? widget.room.ownerName : name;
    if (avatarKey.isEmpty) return;
    final index = chat.indexWhere(
      (row) => row['text'] == 'Welcome to the room 👋',
    );
    final current = index >= 0 ? chat[index] : null;
    if (current != null &&
        current['display_name'] == displayName &&
        (current['avatar_key']?.toString() ?? '') == avatarKey &&
        (int.tryParse(current['active_vip_level']?.toString() ?? '') ?? 0) ==
            vipLevel) {
      return;
    }
    final row = <String, dynamic>{
      'display_name': displayName,
      'text': 'Welcome to the room 👋',
      'avatar_key': avatarKey,
      'active_vip_level': vipLevel,
    };
    setState(() {
      if (index >= 0) {
        chat[index] = row;
      } else {
        chat.insert(0, row);
      }
    });
  }

  /// Separate per-area polls (no combined room-state any more): members,
  /// messages, controls, gift events, settings and gift ranking each call
  /// their own endpoint every 6s, so one failing area never blanks the
  /// whole room. Kick detection is unchanged: the members loader records
  /// the fetch outcome (one failure transient, two in a row confirm with
  /// the server before exiting).
  void _loadRoomSeparate() {
    // Chat cap (2026-12-13 perf): keep only the latest 200 messages
    // in memory so a long room session stays light.
    if (chat.length > 200) {
      chat.removeRange(0, chat.length - 200);
    }
    if (!widget.state.backendConnected) return;
    unawaited(_loadRoomMembers());
    unawaited(_loadRoomMessages());
    unawaited(_loadRoomControls());
    unawaited(_loadRoomGiftEvents());
    unawaited(_loadRoomSettings());
    unawaited(_loadRoomGiftRanking());
    unawaited(_applyGlobalBanners());
  }

  /// Live channel for this room (Mr. Wrong, 2026-12-05). Connects once on
  /// entry; the server pushes room messages, clears, joins/leaves and
  /// profile/cosmetic changes the instant they happen. The 6s poll keeps
  /// running as a fallback, and merges by id, so a live event arriving
  /// twice (live + poll) never duplicates a message.
  Future<void> _connectLive() async {
    await LiveSocket.instance.connect('room:${widget.room.id}', _onLiveEvent);
    // Wallet live (Mr. Wrong, 2026-12-05): coins/diamonds update the
    // instant they change (gift, bet, win) — the user channel carries
    // them, and the room screen listens to it too.
    await LiveSocket.instance.connect(
      'user:${widget.state.userId}',
      _onLiveEvent,
    );
  }

  /// Live channel for the open game (Mr. Wrong, 2026-12-05). The round
  /// result is pushed into the game WebView the instant it settles —
  /// no waiting for the next 6s poll.
  Future<void> _connectGameLive(String gameKey) async {
    await LiveSocket.instance.connect('game:$gameKey', (event) {
      if (!mounted) return;
      if (event['type']?.toString() != 'game_result') return;
      _gameWebViewKey.currentState?.pushLiveEvent(event);
    });
  }

  Future<void> _disconnectGameLive() async {
    final page = _overlayGamePage;
    if (page == H5Page.girlsParty) {
      await LiveSocket.instance.disconnect('game:fruit-party');
    } else if (page == H5Page.greedyGirl) {
      await LiveSocket.instance.disconnect('game:greedy-girl');
    } else if (page == H5Page.aviator) {
      await LiveSocket.instance.disconnect('game:aviator');
    }
  }

  void _onLiveEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    final type = event['type']?.toString() ?? '';
    switch (type) {
      case 'room_message':
        final message = event['message'];
        if (message is Map) {
          _applyRoomMessages([Map<String, dynamic>.from(message)]);
        }
      case 'chat_cleared':
        // An owner clear deletes the messages for everyone; an admin
        // clear hides them from everyone except the room owner.
        final byOwner = event['by_owner'] == true;
        if (byOwner || !isRoomHost) {
          unawaited(
            LocalMessageCache.clear(LocalMessageCache.roomKey(widget.room.id)),
          );
          setState(() {
            chat.clear();
          });
          // Room me pehle se the unko "Room chat clear" note dikhe
          // (Mr. Wrong, 2026-12-05).
          _showChatClearedNote();
        }
      case 'member_joined':
        // The live event carries only user_id + display_name — no VIP
        // level, DP, entry or vehicle — so it must NOT play an arrival
        // effect by itself: that showed a blank fallback vehicle for
        // every joiner (non-VIP and invisible-entry VIP14+ included)
        // and then the real effect again from the members reload.
        // Reload members at once instead; the arrival detection there
        // plays the real effect once, with the full member row and
        // the invisible/blocked gates applied.
        unawaited(_loadRoomMembers());
      case 'member_left':
        unawaited(_loadRoomMembers());
      case 'seat_changed':
        // Seat take/leave/mute/lock — refresh the seats live.
        unawaited(_loadRoomMembers());
        unawaited(_loadRoomControls());
      case 'seat_invite':
      case 'seat_request':
        // Seat invite / seat request — refresh the controls so the
        // invite dialog / request list shows live.
        unawaited(_loadRoomControls());
      case 'room_updated':
        // Room DP, name, seat count, lock, theme, background — refresh
        // the room settings live.
        unawaited(_loadRoomSettings());
      case 'gift_sent':
        // The gift animation plays the instant it is sent — fetch the
        // new gift events (dedup by event id stops a double play).
        unawaited(_loadRoomGiftEvents());
        // Gift batching (Mr. Wrong, 2026-12-05): the room broadcast
        // carries the sender's new coin balance, so the sender's coins
        // deduct live. Diamonds are NOT live (Mr. Wrong, 2026-12-05:
        // "Diamond ke liye live use mat kar" + "Isko 3sec wale poll
        // me rehne de") — they update via the 6s poll's refreshWallet.
        final myId = widget.state.userId;
        if (event['sender_user_id']?.toString() == myId) {
          final c = int.tryParse(event['sender_coins']?.toString() ?? '');
          if (c != null) widget.state.applyWalletUpdate(coins: c);
        }
      case 'wallet_updated':
        // Coins/diamonds change live (gift, bet, win, recharge).
        final newCoins = event['coins'] == null
            ? null
            : int.tryParse(event['coins'].toString());
        final newDiamonds = event['diamonds'] == null
            ? null
            : int.tryParse(event['diamonds'].toString());
        widget.state.applyWalletUpdate(coins: newCoins, diamonds: newDiamonds);
      case 'profile_updated':
      case 'cosmetic_updated':
        // DP, name, frame, bubble, entry effect — refresh the member
        // tiles so the new look shows live.
        unawaited(_loadRoomMembers());
    }
  }

  Future<void> _applyGlobalBanners() async {
    if (!mounted || !widget.state.backendConnected) return;
    final items = await widget.state.backend.globalBanners();
    if (items == null || !mounted) return;
    for (final item in items) {
      final roomId = item['room_id']?.toString() ?? '';
      final text = item['text']?.toString() ?? '';
      final kind = item['kind']?.toString() ?? '';
      final createdAt = item['created_at']?.toString() ?? '';
      // Game wins name no room (games are global) — they still show
      // in every room, but with no room to enter (not tappable).
      final isGameWin = kind == 'game';
      if (text.isEmpty || (roomId.isEmpty && !isGameWin)) continue;
      // Skip this room's own events — they already arrive via the
      // room's gift events / Rocket launch / VIP entry paths. Lucky
      // wins are the exception (Mr. Wrong, 2026-12-08): a Lucky win
      // shows in EVERY room, including the room where it happened.
      if (roomId == widget.room.id && kind != 'lucky') continue;
      final bannerKind = switch (kind) {
        'rocket' => TopBannerKind.rocket,
        'gift' => TopBannerKind.gift,
        'lucky' => TopBannerKind.lucky,
        'game' => TopBannerKind.game,
        _ => TopBannerKind.event,
      };
      // Lucky wins from the global feed (Mr. Wrong, 2026-12-08): the
      // feed text carries the win; parse it, derive the total send
      // value (win / multiplier), and show the banner only when the
      // total is 400,000+. A 77 combo cannot show from the feed (no
      // count field). Same-room Lucky wins are not tappable.
      if (kind == 'lucky') {
        final parsed = _parseGlobalLuckyBannerText(text);
        if (parsed == null) continue;
        final winCoins = parsed['win_coins'] as int? ?? 0;
        final multiplier = parsed['multiplier'] as int? ?? 0;
        if (winCoins <= 0 || multiplier <= 0) continue;
        final totalCost = winCoins ~/ multiplier;
        if (totalCost < 400000) continue;
        _enqueueTopBanner(
          text: text,
          roomId: roomId == widget.room.id ? null : roomId,
          key: _luckyWinKey(winCoins, multiplier, totalCost),
          kind: TopBannerKind.lucky,
          winCoins: winCoins,
          multiplier: multiplier,
          giftName: parsed['gift_name']?.toString(),
          senderName: parsed['sender_name']?.toString(),
          senderLevelLabel: '',
        );
        continue;
      }
      // Every rocket level has its own banner design (Vinay,
      // 2026-11-22) — the level rides the feed item.
      final rocketLevel = kind == 'rocket'
          ? int.tryParse(item['rocket_level']?.toString() ?? '')
          : null;
      _enqueueTopBanner(
        text: text,
        roomId: isGameWin ? null : roomId,
        key: 'global:$kind:$roomId:$createdAt',
        kind: bannerKind,
        rocketLevel: rocketLevel,
      );
    }
  }

  /// Parses a global-feed Lucky win text:
  /// "🎉 {sender} won {win} coins on a Lucky {gift} ({mult}×) for
  /// {receiver} in {room} (Room ID: {id})!"
  /// Returns the fields, or null when the text is not a Lucky win.
  Map<String, dynamic>? _parseGlobalLuckyBannerText(String text) {
    final match = RegExp(
      r'🎉 (.+?) won (\d+) coins on a Lucky (.+?) \((\d+)×\) for (.+?) in (.+?) \(Room ID: (.+?)\)!',
    ).firstMatch(text);
    if (match == null) return null;
    return <String, dynamic>{
      'sender_name': match.group(1),
      'win_coins': int.tryParse(match.group(2) ?? '') ?? 0,
      'gift_name': match.group(3),
      'multiplier': int.tryParse(match.group(4) ?? '') ?? 0,
      'receiver_name': match.group(5),
      'room_name': match.group(6),
      'room_id': match.group(7),
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The 6s state poll is gated on the app being active, so a
      // background gap pauses my heartbeat — but my membership row
      // is never pruned (Vinay, 2026-11-21: an ID leaves a room only
      // when the user leaves it himself). Reconcile once on return
      // anyway, so a real kick during the gap still shows its dialog
      // instead of being counted as a transient failure.
      unawaited(_reconcileMembershipAfterResume());
    }
  }

  /// After a background gap, tell a real kick apart from a leave.
  /// The server records a kick marker only for an actual kick; a
  /// leave leaves none, and there is no presence-timeout prune
  /// (Vinay, 2026-11-21). Kicked -> the normal "Removed from room"
  /// flow. Left -> silently re-join and reset the kick tracker so
  /// the next poll does not show that dialog for a room I was never
  /// kicked from.
  Future<void> _reconcileMembershipAfterResume() async {
    // Retest-4 fix, 2026-12-10: nothing to reconcile before the join
    // (see _roomJoined).
    if (!_roomJoined ||
        _leavingRoom ||
        !mounted ||
        !widget.state.backendConnected)
      return;
    List<Map<String, dynamic>>? rows;
    try {
      rows = await widget.state.backend.roomMembersOrNull(
        roomId: widget.room.id,
      );
    } catch (_) {
      return;
    }
    if (rows != null) {
      _kickTracker.noteFetch(ok: true);
      return;
    }
    final kicked = await widget.state.backend.roomKickStatus(
      roomId: widget.room.id,
      userId: widget.state.userId,
    );
    if (kicked == null) return;
    if (kicked) {
      await _handleKickedFromRoom();
      return;
    }
    try {
      Map<String, dynamic>? joined = await widget.state.backend.joinRoomResult(
        roomId: widget.room.id,
        userId: widget.state.userId,
        displayName: widget.state.displayName,
      );
      var invalidPassword = false;
      while (mounted &&
          joined?['ok'] != true &&
          (joined?['error'] == 'room_password_required' ||
              joined?['error'] == 'room_password_invalid')) {
        final password = await _promptRoomPassword(invalid: invalidPassword);
        if (password == null || !mounted) return;
        joined = await widget.state.backend.joinRoomResult(
          roomId: widget.room.id,
          userId: widget.state.userId,
          displayName: widget.state.displayName,
          password: password,
        );
        invalidPassword = joined?['error'] == 'room_password_invalid';
      }
      if (joined?['ok'] != true) return;
    } catch (_) {
      // A network drop on resume is not a kick — leave the tracker
      // alone; the normal poll will retry and only act on consecutive
      // failures.
      return;
    }
    _kickTracker.noteFetch(ok: true);
    await _loadRoomMembers();
  }

  /// Direct R2 URL for a member's animal vehicle video, or null when the
  /// member has a custom (non-animal) video key that must keep going
  /// through the Worker /api/files path.
  /// Rules: no member video key at all -> the level's animal video
  /// (VIP5-18 only, null below VIP5). Member key under vehicles/ -> the
  /// direct R2 URL for THAT key (it may be another level's animal via
  /// an Owner override). Any other key -> null (custom video, Worker path).
  String? _directAnimalVideoUrlForMember(Map<String, dynamic> member) {
    final memberVideoKey =
        ((member['active_vehicle_video_key'] ?? '')
            .toString()
            .trim()
            .isNotEmpty)
        ? member['active_vehicle_video_key'].toString().trim()
        : (member['active_entry_video_key'] ?? '').toString().trim();
    if (memberVideoKey.isEmpty) {
      final level =
          int.tryParse(member['active_vip_level']?.toString() ?? '') ?? 0;
      return animalVideoUrlForVipLevel(level);
    }
    if (memberVideoKey.startsWith('vehicles/')) {
      return '$r2PublicBaseUrl/$memberVideoKey';
    }
    return null;
  }

  /// Prefetch the animal vehicle videos for the given members
  /// (best-effort, unawaited) so the first frames are buffered before
  /// an entry plays. The prefetch cache dedupes by URL, so calling
  /// this on every member refresh is cheap.
  void _prefetchArrivalVehicleVideos(List<Map<String, dynamic>> members) {
    for (final member in members) {
      final url = _directAnimalVideoUrlForMember(member);
      if (url != null) {
        CustomAssetEffectPlayback.prefetchDirectVideoUrl(url);
      }
    }
  }

  void _showArrivalEffect(Map<String, dynamic> member) {
    arrivalEffectTimer?.cancel();
    if (!mounted) return;
    setState(() => arrivalEffectMember = Map<String, dynamic>.from(member));
    // Top-of-room banner (Vinay, 2026-11-22): a VIP entry joins the
    // top banner queue (in-room only — the entry banner itself is the
    // Vehicle Effect, this message is the Game Banner).
    final entryVipLevel =
        int.tryParse(member['active_vip_level']?.toString() ?? '') ?? 0;
    if (entryVipLevel >= 5) {
      final entryName =
          (member['display_name']?.toString().trim().isNotEmpty == true)
          ? member['display_name'].toString()
          : 'User';
      // Entry effect banner (Vinay, 2026-11-22): the entering user's
      // DP shows in the banner with their name.
      final entryAvatarKey = member['avatar_key']?.toString().trim() ?? '';
      _enqueueTopBanner(
        text: '👑 $entryName (VIP$entryVipLevel) entered the room!',
        key:
            'vip-entry:${member['user_id']?.toString() ?? ''}:${DateTime.now().millisecondsSinceEpoch}',
        kind: TopBannerKind.vip,
        avatarUrl: entryAvatarKey.isEmpty
            ? null
            : widget.state.backend.fileUrl(entryAvatarKey),
      );
    }
    final hasCustomMedia = [
      member['active_entry_video_key'],
      member['active_entry_glb_key'],
      member['active_vehicle_video_key'],
      member['active_vehicle_glb_key'],
    ].any((value) => value?.toString().trim().isNotEmpty == true);
    final activeEntryId = member['active_entry_id']?.toString() ?? '';
    final hasBuiltInVehicle =
        member['active_vehicle_id']?.toString().trim().isNotEmpty == true ||
        (activeEntryId.isNotEmpty &&
            !activeEntryId.startsWith('entrance-vip-'));
    final requestedMs =
        int.tryParse(
          (member['active_entry_animation_ms'] ??
                  member['active_vehicle_animation_ms'] ??
                  '')
              .toString(),
        ) ??
        0;
    // Keep the overlay visible while remote media initializes.
    final durationMs =
        (requestedMs > 0
            ? requestedMs.clamp(2000, 10000).toInt()
            : (hasCustomMedia ? 6000 : (hasBuiltInVehicle ? 4800 : 2000))) +
        (hasCustomMedia ? 5000 : 0);
    arrivalEffectTimer = Timer(Duration(milliseconds: durationMs), () {
      if (mounted) setState(() => arrivalEffectMember = null);
    });
  }

  void _scrollChatToLatest({bool animate = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !roomChatScrollController.hasClients) return;
      final target = roomChatScrollController.position.maxScrollExtent;
      if (animate) {
        roomChatScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        );
      } else {
        roomChatScrollController.jumpTo(target);
      }
    });
  }

  void _showSeatReaction({
    required String userId,
    required String emoji,
    required String messageId,
  }) {
    if (userId.isEmpty || emoji.isEmpty || messageId.isEmpty) return;
    if (activeSeatReactionMessageIds[userId] == messageId) return;
    activeSeatReactionMessageIds[userId] = messageId;
    activeSeatReactions[userId] = emoji;
    seatReactionTimers[userId]?.cancel();
    if (mounted) setState(() {});
    seatReactionTimers[userId] = Timer(const Duration(seconds: 3), () {
      if (!mounted || activeSeatReactionMessageIds[userId] != messageId) {
        return;
      }
      setState(() {
        activeSeatReactions.remove(userId);
        activeSeatReactionMessageIds.remove(userId);
      });
      seatReactionTimers.remove(userId);
    });
  }

  /// Shows a panda emote on [userId]'s seat: the full-body panda VAP
  /// video plays above the DP for 5 seconds, then clears. A text emoji
  /// reaction on the same seat is replaced by the panda (the panda is
  /// the bigger reaction).
  void _showSeatPandaEmote({
    required String userId,
    required String emoteName,
    required String messageId,
  }) {
    if (userId.isEmpty ||
        emoteName.isEmpty ||
        messageId.isEmpty ||
        !isPandaEmoteName(emoteName)) {
      return;
    }
    if (activeSeatPandaEmoteMessageIds[userId] == messageId) return;
    activeSeatPandaEmoteMessageIds[userId] = messageId;
    activeSeatPandaEmotes[userId] = emoteName;
    seatPandaEmoteTimers[userId]?.cancel();
    // A panda replaces any text emoji on the same seat.
    activeSeatReactions.remove(userId);
    activeSeatReactionMessageIds.remove(userId);
    seatReactionTimers[userId]?.cancel();
    seatReactionTimers.remove(userId);
    if (mounted) setState(() {});
    seatPandaEmoteTimers[userId] = Timer(const Duration(seconds: 5), () {
      if (!mounted || activeSeatPandaEmoteMessageIds[userId] != messageId) {
        return;
      }
      _clearSeatPandaEmote(userId, messageId);
    });
  }

  /// Clears the panda emote on [userId]'s seat (timer or video done).
  void _clearSeatPandaEmote(String userId, String messageId) {
    if (activeSeatPandaEmoteMessageIds[userId] != messageId) return;
    seatPandaEmoteTimers[userId]?.cancel();
    seatPandaEmoteTimers.remove(userId);
    if (!mounted) return;
    setState(() {
      activeSeatPandaEmotes.remove(userId);
      activeSeatPandaEmoteMessageIds.remove(userId);
    });
  }

  void _syncSeatReactions(List<Map<String, dynamic>> messages) {
    final latestByUser = <String, Map<String, dynamic>>{};
    for (final message in messages.reversed) {
      final userId = message['user_id']?.toString() ?? '';
      final text = message['text']?.toString().trim() ?? '';
      if (userId.isEmpty || text.isEmpty || latestByUser.containsKey(userId)) {
        continue;
      }
      // A panda emote marker ("[panda:happy]") is a seat reaction too —
      // check it BEFORE the text-emoji filter (the marker has letters,
      // so the filter below would skip it).
      if (pandaEmoteNameFromMarker(text) != null) {
        latestByUser[userId] = message;
        continue;
      }
      if (text.length > 12 || RegExp(r'[A-Za-z0-9]').hasMatch(text)) {
        continue;
      }
      latestByUser[userId] = message;
    }
    for (final entry in latestByUser.entries) {
      final message = entry.value;
      // The server stores created_at as epoch milliseconds, so
      // DateTime.tryParse never parses it and the 4s freshness guard
      // was dead (stale panda emotes replayed on every poll).
      final createdAtMs = _roomMessageTimestampMs(message['created_at']);
      if (createdAtMs != null &&
          DateTime.now().millisecondsSinceEpoch - createdAtMs >
              const Duration(seconds: 4).inMilliseconds) {
        continue;
      }
      final messageId =
          (message['id'] ??
                  message['message_id'] ??
                  message['created_at'] ??
                  '${entry.key}:${message['text']}')
              .toString();
      if (seenSeatReactionMessageIds.contains(messageId)) continue;
      seenSeatReactionMessageIds.add(messageId);
      final String text = message['text']?.toString().trim() ?? '';
      final String? pandaName = pandaEmoteNameFromMarker(text);
      if (pandaName != null) {
        _showSeatPandaEmote(
          userId: entry.key,
          emoteName: pandaName,
          messageId: messageId,
        );
        continue;
      }
      _showSeatReaction(userId: entry.key, emoji: text, messageId: messageId);
    }
  }

  String _roomMessageEventKey(Map<String, dynamic> message) {
    final id = message['id'] ?? message['message_id'] ?? message['messageId'];
    if (id != null && id.toString().isNotEmpty) return 'id:${id.toString()}';
    return <String>[
      message['user_id']?.toString() ?? '',
      message['created_at']?.toString() ?? '',
      message['text']?.toString() ?? '',
      message['image_key']?.toString() ?? '',
    ].join('|');
  }

  bool _isRoomGiftAnnouncement(Map<String, dynamic> message) {
    final text = message['text']?.toString() ?? '';
    return text.startsWith('🎁 ') &&
        text.contains(' sent ') &&
        text.contains(' to ');
  }

  static final RegExp _giftChatPattern = RegExp(
    r'^🎁 (.+?) sent (.+?)(?: x(\d+))? to (.+?)(?: 🎉 Lucky win: \+(\d+) coins \((\d+)×\))?!?$',
  );

  /// Jeevant chat win card (Mr. Wrong, 2026-12-17): a gift chat line
  /// renders as one colourful card, and repeated sends from the same
  /// sender+gift+receiver collapse into the latest card with the
  /// summed xN / win — chat spam band. Returns null for non-gift
  /// messages so normal chat renders as before.
  Widget? _jeevantChatGiftCard(int chatIndex) {
    final message = chat[chatIndex];
    final match = _giftChatPattern.firstMatch(
      message['text']?.toString() ?? '',
    );
    if (match == null) return null;
    final senderId = message['user_id']?.toString() ?? '';
    final senderName = match.group(1) ?? 'User';
    final giftName = match.group(2) ?? 'Gift';
    final receiverName = match.group(4) ?? 'User';
    bool sameGift(Map<String, dynamic> other) {
      if ((other['user_id']?.toString() ?? '') != senderId) return false;
      final m = _giftChatPattern.firstMatch(other['text']?.toString() ?? '');
      return m != null && m.group(2) == giftName && m.group(4) == receiverName;
    }

    // A newer send of the same gift nearby supersedes this card.
    final forwardEnd = chatIndex + 30 < chat.length
        ? chatIndex + 30
        : chat.length;
    for (var i = chatIndex + 1; i < forwardEnd; i++) {
      if (sameGift(chat[i])) return const SizedBox.shrink();
    }
    var count = int.tryParse(match.group(3) ?? '') ?? 1;
    var winCoins = int.tryParse(match.group(5) ?? '') ?? 0;
    var multiplier = int.tryParse(match.group(6) ?? '') ?? 0;
    final backStart = chatIndex - 30 < 0 ? 0 : chatIndex - 30;
    for (var i = backStart; i < chatIndex; i++) {
      if (!sameGift(chat[i])) continue;
      final m = _giftChatPattern.firstMatch(chat[i]['text']?.toString() ?? '');
      if (m == null) continue;
      count += int.tryParse(m.group(3) ?? '') ?? 1;
      winCoins += int.tryParse(m.group(5) ?? '') ?? 0;
      final mult = int.tryParse(m.group(6) ?? '') ?? 0;
      if (mult > multiplier) multiplier = mult;
    }
    return Padding(
      key: Key('room-chat-message-${chatIndex + 1}'),
      padding: const EdgeInsets.fromLTRB(0, 4, 76, 4),
      child: Align(
        alignment: Alignment.centerLeft,
        child: JeevantChatWinCard(
          senderName: senderName,
          receiverName: receiverName,
          giftName: giftName,
          count: count,
          winCoins: winCoins,
          multiplier: multiplier,
          highest: multiplier >= 100,
        ),
      ),
    );
  }

  Future<void> _loadRoomMessages() async {
    // Room chat is live only (Mr. Wrong, 2026-12-05): entering the room
    // wipes the local cache once, so nobody — not even the owner — sees
    // old messages from a previous visit. Only messages sent after
    // entry (from the server) show.
    if (!_roomMessagesCacheClearedOnEntry) {
      _roomMessagesCacheClearedOnEntry = true;
      await LocalMessageCache.clear(LocalMessageCache.roomKey(widget.room.id));
    }
    // Local cache first (Vinay, 2026-11-22: "App se delete nhi hone
    // chahiye") — the room history the user has already seen stays in
    // the app even after the server's 45-day cleanup keeps only the
    // last 100. Server rows merge in below via _applyRoomMessages.
    final cached = await LocalMessageCache.load(
      LocalMessageCache.roomKey(widget.room.id),
    );
    if (cached.isNotEmpty) _applyRoomMessages(cached);
    // Retest-4 fix, 2026-12-10: the server fetch below needs the
    // membership row — gated on _roomJoined / _leavingRoom (see
    // _loadRoomMembers). The local cache work above stays ungated.
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final state = await widget.state.backend.roomMessagesState(
      roomId: widget.room.id,
    );
    // A fresh clear wipes the chat (Mr. Wrong, 2026-12-05): the server
    // deletes the messages at once on an owner clear, and the app must
    // wipe its local cache too — otherwise the cleared messages come
    // right back from the cache on the next poll. An owner clear wipes
    // it for everyone; an admin clear wipes it for everyone EXCEPT the
    // room owner (only the owner still sees the messages).
    final ownerClearedAt = state['owner_cleared_at'] as int? ?? 0;
    final adminClearedAt = state['admin_cleared_at'] as int? ?? 0;
    final ownerClearedNow = ownerClearedAt > _lastSeenOwnerClearedAt;
    final adminClearedNow = adminClearedAt > _lastSeenAdminClearedAt;
    _lastSeenOwnerClearedAt = ownerClearedAt;
    _lastSeenAdminClearedAt = adminClearedAt;
    final clearAffectsMe = ownerClearedNow || (adminClearedNow && !isRoomHost);
    if (clearAffectsMe) {
      await LocalMessageCache.clear(LocalMessageCache.roomKey(widget.room.id));
      if (mounted) {
        setState(() {
          chat.clear();
        });
        // Poll se clear pata chala (live event miss ho gaya ho to bhi
        // note dikhe — Mr. Wrong, 2026-12-05).
        _showChatClearedNote();
      }
    }
    final rows = state['messages'];
    _applyRoomMessages(
      rows is List
          ? rows
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList()
          : const <Map<String, dynamic>>[],
    );
  }

  /// Applies a messages list to the same state fields [_loadRoomMessages]
  /// sets. Shared by the old messages loader and the combined state
  /// loader; the loader keeps the fetch, this keeps the rendering.
  /// Incoming rows MERGE with the messages already on screen (local
  /// cache + earlier polls) by id — they never replace them — so old
  /// room messages survive the server keeping only the last 100.
  void _applyRoomMessages(List<Map<String, dynamic>> rows) {
    if (!mounted) return;
    // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): live
    // broadcasts + the local cache carry messages the server poll
    // already filters out — drop blocked senders here too.
    if (_blockedUserIds.isNotEmpty) {
      rows = rows
          .where(
            (row) =>
                !_blockedUserIds.contains(row['user_id']?.toString() ?? ''),
          )
          .toList();
    }
    if (rows.isEmpty &&
        chat.length == 1 &&
        chat.first['text'] == 'Welcome to the room 👋') {
      return;
    }
    // The welcome pseudo-message is display-only: it must not stick
    // around forever once real messages arrive (it used to vanish
    // when the poll replaced the list; merging keeps it otherwise).
    // It is identified by its text alone now — its sender is the room
    // owner, not VybeD any more (Vinay, 2026-11-23).
    final current = chat
        .where(
          (row) =>
              (row['id']?.toString() ?? '').isNotEmpty ||
              !(row['text'] == 'Welcome to the room 👋'),
        )
        .toList();
    final next = LocalMessageCache.merge(
      current,
      rows.map((message) => Map<String, dynamic>.from(message)).toList(),
    );
    _syncSeatReactions(next);
    if (!mounted || next.toString() == chat.toString()) return;
    final previousMessageKeys = chat.map(_roomMessageEventKey).toSet();
    final hasNewGiftAnnouncement = next.any(
      (message) =>
          _isRoomGiftAnnouncement(message) &&
          !previousMessageKeys.contains(_roomMessageEventKey(message)),
    );
    setState(() {
      chat
        ..clear()
        ..addAll(next);
    });
    // Persist the merged history so it survives the server keeping
    // only the last 100 room messages (Vinay, 2026-11-22).
    unawaited(
      LocalMessageCache.save(LocalMessageCache.roomKey(widget.room.id), next),
    );
    _scrollChatToLatest();
    // Other room members learn about a gift through the existing room-chat
    // polling. Refresh totals only when a new gift event arrives, rather than
    // adding a high-frequency room-ranking poll for every participant.
    if (hasNewGiftAnnouncement) unawaited(_loadRoomGiftRanking());
  }

  Future<void> _loadRoomGiftEvents() async {
    // Retest-4 fix, 2026-12-10: gated on _roomJoined / _leavingRoom
    // (see _loadRoomMembers).
    if (!_roomJoined ||
        _leavingRoom ||
        !mounted ||
        !widget.state.backendConnected) {
      return;
    }
    final events = await widget.state.backend.roomGiftEvents(
      roomId: widget.room.id,
      after: _giftEventCursorMs,
      afterId: _giftEventCursorId,
    );
    _applyRoomGiftEvents(events);
  }

  /// Applies gift events (cursor advance, dedup, playback queue) exactly
  /// as [_loadRoomGiftEvents] did. Shared by the old gift-events loader
  /// and the combined state loader.
  void _applyRoomGiftEvents(List<Map<String, dynamic>> events) {
    if (!mounted || events.isEmpty) return;

    for (final event in events) {
      // Profile 3-dot Block in rooms (Mr. Wrong, 2026-12-08): no gift
      // animation for a gift sent by — or to — a user I blocked.
      if (_blockedUserIds.contains(event['sender_user_id']?.toString() ?? '') ||
          _blockedUserIds.contains(
            event['receiver_user_id']?.toString() ?? '',
          )) {
        continue;
      }
      final eventId = event['id']?.toString() ?? '';
      final createdAt =
          int.tryParse(event['created_at']?.toString() ?? '') ?? 0;
      if (createdAt > _giftEventCursorMs ||
          (createdAt == _giftEventCursorMs &&
              eventId.compareTo(_giftEventCursorId) > 0)) {
        _giftEventCursorMs = createdAt;
        _giftEventCursorId = eventId;
      }
      if (eventId.isEmpty || !_seenGiftEventIds.add(eventId)) continue;
      // Charm counter: count every gift once (deduped by event id), even
      // the local user's own sends (the animation is skipped for those,
      // but the charm still counts for the receiver).
      // Lucky 20% rule (Mr. Wrong, 2026-12-09): a Lucky gift counts only
      // 20% toward the seat-heart charm counter, like diamonds, ranking
      // and Rocket. The server sends is_lucky on every gift event.
      // Server coin_cost is already the combo TOTAL (unit x count),
      // so it must not be multiplied by count again.
      _recordCharmForGiftEvent(event);
      // The sender already plays the animation immediately after the
      // successful send response. Do not play the same event twice locally.
      if (event['sender_user_id']?.toString() == widget.state.userId) continue;

      final gift = <String, dynamic>{
        'id': event['gift_id']?.toString() ?? '',
        'name': event['gift_name']?.toString() ?? 'Gift',
        'emoji': '',
        'coin_cost': event['coin_cost'] ?? 0,
        'coin_cost_total': event['coin_cost'] ?? 0,
        'count': (int.tryParse(event['count']?.toString() ?? '') ?? 1).clamp(
          1,
          7777,
        ),
        'is_lucky': event['is_lucky'],
        'category': event['category'] ?? event['gift_category'],
        'lucky_multiplier': event['lucky_multiplier'],
        'lucky_win_coins': event['lucky_win_coins'],
        'video_key': event['video_key']?.toString() ?? '',
        'glb_key': event['glb_key']?.toString() ?? '',
        'svga_key': event['svga_key']?.toString() ?? '',
        'asset_key': event['asset_key']?.toString() ?? '',
      };
      final receiverId = event['receiver_user_id']?.toString() ?? '';
      final senderName = event['sender_name']?.toString() ?? 'User';
      final receiverName = event['receiver_name']?.toString() ?? 'User';
      if (receiverId.isEmpty) continue;
      // Jeevant parallel (Mr. Wrong, 2026-12-17): gifts play at once,
      // side by side — no playback queue, a second gift never waits
      // for the first gift's effect to finish.
      final videoKey = gift['video_key']?.toString() ?? '';
      final glbKey = gift['glb_key']?.toString() ?? '';
      final svgaKey = gift['svga_key']?.toString() ?? '';
      // Dragon gifts skip the full-screen SVGA dialog (Vinay,
      // 2026-11-22): they fly in the screen centre, then to the DP.
      // Block gift effects ON: NO full-screen video/animation — every
      // gift shows SIMPLE (mid-screen -> receiver's seat -> banner).
      if (!blockGiftEffects && svgaKey.isNotEmpty && !_isDragonGift(gift)) {
        unawaited(
          _playGiftSvga(
            gift,
            receiverId: receiverId,
            svgaKey: svgaKey,
            senderName: senderName,
            senderId: event['sender_user_id']?.toString(),
            receiverName: receiverName,
          ),
        );
      } else if (!blockGiftEffects && videoKey.isNotEmpty) {
        unawaited(
          _playGiftVideo(
            gift,
            receiverId: receiverId,
            videoKey: videoKey,
            senderName: senderName,
            senderId: event['sender_user_id']?.toString(),
            receiverName: receiverName,
          ),
        );
      } else if (!blockGiftEffects && glbKey.isNotEmpty) {
        unawaited(
          _playGiftGlb(
            gift,
            receiverId: receiverId,
            glbKey: glbKey,
            senderId: event['sender_user_id']?.toString(),
            senderName: senderName,
            receiverName: receiverName,
          ),
        );
      } else {
        _playGiftEffect(
          gift,
          receiverId: receiverId,
          senderId: event['sender_user_id']?.toString(),
          senderName: senderName,
          receiverName: receiverName,
        );
      }
      // No top banner for a small gift send (Mr. Wrong, 2026-12-17):
      // the counting strip + chat card carry it; the top banner is
      // only for a big win / rocket / LP.
      // Lucky win announcement (Vinay, 2026-11-22): a win on this
      // gift is announced to the room when the gift plays.
      _showLuckyWinAnnouncement(
        event,
        senderName,
        gift['name']?.toString() ?? 'Gift',
        receiverName,
      );
    }
  }

  static const _legalVersion = 'vybed-terms-privacy-2026-10-v1';

  Future<bool> _ensureLegalAgreement() async {
    final consentKey = '${widget.state.userId}:$_legalVersion';
    if (_acceptedLegalInSession.contains(consentKey)) return true;
    // Permanent room-open fix (2026-12-14): consent accepted once is
    // cached on the phone, so entering a room never waits on a consent
    // round-trip again (it blocked the join on every app restart).
    // A terms-version bump changes the key and asks again.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('legal_consent.$consentKey') == true) {
      _acceptedLegalInSession.add(consentKey);
      return true;
    }
    if (widget.state.backendConnected &&
        await widget.state.backend.legalConsentAccepted(
          version: _legalVersion,
        )) {
      _acceptedLegalInSession.add(consentKey);
      unawaited(prefs.setBool('legal_consent.$consentKey', true));
      return true;
    }
    if (!mounted) return false;
    var checked = false;
    final accepted = await NavGuard.showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: Colors.black.withValues(alpha: 0.7),
          title: const Text('Room rules & agreement'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Please read the VybeD '),
                      TextSpan(
                        text: 'Terms and Privacy notice',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: TinniPalette.gold,
                        ),
                      ),
                      const TextSpan(
                        text: ' before using room chat and voice. ',
                      ),
                      TextSpan(
                        text: 'Be respectful',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: TinniPalette.gold,
                        ),
                      ),
                      const TextSpan(text: ', do not share '),
                      TextSpan(
                        text: 'unlawful or harmful',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: TinniPalette.gold,
                        ),
                      ),
                      const TextSpan(
                        text:
                            ' content, and remember that other room participants ',
                      ),
                      TextSpan(
                        text: 'can see or hear',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: TinniPalette.gold,
                        ),
                      ),
                      const TextSpan(
                        text: ' what you share. If you do any of this, ',
                      ),
                      TextSpan(
                        text: 'action may be taken against you',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: TinniPalette.gold,
                          decoration: TextDecoration.underline,
                          decorationColor: Colors.red,
                          decorationThickness: 2,
                        ),
                      ),
                      const TextSpan(text: '.'),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () => NavGuard.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const LegalPolicyScreen(),
                    ),
                  ),
                  child: const Text('Read Terms & Privacy'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: checked,
                  onChanged: (value) =>
                      setDialogState(() => checked = value ?? false),
                  title: const Text(
                    'I have read and agree to the Terms and Privacy notice.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Leave room'),
            ),
            FilledButton(
              onPressed: checked
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: const Text('Agree & continue'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true) {
      if (mounted) Navigator.of(context).pop();
      return false;
    }
    final saved = await widget.state.backend.acceptLegalConsent(
      version: _legalVersion,
    );
    _acceptedLegalInSession.add(consentKey);
    unawaited(prefs.setBool('legal_consent.$consentKey', true));
    if (!saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Agreement is active for this session; server sync is unavailable.',
          ),
        ),
      );
    }
    return true;
  }

  void _showRocketLaunch(int level) {
    if (!mounted || !effectsEnabled || !rocketBannerEnabled) return;
    // Top-of-room banner (Vinay, 2026-11-22): the Rocket launch joins
    // the top banner queue (in-room — tapping is for other rooms'
    // launches, which arrive via the global banner feed).
    _enqueueTopBanner(
      text:
          '🚀 Rocket Lv.$level launched in ${widget.room.name}! Come and watch!',
      key: 'rocket:${widget.room.id}:$level',
      kind: TopBannerKind.rocket,
      rocketLevel: level,
    );
    // Flying rocket in H5 (Mr. Wrong, 2026-12-06: "H5 me" — "Bas ye
    // udne wali rocket badal jayegi" — "Ab ye launch hogi"): the small
    // rocket (42px, level colour) flies up, spins in a circle and fades
    // away in the H5 page on R2, so it updates without a new APK.
    // Rocket level page stays exactly as it is; everything else same.
    _rocketLaunchOverlay?.remove();
    _rocketLaunchOverlay = null;
    final entry = OverlayEntry(
      builder: (_) => IgnorePointer(
        child: H5WebView(
          page: H5Page.rocketFly,
          queryParams: <String, String>{'level': level.toString()},
          onLoadError: () {
            final overlay = _rocketLaunchOverlay;
            _rocketLaunchOverlay = null;
            overlay?.remove();
            overlay?.dispose();
          },
        ),
      ),
    );
    _rocketLaunchOverlay = entry;
    Overlay.of(context).insert(entry);
    // The H5 animation runs 2.5s — remove the overlay just after it ends.
    Future<void>.delayed(const Duration(milliseconds: 2800), () {
      final overlay = _rocketLaunchOverlay;
      if (overlay == entry) {
        _rocketLaunchOverlay = null;
        overlay?.remove();
        overlay?.dispose();
      }
    });
  }

  String _formatRocketRewardCoins(int value) =>
      value.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
        (match) => '${match[1]},',
      );

  Future<void> _showRocketRewardChest(int level) async {
    if (!mounted || _rocketRewardDialogShowing) {
      return;
    }
    _rocketRewardDialogShowing = true;
    try {
      final status = await widget.state.backend.roomRocketRewardStatus(
        roomId: widget.room.id,
        rocketLevel: level,
      );
      if (!mounted || status == null || status['ok'] != true) return;
      final rawTier = status['tier'];
      if (rawTier is! Map) return;
      final tier = Map<String, dynamic>.from(rawTier);
      final rewardFrame = rocketRewardFrameForGroup(tier['group']?.toString());
      // The reward pool pays random Coins only — no frames (Vinay,
      // 2026-11-19). When a tier awards no frames, the frame preview
      // and "First 0 successful claims ... 0 day(s)" line must not render.
      final frameWinners =
          int.tryParse(tier['frame_winners']?.toString() ?? '') ?? 0;
      final rawClaim = status['claim'];
      Map<String, dynamic>? claim = rawClaim is Map
          ? Map<String, dynamic>.from(rawClaim)
          : null;
      var alreadyClaimed = claim != null;
      var canClaim = status['can_claim'] == true;
      var claiming = false;
      var message = '';
      if (claim != null) {
        final type = claim['reward_type']?.toString() ?? '';
        message = type == 'frame'
            ? 'You already claimed ${claim['frame_name'] ?? rewardFrame['name']}. It is available in Store > Frame > Inventory for ${claim['frame_days'] ?? tier['frame_days']} day(s). Tap Use to equip it. No Coins were awarded.'
            : 'You already claimed ${_formatRocketRewardCoins(int.tryParse(claim['coins']?.toString() ?? '') ?? 0)} Coins.';
      }
      await NavGuard.showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            backgroundColor: const Color(0xFF37275C),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: const BorderSide(
                color: TinniPalette.brightGold,
                width: 1.2,
              ),
            ),
            titlePadding: const EdgeInsets.fromLTRB(22, 22, 22, 8),
            contentPadding: const EdgeInsets.fromLTRB(22, 4, 22, 18),
            actionsPadding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            title: Column(
              children: <Widget>[
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: <Color>[
                        Color(0xFFBFA7FF),
                        Color(0xFF53D9FF),
                        Color(0xFFEC6B2D),
                      ],
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Color(0xFF53D9FF).withValues(alpha: .3),
                        blurRadius: 20,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.card_giftcard_rounded,
                    color: Color(0xFF422000),
                    size: 42,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'ROCKET REWARD CHEST',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFF50D8FF),
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Rocket Level $level',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${tier['max_winners']} winners • ${status['remaining_winners'] ?? 0} spots left',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFE0E7FF),
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (frameWinners > 0) ...<Widget>[
                  const SizedBox(height: 10),
                  RocketRewardFramePreview(
                    rewardGroup: tier['group']?.toString(),
                    size: 58,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    rewardFrame['name'] ?? 'Rocket Animated Frame',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFF50D8FF),
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'First ${tier['frame_winners']} successful claims receive this animated frame for ${tier['frame_days']} day(s), with no Coins deducted. Other winners receive ${_formatRocketRewardCoins(int.tryParse(tier['coin_min']?.toString() ?? '') ?? 0)}–${_formatRocketRewardCoins(int.tryParse(tier['coin_max']?.toString() ?? '') ?? 0)} Coins.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFBFCDF3),
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ] else ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    'Winners receive ${_formatRocketRewardCoins(int.tryParse(tier['coin_min']?.toString() ?? '') ?? 0)}–${_formatRocketRewardCoins(int.tryParse(tier['coin_max']?.toString() ?? '') ?? 0)} Coins.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFBFCDF3),
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ],
                if (message.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFF50D8FF),
                      fontWeight: FontWeight.w800,
                      height: 1.35,
                    ),
                  ),
                ],
                if (!canClaim &&
                    !alreadyClaimed &&
                    message.isEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  const Text(
                    'This chest has no claimable rewards remaining.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFFFFC7B8), fontSize: 12),
                  ),
                ],
              ],
            ),
            actions: <Widget>[
              if (!alreadyClaimed && canClaim)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    key: const Key('rocket-reward-claim-now'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: TinniPalette.brightGold,
                      foregroundColor: const Color(0xFF302000),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                      textStyle: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    onPressed: claiming
                        ? null
                        : () async {
                            setDialogState(() {
                              claiming = true;
                              message = '';
                            });
                            // A failed claim used to leave CLAIMING… stuck
                            // (full-app audit 2026-11-20): the await threw,
                            // so `claiming` never reset. result stays null
                            // on failure, so the dialog shows the retry
                            // message and the button re-enables below.
                            Map<String, dynamic>? result;
                            try {
                              result = await widget.state.backend
                                  .claimRoomRocketReward(
                                    roomId: widget.room.id,
                                    rocketLevel: level,
                                  );
                              if (result?['ok'] == true &&
                                  result?['reward_type']?.toString() ==
                                      'coins') {
                                await widget.state.refreshWallet();
                              } else if (result?['ok'] == true &&
                                  result?['reward_type']?.toString() ==
                                      'frame') {
                                await widget.state.refreshCosmetics();
                              }
                            } catch (_) {
                              result = null;
                            }
                            if (!dialogContext.mounted) return;
                            setDialogState(() {
                              claiming = false;
                              if (result?['ok'] == true) {
                                canClaim = false;
                                final claimed = Map<String, dynamic>.from(
                                  result!,
                                );
                                claim = claimed;
                                alreadyClaimed = true;
                                if (claimed['reward_type']?.toString() ==
                                    'frame') {
                                  message =
                                      'Congratulations! ${claimed['frame_name'] ?? rewardFrame['name']} is now in Store > Frame > Inventory for ${claimed['frame_days'] ?? tier['frame_days']} day(s). Tap Use to equip your animated frame. No Coins were awarded.';
                                } else {
                                  final amount =
                                      int.tryParse(
                                        claimed['coins']?.toString() ?? '',
                                      ) ??
                                      0;
                                  message = claimed['already_claimed'] == true
                                      ? 'This reward was already claimed. Your wallet has been refreshed: ${_formatRocketRewardCoins(amount)} Coins.'
                                      : 'Congratulations! ${_formatRocketRewardCoins(amount)} Coins have been added to your wallet.';
                                }
                              } else if (result?['error']?.toString() ==
                                  'reward_claims_full') {
                                canClaim = false;
                                message =
                                    'All rewards for this Rocket chest have already been claimed.';
                              } else if (result?['error']?.toString() ==
                                  'rocket_target_not_reached') {
                                canClaim = false;
                                message =
                                    'This Rocket target has not been reached yet.';
                              } else {
                                message =
                                    'The reward could not be claimed. Please try again.';
                              }
                            });
                          },
                    child: Text(claiming ? 'CLAIMING…' : 'CLAIM NOW'),
                  ),
                ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text(
                  'CLOSE',
                  style: TextStyle(
                    color: Color(0xFFBFCDF3),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } finally {
      _rocketRewardDialogShowing = false;
    }
  }

  Future<void> _loadRoomGiftRanking() async {
    // Retest-4 fix, 2026-12-10: gated on _roomJoined / _leavingRoom
    // (see _loadRoomMembers).
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final value = await widget.state.backend.roomGiftRanking(
      roomId: widget.room.id,
    );
    if (!mounted || value?['ok'] != true) return;
    final rawRanking = value?['ranking'];
    final nextTotal =
        int.tryParse(value?['lifetime_total']?.toString() ?? '') ?? 0;
    final nextDailyTotal =
        int.tryParse(value?['daily_total']?.toString() ?? '') ?? 0;
    final nextTop = value?['month_top'] is Map
        ? Map<String, dynamic>.from(value?['month_top'] as Map)
        : null;
    final nextTopId = nextTop?['user_id']?.toString() ?? '';
    final currentTopId = roomMonthTopGifter?['user_id']?.toString() ?? '';
    final nextCompleted = _rocketProgressState(
      nextDailyTotal,
    )['completed']!.toInt();
    final wasInitialized = _roomGiftRankingInitialized;
    final previouslyObservedCompleted = _lastObservedRocketCompleted;
    // A smaller daily total than the last poll means IST midnight
    // passed: the new day started and the rocket reset to level 1.
    final dailyReset = nextDailyTotal < roomGiftDailyTotal;

    final nextRanking = rawRanking is List
        ? rawRanking
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
        : <Map<String, dynamic>>[];
    // Smooth room (Mr. Wrong, 2026-12-05): the 3s ranking poll must NOT
    // rebuild the whole room when nothing changed — it used to setState
    // on every poll, making the screen blink.
    final rankingChanged =
        nextTotal > roomGiftLifetimeTotal ||
        nextDailyTotal != roomGiftDailyTotal ||
        nextTopId != currentTopId ||
        nextRanking.toString() != roomGiftRanking.toString() ||
        !_roomGiftRankingInitialized ||
        nextCompleted > _lastObservedRocketCompleted;
    if (!rankingChanged) return;
    setState(() {
      // Lifetime room totals should never move backwards if overlapping API
      // responses return out of order.
      if (nextTotal >= roomGiftLifetimeTotal) {
        roomGiftLifetimeTotal = nextTotal;
      }
      // Daily total is assigned as-is: at IST midnight it drops back
      // to 0, and that drop is the rocket reset to level 1.
      roomGiftDailyTotal = nextDailyTotal;
      if (nextTopId != currentTopId) {
        roomMonthTopGifter = nextTop;
      }
      roomGiftRanking = nextRanking;
      _roomGiftRankingInitialized = true;
      if (dailyReset) {
        // New day: forget yesterday's reached levels so today's climb
        // fires its launch + chest again from level 1.
        _lastObservedRocketCompleted = nextCompleted;
      } else if (nextCompleted > _lastObservedRocketCompleted) {
        _lastObservedRocketCompleted = nextCompleted;
      }
    });

    // Do not fire old milestones on initial room load. A shared guard makes
    // concurrent refreshes launch only once per newly reached stage. After
    // a daily reset, yesterday's levels no longer count: any level reached
    // today (completed > 0) fires again.
    if (wasInitialized &&
        nextCompleted > (dailyReset ? 0 : previouslyObservedCompleted)) {
      final reachedLevel = nextCompleted
          .clamp(1, _rocketStageTargets.length)
          .toInt();
      _showRocketLaunch(reachedLevel);
      // Let the launch animation finish before showing the reward chest.
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 2400), () {
          if (mounted) unawaited(_showRocketRewardChest(reachedLevel));
        }),
      );
    }
  }

  String _compactCharm(int value) {
    if (value >= 1000000000) {
      return '${(value / 1000000000).toStringAsFixed(1)}B';
    }
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(1)}M';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(1)}k';
    }
    return value.toString();
  }

  /// Records charm for a gift receiver while the Charm counter is ON.
  /// Charm = the gift's coin cost (1 coin = 1 charm). Only counts gifts
  /// that arrive while the counter is on (live/current-session counter).
  /// Lucky gifts count only 20% (Mr. Wrong, 2026-12-09) — the caller
  /// already applies the 20% before calling here.
  /// One charm calculation for every gift path (poll, LiveKit live
  /// packet, own send). coin_cost / sent total is already unit x
  /// count; Lucky counts 20% only.
  void _recordCharmForGiftEvent(Map<String, dynamic> event) {
    final receiverId = event['receiver_user_id']?.toString() ?? '';
    final total = (num.tryParse(event['coin_cost']?.toString() ?? '') ?? 0)
        .toInt();
    final category =
        (event['category'] ?? event['gift_category'] ?? event['type'] ?? '')
            .toString()
            .toLowerCase();
    final isLucky =
        event['is_lucky'] == true ||
        event['is_lucky'] == 1 ||
        event['is_lucky']?.toString() == '1' ||
        category == 'lucky';
    _recordCharm(receiverId, isLucky ? total ~/ 5 : total);
  }

  void _recordCharm(String receiverId, int coinCost, {bool coinGift = true}) {
    if (!charmCounterEnabled) return;
    if (charmCounterScope == 'coin' && !coinGift) return;
    if (coinCost <= 0) return;
    final newTotal = (charmCountsByUserId[receiverId] ?? 0) + coinCost;
    setState(() {
      charmCountsByUserId[receiverId] = newTotal;
    });
    // No counting gola (Mr. Wrong, 2026-12-17): the seat heart below
    // the name and the small counting strip carry the count.
  }

  int _charmValueForGift(Map<String, dynamic> gift, int comboCount) {
    final total =
        (int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0) * comboCount;
    final category =
        (gift['category'] ?? gift['gift_category'] ?? gift['type'] ?? '')
            .toString()
            .toLowerCase();
    return category == 'lucky' ? total ~/ 5 : total;
  }

  /// Counting turant (Mr. Wrong, 2026-12-17: "gift ki counting
  /// bohot slow chal rahi hai"): tap ke saath hi seat heart aur
  /// gola bubble badh jata hai, server confirm ka wait nahi.
  /// Server confirm par dobara count nahi hota (charmCounted),
  /// aur send fail ho to rollback ho jata hai — duplicate ya
  /// galat count nahi.
  void _recordOptimisticCharm(
    List<Map<String, dynamic>> gifts,
    List<String> recipientIds,
    int comboCount,
  ) {
    for (final gift in gifts) {
      for (final id in recipientIds) {
        _recordCharm(id, _charmValueForGift(gift, comboCount));
      }
    }
  }

  void _rollbackOptimisticCharm(
    Map<String, dynamic> gift,
    String receiverId,
    int comboCount,
  ) {
    if (!charmCounterEnabled) return;
    final value = _charmValueForGift(gift, comboCount);
    if (value <= 0 || !mounted) return;
    setState(() {
      final next = (charmCountsByUserId[receiverId] ?? 0) - value;
      charmCountsByUserId[receiverId] = next < 0 ? 0 : next;
    });
  }

  String _compactRoomCoins(int value) {
    if (value >= 1000000000) {
      return '${(value / 1000000000).toStringAsFixed(1)}B';
    }
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(1)}M';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(1)}K';
    }
    return value.toString();
  }

  Map<String, num> _rocketProgressState(int total) =>
      calculateRocketProgress(total);

  int get _currentRocketLevel {
    final completed = _rocketProgressState(
      roomGiftDailyTotal,
    )['completed']!.toInt();
    return completed >= _rocketStageTargets.length
        ? _rocketStageTargets.length
        : completed + 1;
  }

  // Rocket icon (Vinay, 2026-11-23): the floating rocket opens the NEW
  // Rocket Room full page directly. The old bottom-sheet panel is gone —
  // "sab new wala dikhna chahiye, old wala nhi".
  Future<void> _openRocketRoom() async {
    await _loadRoomGiftRanking();
    if (!mounted) return;
    unawaited(
      NavGuard.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => RocketRoomPage(
            roomId: widget.room.id,
            roomName: roomName,
            roomNumber: widget.room.roomNumber,
            onlineCount: roomMembers.length,
            lifetimeTotal: roomGiftLifetimeTotal,
            dailyTotal: roomGiftDailyTotal,
            ranking: roomGiftRanking,
            seatMembers: roomMembers,
            currentUserId: widget.state.userId,
            backend: widget.state.backend,
            state: widget.state,
          ),
        ),
      ),
    );
  }

  // Touching the Ranking / total chips opens the room ranking page
  // (Vinay, 2026-11-21): this room only, Day / Week / Month, top 99.
  // The old bottom sheet is replaced by the page.
  Future<void> _showRoomGiftRanking() async {
    await _openRoomGiftRanking();
  }

  /// Room Score List (): opens the score list sheet.
  Future<void> _showRoomScoreList() async {
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * .88,
        child: _RoomScoreListSheet(
          roomId: widget.room.id,
          backend: widget.state.backend,
        ),
      ),
    );
  }

  /// Room information page (Setting -> Room information): cover, ID,
  /// name, level (tap -> Room Score List), country, announcement, mode,
  /// topic, theme, private room, Member List (tap -> Membership Center),
  /// Membership tag, Block list.
  Future<void> _showRoomInformation() async {
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * .85,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const Expanded(
                      child: Text(
                        'Room information',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
                _roomInfoRow(
                  'Room cover',
                  roomThemeId,
                  () => _showRoomThemeStore(),
                ),
                _roomInfoRow(
                  'Room ID',
                  formatPublicUserId(widget.room.roomNumber),
                  null,
                ),
                _roomInfoRow('Room name', roomName, () {
                  Navigator.pop(sheetContext);
                  _openRoomSettings();
                }),
                _roomInfoRow(
                  'Room level',
                  'Lv${(roomGiftLifetimeTotal ~/ 10000000).clamp(0, 30)}',
                  () {
                    Navigator.pop(sheetContext);
                    _showRoomScoreList();
                  },
                ),
                _roomInfoRow('Room country', '-', null),
                _roomInfoRow(
                  'Room announcement',
                  roomAnnouncement ?? 'No announcement',
                  null,
                ),
                _roomInfoRow(
                  'Room mode',
                  roomPartyMode == 'Event hosting mode'
                      ? 'Event Mode'
                      : 'Friends Party',
                  () {
                    Navigator.pop(sheetContext);
                    _showChoosePartyMode();
                  },
                ),
                _roomInfoRow(
                  'Room topic',
                  roomAnnouncement ?? 'No topic',
                  null,
                ),
                _roomInfoRow('Room theme', roomThemeId, () {
                  Navigator.pop(sheetContext);
                  _showRoomThemeStore();
                }),
                SwitchListTile(
                  title: const Text('Password Room'),
                  subtitle: Text(
                    roomLocked
                        ? 'Password${roomLockCode ?? ''}'
                        : 'Anyone can enter',
                  ),
                  value: roomLocked,
                  onChanged: (value) async {
                    Navigator.pop(sheetContext);
                    await _togglePrivateRoom();
                  },
                ),
                _roomInfoRow('Member List', '${roomMembers.length} people', () {
                  Navigator.pop(sheetContext);
                  _showMembershipCenter();
                }),
                _roomInfoRow('Membership tag', 'Member Group', () {
                  Navigator.pop(sheetContext);
                  _showMembershipTag();
                }),
                _roomInfoRow('Block list', 'View blocked users', () {
                  Navigator.pop(sheetContext);
                  _showRoomBlockList();
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _roomInfoRow(String label, String value, VoidCallback? onTap) {
    return ListTile(
      title: Text(label),
      subtitle: Text(value),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }

  /// Membership Center (): Member List / Review application
  /// tabs, search by nickname, join settings (gear), Member Contribution
  /// List (bar chart).
  Future<void> _showMembershipCenter() async {
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: DefaultTabController(
            length: 2,
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .88,
              child: _MembershipCenterSheet(state: this),
            ),
          ),
        ),
      ),
    );
  }

  /// Membership tag page: current tag style + name, remaining changes,
  /// rules (max 15 chars), edit popup.
  Future<void> _showMembershipTag() async {
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    var tagName = prefs.getString('dvx.room.tag.name') ?? 'Member Group';
    var remaining = prefs.getInt('dvx.room.tag.remaining') ?? 1;
    final newName = await NavGuard.showSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 8,
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Membership tag',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Current tag style:',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFD32F2F), Color(0xFFFFD76A)],
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        tagName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Current tag name: $tagName',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_rounded),
                          onPressed: remaining <= 0
                              ? null
                              : () async {
                                  final name = await NavGuard.showDialog<String>(
                                    context: sheetContext,
                                    builder: (dialogContext) {
                                      final editController =
                                          TextEditingController(text: tagName);
                                      return AlertDialog(
                                        title: const Text('Tag name'),
                                        content: TextField(
                                          controller: editController,
                                          maxLength: 15,
                                          decoration: const InputDecoration(
                                            hintText:
                                                'Please enter the tag name of the room',
                                            counterText: '',
                                          ),
                                          onChanged: (_) =>
                                              (dialogContext as Element)
                                                  .markNeedsBuild(),
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(dialogContext),
                                            child: const Text('Cancel'),
                                          ),
                                          FilledButton(
                                            onPressed: () => Navigator.pop(
                                              dialogContext,
                                              editController.text.trim(),
                                            ),
                                            child: const Text('Submit'),
                                          ),
                                        ],
                                      );
                                    },
                                  );
                                  if (name != null && name.isNotEmpty) {
                                    refresh(() {
                                      tagName = name;
                                      remaining -= 1;
                                    });
                                    await prefs.setString(
                                      'dvx.room.tag.name',
                                      name,
                                    );
                                    await prefs.setInt(
                                      'dvx.room.tag.remaining',
                                      remaining,
                                    );
                                  }
                                },
                        ),
                      ],
                    ),
                    Text(
                      'Remaining modifiable times: $remaining',
                      style: const TextStyle(color: TinniPalette.muted),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Rules: the tag name is at most 15 characters. The tag shows only in its own room, only after joining.',
                      style: TextStyle(color: TinniPalette.muted),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => Navigator.pop(sheetContext, tagName),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    if (newName != null && mounted) {
      await prefs.setString('dvx.room.tag.name', newName);
    }
  }

  /// Block list page (): the room's blocked users (room_bans).
  /// Empty state: "There are no blocked users".
  Future<void> _showRoomBlockList() async {
    if (!mounted) return;
    var blocked = await widget.state.backend.roomBlacklist(
      roomId: widget.room.id,
    );
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .7,
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.arrow_back_rounded),
                      ),
                      const Expanded(
                        child: Text(
                          'Block list',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                  Expanded(
                    child: blocked.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'There are no blocked users.\nAfter blocking, the user will be kicked out of the room and prohibited from re-entering the room.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: TinniPalette.muted),
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: blocked.length,
                            itemBuilder: (_, i) {
                              final row = blocked[i];
                              final name =
                                  row['display_name']?.toString() ?? 'User';
                              final userId = row['user_id']?.toString() ?? '';
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundImage:
                                      row['avatar_key']
                                              ?.toString()
                                              .isNotEmpty ==
                                          true
                                      ? NetworkImage(
                                          widget.state.backend.fileUrl(
                                            row['avatar_key'].toString(),
                                          ),
                                          headers:
                                              widget.state.backend.fileHeaders,
                                        )
                                      : null,
                                  child:
                                      row['avatar_key']
                                              ?.toString()
                                              .isNotEmpty ==
                                          true
                                      ? null
                                      : const Icon(Icons.person_rounded),
                                ),
                                title: Text(name),
                                subtitle: Text(
                                  '${row['public_id']?.toString() ?? userId} • ${roomBanExpiryLabel(row)}',
                                ),
                                trailing: TextButton(
                                  onPressed: () async {
                                    final ok = await widget.state.backend
                                        .unblockRoomMember(
                                          roomId: widget.room.id,
                                          targetUserId: userId,
                                        );
                                    if (ok) {
                                      blocked = await widget.state.backend
                                          .roomBlacklist(
                                            roomId: widget.room.id,
                                          );
                                      refresh(() {});
                                    }
                                  },
                                  child: const Text('Unblock'),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Monthly top gifter shown in the header (Vinay, 2026-11-21): the ID
  // disappears the moment the top gifter exits the room, so it only
  // shows while they are among the room members.
  // Kept after the header pill was removed (Vinay, 2026-11-23,
  // permanent) — never-delete rule. The ignore keeps CI green:
  // flutter analyze --no-fatal-infos fails on this unused_element
  // warning, and the getter has no remaining caller.
  // ignore: unused_element
  Map<String, dynamic>? get _monthTopGifterInRoom =>
      monthTopGifterInRoom(roomMonthTopGifter, roomMembers);

  Future<void> _openRoomGiftRanking({String initialPeriod = 'day'}) async {
    if (!mounted) return;
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => RoomGiftRankingScreen(
          roomId: widget.room.id,
          roomName: roomName,
          backend: widget.state.backend,
          initialPeriod: initialPeriod,
        ),
      ),
    );
  }

  Future<void> _loadRoomControls() async {
    // Retest-4 fix, 2026-12-10: gated on _roomJoined / _leavingRoom
    // (see _loadRoomMembers).
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final value = await widget.state.backend.roomControls(
      roomId: widget.room.id,
    );
    if (value == null) return;
    _applyRoomControls(value);
  }

  /// Applies a controls payload to the same state fields
  /// [_loadRoomControls] sets. Shared by the old controls loader and
  /// the combined state loader. The payload must be the controls
  /// endpoint's response shape (with its `ok` field) — the combined
  /// state endpoint embeds it unchanged under `controls`.
  void _applyRoomControls(Map<String, dynamic> value) {
    if (!mounted || value['ok'] != true) return;
    final rawSeatControls = value['seat_controls'];
    final nextLocked = <int>{};
    final nextMuted = <int>{};
    if (rawSeatControls is List) {
      for (final raw in rawSeatControls.whereType<Map>()) {
        final row = Map<String, dynamic>.from(raw);
        final seat = int.tryParse(row['seat_index']?.toString() ?? '');
        if (seat == null) continue;
        if (row['locked'] == true || row['locked']?.toString() == '1') {
          nextLocked.add(seat);
        }
        if (row['room_muted'] == true || row['room_muted']?.toString() == '1') {
          nextMuted.add(seat);
        }
      }
    }
    final rawRequests = value['seat_requests'];
    final rawInvite = value['seat_invite'];
    final nextInvite = rawInvite is Map
        ? Map<String, dynamic>.from(rawInvite)
        : null;
    // Smooth room (Mr. Wrong, 2026-12-05): the 3s controls poll must NOT
    // rebuild the whole room when nothing changed — it used to setState
    // on every poll, making the screen blink.
    final nextMicMode = value['mic_mode']?.toString() == 'apply'
        ? 'apply'
        : 'free';
    final nextPublicScreen = value['public_screen_enabled'] != false;
    final nextVipOnly = int.tryParse(value['vip_only']?.toString() ?? '') ?? 0;
    final nextChatBanned = value['chat_banned'] == true;
    final nextRequests = rawRequests is List
        ? rawRequests
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
        : <Map<String, dynamic>>[];
    final controlsChanged =
        nextMicMode != roomMicMode ||
        nextPublicScreen != publicScreenEnabled ||
        nextVipOnly != roomVipOnly ||
        nextChatBanned != chatBanned ||
        nextLocked.length != lockedSeats.length ||
        !lockedSeats.containsAll(nextLocked) ||
        nextMuted.length != roomMutedSeats.length ||
        !roomMutedSeats.containsAll(nextMuted) ||
        nextRequests.toString() != seatRequests.toString() ||
        (nextInvite?.toString() ?? '') != (pendingSeatInvite?.toString() ?? '');
    if (controlsChanged) {
      setState(() {
        roomMicMode = nextMicMode;
        publicScreenEnabled = nextPublicScreen;
        roomVipOnly = nextVipOnly;
        chatBanned = nextChatBanned;
        lockedSeats
          ..clear()
          ..addAll(nextLocked);
        roomMutedSeats
          ..clear()
          ..addAll(nextMuted);
        seatRequests = nextRequests;
        pendingSeatInvite = nextInvite;
      });
    }
    if (nextInvite != null && !seatInviteDialogVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_maybeShowSeatInvite());
      });
    }
  }

  Future<void> _maybeShowSeatInvite() async {
    final invite = pendingSeatInvite;
    if (invite == null || seatInviteDialogVisible || !mounted) return;
    final seat = int.tryParse(invite['seat_index']?.toString() ?? '') ?? 0;
    final inviter = invite['invited_by_name']?.toString().trim();
    seatInviteDialogVisible = true;
    final accepted = await NavGuard.showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Seat Invite'),
        content: Text(
          '${inviter == null || inviter.isEmpty ? 'Owner/Admin' : inviter} invites you to Seat No. ${seat + 1}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Reject'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.mic_rounded),
            label: const Text('Accept'),
          ),
        ],
      ),
    );
    if (mounted) {
      final result = await widget.state.backend.setRoomControl(
        roomId: widget.room.id,
        userId: widget.state.userId,
        action: 'seat_invite_respond',
        accepted: accepted == true,
      );
      if (result?['ok'] == true && accepted == true) {
        await _loadRoomMembers();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Joined Seat ${seat + 1}')));
      } else if (accepted == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not join Seat ${seat + 1}')),
        );
      }
    }
    seatInviteDialogVisible = false;
    if (mounted) await _loadRoomControls();
  }

  Future<void> _loadRoomSettings() async {
    // Retest-4 fix, 2026-12-10: gated on _roomJoined / _leavingRoom
    // (see _loadRoomMembers) — the settings endpoint 403s without a
    // membership row.
    if (!_roomJoined || _leavingRoom || !widget.state.backendConnected) {
      return;
    }
    final value = await widget.state.backend.roomSettings(
      roomId: widget.room.id,
    );
    final settings = value?['settings'];
    if (!mounted || settings is! Map) return;
    _applyRoomSettings(Map<String, dynamic>.from(settings));
  }

  /// Applies a settings map to the same state fields [_loadRoomSettings]
  /// sets (name, seats, lock, theme/background, room DP, PK,
  /// announcement, welcome image). Shared by the old settings loader
  /// and the combined state loader so both paths render identically.
  void _applyRoomSettings(Map<String, dynamic> settings) {
    if (!mounted) return;
    // Smooth room (Mr. Wrong, 2026-12-05): the 6s settings poll must NOT
    // rebuild the whole room when nothing changed — it used to setState
    // on every poll, making the screen blink.
    final settingsPayload = settings.toString();
    if (settingsPayload == _lastRoomSettingsPayload) return;
    _lastRoomSettingsPayload = settingsPayload;
    setState(() {
      roomName = settings['name']?.toString() ?? roomName;
      roomSeatCount =
          int.tryParse(settings['seat_count']?.toString() ?? '') ??
          roomSeatCount;
      roomLocked =
          settings['locked'] == true || settings['locked']?.toString() == '1';
      roomPasswordSet =
          settings['lock_password_set'] == true ||
          settings['lock_password_set']?.toString() == '1';
      final lockCode = settings['lock_code']?.toString().trim() ?? '';
      roomLockCode = lockCode.isEmpty ? null : lockCode;
      // Server 'dark' never overwrites the local theme (Mr. Wrong, 2026-12-08:
      // dragon/official theme must stay; stored 'dark' is only the old default
      // for rooms created before it became the default. An explicit 'dark'
      // choice still works because applyRoomTheme sets roomThemeId locally.)
      final serverThemeId = settings['theme_id']?.toString();
      if (serverThemeId != null &&
          serverThemeId.isNotEmpty &&
          serverThemeId != 'dark') {
        roomThemeId = serverThemeId;
      }
      final themeAsset = settings['theme_asset_key']?.toString().trim() ?? '';
      roomThemeAssetKey = themeAsset.isEmpty ? null : themeAsset;
      roomSeatThemeId =
          settings['seat_theme_id']?.toString() ?? roomSeatThemeId;
      roomPartyMode = settings['party_mode']?.toString() ?? roomPartyMode;
      roomMode = settings['room_mode']?.toString() ?? roomMode;
      final avatarKey = settings['avatar_key']?.toString().trim() ?? '';
      if (avatarKey.isNotEmpty) roomAvatarKey = avatarKey;
      groupPkEnabled =
          settings['group_pk_enabled'] == true ||
          settings['group_pk_enabled']?.toString() == '1';
      final text = settings['announcement']?.toString().trim() ?? '';
      roomAnnouncement = text.isEmpty ? null : text;
      final welcomeKey = settings['welcome_image_key']?.toString().trim() ?? '';
      roomWelcomeImageKey = welcomeKey.isEmpty ? null : welcomeKey;
      nameRewardClaimed =
          settings['name_reward_claimed'] == true ||
          settings['name_reward_claimed']?.toString() == '1';
      announcementRewardClaimed =
          settings['announcement_reward_claimed'] == true ||
          settings['announcement_reward_claimed']?.toString() == '1';
    });
  }

  Future<void> _openRoomSettings() async {
    if (!isRoomHost) return;
    final name = TextEditingController(text: roomName);
    final announcement = TextEditingController(text: roomAnnouncement ?? '');
    final seatOptions = <int>[for (var count = 8; count <= 42; count++) count];
    if (!seatOptions.contains(roomSeatCount)) seatOptions.add(roomSeatCount);
    seatOptions.sort();
    var seatCount = seatOptions.contains(roomSeatCount)
        ? roomSeatCount
        : seatOptions.last;
    var locked = roomLocked;
    var themeId = roomThemeId;
    var partyMode = roomPartyMode;
    var selectedRoomMode = roomMode;
    var pkEnabled = groupPkEnabled;
    var welcomeImageKey = roomWelcomeImageKey ?? '';
    var welcomeUploading = false;
    final result = await NavGuard.showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Room settings'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  maxLength: 20,
                  decoration: const InputDecoration(labelText: 'Room name'),
                ),
                DropdownButtonFormField<int>(
                  value: seatCount,
                  decoration: const InputDecoration(labelText: 'Seat capacity'),
                  items: seatOptions
                      .map(
                        (count) => DropdownMenuItem(
                          value: count,
                          child: Text('$count seats'),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() => seatCount = value);
                  },
                ),
                DropdownButtonFormField<String>(
                  value: selectedRoomMode,
                  decoration: const InputDecoration(
                    labelText: 'Room type',
                    helperText: 'Voice, Game or Live mode',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'voice', child: Text('Voice Room')),
                    DropdownMenuItem(value: 'game', child: Text('Game Room')),
                    DropdownMenuItem(value: 'live', child: Text('Live Room')),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selectedRoomMode = value);
                    }
                  },
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: partyMode,
                  decoration: const InputDecoration(labelText: 'Party mode'),
                  items: const [
                    DropdownMenuItem(
                      value: 'Friends-making Party',
                      child: Text('Friends Party'),
                    ),
                    DropdownMenuItem(
                      value: 'Event hosting mode',
                      child: Text('Event Mode'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => partyMode = value);
                  },
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Password Room'),
                  value: locked,
                  onChanged: (value) => setDialogState(() => locked = value),
                ),
                if (locked)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      roomLockCode == null
                          ? 'Password will be generated after Save'
                          : 'Password$roomLockCode',
                      style: const TextStyle(
                        color: TinniPalette.gold,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(height: 8),
                TextField(
                  controller: announcement,
                  maxLength: 200,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Room owner greeting',
                    hintText:
                        'Your welcome message; official terms cannot be edited',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed:
                      !widget.state.hasVipPrivilege('picture_welcome') ||
                          welcomeUploading
                      ? null
                      : () async {
                          final file = await ImagePicker().pickImage(
                            source: ImageSource.gallery,
                            imageQuality: 82,
                            maxWidth: 1440,
                            maxHeight: 1440,
                          );
                          if (file == null || !dialogContext.mounted) return;
                          final ext = file.name.split('.').last.toLowerCase();
                          final contentType = switch (ext) {
                            'jpg' || 'jpeg' => 'image/jpeg',
                            'png' => 'image/png',
                            'webp' => 'image/webp',
                            _ => null,
                          };
                          if (contentType == null) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Choose a JPG, PNG or WebP image.',
                                ),
                              ),
                            );
                            return;
                          }
                          setDialogState(() => welcomeUploading = true);
                          try {
                            final normalizedExt = ext == 'jpeg' ? 'jpg' : ext;
                            final key = await widget.state.backend.uploadImage(
                              key:
                                  'users/${widget.state.userId}/welcome-${widget.room.id}-${DateTime.now().microsecondsSinceEpoch}.$normalizedExt',
                              bytes: await file.readAsBytes(),
                              contentType: contentType,
                            );
                            if (key == null) throw StateError('upload_failed');
                            if (dialogContext.mounted)
                              setDialogState(() => welcomeImageKey = key);
                          } catch (_) {
                            if (context.mounted)
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Picture welcome could not be uploaded.',
                                  ),
                                ),
                              );
                          } finally {
                            if (dialogContext.mounted)
                              setDialogState(() => welcomeUploading = false);
                          }
                        },
                  icon: welcomeUploading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.add_photo_alternate_rounded),
                  label: Text(
                    welcomeImageKey.isEmpty
                        ? 'Set picture welcome (VIP5)'
                        : 'Change picture welcome',
                  ),
                ),
                if (!widget.state.hasVipPrivilege('picture_welcome'))
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Requires active VIP5 or above',
                      style: TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ),
                if (welcomeImageKey.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () =>
                          setDialogState(() => welcomeImageKey = ''),
                      icon: const Icon(Icons.delete_outline_rounded),
                      label: const Text('Remove welcome picture'),
                    ),
                  ),
                DropdownButtonFormField<String>(
                  value: themeId,
                  decoration: InputDecoration(
                    labelText: 'Room theme (visible to everyone)',
                    helperText: widget.state.hasVipPrivilege('room_background')
                        ? 'VIP room background unlocked'
                        : 'VIP3 unlocks custom room backgrounds',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'official', child: Text('Dragon')),
                    DropdownMenuItem(value: 'dark', child: Text('Dark')),
                    DropdownMenuItem(
                      value: 'midnight',
                      child: Text('Midnight'),
                    ),
                    DropdownMenuItem(value: 'rose', child: Text('Rose')),
                    DropdownMenuItem(value: 'forest', child: Text('Forest')),
                    DropdownMenuItem(value: 'gold', child: Text('Gold')),
                  ],
                  onChanged: widget.state.hasVipPrivilege('room_background')
                      ? (value) {
                          if (value != null)
                            setDialogState(() => themeId = value);
                        }
                      : null,
                ),
                const SizedBox(height: 6),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.block_rounded),
                  title: const Text('Block List'),
                  subtitle: const Text('Users blocked from this room'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.pop(dialogContext);
                    Future<void>.delayed(
                      const Duration(milliseconds: 220),
                      _showRoomBlacklist,
                    );
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable Group PK mode'),
                  subtitle: const Text('Shared room mode indicator'),
                  value: pkEnabled,
                  onChanged: (value) => setDialogState(() => pkEnabled = value),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _showRoomInformation();
              },
              child: const Text('Room information'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext, {
                  'name': name.text.trim(),
                  'seat_count': seatCount,
                  'locked': locked,
                  'announcement': announcement.text.trim(),
                  'theme_id': themeId,
                  'party_mode': partyMode,
                  'room_mode': selectedRoomMode,
                  'group_pk_enabled': pkEnabled,
                  'welcome_image_key': welcomeImageKey,
                });
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    announcement.dispose();
    if (result == null || !mounted) return;
    final saved = await widget.state.backend.saveRoomSettingsResult(
      roomId: widget.room.id,
      userId: widget.state.userId,
      name: result['name'] as String,
      seatCount: result['seat_count'] as int,
      locked: result['locked'] as bool,
      announcement: result['announcement'] as String,
      themeId: result['theme_id'] as String,
      partyMode: result['party_mode'] as String,
      roomMode: result['room_mode'] as String,
      groupPkEnabled: result['group_pk_enabled'] as bool,
      welcomeImageKey: result['welcome_image_key'] as String,
      seatThemeId: roomSeatThemeId,
    );
    final ok = saved?['ok'] == true;
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Room settings could not be saved')),
      );
      return;
    }
    final savedRoomMode = result['room_mode'] as String;
    if (savedRoomMode != 'live' && cameraPublished && rtc != null) {
      try {
        await rtc?.setCameraPublished(false);
        if (mounted) {
          setState(() {
            cameraPublished = false;
          });
        }
      } catch (_) {}
    }
    if (!mounted) return;
    final wasLocked = roomLocked;
    setState(() {
      roomName = result['name'] as String;
      roomSeatCount = result['seat_count'] as int;
      roomLocked = result['locked'] as bool;
      roomPasswordSet = roomLocked;
      final savedSettings = saved?['settings'];
      final savedCode = savedSettings is Map
          ? savedSettings['lock_code']?.toString().trim() ?? ''
          : '';
      roomLockCode = roomLocked && savedCode.isNotEmpty ? savedCode : null;
      roomThemeId = result['theme_id'] as String;
      roomPartyMode = result['party_mode'] as String;
      roomMode = savedRoomMode;
      groupPkEnabled = result['group_pk_enabled'] as bool;
      final welcomeKey = result['welcome_image_key'] as String;
      roomWelcomeImageKey = welcomeKey.isEmpty ? null : welcomeKey;
      final text = result['announcement'] as String;
      roomAnnouncement = text.isEmpty ? null : text;
    });
    // toast after a room edit saves.
    _showRoomToast('Edited successfully');
    if (wasLocked != roomLocked) {
      await _showPasswordRoomPopup(roomLocked);
      if (!mounted) return;
    }
    // Room onboarding rewards (one-time, owner only): "Change room name
    // once" +10800 coins, "Set room announcements of >= 20 words"
    // +16200 coins.
    if (isRoomHost) {
      if (!nameRewardClaimed) {
        final claimed = await widget.state.backend.claimRoomReward(
          roomId: widget.room.id,
          type: 'room_name',
        );
        if (claimed?['ok'] == true && mounted) {
          setState(() => nameRewardClaimed = true);
          unawaited(widget.state.refreshWallet());
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('+10800 coins — room name set!')),
          );
        }
      }
      final words = (result['announcement'] as String)
          .trim()
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .length;
      if (!announcementRewardClaimed && words >= 20) {
        final claimed = await widget.state.backend.claimRoomReward(
          roomId: widget.room.id,
          type: 'announcement',
        );
        if (claimed?['ok'] == true && mounted) {
          setState(() => announcementRewardClaimed = true);
          unawaited(widget.state.refreshWallet());
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('+16200 coins — announcement set!')),
          );
        }
      }
    }
    await widget.state.refreshRooms();
  }

  // ignore: unused_element
  Future<void> _showRoomRules() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(builder: (_) => const LegalPolicyScreen()),
    );
  }

  Future<void> _pickRoomAvatar() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (file == null) return;
    final ext = file.name.split('.').last.toLowerCase();
    final type = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'jpg' || 'jpeg' => 'image/jpeg',
      _ => null,
    };
    if (type == null) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a JPG, PNG or WebP image')),
        );
      return;
    }
    final key = await widget.state.backend.uploadImage(
      key:
          'rooms/${widget.room.id}/avatar-${DateTime.now().microsecondsSinceEpoch}.${ext == 'jpeg' ? 'jpg' : ext}',
      bytes: await file.readAsBytes(),
      contentType: type,
    );
    if (key == null ||
        !await widget.state.backend.setRoomAvatar(
          roomId: widget.room.id,
          userId: widget.state.userId,
          avatarKey: key,
        )) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Room photo could not be saved')),
        );
      return;
    }
    if (!mounted) return;
    setState(() => roomAvatarKey = key);
    widget.state.setRoomAvatarKey(widget.room.id, key);
  }

  Future<String?> _promptRoomPassword({bool invalid = false}) async {
    final controller = TextEditingController();
    final result = await NavGuard.showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Locked room'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(4),
          ],
          maxLength: 4,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: '4-digit password',
            counterText: '',
            errorText: invalid ? 'Wrong password' : null,
          ),
          onSubmitted: (value) {
            if (RegExp(r'^\d{4}$').hasMatch(value.trim())) {
              Navigator.pop(dialogContext, value.trim());
            }
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (RegExp(r'^\d{4}$').hasMatch(value)) {
                Navigator.pop(dialogContext, value);
              }
            },
            child: const Text('Enter room'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<bool> _ensureRoomVoicePermission({bool request = true}) async {
    var granted = await roomPermissions.hasVoiceRoomPermissions();
    if (!granted && request) {
      granted = await roomPermissions.requestVoiceRoomPermissions();
    }
    if (granted && !roomForegroundServiceStarted) {
      final started = await roomForegroundService.start();
      if (mounted) {
        setState(() => roomForegroundServiceStarted = started);
      } else {
        roomForegroundServiceStarted = started;
      }
    }
    return granted;
  }

  /// Whether a failed join is worth retrying (retest-2 fix, 2026-12-10).
  /// A null result (transport failure / timeout / D1-overload 500) and a
  /// server error caused by D1 overload are transient — the membership
  /// row may simply not exist yet. Definitive errors (room_blocked,
  /// room_not_found, room_banned, room_password_*, room_kicked, etc.)
  /// are never retried; decideRoomRemoval handles those.
  bool _isTransientJoinError(Map<String, dynamic>? result) {
    if (result == null) return true;
    final error = result['error'];
    if (error is! String) return false;
    return error == 'session_policy_check_failed' ||
        error.startsWith('D1_ERROR') ||
        error.contains('overloaded') ||
        error.contains('D1 DB is overloaded');
  }

  Future<void> _connectVoice() async {
    if (!await _ensureLegalAgreement()) return;
    // Speed (2026-12-15): mic permission join ke SAATH parallel --
    // pehle join+loaders ke baad serial chalta tha, voice late aati thi.
    final voicePermissionFuture = _ensureRoomVoicePermission(request: true);
    if (widget.state.backendConnected) {
      // Retest fix, 2026-12-10 (extended retest-2, 2026-12-10): a
      // transient join failure used to exit the room at once as "This
      // room is unavailable", and every poll after it then 403d (42x
      // room_membership_required) because no membership row existed.
      // Retry a null result OR a transient error body (D1 overload
      // 503 / session_policy_check_failed) a few times with growing
      // backoff before giving up; definitive server errors are never
      // retried. (The "server heals a missed join lazily" note from
      // retest-1 was removed with the server-side lazy re-join
      // revert — client retry is the only healing layer now.)
      Map<String, dynamic>? joined;
      const backoff = [1500, 2000, 2500, 3000];
      for (var attempt = 0; attempt < 5; attempt++) {
        joined = await widget.state.backend.joinRoomResult(
          roomId: widget.room.id,
          userId: widget.state.userId,
          displayName: widget.state.displayName,
        );
        if (!_isTransientJoinError(joined) || !mounted) break;
        if (attempt < 4) {
          await Future.delayed(Duration(milliseconds: backoff[attempt]));
        }
      }
      var invalidPassword = false;
      while (mounted &&
          joined?['ok'] != true &&
          (joined?['error'] == 'room_password_required' ||
              joined?['error'] == 'room_password_invalid')) {
        final password = await _promptRoomPassword(invalid: invalidPassword);
        if (password == null || !mounted) {
          Navigator.of(context).pop();
          return;
        }
        joined = await widget.state.backend.joinRoomResult(
          roomId: widget.room.id,
          userId: widget.state.userId,
          displayName: widget.state.displayName,
          password: password,
        );
        invalidPassword = joined?['error'] == 'room_password_invalid';
      }
      if (joined?['ok'] != true) {
        if (mounted) {
          final error = joined?['error']?.toString() ?? '';
          final message = error == 'room_blocked'
              ? 'You are blocked from this room'
              : error == 'room_country_mismatch'
              ? 'Only rooms from your selected country are available'
              : error == 'room_locked'
              ? 'This locked room has no usable password yet'
              : error == 'room_vip_only'
              ? widget.room.vipOnlyLevel > 0
                    ? 'This room is for VIP${widget.room.vipOnlyLevel}+ members'
                    : 'This room is for VIP members'
              : 'This room is unavailable';
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message)));
          Navigator.of(context).pop();
        }
        return;
      }
      // Retest-4 fix, 2026-12-10: the membership row exists now —
      // open the room polls (they were gated on this flag) and fire
      // the first load of each area. A join_pending approval is not
      // a membership yet, so the polls stay gated until the approval
      // lands and the room is re-joined.
      if (joined?['join_pending'] != true) {
        _roomJoined = true;
        unawaited(_loadRoomMembers());
        unawaited(_loadRoomControls());
        unawaited(_loadRoomGiftRanking());
        unawaited(_loadRoomMessages());
        unawaited(_loadRoomGiftEvents());
      }
      // Speed (2026-12-15): settings/ID level voice ko block nahi
      // karenge -- peeche parallel load honge, voice turant judegi.
      unawaited(_loadRoomSettings());
      unawaited(widget.state.refreshIdLevel(notify: false));
    }

    final voicePermissionGranted = await voicePermissionFuture;
    if (!voicePermissionGranted && mounted) {
      setState(() {
        voiceStatus = 'Listen-only • allow microphone for voice';
      });
    }

    final token = widget.state.sessionToken;
    RtcAdapter candidate;

    if (widget.state.backendConnected &&
        token != null &&
        token.isNotEmpty &&
        BackendApi.origin.isNotEmpty) {
      candidate = createVoiceAdapter(
        apiBase: Uri.parse(BackendApi.origin),
        channelType: 'party',
        deviceKey: BackendApi.deviceKey ?? '',
      );
    } else {
      candidate = LocalRtcAdapter();
    }

    try {
      await candidate.join(
        widget.room.id,
        widget.state.userId,
        authToken: token,
      );
      rtc = candidate;
      if (candidate is LiveKitRtcAdapter) {
        _bindLiveKitEvents(candidate);
      }
      if (!mounted) return;
      setState(() {
        voiceStatus = !voicePermissionGranted
            ? 'Listening • microphone permission needed'
            : candidate is LiveKitRtcAdapter
            ? 'Voice connected'
            : 'Local voice mode';
      });
    } catch (_) {
      if (candidate is LiveKitRtcAdapter) {
        candidate.dispose();
      }
      final fallback = LocalRtcAdapter();
      await fallback.join(widget.room.id, widget.state.userId);
      rtc = fallback;
      if (!mounted) return;
      setState(() => voiceStatus = 'Voice setup required');
    }
  }

  Future<void> _handleLiveGiftEvent(
    Map<String, dynamic> packet, {
    required String senderIdentity,
  }) async {
    if (!mounted || packet['type'] != 'gift') return;
    final eventId = packet['id']?.toString() ?? '';
    if (eventId.isEmpty || _seenGiftEventIds.contains(eventId)) return;
    // LiveKit identity is the authenticated VybeD user ID.
    // Do not trust media metadata sent by a client: resolve the event from D1.
    final claimedSender = packet['sender_user_id']?.toString() ?? '';
    if (senderIdentity.isEmpty || claimedSender != senderIdentity) return;
    final verifiedEvents = await widget.state.backend.roomGiftEvents(
      roomId: widget.room.id,
      after: 0,
      eventId: eventId,
    );
    if (!mounted) return;
    Map<String, dynamic>? verified;
    for (final candidate in verifiedEvents) {
      if (candidate['id']?.toString() == eventId &&
          candidate['sender_user_id']?.toString() == senderIdentity) {
        verified = candidate;
        break;
      }
    }
    if (verified == null || !_seenGiftEventIds.add(eventId)) return;
    // This path marks the event seen, so the poll path will skip it;
    // calculate the seat heart here or it never counts.
    _recordCharmForGiftEvent(verified);
    // Capture the promoted non-null event before entering the async queue
    // callback; Dart cannot preserve nullable promotion across closures.
    final verifiedEvent = verified;
    final receiverId = verifiedEvent['receiver_user_id']?.toString() ?? '';
    if (receiverId.isEmpty) return;
    // Gift combo (Vinay, 2026-11-21): a counted event shows "xN" for
    // everyone in the room, not just the sender.
    final giftCount =
        (int.tryParse(verifiedEvent['count']?.toString() ?? '') ?? 1).clamp(
          1,
          7777,
        );
    final gift = <String, dynamic>{
      'id': verifiedEvent['gift_id']?.toString() ?? '',
      'name': giftCount > 1
          ? '${verifiedEvent['gift_name']?.toString() ?? 'Gift'} x$giftCount'
          : (verifiedEvent['gift_name']?.toString() ?? 'Gift'),
      'emoji': '',
      'coin_cost': verifiedEvent['coin_cost'] ?? 0,
      'coin_cost_total': verifiedEvent['coin_cost'] ?? 0,
      'count': giftCount,
      'is_lucky': verifiedEvent['is_lucky'],
      'category': verifiedEvent['category'] ?? verifiedEvent['gift_category'],
      'lucky_multiplier': verifiedEvent['lucky_multiplier'],
      'lucky_win_coins': verifiedEvent['lucky_win_coins'],
      'video_key': verifiedEvent['video_key']?.toString() ?? '',
      'glb_key': verifiedEvent['glb_key']?.toString() ?? '',
      'svga_key': verifiedEvent['svga_key']?.toString() ?? '',
      'asset_key': verifiedEvent['asset_key']?.toString() ?? '',
    };
    final senderName = verifiedEvent['sender_name']?.toString() ?? 'User';
    final receiverName = verifiedEvent['receiver_name']?.toString() ?? 'User';
    // Jeevant parallel: no playback queue (see poll path).
    final videoKey = gift['video_key']?.toString() ?? '';
    final glbKey = gift['glb_key']?.toString() ?? '';
    final svgaKey = gift['svga_key']?.toString() ?? '';
    // Dragon gifts skip the full-screen SVGA dialog (Vinay,
    // 2026-11-22): they fly in the screen centre, then to the DP.
    // Block gift effects ON: every gift shows SIMPLE, no full-screen.
    if (!blockGiftEffects && svgaKey.isNotEmpty && !_isDragonGift(gift)) {
      unawaited(
        _playGiftSvga(
          gift,
          receiverId: receiverId,
          svgaKey: svgaKey,
          senderName: senderName,
          senderId: senderIdentity,
          receiverName: receiverName,
        ),
      );
    } else if (!blockGiftEffects && videoKey.isNotEmpty) {
      unawaited(
        _playGiftVideo(
          gift,
          receiverId: receiverId,
          videoKey: videoKey,
          senderName: senderName,
          senderId: senderIdentity,
          receiverName: receiverName,
        ),
      );
    } else if (!blockGiftEffects && glbKey.isNotEmpty) {
      unawaited(
        _playGiftGlb(
          gift,
          receiverId: receiverId,
          glbKey: glbKey,
          senderId: senderIdentity,
          senderName: senderName,
          receiverName: receiverName,
        ),
      );
    } else {
      _playGiftEffect(
        gift,
        receiverId: receiverId,
        senderId: senderIdentity,
        senderName: senderName,
        receiverName: receiverName,
      );
    }
    // Lucky win announcement (Vinay, 2026-11-22): a win on this
    // gift is announced to the room when the gift plays.
    _showLuckyWinAnnouncement(
      verifiedEvent,
      senderName,
      gift['name']?.toString() ?? 'Gift',
      receiverName,
    );
  }

  void _bindLiveKitEvents(LiveKitRtcAdapter adapter) {
    _unbindLiveKitEvents();
    void refreshMedia() {
      if (mounted) setState(() {});
    }

    _rtcMediaListener = refreshMedia;
    adapter.mediaRevisionListenable.addListener(refreshMedia);
    _rtcGiftSubscription = adapter.giftEvents.listen((event) {
      if (event.packet['type'] != 'gift') return;
      unawaited(
        _handleLiveGiftEvent(
          event.packet,
          senderIdentity: event.senderIdentity,
        ),
      );
    });
  }

  void _unbindLiveKitEvents() {
    final adapter = rtc;
    final listener = _rtcMediaListener;
    if (adapter is LiveKitRtcAdapter && listener != null) {
      adapter.mediaRevisionListenable.removeListener(listener);
    }
    _rtcMediaListener = null;
    final subscription = _rtcGiftSubscription;
    _rtcGiftSubscription = null;
    if (subscription != null) unawaited(subscription.cancel());
  }

  Future<void> _toggleSpeaker() async {
    final adapter = rtc;
    if (adapter is! LiveKitRtcAdapter) {
      return;
    }
    final next = !speakerphoneOn;
    try {
      await adapter.setSpeakerphoneOn(next);
      if (mounted) setState(() => speakerphoneOn = next);
    } catch (_) {}
  }

  Future<void> _toggleCamera() async {
    if (mySeat == null) return;
    final adapter = rtc;
    if (adapter is! LiveKitRtcAdapter) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Video is not available here')),
      );
      return;
    }

    final enable = !cameraPublished;
    try {
      await adapter.setCameraPublished(enable);
      if (!mounted) return;
      setState(() => cameraPublished = enable);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enable
                ? 'Camera could not turn on. Try again.'
                : 'Camera could not turn off. Try again.',
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final rocketOverlay = _rocketLaunchOverlay;
    _rocketLaunchOverlay = null;
    if (rocketOverlay != null) {
      rocketOverlay.remove();
      rocketOverlay.dispose();
    }
    _giftComboHideTimer?.cancel();
    for (final e in _jeevantEffects) {
      (e['timer'] as Timer?)?.cancel();
    }
    _jeevantEffects.clear();
    roomPollTimer?.cancel();
    _rulesBannerTimer?.cancel();
    _familyTaskTimer?.cancel();
    // Live socket: leaving the room drops this screen's handlers; the
    // socket closes only when no screen listens any more.
    unawaited(
      LiveSocket.instance.disconnect('room:${widget.room.id}', _onLiveEvent),
    );
    unawaited(
      LiveSocket.instance.disconnect(
        'user:${widget.state.userId}',
        _onLiveEvent,
      ),
    );
    unawaited(_disconnectGameLive());
    arrivalEffectTimer?.cancel();
    for (final e in _giftEffects) {
      (e['timer'] as Timer?)?.cancel();
    }
    _giftEffects.clear();
    _topBannerTimer?.cancel();
    _roomEventsAutoSlideTimer?.cancel();
    _roomEventsPageController.dispose();
    for (final timer in seatReactionTimers.values) {
      timer.cancel();
    }
    seatReactionTimers.clear();
    for (final timer in seatPandaEmoteTimers.values) {
      timer.cancel();
    }
    seatPandaEmoteTimers.clear();
    _silentSpeakingLevels.dispose();
    roomChatController.removeListener(_onRoomChatTextChanged);
    _roomChatFocusNode.removeListener(_onRoomChatFocusChanged);
    _roomChatFocusNode.dispose();
    roomChatController.dispose();
    roomChatScrollController.dispose();
    unawaited(roomMusic.dispose());
    _unbindLiveKitEvents();
    unawaited(roomForegroundService.stop());
    roomForegroundServiceStarted = false;
    final current = rtc;
    if (current != null) {
      unawaited(
        current.leave().whenComplete(() {
          if (current is LiveKitRtcAdapter) {
            current.dispose();
          } else if (current is LocalRtcAdapter) {
            current.dispose();
          }
        }),
      );
    }
    super.dispose();
  }

  bool _seatMemberIsAdmin(Map<String, dynamic>? member) {
    if (member == null) return false;
    return member['is_admin'] == true || member['is_admin']?.toString() == '1';
  }

  bool _canModerateSeatMember(Map<String, dynamic>? member) {
    if (!isRoomAdmin || member == null) return false;
    final userId = member['user_id']?.toString() ?? '';
    if (userId.isEmpty || userId == widget.state.userId) return false;
    if (isRoomHost) return true;
    if (userId == widget.room.ownerUserId) return false;
    return !_seatMemberIsAdmin(member);
  }

  Future<bool> _leaveMySeat() async {
    final currentSeat = mySeat;
    if (currentSeat == null) return true;

    if (widget.state.backendConnected) {
      final ok = await widget.state.backend.setSeat(
        roomId: widget.room.id,
        userId: widget.state.userId,
        seatIndex: null,
        micMuted: true,
      );
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not leave this seat')),
          );
        }
        return false;
      }
    }

    await roomMusic.stopForSeatDown(widget.state.userId);
    if (!muted) {
      try {
        await rtc?.setMicPublished(false);
      } catch (_) {
        // The mic adapter throws when not joined (StateError); a throw
        // here must not abort the seat-down flow (it also backs the
        // admin "Take Seat" path via _takeSeatDirect).
      }
    }
    if (cameraPublished) {
      await rtc?.setCameraPublished(false);
    }
    if (!mounted) return true;
    setState(() {
      mySeat = null;
      muted = true;
      cameraPublished = false;
    });
    unawaited(_loadRoomMembers());
    unawaited(_loadRoomControls());
    return true;
  }

  // Own-seat profile card — video wala card (Mr. Wrong, 2026-12-05:
  // "Same aisa dikhna chahiye" + "VIP wali animation bhi show honi
  // chahiye"). Tapping my own seat opens my profile card exactly like
  // the reference app: DP, name + flag, UID + level + Member Group,
  // badges, VIP box, and at the bottom "Leave the microphone" +
  // "Send gifts". The VIP animation plays behind the card (same
  // ProfileCardAnimBackground as the seat profile card).
  Future<void> _showMySeatLeavePanel() async {
    if (mySeat == null || !mounted) return;
    final myId = widget.state.userId;
    // Open-first data: a stalled call must never strand the tap with
    // no feedback — 15s timeout, then the panel opens on the cached
    // profile (fallbacks below) instead of hanging.
    final values =
        await Future.wait<Object?>([
              widget.state.backend.userProfile(
                userId: myId,
                recordVisit: false,
              ),
              widget.state.backend.idLevelStatus(userId: myId),
              widget.state.backend.medals(userId: myId),
            ])
            .timeout(
              const Duration(seconds: 15),
              onTimeout: () => const <Object?>[null, null, null],
            )
            .catchError((_) => const <Object?>[null, null, null]);
    if (!mounted) return;

    final profileResponse = values[0] is Map ? values[0] as Map : null;
    final rawUser = profileResponse?['user'];
    final profile = rawUser is Map
        ? Map<String, dynamic>.from(rawUser)
        : <String, dynamic>{
            'id': myId,
            // 2026-12-09: the fallback used to omit public_id, so the
            // card showed "UID:—" whenever the profile fetch stalled.
            'public_id': widget.state.publicId,
            'display_name': widget.state.displayName,
            'avatar_key': widget.state.avatarKey,
          };
    final levelResponse = values[1] is Map ? values[1] as Map : null;
    final idLevel = levelResponse?['level'] is Map
        ? Map<String, dynamic>.from(levelResponse!['level'] as Map)
        : <String, dynamic>{};
    final medals = values[2] is List
        ? (values[2] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
        : <Map<String, dynamic>>[];

    final name = profile['display_name']?.toString().trim().isNotEmpty == true
        ? profile['display_name']!.toString().trim()
        : widget.state.displayName;
    final avatar =
        profile['avatar_key']?.toString() ?? widget.state.avatarKey ?? '';
    final shownId = formatPublicUserId(profile['public_id']);
    final flag = profile['flag_emoji']?.toString().trim() ?? '';
    final level = int.tryParse(idLevel['level']?.toString() ?? '') ?? 0;
    final activeVipLevel =
        int.tryParse(profile['active_vip_level']?.toString() ?? '') ??
        widget.state.vipLevel;
    final rawVipVisuals = profile['vip_visuals'];
    final vipVisuals = rawVipVisuals is Map
        ? Map<String, dynamic>.from(rawVipVisuals)
        : <String, dynamic>{};
    final vipProfileCardAnim = vipVisuals['profile_card_anim'] is Map
        ? Map<String, dynamic>.from(vipVisuals['profile_card_anim'] as Map)
        : <String, dynamic>{};
    final profileCardAnimVideoKey =
        vipProfileCardAnim['video_key']?.toString().trim() ?? '';
    final roleTag = profile['role_tag']?.toString().trim() ?? '';

    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.transparent,
      builder: (sheetContext) {
        return Align(
          alignment: Alignment.bottomCenter,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            child: Stack(
              children: [
                // VIP animation background (VIP1-18) behind the card.
                // Card is purple-gold like the app (Mr. Wrong,
                // 2026-12-06); VIP animation shows through the
                // semi-transparent purple overlay.
                if (activeVipLevel > 0)
                  Positioned.fill(
                    child: ProfileCardAnimBackground.forVipLevel(
                      level: activeVipLevel,
                      videoKey: profileCardAnimVideoKey,
                      child: const SizedBox.shrink(),
                    ),
                  ),
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: activeVipLevel > 0
                        ? null
                        : const LinearGradient(
                            colors: [Color(0xFF7B4FB8), Color(0xFF5B2A86)],
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                          ),
                    color: activeVipLevel > 0
                        ? const Color(0xFF6B3FA0).withValues(alpha: 0.80)
                        : null,
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: 20),
                        // DP — equipped store frame (or the VIP animal
                        // frame) wraps the avatar, same as the profile
                        // page: the frame id/asset come from AppState.
                        VipAnimatedFrame.auto(
                          enabled:
                              widget.state.activeFrameId != null ||
                              widget.state.hasVipPrivilege('dynamic_avatar') ||
                              vipFrameStillUrlForVipLevel(activeVipLevel) !=
                                  null,
                          styleId: widget.state.activeFrameId,
                          assetUrl:
                              widget.state.activeFrameAssetKey?.isNotEmpty ==
                                  true
                              ? resolveVipVisualAssetUrl(
                                  widget.state.activeFrameAssetKey!,
                                  widget.state.backend.fileUrl,
                                )
                              : vipFrameStillUrlForVipLevel(activeVipLevel),
                          videoUrl: vipFrameVapUrlForDisplay(
                            widget.state.activeFrameAssetKey,
                            activeVipLevel,
                          ),
                          assetHeaders:
                              widget.state.activeFrameAssetKey?.isNotEmpty ==
                                      true &&
                                  !isDirectR2AssetKey(
                                    widget.state.activeFrameAssetKey!,
                                  )
                              ? widget.state.backend.fileHeaders
                              : null,
                          child: Container(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFD4AF37),
                                width: 2,
                              ),
                            ),
                            child: CircleAvatar(
                              radius: 52,
                              backgroundImage: avatar.isNotEmpty
                                  ? NetworkImage(
                                      widget.state.backend.fileUrl(avatar),
                                      headers: widget.state.backend.fileHeaders,
                                    )
                                  : null,
                              child: avatar.isNotEmpty
                                  ? null
                                  : const Icon(Icons.person_rounded, size: 52),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        // Name + flag — room owner: red house before
                        // the name (Mr. Wrong, 2026-12-05), same as chat.
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isRoomHost) ...[
                              const Icon(
                                Icons.home_rounded,
                                color: Colors.red,
                                size: 26,
                              ),
                              const SizedBox(width: 8),
                            ],
                            // Room admin: blue person, same size as the
                            // room owner's red home (Mr. Wrong, 2026-12-05).
                            if (!isRoomHost && amRoomAdmin) ...[
                              const Icon(
                                Icons.person_rounded,
                                color: Color(0xFF73CFFF),
                                size: 26,
                              ),
                              const SizedBox(width: 8),
                            ],
                            Text(
                              name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (flag.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(flag, style: const TextStyle(fontSize: 26)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        // UID + level + Member Group.
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          children: [
                            Text(
                              'UID:$shownId',
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 16,
                              ),
                            ),
                            if (level > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF8A8A8A),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '$level',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF3B82F6),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                roleTag.isNotEmpty ? roleTag : 'Member Group',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Divider(color: Colors.white24, height: 1),
                        const SizedBox(height: 12),
                        // Badges (medals).
                        if (medals.isNotEmpty) ...[
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: medals
                                .map((m) => ProfileMedalChip(medal: m))
                                .toList(),
                          ),
                          const SizedBox(height: 12),
                        ],
                        // VIP box.
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 24),
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF3F1D63),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.workspace_premium_rounded,
                                color: Color(0xFFD4AF37),
                                size: 22,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                activeVipLevel > 0
                                    ? 'VIP $activeVipLevel'
                                    : 'Non-VIP',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Divider(color: Colors.white24, height: 1),
                        // Bottom buttons: Leave the microphone | Send gifts.
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                key: const Key('room-self-seat-leave'),
                                onTap: () async {
                                  Navigator.pop(sheetContext);
                                  await _leaveMySeat();
                                },
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 18),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.mic_off_rounded,
                                        color: Colors.white54,
                                        size: 30,
                                      ),
                                      SizedBox(height: 6),
                                      Text(
                                        'Leave the microphone',
                                        style: TextStyle(
                                          color: Colors.white54,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Container(
                              width: 1,
                              height: 56,
                              color: Colors.white24,
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: () async {
                                  Navigator.pop(sheetContext);
                                  // Let the pop finish before opening the
                                  // Gift Box, or NavGuard drops the open
                                  // while the closing sheet is still top.
                                  await Future.delayed(
                                    const Duration(milliseconds: 350),
                                  );
                                  await _sendGiftToSeatUser(myId);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 18),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.card_giftcard_rounded,
                                        color: Color(0xFFFFD76A),
                                        size: 30,
                                      ),
                                      SizedBox(height: 6),
                                      Text(
                                        'Send gifts',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _sendGiftToSeatUser(String receiverId) async {
    // Separate calls (no combined gifts API any more): refreshWallet
    // for the authoritative server balance + giftCatalog for the
    // priced catalog, before showing Gift Box. A stale/default
    // AppState balance must never be presented as the wallet.
    List<Map<String, dynamic>> catalog = <Map<String, dynamic>>[];
    // 2026-12-09: NO backendConnected gate — the flag flips false on
    // any single background-poll timeout and then the Gift Box never
    // even tried the fetch (reopen did not help either). Attempt the
    // fetch; on failure the box opens with an empty catalog and the
    // last known balance.
    // Speed (Mr. Wrong, 2026-12-17): wallet + catalog + members ek
    // saath parallel — pehle teeno ek ke baad ek network wait karte
    // the, isliye Gift Box khulne me hi 2 sec+ lag jata tha.
    List<Map<String, dynamic>> fetchedMembers = roomMembers;
    // Wallet/members background me refresh — box unka wait nahi
    // karta (roomMembers aur last known balance pehle se hain).
    unawaited(() async {
      try {
        await widget.state.refreshWallet(notify: false);
      } catch (_) {}
    }());
    unawaited(() async {
      try {
        if (widget.state.backendConnected) {
          fetchedMembers = await widget.state.backend.roomMembers(
            roomId: widget.room.id,
          );
        }
      } catch (_) {}
    }());
    if (_giftCatalogCache.isNotEmpty) {
      catalog = _giftCatalogCache;
      unawaited(() async {
        try {
          final fresh = await widget.state.backend.giftCatalog(
            userId: widget.state.userId,
          );
          if (fresh.isNotEmpty) _giftCatalogCache = fresh;
        } catch (_) {}
      }());
    } else {
      try {
        catalog = await widget.state.backend.giftCatalog(
          userId: widget.state.userId,
        );
        if (catalog.isNotEmpty) _giftCatalogCache = catalog;
      } catch (_) {
        catalog = <Map<String, dynamic>>[];
      }
    }
    if (!mounted) return;
    final availableMembers = fetchedMembers.isEmpty
        ? roomMembers
        : fetchedMembers;

    // (Re)initialise the gift-box selection once per open (retest fix,
    // 2026-12-10): the selection lives on the State now, so a sheet
    // rebuild cannot reset it — only a fresh open starts it over.
    selectedGiftCategory = 'Normal';
    selectedComboCount = 1;
    selectedReceiverIds
      ..clear()
      ..addAll(receiverId.trim().isEmpty ? <String>{} : <String>{receiverId});
    selectedGiftIds.clear();

    final selection = await NavGuard.showSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) {
        final sheetHeight = MediaQuery.sizeOf(sheetContext).height * .58;
        // Gift combo (Vinay, 2026-11-21): how many copies of the gift go to
        // each selected user in one send (1/7/77/177/777/7777).
        // (The selection itself — category, combo, receivers, gifts —
        // lives on the State now, so a sheet rebuild cannot reset it.)
        final giftOptions = catalog
            .map((gift) => Map<String, dynamic>.from(gift))
            .toList(growable: true);
        final recipients = <Map<String, dynamic>>[
          ...availableMembers.map((row) => Map<String, dynamic>.from(row)),
        ];
        if (receiverId.trim().isNotEmpty &&
            !recipients.any(
              (row) => row['user_id']?.toString() == receiverId,
            )) {
          recipients.insert(0, <String, dynamic>{
            'user_id': receiverId,
            'display_name': receiverId == widget.state.userId
                ? widget.state.displayName
                : 'Selected user',
          });
        }
        if (!recipients.any(
          (row) => row['user_id']?.toString() == widget.state.userId,
        )) {
          recipients.insert(0, <String, dynamic>{
            'user_id': widget.state.userId,
            'display_name': widget.state.displayName,
            'avatar_key': widget.state.avatarKey,
            'seat_index': mySeat,
          });
        }

        String giftSelectionKey(Map<String, dynamic> item) {
          final id = item['id']?.toString().trim() ?? '';
          if (id.isNotEmpty) return id;
          return (item['name'] ?? 'Gift').toString() +
              ':' +
              (item['coin_cost'] ?? 0).toString();
        }

        int giftCost(Map<String, dynamic> item) =>
            int.tryParse(item['coin_cost']?.toString() ?? '') ?? 0;

        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final visibleGifts = giftOptions
                .where((item) {
                  final rawCategory =
                      (item['category'] ??
                              item['gift_category'] ??
                              item['type'] ??
                              '')
                          .toString()
                          .toLowerCase();
                  final category = rawCategory
                      .replaceAll('-', '')
                      .replaceAll('_', '')
                      .replaceAll(' ', '');
                  switch (selectedGiftCategory) {
                    case 'Lucky':
                      return category == 'lucky';
                    case 'Country':
                      return category == 'country';
                    case 'Luxury':
                      return category == 'luxury';
                    case 'Backpack':
                      return category == 'backpack';
                    case 'Normal':
                    default:
                      return category.isEmpty ||
                          category == 'normal' ||
                          category == 'gift' ||
                          !const <String>{
                            'lucky',
                            'cp',
                            'couple',
                            'country',
                            'luxury',
                            'backpack',
                          }.contains(category);
                  }
                })
                .toList(growable: false);

            final selectedGifts = giftOptions
                .where(
                  (item) => selectedGiftIds.contains(giftSelectionKey(item)),
                )
                .toList(growable: false);
            final totalCoins =
                selectedGifts.fold<int>(
                  0,
                  (total, item) => total + giftCost(item),
                ) *
                selectedReceiverIds.length *
                selectedComboCount;

            // Select All (Vinay, 2026-11-21): every seat user's DP,
            // including yourself (you are already in the recipients list).
            final allRecipientIds = recipients
                .map((row) => row['user_id']?.toString() ?? '')
                .where((id) => id.isNotEmpty)
                .toSet();
            final allRecipientsSelected =
                allRecipientIds.isNotEmpty &&
                allRecipientIds.every(selectedReceiverIds.contains);
            // Recipient DPs (Vinay, 2026-11-21): only 7 DPs show in one
            // row, at the biggest size that still fits 7 across. The rest
            // are reached by sliding right. The DP stays small but big
            // enough to be visible.
            final recipientItemWidth =
                ((MediaQuery.sizeOf(sheetContext).width - 30) / 7).clamp(
                  44.0,
                  64.0,
                );
            final recipientAvatarSize = recipientItemWidth - 6;

            return Container(
              height: sheetHeight,
              decoration: const BoxDecoration(
                gradient: TinniPalette.pageGradient,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 9, bottom: 5),
                    child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD4D7E1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 7, 14, 5),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Gift',
                            style: TextStyle(
                              color: Color(0xFFB77BE5),
                              fontSize: 21,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 47,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: [
                          for (final category in const [
                            'Normal',
                            'Lucky',
                            'Country',
                            'Luxury',
                            'Backpack',
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 7),
                              child: ChoiceChip(
                                key: Key('room-gift-category-' + category),
                                label: Text(category),
                                selected: selectedGiftCategory == category,
                                onSelected: (_) => setSheetState(
                                  () => selectedGiftCategory = category,
                                ),
                                showCheckmark: true,
                                checkmarkColor: const Color(0xFFD3DEFA),
                                selectedColor: const Color(0xFF293D60),
                                backgroundColor: const Color(0xFF1A263B),
                                side: BorderSide(
                                  color: selectedGiftCategory == category
                                      ? const Color(0xFF7598D6)
                                      : const Color(0xFF43516B),
                                  width: selectedGiftCategory == category
                                      ? 1.4
                                      : 1,
                                ),
                                labelStyle: TextStyle(
                                  color: selectedGiftCategory == category
                                      ? const Color(0xFFB3C6EC)
                                      : const Color(0xFFE8EAF2),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 0, 15, 2),
                    child: Row(
                      children: [
                        const Text(
                          'To',
                          style: TextStyle(
                            color: Color(0xFFC4C9D5),
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          key: const Key('room-gift-select-all'),
                          onPressed: () => setSheetState(() {
                            // Select All (Vinay, 2026-11-21): one tap selects
                            // every seat user's DP, including yourself.
                            // Tapping again clears the selection.
                            if (allRecipientsSelected) {
                              selectedReceiverIds.clear();
                            } else {
                              selectedReceiverIds.addAll(allRecipientIds);
                            }
                          }),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            allRecipientsSelected
                                ? 'Deselect All'
                                : 'Select All',
                            style: const TextStyle(
                              color: Color(0xFFB77BE5),
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 79,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(15, 5, 15, 4),
                      children: [
                        for (final person in recipients)
                          Builder(
                            builder: (context) {
                              final id =
                                  person['user_id']?.toString().trim() ?? '';
                              if (id.isEmpty) return const SizedBox.shrink();
                              final name =
                                  (person['display_name'] ??
                                          person['name'] ??
                                          person['nickname'] ??
                                          'User')
                                      .toString();
                              final avatar =
                                  person['avatar_key']?.toString() ?? '';
                              final chosen = selectedReceiverIds.contains(id);
                              return InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => setSheetState(() {
                                  if (chosen) {
                                    selectedReceiverIds.remove(id);
                                  } else {
                                    selectedReceiverIds.add(id);
                                  }
                                }),
                                child: SizedBox(
                                  width: recipientItemWidth,
                                  child: Column(
                                    children: [
                                      Container(
                                        width: recipientAvatarSize,
                                        height: recipientAvatarSize,
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: chosen
                                                ? const Color(0xFFB77BE5)
                                                : const Color(0xFF586681),
                                            width: chosen ? 2.5 : 1,
                                          ),
                                          boxShadow: chosen
                                              ? const [
                                                  BoxShadow(
                                                    color: Color(0x554B2B87),
                                                    blurRadius: 8,
                                                  ),
                                                ]
                                              : null,
                                        ),
                                        child: ClipOval(
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              ColoredBox(
                                                color: const Color(0xFF202D45),
                                                child: avatar.isEmpty
                                                    ? const Icon(
                                                        Icons.person_rounded,
                                                        color: Colors.white70,
                                                        size: 28,
                                                      )
                                                    : Image.network(
                                                        widget.state.backend
                                                            .fileUrl(avatar),
                                                        headers: widget
                                                            .state
                                                            .backend
                                                            .fileHeaders,
                                                        fit: BoxFit.cover,
                                                        errorBuilder:
                                                            (
                                                              context,
                                                              error,
                                                              stackTrace,
                                                            ) => const Icon(
                                                              Icons
                                                                  .person_rounded,
                                                              color: Colors
                                                                  .white70,
                                                              size: 28,
                                                            ),
                                                      ),
                                              ),
                                              if (chosen)
                                                const ColoredBox(
                                                  color: Color(0x55100D20),
                                                  child: Center(
                                                    child: Icon(
                                                      Icons.check_rounded,
                                                      size: 29,
                                                      color: Color(0xFF50D8FF),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: chosen
                                              ? const Color(0xFFE2C6FF)
                                              : const Color(0xFFC7CBDA),
                                          fontSize: 10,
                                          fontWeight: chosen
                                              ? FontWeight.w800
                                              : FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: visibleGifts.isEmpty
                        ? Center(
                            child:
                                catalog.isEmpty &&
                                    BackendApi.lastCatalogError != null
                                // 2026-12-09: a failed catalog fetch used
                                // to read exactly like "no gifts" — show
                                // the real error + Retry so the box can
                                // recover without leaving the room.
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        BackendApi.lastCatalogError!,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Color(0xFFC7CBDA),
                                          fontSize: 13,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      FilledButton(
                                        onPressed: () async {
                                          final fresh = await widget
                                              .state
                                              .backend
                                              .giftCatalog(
                                                userId: widget.state.userId,
                                              );
                                          catalog = fresh;
                                          giftOptions
                                            ..clear()
                                            ..addAll(
                                              fresh.map(
                                                (gift) =>
                                                    Map<String, dynamic>.from(
                                                      gift,
                                                    ),
                                              ),
                                            );
                                          setSheetState(() {});
                                        },
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  )
                                : Text(
                                    catalog.isEmpty
                                        ? 'No gifts available'
                                        : 'No ' +
                                              selectedGiftCategory
                                                  .toLowerCase() +
                                              ' gifts available',
                                    style: const TextStyle(
                                      color: Color(0xFFC7CBDA),
                                      fontSize: 13,
                                    ),
                                  ),
                          )
                        : GridView.builder(
                            key: const Key('room-gift-selection-grid'),
                            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 5,
                                  crossAxisSpacing: 2,
                                  mainAxisSpacing: 5,
                                  childAspectRatio: .72,
                                ),
                            itemCount: visibleGifts.length,
                            itemBuilder: (context, index) {
                              final item = visibleGifts[index];
                              final id = giftSelectionKey(item);
                              final chosen = selectedGiftIds.contains(id);
                              final name = item['name']?.toString() ?? 'Gift';
                              final emoji = item['emoji']?.toString() ?? '🎁';
                              final assetKey =
                                  item['asset_key']?.toString().trim() ?? '';
                              final videoKey =
                                  item['video_key']?.toString().trim() ?? '';
                              final glbKey =
                                  item['glb_key']?.toString().trim() ?? '';
                              final cost = giftCost(item);
                              final vipLevel =
                                  int.tryParse(
                                    item['vip_level']?.toString() ?? '',
                                  ) ??
                                  0;

                              return InkWell(
                                key: Key('room-gift-card-' + id),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setSheetState(() {
                                  if (chosen) {
                                    selectedGiftIds.remove(id);
                                  } else {
                                    selectedGiftIds.add(id);
                                  }
                                }),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 130),
                                  padding: const EdgeInsets.all(2),
                                  decoration: BoxDecoration(
                                    // Keep gift artwork visually free of the
                                    // oversized square card border. Selection
                                    // is indicated by the check badge instead.
                                    color: chosen
                                        ? const Color(0x1FB77BE5)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    children: [
                                      Expanded(
                                        child: Stack(
                                          clipBehavior: Clip.none,
                                          children: [
                                            Positioned.fill(
                                              child: Center(
                                                child: SizedBox(
                                                  width: 36,
                                                  height: 36,
                                                  child: ClipRRect(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                    child: GiftMediaPreview(
                                                      backend:
                                                          widget.state.backend,
                                                      videoKey: videoKey,
                                                      assetKey: assetKey,
                                                      glbKey: glbKey,
                                                      emoji: emoji,
                                                      fit: BoxFit.contain,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (vipLevel > 0)
                                              Positioned(
                                                top: 0,
                                                left: 0,
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 5,
                                                        vertical: 2,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFFD8B65B,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          6,
                                                        ),
                                                  ),
                                                  child: Text(
                                                    'V' + vipLevel.toString(),
                                                    style: const TextStyle(
                                                      color: Color(0xFF1A1D26),
                                                      fontSize: 8,
                                                      fontWeight:
                                                          FontWeight.w900,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            if (chosen)
                                              const Positioned(
                                                top: 0,
                                                right: 0,
                                                child: CircleAvatar(
                                                  radius: 10,
                                                  backgroundColor: Color(
                                                    0xFFB77BE5,
                                                  ),
                                                  child: Icon(
                                                    Icons.check_rounded,
                                                    size: 13,
                                                    color: Colors.white,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Color(0xFFF0F0F6),
                                          fontSize: 9,
                                          height: 1.05,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        cost.toString(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Color(0xFFC4B078),
                                          fontSize: 8,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  // Gift combo (Vinay, 2026-11-21): the copy count for the
                  // gift, at the bottom right of the gift box. The number
                  // is how many copies go to EACH selected user in one
                  // send (4 users x combo 7 = 28 sends in one go).
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 4, 15, 2),
                    child: Row(
                      children: [
                        const Text(
                          'Combo',
                          style: TextStyle(
                            color: Color(0xFFC4C9D5),
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const Spacer(),
                        for (final count in const <int>[
                          1,
                          7,
                          77,
                          177,
                          777,
                          7777,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(left: 5),
                            child: ChoiceChip(
                              key: Key('room-gift-combo-$count'),
                              label: Text(count.toString()),
                              selected: selectedComboCount == count,
                              onSelected: (_) => setSheetState(
                                () => selectedComboCount = count,
                              ),
                              showCheckmark: false,
                              selectedColor: const Color(0xFFB77BE5),
                              backgroundColor: const Color(0xFF1A263B),
                              side: BorderSide(
                                color: selectedComboCount == count
                                    ? const Color(0xFFB77BE5)
                                    : const Color(0xFF43516B),
                                width: 1,
                              ),
                              labelStyle: TextStyle(
                                color: selectedComboCount == count
                                    ? const Color(0xFF1A1022)
                                    : const Color(0xFFE8EAF2),
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: TinniPalette.pageGradient,
                      border: Border(
                        top: BorderSide(color: Color(0xFF28364E), width: 1),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 9, 14, 9),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.monetization_on_rounded,
                              color: Color(0xFF50D8FF),
                              size: 21,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Column(
                                key: const Key('room-gift-wallet-summary'),
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Wallet Coins ' +
                                        widget.state.coins.toString(),
                                    key: const Key('room-gift-wallet-coins'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF50D8FF),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Total Coins ' +
                                        _compactRoomCoins(totalCoins),
                                    key: const Key('room-gift-total-coins'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFFC4C9D5),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              height: 44,
                              child: FilledButton.icon(
                                key: const Key('room-gift-send-button'),
                                onPressed:
                                    selectedGifts.isEmpty ||
                                        selectedReceiverIds.isEmpty
                                    ? null
                                    : () => Navigator.of(sheetContext)
                                          .pop(<String, dynamic>{
                                            '_selected_receiver_ids':
                                                selectedReceiverIds.toList(),
                                            '_selected_gifts': selectedGifts
                                                .map(
                                                  (gift) =>
                                                      Map<String, dynamic>.from(
                                                        gift,
                                                      ),
                                                )
                                                .toList(growable: false),
                                            '_selected_combo_count':
                                                selectedComboCount,
                                          }),
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF44364F),
                                  disabledBackgroundColor: const Color(
                                    0xFF272536,
                                  ),
                                  foregroundColor: const Color(0xFFD8DCE8),
                                  disabledForegroundColor: const Color(
                                    0xFF777D8D,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 23,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(28),
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                icon: const Icon(Icons.send_rounded, size: 18),
                                label: const Text('Send'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (!mounted || selection == null) return;
    final recipientIds =
        (selection['_selected_receiver_ids'] as List?)
            ?.map((id) => id.toString())
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList(growable: false) ??
        <String>[];
    final selectedGifts =
        (selection['_selected_gifts'] as List?)
            ?.whereType<Map>()
            .map((gift) => Map<String, dynamic>.from(gift))
            .toList(growable: false) ??
        <Map<String, dynamic>>[];

    if (recipientIds.isEmpty || selectedGifts.isEmpty) return;
    // Gift combo (Vinay, 2026-11-21): the combo number is how many copies
    // of the gift go to EACH selected user in one send (4 users x combo 7
    // = 28 sends in one go). The total is gift cost x users x combo.
    final comboCount =
        (int.tryParse(selection['_selected_combo_count']?.toString() ?? '') ??
                1)
            .clamp(1, 7777);
    // Bulk send (Vinay, 2026-11-21): the gift goes to every selected
    // recipient at once ONLY if the wallet can afford the whole total.
    // Never start a bulk send the wallet cannot cover. The total uses
    // the catalog cost, which is the most the server can charge (the
    // VIP discount can only lower it), so this check is conservative.
    final totalCost =
        selectedGifts.fold<int>(
          0,
          (total, gift) =>
              total + (int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0),
        ) *
        recipientIds.length *
        comboCount;
    if (widget.state.coins < totalCost) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Not enough coins — need $totalCost, you have ${widget.state.coins}.',
          ),
        ),
      );
      return;
    }
    // Kitne bhi logo ko gift bheje, ek saath jana chahiye (Mr. Wrong,
    // 2026-12-07): the first bulk send goes out in parallel too — all
    // (gift x recipient) pairs in one Future.wait, chahe 4 log ho ya
    // kitne bhi. Same silent/batchMode params as the combo press, so
    // the first send is just as fast and has no per-recipient repeat.
    final flyGifts = <Map<String, dynamic>>[];
    final mediaGifts = <Map<String, dynamic>>[];
    for (final gift in selectedGifts) {
      final isFlyGift =
          (gift['video_key']?.toString().trim() ?? '').isEmpty &&
          (gift['glb_key']?.toString().trim() ?? '').isEmpty;
      if (isFlyGift) {
        flyGifts.add(gift);
      } else {
        mediaGifts.add(gift);
      }
    }
    // Fresh press: reset the press-level Lucky win total (the strip
    // shows the press total once, after the press lands).
    _pressLuckyWinCoins = 0;
    _pressLuckyWinMultiplier = 0;
    _pressLuckyWinGift = null;
    final batchTotals = <int>[];
    final resultsFuture = Future.wait<bool>([
      for (final gift in selectedGifts)
        for (final id in recipientIds)
          _sendGiftByDefinition(
            gift,
            id,
            count: comboCount,
            playEffect: false,
            silent: true,
            batchMode: true,
            batchTotals: batchTotals,
            charmCounted: true,
          ),
    ]);
    // Counting + effect turant, server confirm background me.
    _recordOptimisticCharm(selectedGifts, recipientIds, comboCount);
    _playOptimisticSendEffects(
      flyGifts: flyGifts,
      mediaGifts: mediaGifts,
      recipientIds: recipientIds,
      comboCount: comboCount,
      giftName: comboCount > 1
          ? '${selectedGifts.first['name'] ?? 'Gift'} x$comboCount'
          : (selectedGifts.first['name'] ?? 'Gift').toString(),
    );
    final results = await resultsFuture;
    if (!mounted) return;
    var pairIndex = 0;
    for (final gift in selectedGifts) {
      for (final id in recipientIds) {
        if (pairIndex < results.length && !results[pairIndex]) {
          _rollbackOptimisticCharm(gift, id, comboCount);
          _rollbackJeevantEffect(gift, recipientIds, comboCount);
        }
        pairIndex++;
      }
    }
    final sentCopies = results.where((sent) => sent).length * comboCount;
    if (sentCopies <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gift was not sent. Check access and coin balance.'),
        ),
      );
      return;
    }
    // One wallet + ranking + level refresh for the whole send
    // (per-send balance updates would arrive out of order).
    unawaited(widget.state.refreshWallet());
    unawaited(_loadRoomGiftRanking());
    unawaited(widget.state.refreshIdLevel(notify: false));
    // No black bottom notification patti on gift send
    // (Mr. Wrong, 2026-12-16): gola bubble + chat line hi dikhega.
    final chargedTotal = batchTotals.fold<int>(0, (sum, value) => sum + value);
    final firstGift = selectedGifts.first;
    // The whole bulk send landed: show the combo button so the same gift
    // can be sent again to the same users. It hides by itself after 5s
    // without a touch, and every touch restarts the 5s timer.
    if (mounted) {
      setState(() {
        _giftComboGifts = selectedGifts
            .map((gift) => Map<String, dynamic>.from(gift))
            .toList(growable: false);
        _giftComboRecipientIds = List<String>.from(recipientIds);
        _giftComboCount = comboCount;
        _giftComboTotal = sentCopies;
      });
      _startGiftComboTimer();
      // Jeevant: no counting gola, no blue strip — the counting strip
      // registered at tap time carries xN and +coins.
      if (_pressLuckyWinCoins > 0) {
        final singleReceiver = recipientIds.length == 1
            ? membersBySeat.values.firstWhere(
                (member) => member['user_id']?.toString() == recipientIds.first,
                orElse: () => <String, dynamic>{},
              )
            : null;
        final receiverLabel = recipientIds.length > 1
            ? 'All mics'
            : (singleReceiver?['display_name'] ??
                      singleReceiver?['name'] ??
                      singleReceiver?['nickname'] ??
                      (recipientIds.first == widget.state.userId
                          ? widget.state.displayName
                          : recipientIds.first))
                  .toString();
        // Own-win celebration (Mr. Wrong, 2026-12-08): orb on every win;
        // coin rain + packages + top banner only on the gate (77 combo or
        // total >= 400,000). Must run before the press totals reset.
        _showOwnLuckyWinCelebration(
          winCoins: _pressLuckyWinCoins,
          multiplier: _pressLuckyWinMultiplier,
          totalCost: chargedTotal,
          comboCount: comboCount,
          giftName: (firstGift['name'] ?? 'Gift').toString(),
          receiverLabel: receiverLabel,
        );
        _pressLuckyWinCoins = 0;
        _pressLuckyWinMultiplier = 0;
        _pressLuckyWinGift = null;
      }
    }
  }

  /// Room user tap (Vinay, 2026-11-20): like other live apps, tapping a
  /// user in the room opens their profile card first; my own opens my
  /// main profile page (the card popup never shows for myself).
  Future<void> _openRoomUserProfile(
    String userId,
    String? displayName,
    String? avatarKey,
  ) async {
    if (userId.isEmpty) return;
    if (userId == widget.state.userId) {
      // Self DP in room chat: open the same self profile card as the
      // seat tap (Mr. Wrong, 2026-12-08) — DP, name, UID, Member Group,
      // medals, VIP box, Leave the microphone / Send gifts.
      if (mySeat != null) {
        await _showMySeatLeavePanel();
        return;
      }
      if (!mounted) return;
      await NavGuard.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) =>
              PublicProfileScreen(state: widget.state, userId: userId),
        ),
      );
      return;
    }
    await _showSeatMemberProfile(<String, dynamic>{
      'user_id': userId,
      'display_name': displayName ?? '',
      'avatar_key': avatarKey ?? '',
    }, null);
  }

  Future<void> _showSeatMemberProfile(
    Map<String, dynamic> member,
    int? seat,
  ) async {
    final userId = member['user_id']?.toString() ?? '';
    if (userId.isEmpty) return;
    if (userId == widget.state.userId) {
      if (seat != null) {
        await _showMySeatLeavePanel();
      }
      return;
    }

    final rawName = member['display_name']?.toString().trim();
    final fallbackName = rawName == null || rawName.isEmpty ? 'User' : rawName;

    final values =
        await Future.wait<Object?>([
              widget.state.backend.userProfile(
                userId: userId,
                recordVisit: false,
              ),
              widget.state.backend.socialStats(userId: userId),
              widget.state.backend.idLevelStatus(userId: userId),
              widget.state.backend.medals(userId: userId),
              widget.state.backend.cpState(userId: userId),
              widget.state.backend.followStatus(
                userId: widget.state.userId,
                targetUserId: userId,
              ),
              widget.state.backend.friends(userId: widget.state.userId),
            ])
            .timeout(
              const Duration(seconds: 15),
              // A stalled call opens the card on the known member data
              // (fallbacks below) instead of leaving the tap dead.
              onTimeout: () => const <Object?>[
                null,
                null,
                null,
                null,
                null,
                null,
                null,
              ],
            )
            .catchError(
              (_) => const <Object?>[null, null, null, null, null, null, null],
            );
    if (!mounted) return;

    final profileResponse = values[0] is Map ? values[0] as Map : null;
    final rawUser = profileResponse?['user'];
    final profile = rawUser is Map
        ? Map<String, dynamic>.from(rawUser)
        : <String, dynamic>{
            'id': userId,
            'display_name': fallbackName,
            'avatar_key': member['avatar_key'],
          };
    final statsResponse = values[1] is Map ? values[1] as Map : null;
    final stats = statsResponse?['stats'] is Map
        ? Map<String, dynamic>.from(statsResponse!['stats'] as Map)
        : <String, dynamic>{};
    final levelResponse = values[2] is Map ? values[2] as Map : null;
    final idLevel = levelResponse?['level'] is Map
        ? Map<String, dynamic>.from(levelResponse!['level'] as Map)
        : <String, dynamic>{};
    final medals = values[3] is List
        ? (values[3] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
        : <Map<String, dynamic>>[];
    final cpResponse = values[4] is Map ? values[4] as Map : null;
    final rawCp = cpResponse?['cp'];
    final cp = rawCp is Map ? Map<String, dynamic>.from(rawCp) : null;
    var following = values[5] == true;
    final friends = values[6] is List ? values[6] as List : const [];
    var mutual = friends.whereType<Map>().any(
      (row) => row['id']?.toString() == userId,
    );
    var followersCount =
        int.tryParse(stats['followers_count']?.toString() ?? '') ?? 0;

    final targetIsOwner = userId == widget.room.ownerUserId;
    final targetIsAdmin = _seatMemberIsAdmin(member);
    final canModerate = _canModerateSeatMember(member);
    final roomMuted = seat != null && roomMutedSeats.contains(seat);
    final chatIsBanned =
        member['chat_banned'] == true ||
        member['chat_banned']?.toString() == '1';

    final name = profile['display_name']?.toString().trim().isNotEmpty == true
        ? profile['display_name']!.toString().trim()
        : fallbackName;
    final avatar = profile['avatar_key']?.toString() ?? '';
    final shownId = formatPublicUserId(profile['public_id']);
    final country = profile['country_name']?.toString().trim() ?? '';
    final flag = profile['flag_emoji']?.toString().trim() ?? '';
    final gender = profile['gender']?.toString().trim().toLowerCase() ?? '';
    final bio = profile['bio']?.toString().trim() ?? '';
    final level = int.tryParse(idLevel['level']?.toString() ?? '') ?? 0;
    final activeVipLevel =
        int.tryParse(profile['active_vip_level']?.toString() ?? '') ?? 0;
    final rawVipVisuals = profile['vip_visuals'];
    final vipVisuals = rawVipVisuals is Map
        ? Map<String, dynamic>.from(rawVipVisuals)
        : <String, dynamic>{};
    final vipFrame = vipVisuals['frame'] is Map
        ? Map<String, dynamic>.from(vipVisuals['frame'] as Map)
        : <String, dynamic>{};
    final vipMiniProfile = vipVisuals['mini_profile_panel'] is Map
        ? Map<String, dynamic>.from(vipVisuals['mini_profile_panel'] as Map)
        : <String, dynamic>{};
    final vipMiniProfileAssetKey =
        vipMiniProfile['asset_key']?.toString().trim() ?? '';
    final vipProfileCardAnim = vipVisuals['profile_card_anim'] is Map
        ? Map<String, dynamic>.from(vipVisuals['profile_card_anim'] as Map)
        : <String, dynamic>{};
    final profileCardAnimVideoKey =
        vipProfileCardAnim['video_key']?.toString().trim() ?? '';
    // The level's card background (video VIP4-18, still pic VIP1-3)
    // sits BEHIND the text — the cat stays behind the text (Vinay,
    // 2026-11-20) — and the card covers 35% of the room screen.
    final hasCardBackground = activeVipLevel > 0;
    const vipVisualLabels = <String, String>{
      'frame': 'Profile frame',
      'chat_box': 'VIP chat box',
      'entry_effect': 'Entry ribbon',
      'vip_banner': 'VIP banner',
      'vehicle_entry': 'Vehicle entry',
      'mini_profile_panel': 'Mini profile',
    };
    final visibleVipVisuals = vipVisualLabels.entries
        .where((entry) => vipVisuals[entry.key] is Map)
        .toList(growable: false);

    String cpPartnerId = '';
    String cpPartnerAvatar = '';
    if (cp?['state']?.toString() == 'active') {
      final a = cp?['user_a']?.toString() ?? '';
      final b = cp?['user_b']?.toString() ?? '';
      if (a == userId) {
        cpPartnerId = b;
        cpPartnerAvatar = cp?['user_b_avatar_key']?.toString() ?? '';
      } else {
        cpPartnerId = a;
        cpPartnerAvatar = cp?['user_a_avatar_key']?.toString() ?? '';
      }
    }

    ImageProvider<Object>? avatarProvider(String value) {
      if (value.trim().isEmpty) return null;
      return NetworkImage(
        widget.state.backend.fileUrl(value),
        headers: widget.state.backend.fileHeaders,
      );
    }

    void openFullProfile(String target) {
      if (target.isEmpty) return;
      NavGuard.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) =>
              PublicProfileScreen(state: widget.state, userId: target),
        ),
      );
    }

    Future<void> openModeration() async {
      if (!mounted) return;
      await NavGuard.showSheet<void>(
        context: context,
        showDragHandle: true,
        backgroundColor: Colors.transparent,
        builder: (actionContext) => Container(
          decoration: TinniPalette.sheetDecoration,
          child: SafeArea(
            child: Wrap(
              children: [
                if (isRoomHost && !targetIsOwner)
                  ListTile(
                    leading: Icon(
                      targetIsAdmin
                          ? Icons.remove_moderator_rounded
                          : Icons.admin_panel_settings_rounded,
                    ),
                    title: Text(targetIsAdmin ? 'Remove Admin' : 'Set Admin'),
                    onTap: () async {
                      Navigator.pop(actionContext);
                      await _setRoomAdmin(userId, admin: !targetIsAdmin);
                    },
                  ),
                if (canModerate && seat != null)
                  ListTile(
                    enabled: !VipPolicy.hasAntiMute(
                      activeVipLevel,
                      active: activeVipLevel > 0,
                    ),
                    leading: Icon(
                      roomMuted ? Icons.mic_rounded : Icons.mic_off_rounded,
                    ),
                    title: Text(roomMuted ? 'Unmute' : 'Mute'),
                    subtitle:
                        VipPolicy.hasAntiMute(
                          activeVipLevel,
                          active: activeVipLevel > 0,
                        )
                        ? const Text(
                            'VIP13 Anti-Mute — this member cannot be muted',
                          )
                        : null,
                    onTap:
                        VipPolicy.hasAntiMute(
                          activeVipLevel,
                          active: activeVipLevel > 0,
                        )
                        ? null
                        : () async {
                            Navigator.pop(actionContext);
                            final result = await widget.state.backend
                                .setRoomControl(
                                  roomId: widget.room.id,
                                  userId: widget.state.userId,
                                  action: 'seat_mute',
                                  seatIndex: seat,
                                  muted: !roomMuted,
                                );
                            if (result?['ok'] == true) {
                              await _loadRoomMembers();
                              await _loadRoomControls();
                            } else if (result?['error'] == 'vip_anti_mute') {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'This member has Anti-Mute (VIP13+)',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                  ),
                if (canModerate && seat != null)
                  ListTile(
                    leading: const Icon(
                      Icons.airline_seat_recline_normal_rounded,
                    ),
                    title: const Text('Seat down'),
                    onTap: () async {
                      Navigator.pop(actionContext);
                      final result = await widget.state.backend.setRoomControl(
                        roomId: widget.room.id,
                        userId: widget.state.userId,
                        action: 'seat_down',
                        seatIndex: seat,
                      );
                      if (result?['ok'] == true) {
                        await _loadRoomMembers();
                        await _loadRoomControls();
                      }
                    },
                  ),
                if (canModerate)
                  ListTile(
                    leading: Icon(
                      chatIsBanned
                          ? Icons.chat_rounded
                          : Icons.comments_disabled_rounded,
                    ),
                    title: Text(chatIsBanned ? 'Chat Unban' : 'Chat Ban'),
                    onTap: () async {
                      Navigator.pop(actionContext);
                      await _setChatBan(userId, !chatIsBanned);
                    },
                  ),
                if (canModerate)
                  ListTile(
                    leading: const Icon(Icons.logout_rounded),
                    title: const Text('Kick'),
                    subtitle: const Text('Choose how long they stay out'),
                    onTap: () async {
                      Navigator.pop(actionContext);
                      final duration = await _showKickDurationPicker();
                      if (duration == null) return;
                      await _removeRoomMember(
                        userId,
                        ban: true,
                        banDurationHours: duration.hours,
                      );
                    },
                  ),
                if (!isRoomHost && !canModerate)
                  const ListTile(
                    leading: Icon(Icons.more_horiz_rounded),
                    title: Text('No room controls available'),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) {
          Future<void> toggleFollow() async {
            final next = !following;
            final ok = await widget.state.backend.setUserFollow(
              userId: widget.state.userId,
              targetUserId: userId,
              follow: next,
            );
            if (!ok) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Could not update follow')),
                );
              }
              return;
            }
            if (!sheetContext.mounted) return;
            final newFriends = await widget.state.backend.friends(
              userId: widget.state.userId,
            );
            if (!sheetContext.mounted) return;
            refresh(() {
              following = next;
              mutual = newFriends.any((row) => row['id']?.toString() == userId);
              followersCount = (followersCount + (next ? 1 : -1))
                  .clamp(0, 1 << 31)
                  .toInt();
            });
          }

          final followLabel = mutual
              ? 'Mutual Friend'
              : following
              ? 'Followed'
              : 'Follow';

          return Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 50),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (hasCardBackground)
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                        child: ProfileCardAnimBackground.forVipLevel(
                          level: activeVipLevel,
                          videoKey: profileCardAnimVideoKey,
                          child: const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  GestureDetector(
                    // Tapping the card itself opens the user's main
                    // profile page (Vinay, 2026-11-20). The buttons
                    // inside (Chat, Give Gifts) keep their own taps;
                    // Follow / More / Mention and the DP above the card
                    // are Positioned outside this container, and the DP
                    // already opens the full profile too.
                    onTap: () {
                      Navigator.pop(sheetContext);
                      Future<void>.delayed(
                        Duration.zero,
                        () => openFullProfile(userId),
                      );
                    },
                    child: Container(
                      key: Key('room-seat-profile-card-$userId'),
                      width: double.infinity,
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.sizeOf(sheetContext).height * .35,
                      ),
                      decoration: BoxDecoration(
                        color: hasCardBackground
                            ? Colors.transparent
                            : Colors.white,
                        image:
                            hasCardBackground || vipMiniProfileAssetKey.isEmpty
                            ? null
                            : DecorationImage(
                                image: NetworkImage(
                                  widget.state.backend.fileUrl(
                                    vipMiniProfileAssetKey,
                                  ),
                                  headers: widget.state.backend.fileHeaders,
                                ),
                                fit: BoxFit.cover,
                                opacity: 0.16,
                              ),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(24),
                        ),
                      ),
                      child: SafeArea(
                        top: false,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 62, 16, 16),
                          child: Column(
                            children: [
                              // Room owner: red house before the name
                              // (Mr. Wrong, 2026-12-05) — same as chat.
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (targetIsOwner) ...<Widget>[
                                    const Icon(
                                      Icons.home_rounded,
                                      color: Colors.red,
                                      size: 22,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  // Room admin: blue person, same size as
                                  // the room owner's red home (Mr. Wrong,
                                  // 2026-12-05: blue colour ka 👤, chota
                                  // jitna bada room ka dikhta hai).
                                  if (!targetIsOwner &&
                                      targetIsAdmin) ...<Widget>[
                                    const Icon(
                                      Icons.person_rounded,
                                      color: Color(0xFF73CFFF),
                                      size: 22,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: VipNameText(
                                      name: name,
                                      vipLevel: activeVipLevel,
                                      style: TextStyle(
                                        color: hasCardBackground
                                            ? const Color(0xFFE8C882)
                                            : Colors.black,
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                runSpacing: 5,
                                children: [
                                  if (gender == 'male' || gender == 'female')
                                    Icon(
                                      gender == 'male'
                                          ? Icons.male_rounded
                                          : Icons.female_rounded,
                                      size: 20,
                                      color: gender == 'male'
                                          ? const Color(0xFF4789E7)
                                          : const Color(0xFFE868A7),
                                    ),
                                  VipShowIdText(
                                    text: 'ID $shownId',
                                    vipLevel: activeVipLevel,
                                    style: TextStyle(
                                      color: hasCardBackground
                                          ? Colors.white70
                                          : Colors.black54,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (activeVipLevel > 0)
                                    VipTagImage(
                                      vipLevel: activeVipLevel,
                                      fontSize: 12,
                                    ),
                                  // Role tag — shows only when the owner
                                  // activated one for this ID in the Panel.
                                  // profile['role_tag'] comes from
                                  // /api/users/:id (owner_user_tags).
                                  RoleTagImage(
                                    roleTag: profile['role_tag']?.toString(),
                                    fontSize: 12,
                                  ),
                                  Text(
                                    '|',
                                    style: TextStyle(
                                      color: hasCardBackground
                                          ? Colors.white30
                                          : Colors.black26,
                                    ),
                                  ),
                                  Text(
                                    '$followersCount followers',
                                    style: TextStyle(
                                      color: hasCardBackground
                                          ? Colors.white70
                                          : Colors.black54,
                                      fontSize: 12,
                                    ),
                                  ),
                                  if (country.isNotEmpty) ...[
                                    Text(
                                      '|',
                                      style: TextStyle(
                                        color: hasCardBackground
                                            ? Colors.white30
                                            : Colors.black26,
                                      ),
                                    ),
                                    Text(
                                      flag.isEmpty ? country : '$flag $country',
                                      style: TextStyle(
                                        color: hasCardBackground
                                            ? Colors.white70
                                            : Colors.black54,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF2E8E55),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: const Color(0xFFF1D15F),
                                    width: 1.5,
                                  ),
                                ),
                                child: Text(
                                  'LV.$level',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              if (activeVipLevel > 0 &&
                                  visibleVipVisuals.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(14),
                                    gradient: const LinearGradient(
                                      colors: [
                                        Color(0xFFEAF5FF),
                                        Color(0xFFF1E9FF),
                                      ],
                                    ),
                                    border: Border.all(
                                      color: const Color(0xFF9BA8F4),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'VIP $activeVipLevel COLLECTION',
                                        style: const TextStyle(
                                          color: Color(0xFF4D56A5),
                                          fontSize: 11,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final visualEntry
                                              in visibleVipVisuals)
                                            Builder(
                                              builder: (_) {
                                                final visual =
                                                    Map<String, dynamic>.from(
                                                      vipVisuals[visualEntry
                                                              .key]
                                                          as Map,
                                                    );
                                                return SizedBox(
                                                  width: 88,
                                                  child: Column(
                                                    children: [
                                                      ClipRRect(
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              9,
                                                            ),
                                                        child: SizedBox(
                                                          width: 46,
                                                          height: 42,
                                                          child: GiftMediaPreview(
                                                            backend: widget
                                                                .state
                                                                .backend,
                                                            videoKey:
                                                                visual['video_key']
                                                                    ?.toString() ??
                                                                '',
                                                            assetKey:
                                                                visual['asset_key']
                                                                    ?.toString() ??
                                                                '',
                                                            glbKey:
                                                                visual['glb_key']
                                                                    ?.toString() ??
                                                                '',
                                                            emoji: '✨',
                                                          ),
                                                        ),
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        visualEntry.value,
                                                        maxLines: 2,
                                                        textAlign:
                                                            TextAlign.center,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color: Color(
                                                            0xFF3D427A,
                                                          ),
                                                          fontSize: 9,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                        ),
                                                      ),
                                                      Text(
                                                        visual['name']
                                                                ?.toString() ??
                                                            '',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          color: Color(
                                                            0xFF646A91,
                                                          ),
                                                          fontSize: 8,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (medals.isNotEmpty) ...[
                                const SizedBox(height: 14),
                                SizedBox(
                                  height: 42,
                                  child: ListView.separated(
                                    shrinkWrap: true,
                                    scrollDirection: Axis.horizontal,
                                    itemCount: medals.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(width: 8),
                                    itemBuilder: (_, index) =>
                                        ProfileMedalChip(medal: medals[index]),
                                  ),
                                ),
                              ],
                              // VIP box — same as the video profile card
                              // (Mr. Wrong, 2026-12-05): Non-VIP / VIP level.
                              const SizedBox(height: 14),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: hasCardBackground
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : const Color(0xFFF0F0F0),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.workspace_premium_rounded,
                                      color: hasCardBackground
                                          ? const Color(0xFFD4AF37)
                                          : const Color(0xFF8A8A8A),
                                      size: 26,
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      activeVipLevel > 0
                                          ? 'VIP $activeVipLevel'
                                          : 'Non-VIP',
                                      style: TextStyle(
                                        color: hasCardBackground
                                            ? Colors.white
                                            : Colors.black87,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (bio.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Text(
                                  bio,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: hasCardBackground
                                        ? Colors.white70
                                        : Colors.black54,
                                    height: 1.3,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 18),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () {
                                        Navigator.pop(sheetContext);
                                        NavGuard.push<void>(
                                          context,
                                          MaterialPageRoute<void>(
                                            builder: (_) => ConversationScreen(
                                              state: widget.state,
                                              otherUserId: userId,
                                              otherName: name,
                                            ),
                                          ),
                                        );
                                      },
                                      icon: const Icon(
                                        Icons.chat_bubble_outline_rounded,
                                      ),
                                      label: const Text('Chat'),
                                      style: OutlinedButton.styleFrom(
                                        minimumSize: const Size.fromHeight(48),
                                        foregroundColor: hasCardBackground
                                            ? Colors.white
                                            : Colors.black87,
                                        side: BorderSide(
                                          color: hasCardBackground
                                              ? Colors.white54
                                              : const Color(0xFFD7D7D7),
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            24,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(24),
                                      onTap: () async {
                                        Navigator.pop(sheetContext);
                                        // Let the pop finish before opening
                                        // the Gift Box, or NavGuard drops the
                                        // open while the closing sheet is
                                        // still top.
                                        await Future.delayed(
                                          const Duration(milliseconds: 350),
                                        );
                                        unawaited(_sendGiftToSeatUser(userId));
                                      },
                                      child: Container(
                                        height: 48,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(
                                            24,
                                          ),
                                          gradient: const LinearGradient(
                                            colors: [
                                              Color(0xFF26D5E8),
                                              Color(0xFFB977F4),
                                            ],
                                          ),
                                        ),
                                        child: const Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.card_giftcard_rounded,
                                              color: Colors.white,
                                            ),
                                            SizedBox(width: 7),
                                            Text(
                                              'Give Gifts',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 12,
                    left: 8,
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'More',
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            Future<void>.delayed(Duration.zero, openModeration);
                          },
                          icon: Icon(
                            Icons.more_horiz_rounded,
                            color: hasCardBackground
                                ? Colors.white
                                : Colors.black87,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Mention in room',
                          onPressed: () {
                            final mention = '@$name ';
                            final current = roomChatController.text;
                            roomChatController.text = mention + current;
                            roomChatController.selection =
                                TextSelection.collapsed(
                                  offset: roomChatController.text.length,
                                );
                            Navigator.pop(sheetContext);
                          },
                          icon: Icon(
                            Icons.alternate_email_rounded,
                            color: hasCardBackground
                                ? Colors.white
                                : Colors.black87,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 13,
                    right: 16,
                    child: SizedBox(
                      height: 38,
                      child: OutlinedButton(
                        onPressed: toggleFollow,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: hasCardBackground
                              ? Colors.white
                              : Colors.black87,
                          side: BorderSide(
                            color: hasCardBackground
                                ? Colors.white54
                                : const Color(0xFFD6D6D6),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        child: Text(
                          followLabel,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: -48,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: SizedBox(
                        width: cpPartnerId.isEmpty ? 92 : 136,
                        height: 96,
                        child: Stack(
                          alignment: Alignment.bottomLeft,
                          children: [
                            if (cpPartnerId.isNotEmpty)
                              Positioned(
                                left: 66,
                                bottom: 2,
                                child: GestureDetector(
                                  onTap: () {
                                    Navigator.pop(sheetContext);
                                    Future<void>.delayed(
                                      Duration.zero,
                                      () => openFullProfile(cpPartnerId),
                                    );
                                  },
                                  child: CircleAvatar(
                                    radius: 30,
                                    backgroundColor: const Color(0xFFE8E8E8),
                                    backgroundImage: avatarProvider(
                                      cpPartnerAvatar,
                                    ),
                                    child: cpPartnerAvatar.isEmpty
                                        ? const Icon(
                                            Icons.favorite_rounded,
                                            color: Color(0xFFE868A7),
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            GestureDetector(
                              key: Key('room-seat-profile-dp-$userId'),
                              onTap: () {
                                Navigator.pop(sheetContext);
                                Future<void>.delayed(
                                  Duration.zero,
                                  () => openFullProfile(userId),
                                );
                              },
                              child: VipAnimatedFrame.auto(
                                // Auto-sizing: reads the sheet avatar size
                                // at runtime (88px box). Falls back to the
                                // level's animal frame still when the
                                // profile has no frame configured.
                                enabled:
                                    (activeVipLevel > 0 &&
                                        vipFrame.isNotEmpty) ||
                                    vipFrameStillUrlForVipLevel(
                                          activeVipLevel,
                                        ) !=
                                        null,
                                level: activeVipLevel > 0
                                    ? activeVipLevel
                                    : level,
                                styleId: vipFrame['id']?.toString(),
                                assetUrl:
                                    (vipFrame['asset_key']
                                            ?.toString()
                                            .trim()
                                            .isNotEmpty ==
                                        true)
                                    ? resolveVipVisualAssetUrl(
                                        vipFrame['asset_key'].toString(),
                                        widget.state.backend.fileUrl,
                                      )
                                    : vipFrameStillUrlForVipLevel(
                                        activeVipLevel,
                                      ),
                                // VAP alpha-video: only when the frame
                                // shown IS the animal frame (custom frames
                                // have no VAP video and show the still).
                                videoUrl: vipFrameVapUrlForDisplay(
                                  vipFrame['asset_key']?.toString(),
                                  activeVipLevel,
                                ),
                                assetHeaders: widget.state.backend.fileHeaders,
                                child: Container(
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFF6D78E8),
                                      width: 2.5,
                                    ),
                                    color: Colors.white,
                                  ),
                                  child: CircleAvatar(
                                    radius: 42,
                                    backgroundColor: const Color(0xFFE8E8E8),
                                    backgroundImage: avatarProvider(avatar),
                                    child: avatar.isEmpty
                                        ? Text(
                                            name.isEmpty
                                                ? '?'
                                                : name
                                                      .substring(0, 1)
                                                      .toUpperCase(),
                                            style: const TextStyle(
                                              color: Color(0xFF6B3E8D),
                                              fontSize: 27,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<bool> _takeSeatDirect(int seat) async {
    final prevSeat = mySeat;
    final prevMember = membersBySeat[seat];
    if (mounted) {
      setState(() {
        mySeat = seat;
        muted = true;
        _knownOccupiedSeats.remove(seat);
        membersBySeat[seat] = <String, dynamic>{
          'user_id': widget.state.userId,
          'display_name': widget.state.displayName,
          'avatar_key': widget.state.avatarKey ?? '',
          'seat_index': seat,
          'mic_muted': 1,
        };
      });
    }
    if (widget.state.backendConnected) {
      final result = await widget.state.backend.setSeatResult(
        roomId: widget.room.id,
        userId: widget.state.userId,
        seatIndex: seat,
        micMuted: true,
      );
      if (result?['ok'] != true) {
        if (mounted) {
          setState(() {
            mySeat = prevSeat;
            if (prevMember == null) {
              membersBySeat.remove(seat);
            } else {
              membersBySeat[seat] = prevMember;
            }
          });
          final error = result?['error']?.toString() ?? '';
          // Retest fix, 2026-12-10: a 409 seat_occupied proves the seat
          // is taken even when the members list is failing — remember
          // it locally so the seat stops rendering "+" (the retest
          // showed "+" + no message), and refresh members so the
          // occupant appears as soon as the list loads again.
          if (error == 'seat_occupied') {
            _knownOccupiedSeats.add(seat);
            unawaited(_loadRoomMembers());
          }
          // (Audit fix, 2026-12-09: a 409 seat_occupied used to read
          // as the vague "Seat is not available", and a null result
          // (server unreachable) read exactly the same way — the user
          // could not tell an occupied seat from a failed request.)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: Text(
                error == 'seat_request_required'
                    ? 'This seat needs the owner’s approval — send a seat request from the seat menu.'
                    : error == 'seat_locked'
                    ? 'This seat is locked.'
                    : error == 'seat_occupied'
                    ? 'This seat is already occupied.'
                    : result == null
                    ? 'Could not take this seat. Check your connection and try again.'
                    : 'Seat is not available',
              ),
            ),
          );
        }
        return false;
      }
    }
    if (!mounted) return true;
    setState(() {
      mySeat = seat;
      muted = true;
      // Retest-2 fix, 2026-12-10: the seat is mine now, not merely
      // "known occupied" — clear the 409 mark for it.
      _knownOccupiedSeats.remove(seat);
    });
    // Voice token must follow the seat (seat-token audit 2026-11-22): the
    // server mints join-only tokens for seatless members, so the token
    // has to be re-minted with publish privileges the moment a seat is
    // taken — otherwise the mic unmutes in the UI but no voice can
    // publish. The member-refresh seat-change check cannot do it here:
    // mySeat is already set locally above, so it sees no change and
    // never refreshes the token.
    unawaited(rtc?.refreshToken());
    unawaited(_loadRoomMembers());
    unawaited(_loadRoomControls());
    return true;
  }

  Future<void> _handleUserSeatTap(int seat) async {
    // No client-side lock check here: the server decides (Vinay,
    // 2026-11-23 — "seat per nhi ja pa raha"). A locked seat 409s with
    // seat_locked for everyone except the owner/admin, who the server
    // lets in; the app's own admin flag can lag the server (stale room
    // object), so pre-blocking here locked the owner out of his own
    // locked seat. _takeSeatDirect shows 'This seat is locked.' on
    // the 409.
    if (membersBySeat.containsKey(seat)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Seat ${seat + 1} is occupied')));
      return;
    }
    // Moving seats: leave the current seat first, then take the new
    // one — same as the owner/admin Take Seat tile. Tapping another
    // seat used to just refuse and go nowhere.
    if (mySeat != null && mySeat != seat) {
      final left = await _leaveMySeat();
      if (!left) return;
    }

    if (roomMicMode == 'apply' &&
        !isRoomAdmin &&
        widget.state.backendConnected) {
      final result = await widget.state.backend.requestRoomSeat(
        roomId: widget.room.id,
        userId: widget.state.userId,
        seatIndex: seat,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result?['ok'] == true
                ? 'Mic request sent for Seat ${seat + 1}'
                : 'Mic request could not be sent',
          ),
        ),
      );
      return;
    }

    await _takeSeatDirect(seat);
  }

  Future<void> _tapSeat(int seat) async {
    final occupied = membersBySeat[seat];

    // Immediate feedback within ~300ms: the spinner shows on the
    // tapped seat while the profile/panel fetches below.
    if (mounted) setState(() => _seatTapLoadingSeat = seat);
    try {
      if (mySeat == seat) {
        await _showMySeatLeavePanel();
        return;
      }

      // Retest fix, 2026-12-10: an admin/owner tapping an EMPTY seat
      // used to open the seat-controls sheet and send NO seat request —
      // seats 2–12 were dead taps. Tapping a seat means sitting on it,
      // for everyone including the owner/admin; seat controls stay on
      // long-press (already) and on the occupied-seat profile.
      if (occupied == null && _knownOccupiedSeats.contains(seat)) {
        // The server 409d this seat while the members list was failing:
        // it is occupied — unless the mark went stale (the occupant
        // left and the seat row was freed; the presence-filtered
        // members list cannot prove either way, so the mark is never
        // pruned from it). If I am seated, do not risk my seat on a
        // fresh attempt — just say so. If I am not seated, let the
        // server decide with a fresh POST below: a 409 shows the same
        // message, a freed seat is taken.
        if (mySeat != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              duration: Duration(seconds: 5),
              content: Text('This seat is already occupied.'),
            ),
          );
          unawaited(_loadRoomMembers());
          return;
        }
      }

      if (occupied != null) {
        await _showSeatMemberProfile(occupied, seat);
        return;
      }

      // Owner/Admin khali seat touch kare to options pehle jaise
      // (Seat Lock / Seat Mute / Invite / Take Seat) — ek tap, ek sheet.
      if (isRoomAdmin) {
        await _showSeatControls(seat);
        return;
      }

      await _handleUserSeatTap(seat);
    } finally {
      if (mounted) setState(() => _seatTapLoadingSeat = null);
    }
  }

  Future<void> _toggleMic() async {
    if (mySeat == null) return;
    final enable = muted;
    if (enable) {
      final permission = await _ensureRoomVoicePermission(request: true);
      if (!permission) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Allow microphone access to speak on a seat'),
          ),
        );
        return;
      }
    }
    // Optimistic: mic icon + voice turant, server moderator-mute check
    // peeche parallel; server mana kare to turant band + message.
    if (mounted) setState(() => muted = !enable);
    if (enable) _lastLocalUnmuteAt = DateTime.now();
    final publishFuture = rtc?.setMicPublished(enable);
    try {
      // Ask the server: a moderator mute overrides a local unmute
      // request, and the server answers with the effective mic state.
      // (Audit fix, Vinay 2026-11-20 — tapping unmute inside the 20s
      // controls refresh used to re-open the voice even on a muted seat.)
      Map<String, dynamic>? seatResult;
      if (widget.state.backendConnected && mySeat != null) {
        seatResult = await widget.state.backend.setSeatResult(
          roomId: widget.room.id,
          userId: widget.state.userId,
          seatIndex: mySeat,
          micMuted: !enable,
        );
      }
      // The local roomMutedSeats set refreshes only every 20s, so it can
      // still list a seat the moderator already unmuted. It is only a
      // fallback when the server gave no answer.
      if (seatResult == null && roomMutedSeats.contains(mySeat)) {
        try {
          await publishFuture;
        } catch (_) {}
        await rtc?.setMicPublished(false);
        if (!mounted) return;
        setState(() => muted = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This mic is muted by room owner/admin'),
          ),
        );
        return;
      }
      if (enable && seatResult?['mic_muted'] == true) {
        try {
          await publishFuture;
        } catch (_) {}
        await rtc?.setMicPublished(false);
        if (!mounted) return;
        setState(() => muted = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This mic is muted by room owner/admin'),
          ),
        );
        return;
      }
      await publishFuture;
      if (!mounted) return;
      setState(() => muted = !enable);
    } catch (_) {
      if (!mounted) return;
      setState(() => muted = enable);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enable
                ? 'Mic could not turn on. Try again.'
                : 'Mic could not turn off. Try again.',
          ),
        ),
      );
    }
  }

  Future<void> _loadRoomFollow() async {
    if (isRoomHost || !widget.state.backendConnected) return;
    final following = await widget.state.backend.roomFollowStatus(
      roomId: widget.room.id,
      userId: widget.state.userId,
    );
    if (!mounted) return;
    setState(() => followingRoom = following);
  }

  Future<void> _toggleRoomFollow() async {
    if (isRoomHost || followBusy || !widget.state.backendConnected) return;
    setState(() => followBusy = true);
    final next = !followingRoom;
    final ok = await widget.state.backend.setRoomFollow(
      roomId: widget.room.id,
      userId: widget.state.userId,
      follow: next,
    );
    if (!mounted) return;
    setState(() {
      followBusy = false;
      if (ok) followingRoom = next;
    });
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update room follow')),
      );
    }
  }

  /// Kick durations (Mr. Wrong, 2026-12-09): the seat-card Kick asks how
  /// long the user stays out of this room — 2hrs / 24hrs / 7days /
  /// Permanent. Every choice is a room-only ban; Permanent lasts until
  /// the room Block List unblocks them. Null = the picker was cancelled.
  Future<RoomKickDuration?> _showKickDurationPicker() async {
    if (!mounted) return null;
    return NavGuard.showDialog<RoomKickDuration>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Kick for how long?'),
        content: const Text(
          'They will leave this room and cannot re-enter until the time is up. Permanent lasts until you unblock them from the Block list.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          for (final duration in roomKickDurations)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, duration),
              child: Text(duration.label),
            ),
        ],
      ),
    );
  }

  Future<void> _removeRoomMember(
    String targetUserId, {
    bool ban = false,
    int? banDurationHours,
  }) async {
    if (!isRoomAdmin ||
        targetUserId == widget.state.userId ||
        targetUserId == widget.room.ownerUserId)
      return;
    final ok = await widget.state.backend.removeRoomMember(
      roomId: widget.room.id,
      actorUserId: widget.state.userId,
      targetUserId: targetUserId,
      ban: ban,
      banDurationHours: banDurationHours,
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ban
                ? 'Could not block this member'
                : 'Could not remove this member',
          ),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ban
              ? roomKickRemovedMessage(banDurationHours)
              : 'Member removed from this room',
        ),
      ),
    );
    await _loadRoomMembers();
  }

  Future<void> _setRoomAdmin(String targetUserId, {required bool admin}) async {
    if (!isRoomHost ||
        targetUserId == widget.state.userId ||
        targetUserId == widget.room.ownerUserId)
      return;
    final ok = await widget.state.backend.setRoomAdmin(
      roomId: widget.room.id,
      actorUserId: widget.state.userId,
      targetUserId: targetUserId,
      admin: admin,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (admin ? 'Room admin added' : 'Room admin removed')
              : 'Could not update room admin',
        ),
      ),
    );
    if (ok) await _loadRoomMembers();
  }

  /// Chat message long-press (Mr. Wrong, 2026-12-06): neeche ki typing
  /// par long-press karne se Copy / Report options aate hain.
  Future<void> _showChatMessageOptions({
    required String text,
    required String senderId,
    required String senderName,
  }) async {
    final choice = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy'),
                onTap: () => Navigator.pop(sheetContext, 'copy'),
              ),
              ListTile(
                leading: const Icon(Icons.flag_rounded),
                title: const Text('Report'),
                onTap: () => Navigator.pop(sheetContext, 'report'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'copy') {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Copied')));
      return;
    }
    // Report: room report sheet khulta hai, reported message pehle se
    // details me hota hai.
    await _reportRoom(
      reportedMessage:
          'From ${senderName.isEmpty ? senderId : senderName}: $text',
    );
  }

  Future<void> _reportRoom({String? reportedMessage}) async {
    // Report page: 7 feedback types, Other -> reason field,
    // pic upload (pic only, max 8, mandatory as proof for Other).
    const types = [
      'Child Safety',
      'Pornographic violence',
      'False advertising',
      'Politically sensitive',
      'Infringement',
      'Personal attack',
      'Other',
    ];
    var selected = '';
    final reasonController = TextEditingController();
    final pickedPics = <XFile>[];
    final submitted = await NavGuard.showSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 8,
                bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(sheetContext, false),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const Expanded(
                          child: Text(
                            'Report',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 48),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // Chat message report: reported message dikhao taaki
                    // pata chale kis message ki report ho rahi hai.
                    if (reportedMessage != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white10,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          reportedMessage,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    const Text(
                      'select feedback type',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final type in types)
                      RadioListTile<String>(
                        title: Text(type),
                        value: type,
                        groupValue: selected.isEmpty ? null : selected,
                        onChanged: (value) {
                          if (value == null) return;
                          refresh(() => selected = value);
                        },
                      ),
                    if (selected == 'Other') ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: reasonController,
                        maxLength: 500,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Write the reason',
                          hintText: 'Describe what happened',
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Text(
                          'Upload pictures (proof)',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const Spacer(),
                        Text(
                          '${pickedPics.length}/8',
                          style: const TextStyle(color: TinniPalette.muted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (var i = 0; i < pickedPics.length; i++)
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(
                                  File(pickedPics[i].path),
                                  width: 72,
                                  height: 72,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              Positioned(
                                right: -6,
                                top: -6,
                                child: InkWell(
                                  onTap: () {
                                    refresh(() => pickedPics.removeAt(i));
                                  },
                                  child: Container(
                                    decoration: const BoxDecoration(
                                      color: Colors.black87,
                                      shape: BoxShape.circle,
                                    ),
                                    padding: const EdgeInsets.all(2),
                                    child: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (pickedPics.length < 8)
                          InkWell(
                            onTap: () async {
                              final picker = ImagePicker();
                              final files = await picker.pickMultiImage();
                              if (files.isEmpty) return;
                              refresh(() {
                                for (final file in files) {
                                  if (pickedPics.length < 8) {
                                    pickedPics.add(file);
                                  }
                                }
                              });
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              width: 72,
                              height: 72,
                              decoration: BoxDecoration(
                                color: TinniPalette.panel2,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                Icons.add_a_photo_rounded,
                                color: Colors.white,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (selected == 'Other')
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'A picture is required as proof for Other.',
                          style: TextStyle(
                            color: Colors.orange,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed:
                          selected.isEmpty ||
                              (selected == 'Other' && pickedPics.isEmpty)
                          ? null
                          : () => Navigator.pop(sheetContext, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: const Color(0xFF7B61FF),
                        disabledBackgroundColor: Colors.grey.shade700,
                      ),
                      child: const Text('Submit'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final reasonText = reasonController.text.trim();
    reasonController.dispose();
    if (submitted != true || !mounted) return;
    // Upload pics as evidence, then submit the report.
    final picKeys = <String>[];
    for (var i = 0; i < pickedPics.length; i++) {
      final bytes = await pickedPics[i].readAsBytes();
      final key =
          'reports/${widget.room.id}/${widget.state.userId}/${DateTime.now().millisecondsSinceEpoch}_$i.jpg';
      final uploaded = await widget.state.backend.uploadImage(
        key: key,
        bytes: bytes,
        contentType: 'image/jpeg',
      );
      if (uploaded != null) picKeys.add(key);
    }
    final details = [
      if (reportedMessage != null) reportedMessage,
      if (selected == 'Other' && reasonText.isNotEmpty) reasonText,
      if (picKeys.isNotEmpty) 'Evidence: ${picKeys.join(', ')}',
    ].join('\n');
    final ok = await widget.state.backend.reportRoom(
      roomId: widget.room.id,
      userId: widget.state.userId,
      reason: selected,
      details: details,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'Room report submitted' : 'Could not submit report'),
      ),
    );
  }

  Future<void> _inviteMemberToMic(
    String targetUserId,
    String targetName,
  ) async {
    if (!isRoomAdmin) return;
    await _loadRoomControls();
    if (!mounted) return;
    final availableSeats = <int>[
      for (var seat = 0; seat < roomSeatCount; seat++)
        if (!membersBySeat.containsKey(seat) && !lockedSeats.contains(seat))
          seat,
    ];
    if (availableSeats.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No unlocked empty mic is available')),
      );
      return;
    }
    final seat = await NavGuard.showSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
            children: [
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  'Invite ${targetName} to mic',
                  style: const TextStyle(
                    color: TinniPalette.gold,
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              for (final value in availableSeats)
                ListTile(
                  leading: const Icon(
                    Icons.mic_external_on_rounded,
                    color: TinniPalette.gold,
                  ),
                  title: Text('Seat ${value + 1}'),
                  onTap: () => Navigator.pop(sheetContext, value),
                ),
            ],
          ),
        ),
      ),
    );
    if (seat == null || !mounted) return;
    final result = await widget.state.backend.setRoomControl(
      roomId: widget.room.id,
      userId: widget.state.userId,
      action: 'seat_invite',
      targetUserId: targetUserId,
      seatIndex: seat,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result?['ok'] == true
              ? 'Mic invite sent to ${targetName}'
              : 'Mic invite could not be sent',
        ),
      ),
    );
  }

  Future<void> _inviteOffSeatMemberToSeat(int seat) async {
    if (!isRoomAdmin || !widget.state.backendConnected) return;
    await _loadRoomMembers();
    await _loadRoomControls();
    if (!mounted) return;
    if (seat < 0 ||
        seat >= roomSeatCount ||
        membersBySeat.containsKey(seat) ||
        lockedSeats.contains(seat)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Seat ${seat + 1} is not available')),
      );
      return;
    }

    final eligible = roomMembers
        .where((member) {
          final userId = member['user_id']?.toString() ?? '';
          final memberSeat = int.tryParse(
            member['seat_index']?.toString() ?? '',
          );
          return userId.isNotEmpty &&
              userId != widget.state.userId &&
              memberSeat == null;
        })
        .map((member) => Map<String, dynamic>.from(member))
        .toList(growable: false);

    if (eligible.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No off-seat users are available to invite'),
        ),
      );
      return;
    }

    final searchController = TextEditingController();
    try {
      await NavGuard.showSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheetContext) => Container(
          decoration: TinniPalette.sheetDecoration,
          child: StatefulBuilder(
            builder: (sheetContext, refresh) {
              final query = searchController.text.trim();
              final visible = query.isEmpty
                  ? eligible
                  : eligible
                        .where((member) {
                          final publicId = formatPublicUserId(
                            member['public_id'],
                          );
                          final name = member['display_name']?.toString() ?? '';
                          final q = query.toLowerCase();
                          return publicId.contains(query) ||
                              name.toLowerCase().contains(q);
                        })
                        .toList(growable: false);

              return SafeArea(
                child: SizedBox(
                  height: MediaQuery.sizeOf(sheetContext).height * .62,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Invite to Seat No. ${seat + 1}',
                                style: const TextStyle(
                                  color: TinniPalette.gold,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            Text('${eligible.length} available'),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        child: TextField(
                          controller: searchController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search_rounded),
                            hintText: 'Search ID in this room',
                          ),
                          onChanged: (_) => refresh(() {}),
                        ),
                      ),
                      Expanded(
                        child: visible.isEmpty
                            ? const Center(
                                child: Text(
                                  'No matching off-seat user in this room',
                                ),
                              )
                            : ListView.builder(
                                itemCount: visible.length,
                                itemBuilder: (context, index) {
                                  final member = visible[index];
                                  final userId =
                                      member['user_id']?.toString() ?? '';
                                  final rawName = member['display_name']
                                      ?.toString()
                                      .trim();
                                  final name =
                                      rawName == null || rawName.isEmpty
                                      ? 'User'
                                      : rawName;
                                  final avatar = member['avatar_key']
                                      ?.toString();
                                  final isAdmin =
                                      member['is_admin'] == true ||
                                      member['is_admin']?.toString() == '1';
                                  return ListTile(
                                    leading: CircleAvatar(
                                      backgroundColor: TinniPalette.panel2,
                                      backgroundImage:
                                          avatar != null && avatar.isNotEmpty
                                          ? NetworkImage(
                                              widget.state.backend.fileUrl(
                                                avatar,
                                              ),
                                              headers: widget
                                                  .state
                                                  .backend
                                                  .fileHeaders,
                                            )
                                          : null,
                                      child: avatar == null || avatar.isEmpty
                                          ? const Icon(Icons.person_rounded)
                                          : null,
                                    ),
                                    title: Text(
                                      '$name${isAdmin ? ' • Admin' : ''}',
                                    ),
                                    subtitle: Text(
                                      'ID ${formatPublicUserId(member['public_id'])} • Audience',
                                    ),
                                    trailing: TextButton(
                                      key: Key(
                                        'room-seat-$seat-invite-user-$userId',
                                      ),
                                      onPressed: () async {
                                        final result = await widget
                                            .state
                                            .backend
                                            .setRoomControl(
                                              roomId: widget.room.id,
                                              userId: widget.state.userId,
                                              action: 'seat_invite',
                                              targetUserId: userId,
                                              seatIndex: seat,
                                            );
                                        if (!sheetContext.mounted) return;
                                        if (result?['ok'] == true) {
                                          Navigator.pop(sheetContext);
                                          if (mounted) {
                                            ScaffoldMessenger.of(
                                              this.context,
                                            ).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Invite sent to $name for Seat No. ${seat + 1}',
                                                ),
                                              ),
                                            );
                                          }
                                        } else {
                                          ScaffoldMessenger.of(
                                            sheetContext,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Seat invite could not be sent',
                                              ),
                                            ),
                                          );
                                        }
                                      },
                                      child: const Text('Invite'),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      );
    } finally {
      searchController.dispose();
    }
  }

  Future<void> _showRoomBlacklist() async {
    if (!isRoomAdmin) return;
    var rows = await widget.state.backend.roomBlacklist(roomId: widget.room.id);
    if (!mounted) return;
    final blockIdController = TextEditingController();
    try {
      await NavGuard.showSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        showDragHandle: true,
        builder: (sheetContext) => Container(
          decoration: TinniPalette.sheetDecoration,
          child: StatefulBuilder(
            builder: (sheetContext, refresh) => SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(sheetContext).height * .62,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Room Blacklist',
                              style: TextStyle(
                                color: TinniPalette.gold,
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          Text('${rows.length} blocked'),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: blockIdController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                hintText: 'Block user by ID',
                                prefixIcon: Icon(Icons.block_rounded),
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () async {
                              final typed = normalizePublicIdInput(
                                blockIdController.text,
                              );
                              if (typed.isEmpty) {
                                ScaffoldMessenger.of(sheetContext).showSnackBar(
                                  const SnackBar(
                                    content: Text('Enter a user ID'),
                                  ),
                                );
                                return;
                              }
                              final found = await widget.state.backend
                                  .userByPublicId(typed);
                              if (!sheetContext.mounted) return;
                              if (found == null) {
                                ScaffoldMessenger.of(sheetContext).showSnackBar(
                                  const SnackBar(
                                    content: Text('No user with this ID'),
                                  ),
                                );
                                return;
                              }
                              final targetId =
                                  found['user_id']?.toString() ?? '';
                              final name =
                                  found['display_name']?.toString() ?? 'User';
                              final confirmed = await NavGuard.showDialog<bool>(
                                context: sheetContext,
                                builder: (dialogContext) => AlertDialog(
                                  title: Text('Block $name?'),
                                  content: Text(
                                    'ID ${formatPublicUserId(found['public_id'])} will not be able to rejoin this room.',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, false),
                                      child: const Text('Cancel'),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dialogContext, true),
                                      child: const Text('Block'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed != true || !sheetContext.mounted) {
                                return;
                              }
                              final ok = await widget.state.backend
                                  .removeRoomMember(
                                    roomId: widget.room.id,
                                    actorUserId: widget.state.userId,
                                    targetUserId: targetId,
                                    ban: true,
                                  );
                              if (!sheetContext.mounted) return;
                              if (!ok) {
                                ScaffoldMessenger.of(sheetContext).showSnackBar(
                                  const SnackBar(
                                    content: Text('Could not block this user'),
                                  ),
                                );
                                return;
                              }
                              blockIdController.clear();
                              rows = await widget.state.backend.roomBlacklist(
                                roomId: widget.room.id,
                              );
                              if (sheetContext.mounted) refresh(() {});
                              ScaffoldMessenger.of(sheetContext).showSnackBar(
                                SnackBar(content: Text('Blocked $name')),
                              );
                            },
                            child: const Text('Block'),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: rows.isEmpty
                          ? const Center(
                              child: Text(
                                'No users are blocked from this room',
                              ),
                            )
                          : ListView.builder(
                              itemCount: rows.length,
                              itemBuilder: (context, index) {
                                final row = rows[index];
                                final userId = row['user_id']?.toString() ?? '';
                                final name =
                                    row['display_name']?.toString() ?? 'User';
                                final avatar =
                                    row['avatar_key']?.toString() ?? '';
                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundImage: avatar.isEmpty
                                        ? null
                                        : NetworkImage(
                                            widget.state.backend.fileUrl(
                                              avatar,
                                            ),
                                            headers: widget
                                                .state
                                                .backend
                                                .fileHeaders,
                                          ),
                                    child: avatar.isEmpty
                                        ? const Icon(Icons.person_off_rounded)
                                        : null,
                                  ),
                                  title: Text(name),
                                  subtitle: Text(
                                    'ID ${formatPublicUserId(row['public_id'])} • ${roomBanExpiryLabel(row)}',
                                  ),
                                  trailing: TextButton(
                                    onPressed: () async {
                                      final ok = await widget.state.backend
                                          .unblockRoomMember(
                                            roomId: widget.room.id,
                                            targetUserId: userId,
                                          );
                                      if (!ok) return;
                                      rows = await widget.state.backend
                                          .roomBlacklist(
                                            roomId: widget.room.id,
                                          );
                                      if (sheetContext.mounted) refresh(() {});
                                    },
                                    child: const Text('Unblock'),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    } finally {
      blockIdController.dispose();
    }
  }

  Future<void> _openRoomMembers() async {
    final members = await widget.state.backend.roomMembers(
      roomId: widget.room.id,
    );
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .72,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Room members',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text('${members.length} online'),
                  ],
                ),
              ),
              Expanded(
                child: members.isEmpty
                    ? const Center(child: Text('No members are online'))
                    : ListView.builder(
                        itemCount: members.length,
                        itemBuilder: (context, index) {
                          final member = members[index];
                          final userId = member['user_id']?.toString() ?? '';
                          final name = member['display_name']
                              ?.toString()
                              .trim();
                          final avatar = member['avatar_key']?.toString();
                          final seat = int.tryParse(
                            member['seat_index']?.toString() ?? '',
                          );
                          final isSelf = userId == widget.state.userId;
                          final isOwner = userId == widget.room.ownerUserId;
                          final canModerate =
                              !isSelf &&
                              !isOwner &&
                              ((isRoomHost) ||
                                  (isRoomAdmin &&
                                      member['is_admin'] != true &&
                                      member['is_admin']?.toString() != '1'));
                          return ListTile(
                            onTap: isSelf
                                ? null
                                : () {
                                    Navigator.pop(sheetContext);
                                    Future<void>.delayed(Duration.zero, () {
                                      if (!mounted) return;
                                      _showSeatMemberProfile(member, seat);
                                    });
                                  },
                            leading: VipAnimatedFrame.auto(
                              // Auto-sizing: reads the 42px list avatar at
                              // runtime. Shows the animal frame from VIP5
                              // (not just the painted ring from VIP7).
                              enabled:
                                  (member['active_frame_id']
                                          ?.toString()
                                          .isNotEmpty ==
                                      true) ||
                                  (int.tryParse(
                                            member['active_vip_level']
                                                    ?.toString() ??
                                                '',
                                          ) ??
                                          0) >=
                                      5,
                              level:
                                  int.tryParse(
                                    member['active_vip_level']?.toString() ??
                                        '',
                                  ) ??
                                  7,
                              styleId: member['active_frame_id']?.toString(),
                              assetUrl:
                                  (member['active_frame_asset_key']
                                          ?.toString()
                                          .trim()
                                          .isNotEmpty ==
                                      true)
                                  ? resolveVipVisualAssetUrl(
                                      member['active_frame_asset_key']
                                          .toString(),
                                      widget.state.backend.fileUrl,
                                    )
                                  : vipFrameStillUrlForVipLevel(
                                      int.tryParse(
                                            member['active_vip_level']
                                                    ?.toString() ??
                                                '',
                                          ) ??
                                          0,
                                    ),
                              // VAP alpha-video: only when the frame shown
                              // IS the animal frame (custom frames have no
                              // VAP video and show the still).
                              videoUrl: vipFrameVapUrlForDisplay(
                                member['active_frame_asset_key']?.toString(),
                                int.tryParse(
                                      member['active_vip_level']?.toString() ??
                                          '',
                                    ) ??
                                    0,
                              ),
                              assetHeaders: widget.state.backend.fileHeaders,
                              child: CircleAvatar(
                                radius: 21,
                                backgroundImage:
                                    avatar != null && avatar.isNotEmpty
                                    ? NetworkImage(
                                        widget.state.backend.fileUrl(avatar),
                                        headers:
                                            widget.state.backend.fileHeaders,
                                      )
                                    : null,
                                child: avatar == null || avatar.isEmpty
                                    ? const Icon(Icons.person_rounded, size: 20)
                                    : null,
                              ),
                            ),
                            title: Text(
                              '${name == null || name.isEmpty ? 'User' : name}${isOwner ? ' • Owner' : (member['is_admin'] == true || member['is_admin']?.toString() == '1' ? ' • Admin' : '')}${(int.tryParse(member['active_vip_level']?.toString() ?? '') ?? 0) >= 9 && member['mic_muted'] != 1 && member['mic_muted']?.toString() != '1' ? '  🎤✨' : ''}',
                            ),
                            subtitle: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'ID ${formatPublicUserId(member['public_id'])} • ' +
                                        (seat == null
                                            ? 'Audience'
                                            : 'Seat ${seat + 1} • ${member['mic_muted'] == 1 || member['mic_muted']?.toString() == '1' ? 'Mic off' : 'Mic on'}') +
                                        ((member['chat_banned'] == true ||
                                                member['chat_banned']
                                                        ?.toString() ==
                                                    '1')
                                            ? ' • Chat banned'
                                            : ''),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (!isSelf && seat == null && isRoomAdmin)
                                  TextButton(
                                    key: Key('room-member-invite-$userId'),
                                    onPressed: () {
                                      Navigator.pop(sheetContext);
                                      Future<void>.delayed(Duration.zero, () {
                                        if (!mounted) return;
                                        _inviteMemberToMic(
                                          userId,
                                          name?.isNotEmpty == true
                                              ? name!
                                              : 'User',
                                        );
                                      });
                                    },
                                    child: const Text('Invite'),
                                  ),
                              ],
                            ),
                            trailing:
                                !isSelf &&
                                    (widget.state.hasVipPrivilege(
                                          'free_say_hi',
                                        ) ||
                                        canModerate)
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (widget.state.hasVipPrivilege(
                                            'free_say_hi',
                                          ) &&
                                          widget.state.vipFreeSayHiRemaining >
                                              0)
                                        IconButton(
                                          tooltip:
                                              'Free Say Hi (${widget.state.vipFreeSayHiRemaining} left)',
                                          icon: const Icon(
                                            Icons.waving_hand_rounded,
                                            color: Color(0xFF50D8FF),
                                          ),
                                          onPressed: () => _composeVipSayHi(
                                            context,
                                            userId,
                                            name?.isNotEmpty == true
                                                ? name!
                                                : 'User',
                                          ),
                                        ),
                                      if (canModerate)
                                        PopupMenuButton<String>(
                                          tooltip: 'Member actions',
                                          onSelected: (action) async {
                                            Navigator.pop(sheetContext);
                                            if (action == 'set_admin') {
                                              await _setRoomAdmin(
                                                userId,
                                                admin: true,
                                              );
                                            } else if (action ==
                                                'remove_admin') {
                                              await _setRoomAdmin(
                                                userId,
                                                admin: false,
                                              );
                                            } else if (action == 'chat_ban') {
                                              await _setChatBan(userId, true);
                                            } else if (action == 'chat_unban') {
                                              await _setChatBan(userId, false);
                                            } else if (action == 'invite_mic') {
                                              await _inviteMemberToMic(
                                                userId,
                                                name?.isNotEmpty == true
                                                    ? name!
                                                    : 'User',
                                              );
                                            } else {
                                              await _removeRoomMember(
                                                userId,
                                                ban: action == 'block',
                                              );
                                            }
                                          },
                                          itemBuilder: (_) => [
                                            if (isRoomHost)
                                              PopupMenuItem(
                                                value:
                                                    (member['is_admin'] ==
                                                            true ||
                                                        member['is_admin']
                                                                ?.toString() ==
                                                            '1')
                                                    ? 'remove_admin'
                                                    : 'set_admin',
                                                child: Text(
                                                  (member['is_admin'] == true ||
                                                          member['is_admin']
                                                                  ?.toString() ==
                                                              '1')
                                                      ? 'Remove admin role'
                                                      : 'Make room admin',
                                                ),
                                              ),
                                            if (seat == null)
                                              const PopupMenuItem(
                                                value: 'invite_mic',
                                                child: Text('Invite to mic'),
                                              ),
                                            PopupMenuItem(
                                              value:
                                                  (member['chat_banned'] ==
                                                          true ||
                                                      member['chat_banned']
                                                              ?.toString() ==
                                                          '1')
                                                  ? 'chat_unban'
                                                  : 'chat_ban',
                                              child: Text(
                                                (member['chat_banned'] ==
                                                            true ||
                                                        member['chat_banned']
                                                                ?.toString() ==
                                                            '1')
                                                    ? 'Chat Unban'
                                                    : 'Chat Ban',
                                              ),
                                            ),
                                            const PopupMenuItem(
                                              value: 'remove',
                                              child: Text('Remove from room'),
                                            ),
                                            const PopupMenuItem(
                                              value: 'block',
                                              child: Text('Block from room'),
                                            ),
                                          ],
                                        ),
                                    ],
                                  )
                                : null,
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _composeVipSayHi(
    BuildContext context,
    String receiverId,
    String receiverName,
  ) async {
    final controller = TextEditingController();
    final message = await NavGuard.showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Free Say Hi to $receiverName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: controller,
              autofocus: true,
              maxLength: 300,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Write up to 30 words',
              ),
            ),
            Text(
              '${widget.state.vipFreeSayHiRemaining} free messages remaining',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (message == null || message.isEmpty || !mounted) return;
    final sent = await widget.state.sendVipSayHi(
      receiverUserId: receiverId,
      message: message,
    );
    if (!mounted || !context.mounted) return;
    final reason = widget.state.vipError;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sent
              ? 'Free Say Hi sent'
              : (reason == 'say_hi_disabled_by_receiver'
                    ? 'This user has disabled Say Hi'
                    : reason ?? 'Say Hi could not be sent'),
        ),
      ),
    );
  }

  Future<void> _disconnectRoomRuntime() async {
    try {
      await roomMusic.stopRoomPlayback();
    } catch (_) {}

    final current = rtc;
    rtc = null;

    try {
      await current?.setMicPublished(false);
    } catch (_) {}
    try {
      if (cameraPublished) {
        await current?.setCameraPublished(false);
      }
    } catch (_) {}

    _unbindLiveKitEvents();

    try {
      await current?.leave();
    } catch (_) {}
    if (current is LiveKitRtcAdapter) {
      current.dispose();
    } else if (current is LocalRtcAdapter) {
      current.dispose();
    }

    cameraPublished = false;

    mySeat = null;
    muted = true;

    try {
      await roomForegroundService.stop();
    } catch (_) {}
    roomForegroundServiceStarted = false;
  }

  /// A members/state fetch failed twice in a row. Never treat the
  /// failure itself as a kick: a network drop, a 500 or an exhausted
  /// free tier all look exactly like a kick to the poll, and that
  /// false kick is what threw IDs out of rooms on their own (Vinay,
  /// 2026-11-22 — "ye problem dubara nhi honi chahiye"). Confirm with
  /// the server first — the kick marker, then a silent re-join — the
  /// same answers the resume path uses. Returns true when the room was
  /// exited (the exit itself already happened).
  Future<bool> _handleFailedRoomFetch() async {
    // Retest-4 fix, 2026-12-10: a failed fetch before the join is not
    // a kick — _connectVoice owns the initial join.
    if (!_roomJoined || _leavingRoom || !mounted || _confirmingRemoval)
      return false;
    _confirmingRemoval = true;
    try {
      bool? kicked;
      try {
        kicked = await widget.state.backend.roomKickStatus(
          roomId: widget.room.id,
          userId: widget.state.userId,
        );
      } catch (_) {
        return false;
      }
      Map<String, dynamic>? joined;
      if (kicked == false) {
        // Retest-2 fix, 2026-12-10: retry a transient re-join a few
        // times with backoff before letting decideRoomRemoval see it.
        // The old code tried ONCE, so a single overloaded re-join
        // left the room in a state where every members poll 403d
        // forever (23x room_membership_required in retest-2).
        // Definitive errors are never retried — the server's answer
        // is final there.
        const backoff = [1000, 2000];
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            joined = await widget.state.backend.joinRoomResult(
              roomId: widget.room.id,
              userId: widget.state.userId,
              displayName: widget.state.displayName,
            );
          } catch (_) {
            joined = null;
          }
          if (!_isTransientJoinError(joined) || !mounted) break;
          if (attempt < 2) {
            await Future.delayed(Duration(milliseconds: backoff[attempt]));
          }
        }
      }
      switch (decideRoomRemoval(kicked: kicked, joined: joined)) {
        case RoomRemovalAction.exitRemoved:
          await _handleKickedFromRoom();
          return true;
        case RoomRemovalAction.exitSilently:
          await _leaveRoom();
          return true;
        case RoomRemovalAction.stay:
          _kickTracker.noteFetch(ok: true);
          return false;
      }
    } finally {
      _confirmingRemoval = false;
    }
  }

  /// I was kicked out of the room: my membership row is gone, so the
  /// member list keeps failing. Stop my voice and leave the channel
  /// first (same teardown as leaving on purpose — the worker's LiveKit
  /// remove call cannot do this), then tell the user
  /// and exit. Any dismissal of the dialog exits the room.
  Future<void> _handleKickedFromRoom() async {
    if (_leavingRoom) return;
    _leavingRoom = true;
    widget.state.clearMinimizedRoom(roomId: widget.room.id);
    await _disconnectRoomRuntime();
    if (!mounted) return;
    await NavGuard.showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Removed from room'),
        content: const Text(
          'You were removed from this room by the room owner or an admin.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _leaveServerMembership() async {
    _leavingRoom = true;
    if (!widget.state.backendConnected) return;
    for (var attempt = 0; attempt < 3; attempt += 1) {
      try {
        final ok = await widget.state.backend.leaveRoom(
          roomId: widget.room.id,
          userId: widget.state.userId,
        );
        if (ok) return;
      } catch (_) {}
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 180));
      }
    }
  }

  Future<void> _cleanupMinimizedRoom() async {
    await _leaveServerMembership();
    await _disconnectRoomRuntime();
  }

  Future<void> _minimizeRoom() async {
    if (!mounted) return;
    final displayRoom = RoomSummary(
      id: widget.room.id,
      displayId: widget.room.displayId,
      name: roomName,
      ownerName: widget.room.ownerName,
      ownerUserId: widget.room.ownerUserId,
      online: roomMembers.length,
      seatCount: roomSeatCount,
      avatarKey: roomAvatarKey,
      partyMode: roomPartyMode,
      roomMode: roomMode,
    );
    final roomRoute = ModalRoute.of(context);
    widget.state.showMinimizedRoom(
      room: displayRoom,
      onResume: () {
        if (!mounted) return;
        final navigator = Navigator.of(context);
        if (roomRoute != null) {
          navigator.popUntil((route) => route == roomRoute);
        }
        widget.state.clearMinimizedRoom(roomId: widget.room.id);
      },
      onClose: () async {
        await _cleanupMinimizedRoom();
        if (!mounted) {
          widget.state.clearMinimizedRoom(roomId: widget.room.id);
          return;
        }
        final navigator = Navigator.of(context);
        if (roomRoute != null) {
          navigator.popUntil((route) => route == roomRoute);
        }
        widget.state.clearMinimizedRoom(roomId: widget.room.id);
        if (navigator.canPop()) {
          navigator.pop();
        }
      },
    );

    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(builder: (_) => HomeShell(state: widget.state)),
    );
    if (mounted) {
      widget.state.clearMinimizedRoom(roomId: widget.room.id);
    }
  }

  /// Top-of-room banner tap (Vinay, 2026-11-22): a banner that names
  /// another room (a Rocket launch or big gift elsewhere) takes the
  /// user into that room. The current room is left first (same
  /// teardown as _leaveRoom), then this screen pops with the target
  /// room id — the home shell opens that room on return. Tapping a
  /// banner for the room the user is already in does nothing.
  /// (Oyaar video, Vinay 2026-11-22: tapping a cross-room banner
  /// first asks "Enter this room?" — Cancel / Confirm — and only
  /// Confirm enters the room.)
  Future<void> _onTopBannerTap(String roomId) async {
    if (!mounted || roomId.isEmpty || roomId == widget.room.id) return;
    final confirmed = await NavGuard.showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Enter this room?'),
        content: const Text(
          'Tip: Swipe left on the floating panel to close it quickly',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirm'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    widget.state.clearMinimizedRoom(roomId: widget.room.id);
    await _leaveServerMembership();
    await _disconnectRoomRuntime();
    if (mounted) Navigator.of(context).pop(roomId);
  }

  Future<void> _leaveRoom() async {
    // Exit always tears down the local room first-class resources. The server
    // membership request is retried, but a transient network error must never
    // leave mic/RTC/foreground-service work running after the user exits.
    // Retest-4 fix, 2026-12-10: stop the 6s poll timer FIRST — the
    // teardown below (leave POST + RTC disconnect) takes seconds, and a
    // tick in that window used to fire the room loaders after the
    // membership row was already deleted (~2-5x 403s per leave). The
    // loaders are also gated on _leavingRoom (set in
    // _leaveServerMembership), but the timer must not even tick.
    roomPollTimer?.cancel();
    roomPollTimer = null;
    widget.state.clearMinimizedRoom(roomId: widget.room.id);
    await _leaveServerMembership();
    await _disconnectRoomRuntime();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _openGames() async {
    final selection = await NavGuard.showSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .6,
        child: GamesScreen(
          state: widget.state,
          roomId: widget.room.id,
          roomOwnerUserId: widget.room.ownerUserId,
          // Ludo board banner Confirm (H5 popup me Confirm ho chuka
          // hai): sheet band karke target room selection me do — neeche
          // wahi top-banner teardown chalega, dobara dialog nahi.
          onOpenRoom: (roomId) =>
              Navigator.pop(sheetContext, 'banner-room:$roomId'),
          onGameRoom: () => Navigator.pop(context, 'convert-game-room'),
          onFruitParty: () => Navigator.pop(context, 'fruit-party'),
          onGreedyGirl: () => Navigator.pop(context, 'greedy-girl'),
          onAviator: () => Navigator.pop(context, 'aviator'),
          onLucky777: () => Navigator.pop(context, 'lucky777'),
          onMegaWheel: () => Navigator.pop(context, 'megawheel'),
          onDragonTiger: () => Navigator.pop(context, 'dragontiger'),
          onToggleMic: _toggleMic,
          micOn: () => mySeat != null && !muted,
          hasMicSeat: () => mySeat != null,
        ),
      ),
    );
    if (!mounted) return;
    if (selection == 'convert-game-room') {
      if (roomMode == 'game') return;
      final ok = await _saveRoomConfiguration(nextRoomMode: 'game');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'This room is now a Game Room.'
                : 'This room could not be converted to Game Room.',
          ),
        ),
      );
    } else if (selection == 'fruit-party') {
      // Half-screen overlay: the room stays visible on top, the game
      // plays in the bottom half (Vinay, 2026-12-03).
      if (mounted) {
        setState(() {
          _overlayGamePage = H5Page.girlsParty;
          _overlayGameTop = null;
        });
        unawaited(_connectGameLive('fruit-party'));
      }
    } else if (selection != null && selection.startsWith('banner-room:')) {
      // Ludo banner room open: same leave teardown as a top-of-room
      // banner tap (_onTopBannerTap) minus the dialog — the H5 popup
      // already confirmed. Pop with the target id; the home shell
      // opens that room on return.
      final String targetRoomId = selection
          .substring('banner-room:'.length)
          .trim();
      if (targetRoomId.isEmpty || targetRoomId == widget.room.id) return;
      widget.state.clearMinimizedRoom(roomId: widget.room.id);
      await _leaveServerMembership();
      await _disconnectRoomRuntime();
      if (mounted) Navigator.of(context).pop(targetRoomId);
    } else if (selection == 'greedy-girl') {
      if (mounted) {
        setState(() {
          _overlayGamePage = H5Page.greedyGirl;
          _overlayGameTop = null;
        });
        unawaited(_connectGameLive('greedy-girl'));
      }
    } else if (selection == 'aviator') {
      if (mounted) {
        setState(() {
          _overlayGamePage = H5Page.aviator;
          _overlayGameTop = null;
        });
        unawaited(_connectGameLive('aviator'));
      }
    } else if (selection == 'lucky777') {
      // Solo slot: result comes back on the bridge reply itself,
      // no live game channel needed.
      if (mounted) {
        setState(() {
          _overlayGamePage = H5Page.lucky777;
          _overlayGameTop = null;
        });
      }
    } else if (selection == 'megawheel') {
      // Solo wheel: result comes back on the bridge reply itself,
      // no live game channel needed.
      if (mounted) {
        setState(() {
          _overlayGamePage = H5Page.megawheel;
          _overlayGameTop = null;
        });
      }
    } else if (selection == 'dragontiger') {
      // Solo card game: result comes back on the bridge reply
      // itself, no live game channel needed.
      if (mounted) {
        setState(() {
          _overlayGamePage = H5Page.dragontiger;
          _overlayGameTop = null;
        });
      }
    }
  }

  /// Room events banner picture (Mr. Wrong, 2026-12-10): each event has
  /// its own picture. Weekly CP and Family Party use bundled assets;
  /// VIP Celebration uses the gold silk from the shared H5 bucket (the
  /// same picture as the approved preview) with a gold gradient + crown
  /// fallback when offline.
  Widget _roomEventPicture(int index) {
    switch (index) {
      case 1:
        return Image.network(
          'https://storage.googleapis.com/darkvibex-h5/vip/vip_gold_bg.jpg',
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: <Color>[Color(0xFF8A6D1B), Color(0xFFFFD700)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: const Center(
              child: Icon(
                Icons.workspace_premium_rounded,
                color: Colors.white,
                size: 24,
              ),
            ),
          ),
        );
      case 2:
        return Image.asset(
          'assets/images/family_banner_new.webp',
          fit: BoxFit.cover,
        );
      default:
        return Image.asset(
          'assets/images/cp_card_reference.webp',
          fit: BoxFit.cover,
        );
    }
  }

  /// Room events banner tap (Mr. Wrong, 2026-12-10): opens the tapped
  /// event as a bottom sheet the same size as the game page (60% of
  /// screen height) — Weekly CP, VIP Celebration, Family Party. Same
  /// destination screens as the Events page in the Party tab.
  Future<void> _openRoomEvent(int index) async {
    final Widget page;
    switch (index) {
      case 0:
        page = CpRankingScreen(state: widget.state);
        break;
      case 1:
        page = H5WebViewScreen(
          page: H5Page.vip,
          queryParams: <String, String>{
            if (widget.state.userId.trim().isNotEmpty)
              'userId': widget.state.userId,
          },
        );
        break;
      default:
        page = TopFamiliesScreen(state: widget.state);
        break;
    }
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          SizedBox(height: MediaQuery.sizeOf(context).height * .6, child: page),
    );
  }

  /// Room events banner H5 message (DvxEventBanners JS channel, Mr. Wrong,
  /// 2026-12-10): the H5 carousel sends {action:'open', target:...,
  /// eventPage:...} / {action:'open', target:'room', roomId} /
  /// {action:'openUrl', url} — event taps open the H5 events page
  /// (room-events.html, "Coming Soon" for now) FULL SCREEN; room: links
  /// open the room; https: links open the browser.
  void _handleEventBannersMessage(String raw) {
    late final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final String action = (msg['action'] ?? '').toString();
    if (action == 'openUrl') {
      final String url = (msg['url'] ?? '').toString().trim();
      final Uri? uri = Uri.tryParse(url);
      if (uri != null &&
          uri.scheme.toLowerCase() == 'https' &&
          uri.host.isNotEmpty) {
        unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      }
      return;
    }
    if (action != 'open') return;
    final String target = (msg['target'] ?? '').toString();
    if (target == 'room') {
      final String roomId = (msg['roomId'] ?? '').toString().trim();
      if (roomId.isEmpty) return;
      for (final room in widget.state.rooms) {
        if (room.id == roomId ||
            formatPublicUserId(room.roomNumber) == formatPublicUserId(roomId)) {
          unawaited(
            NavGuard.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => RoomScreen(state: widget.state, room: room),
              ),
            ),
          );
          return;
        }
      }
      return;
    }
    if (target.isEmpty) return;
    // Event slug → open the H5 events page FULL SCREEN (Mr. Wrong,
    // 2026-12-10: "Full screen page khulega"). The page shows the
    // event picture + name + "Coming Soon" for now. name/img/app come
    // from the carousel's eventPage URL.
    final Map<String, String> eventParams = <String, String>{
      'event': target,
      'app': 'vybed',
    };
    final String eventPage = (msg['eventPage'] ?? '').toString();
    if (eventPage.isNotEmpty) {
      final Uri? eventUri = Uri.tryParse(eventPage);
      if (eventUri != null) {
        for (final MapEntry<String, String> e
            in eventUri.queryParameters.entries) {
          if (e.value.isNotEmpty) eventParams[e.key] = e.value;
        }
      }
    }
    unawaited(
      NavGuard.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => H5WebViewScreen(
            page: H5Page.roomEvents,
            state: widget.state,
            queryParams: eventParams,
            onEventBannersMessage: (String closeRaw) {
              try {
                final Map<String, dynamic> closeMsg =
                    jsonDecode(closeRaw) as Map<String, dynamic>;
                if ((closeMsg['action'] ?? '').toString() == 'close' &&
                    mounted) {
                  Navigator.of(context).pop();
                }
              } catch (_) {
                // Not a close message — ignore.
              }
            },
          ),
        ),
      ),
    );
  }

  /// Room share sheet (): "Invite your friends to play
  /// together" — copy link, WhatsApp, Facebook, Messenger, system share.
  /// (VybeD targets only; no third-party friends.)
  Future<void> _showRoomShareSheet() async {
    if (!mounted) return;
    final roomId = formatPublicUserId(widget.room.roomNumber);
    final text = 'Join my room "$roomName" on VybeD! Room ID: $roomId';
    await NavGuard.showSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Invite your friends to play together',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _shareTarget(
                      label: 'Copy link',
                      icon: Icons.link_rounded,
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (mounted) {
                          Navigator.pop(sheetContext);
                          _shareRoomId();
                        }
                      },
                    ),
                    _shareTarget(
                      label: 'WhatsApp',
                      icon: Icons.chat_rounded,
                      onTap: () async {
                        final uri = Uri.parse(
                          'https://wa.me/?text=${Uri.encodeComponent(text)}',
                        );
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      },
                    ),
                    _shareTarget(
                      label: 'Facebook',
                      icon: Icons.facebook_rounded,
                      onTap: () async {
                        final uri = Uri.parse(
                          'https://www.facebook.com/sharer/sharer.php?u=${Uri.encodeComponent(text)}',
                        );
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      },
                    ),
                    _shareTarget(
                      label: 'Messenger',
                      icon: Icons.message_rounded,
                      onTap: () async {
                        final uri = Uri.parse(
                          'https://www.facebook.com/dialog/send?link=${Uri.encodeComponent(text)}',
                        );
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () async {
                    Navigator.pop(sheetContext);
                    await SharePlus.instance.share(ShareParams(text: text));
                  },
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _shareTarget({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: TinniPalette.panel2,
              child: Icon(icon, color: TinniPalette.brightGold),
            ),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Future<void> _shareRoomId() async {
    await Clipboard.setData(
      ClipboardData(text: formatPublicUserId(widget.room.roomNumber)),
    );
    final result = widget.state.backendConnected
        ? await widget.state.backend.shareRoomForIdLevel(
            userId: widget.state.userId,
            roomId: widget.room.id,
          )
        : null;
    await widget.state.refreshIdLevel(notify: false);
    if (!mounted) return;
    final gained =
        int.tryParse(result?['id_level_daily_exp']?.toString() ?? '') ?? 0;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          gained > 0
              ? 'Room ID copied • +$gained ID Level EXP today'
              : 'Room ID copied. Daily room-share EXP was already claimed.',
        ),
      ),
    );
  }

  Color get _roomThemeColor => switch (roomThemeId) {
    // Official theme: dark purple base behind the dragon image.
    'official' => const Color(0xA61E0B33),
    'midnight' => const Color(0xA6111B32),
    'rose' => const Color(0xA632192B),
    'forest' => const Color(0xA614281F),
    'gold' => const Color(0xA6171006),
    'halloween' => const Color(0xA60B3D3A),
    'star-girl' => const Color(0xA61B1040),
    'knight-errant' => const Color(0xA63B1F5E),
    'voyage' => const Color(0xA60A1E3C),
    'throne' => const Color(0xA62A1A05),
    'mystic-camel' => const Color(0xA64A2C0A),
    'giftbox' => const Color(0xA65E1040),
    'heartbeat' => const Color(0xA67A1030),
    'blossom' => const Color(0xA68E4A7A),
    'misty' => const Color(0xA60B4A3A),
    'oriental' => const Color(0xA66B0F0F),
    'sapphire' => const Color(0xA60F2A6B),
    _ => Colors.transparent,
  };

  /// Applies a room theme by id (used by the Room theme store) and
  /// returns the raw server result so the caller can show the failure
  /// itself: the store is a bottom sheet, and a SnackBar shown from the
  /// room screen's context renders UNDER the sheet, invisible
  /// (retest-2 fix, 2026-12-10 — the 403 room_admin_required was
  /// shown, just never seen).
  Future<Map<String, dynamic>?> applyRoomTheme(String themeId) async {
    return _saveRoomConfigurationResult(themeId: themeId);
  }

  /// Human-readable message for a failed room-settings save, shared
  /// by the room screen SnackBar and the theme store sheet (retest-2
  /// fix, 2026-12-10).
  String roomSettingsErrorMessage(Map<String, dynamic>? result) {
    final error = result?['error']?.toString() ?? '';
    return error == 'room_admin_required'
        ? 'Only the room owner or admin can change this setting.'
        : error == 'room_membership_required'
        ? 'You are not a member of this room anymore.'
        : error == 'room_not_found'
        ? 'This room no longer exists.'
        : result == null
        ? 'Could not save this setting. Check your connection and try again.'
        : 'Could not save this setting.';
  }

  Future<void> _showRoomMusic() async {
    // Basic tools > BGM (Mr. Wrong, 2026-12-15): song chal raha ho
    // (ya pause ho) to BGM touch karte hi sirf chota panel show ho —
    // pause/play + stop/off usi me, pura bada page nahi. Song na ho
    // to playlist page khule jahan se song play kare.
    if (mySeat == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Take a seat to control room music')),
      );
      return;
    }
    if (roomMusic.current != null) {
      setState(() => _musicPanelVisible = true);
      return;
    }
    await _openBgmPlaylist();
  }

  Future<void> _openBgmPlaylist() async {
    // Room BGM: playlist page. Tap a song to play it (green equalizer =
    // playing). "add music" opens the local music page. Server broadcast
    // (room-wide BGM) is NOT built yet — it connects when the Oracle
    // server arrives; for now music plays on this device only.
    // Playlist se back karne par chota panel bhi screen par nahi
    // rahega — song bajta rahega, panel sirf BGM touch par aayega.
    if (_musicPanelVisible) {
      setState(() => _musicPanelVisible = false);
    }
    await roomMusic.loadLocalSongs();
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .88,
              child: _BgmPlaylistPage(
                state: this,
                onRefresh: () => refresh(() {}),
                onAddMusic: () async {
                  await _showLocalMusicPage(sheetContext);
                  refresh(() {});
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showLocalMusicPage([BuildContext? sheetContext]) async {
    await roomMusic.loadLocalSongs();
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: sheetContext ?? context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .88,
              child: _BgmLocalMusicPage(
                state: this,
                onRefresh: () => refresh(() {}),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showLuckyPouch() async {
    if (!widget.state.backendConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connect to the room server to use Red Pocket (LP)'),
        ),
      );
      return;
    }
    Future<Map<String, dynamic>?> refreshPouch() async {
      final response = await widget.state.backend.roomLuckyPouch(
        roomId: widget.room.id,
      );
      final pouch = response?['pouch'];
      return pouch is Map ? Map<String, dynamic>.from(pouch) : null;
    }

    var pouch = await refreshPouch();
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, refresh) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Red Pocket (LP)',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                if (pouch == null) ...[
                  const Text(
                    'No active Red Pocket. Members can create one using their coins.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () async {
                      final values = await NavGuard.showDialog<(int, int)>(
                        context: sheetContext,
                        builder: (dialogContext) {
                          const allowed = <int, List<int>>{
                            5: <int>[
                              100000,
                              500000,
                              1000000,
                              2000000,
                              5000000,
                              8000000,
                              10000000,
                            ],
                            20: <int>[
                              100000,
                              500000,
                              1000000,
                              2000000,
                              5000000,
                              8000000,
                              10000000,
                            ],
                            50: <int>[
                              500000,
                              1000000,
                              2000000,
                              5000000,
                              8000000,
                              10000000,
                            ],
                            100: <int>[
                              1000000,
                              2000000,
                              5000000,
                              8000000,
                              10000000,
                            ],
                            200: <int>[
                              1000000,
                              2000000,
                              5000000,
                              8000000,
                              10000000,
                            ],
                            500: <int>[2000000, 5000000, 8000000, 10000000],
                          };
                          var slots = 5;
                          var coins = 100000;
                          return StatefulBuilder(
                            builder: (dialogContext, setDialogState) {
                              final coinOptions = allowed[slots]!;
                              return AlertDialog(
                                title: const Text('Create Red Pocket (LP)'),
                                content: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    DropdownButtonFormField<int>(
                                      value: slots,
                                      decoration: const InputDecoration(
                                        labelText: 'People',
                                      ),
                                      items: allowed.keys
                                          .map(
                                            (n) => DropdownMenuItem(
                                              value: n,
                                              child: Text('$n people'),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (value) {
                                        if (value == null) return;
                                        setDialogState(() {
                                          slots = value;
                                          final next = allowed[slots]!;
                                          if (!next.contains(coins)) {
                                            coins = next.first;
                                          }
                                        });
                                      },
                                    ),
                                    const SizedBox(height: 12),
                                    DropdownButtonFormField<int>(
                                      value: coins,
                                      decoration: const InputDecoration(
                                        labelText: 'Coin amount',
                                      ),
                                      items: coinOptions
                                          .map(
                                            (n) => DropdownMenuItem(
                                              value: n,
                                              child: Text(
                                                '${_compactRoomCoins(n)} coins',
                                              ),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (value) {
                                        if (value != null) {
                                          setDialogState(() => coins = value);
                                        }
                                      },
                                    ),
                                  ],
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext),
                                    child: const Text('Cancel'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(
                                      dialogContext,
                                      (coins, slots),
                                    ),
                                    child: const Text('Create'),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                      );
                      if (values == null) return;
                      final result = await widget.state.backend
                          .createRoomLuckyPouch(
                            roomId: widget.room.id,
                            userId: widget.state.userId,
                            totalCoins: values.$1,
                            slots: values.$2,
                            requestId:
                                '${widget.state.userId}-${DateTime.now().microsecondsSinceEpoch}',
                          );
                      final balance = int.tryParse(
                        result?['coin_balance']?.toString() ?? '',
                      );
                      if (balance != null) widget.state.setCoinBalance(balance);
                      pouch = await refreshPouch();
                      _applyLpPouch(pouch);
                      if (pouch == null && mounted)
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Could not create pouch. Check your coin balance or active pouch.',
                            ),
                          ),
                        );
                      refresh(() {});
                    },
                    icon: const Icon(Icons.redeem_rounded),
                    label: const Text('Create with coins'),
                  ),
                ] else ...[
                  Text(
                    '${pouch!['remaining_coins']} coins left • ${pouch!['remaining_slots']} winners',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed:
                        (pouch!['claimed'] == true ||
                                pouch!['claimed']?.toString() == '1') ||
                            (int.tryParse(
                                      pouch!['remaining_slots']?.toString() ??
                                          '0',
                                    ) ??
                                    0) ==
                                0
                        ? null
                        : () async {
                            final result = await widget.state.backend
                                .claimRoomLuckyPouch(
                                  roomId: widget.room.id,
                                  userId: widget.state.userId,
                                );
                            final amount = int.tryParse(
                              result?['amount']?.toString() ?? '',
                            );
                            final balance = int.tryParse(
                              result?['coin_balance']?.toString() ?? '',
                            );
                            if (balance != null)
                              widget.state.setCoinBalance(balance);
                            if (amount != null && mounted)
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Red Pocket (LP): +$amount coins',
                                  ),
                                ),
                              );
                            pouch = await refreshPouch();
                            _applyLpPouch(pouch);
                            refresh(() {});
                          },
                    icon: const Icon(Icons.card_giftcard_rounded),
                    label: Text(
                      (pouch!['claimed'] == true ||
                              pouch!['claimed']?.toString() == '1')
                          ? 'Already claimed'
                          : 'Claim coins',
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      pouch = await refreshPouch();
                      refresh(() {});
                    },
                    child: const Text('Refresh'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Lucky Number MULTIPLAYER game (VybeD design, 2026-12-04).
  // Only the room owner/admin can start a game. Settings: Price
  // (Free/10k/2lc/3lc/5lc) + Range (1-9/10-99/100-999) + Participate
  // AUTO 10. Join: floating semi-transparent panel in the middle of
  // the room with 10 small seats; tap a seat -> Join/Cancel; Join ->
  // DP shows on that seat. 60s to join; <2 join = auto-cancel.
  // Start: creator taps START (gray until 2 join, green when 2+
  // join; Cancel left, Start right). Coins cut IMMEDIATELY after
  // game starts (wallet re-checked first; anyone who spent their
  // coins after joining is auto-removed, "removed" in front of
  // their name). Draw: 120s from game start; highest number wins;
  // tie = tied re-draw (120s again, "same number try again" in the
  // panel + chat); winner gets pot minus 10% tax (5% room owner +
  // 5% company).
  Future<void> _showLuckyNumber() async {
    if (!widget.state.backendConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connect to the room server to play Lucky Number.'),
        ),
      );
      return;
    }
    // If a game is already active, open its panel. Otherwise the
    // creator (owner/admin) gets the settings sheet; everyone else
    // sees the join panel once a game exists.
    final current = await widget.state.backend.getLuckyGame(
      roomId: widget.room.id,
    );
    if (!mounted) return;
    final game = current?['game'] as Map<String, dynamic>?;
    if (game != null) {
      _openLuckyGamePanel();
      return;
    }
    if (isRoomHost || isRoomAdmin) {
      await _showLuckyNumberSettings();
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No Lucky Number game right now.')),
    );
  }

  void _openLuckyGamePanel() {
    if (!mounted) return;
    NavGuard.showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: .35),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20),
        child: _LuckyGamePanel(state: this),
      ),
    );
  }

  // ignore: unused_element
  Future<void> _refreshLuckyGame() async {
    final current = await widget.state.backend.getLuckyGame(
      roomId: widget.room.id,
    );
    if (!mounted) return;
    final game = current?['game'] as Map<String, dynamic>?;
    setState(() => luckyGame = game);
    if (game != null && game['status'] == 'finished') {
      final winnerId = game['winner_user_id']?.toString();
      if (winnerId != null && winnerId.isNotEmpty) {
        final winner = (game['players'] as List?)?.firstWhere(
          (p) => p is Map && p['user_id']?.toString() == winnerId,
          orElse: () => null,
        );
        final name = winner is Map
            ? (winner['display_name']?.toString() ?? 'Someone')
            : 'Someone';
        final pot = int.tryParse(game['pot']?.toString() ?? '') ?? 0;
        if (pot > 0) {
          setState(
            () => chat.add(<String, dynamic>{
              'user_id': winnerId,
              'display_name': name,
              'text': 'Lucky number winner: $name',
              'is_lucky_number': true,
              'lucky_number': 0,
              'avatar_key': winner is Map
                  ? (winner['avatar_key']?.toString() ?? '')
                  : '',
              'active_vip_level': 0,
            }),
          );
          _scrollChatToLatest();
        }
      }
      unawaited(widget.state.refreshWallet());
    }
  }

  Future<void> _toggleRoomSound() async {
    // Room sound: turns OFF the room's voice for THIS user only (self-mute
    // of room audio + room music on this device).
    final nextMuted = !roomSoundMuted;
    try {
      await rtc?.setRemoteAudioEnabled(!nextMuted);
    } catch (_) {}
    await roomMusic.setOutputMuted(nextMuted);
    if (!mounted) return;
    setState(() => roomSoundMuted = nextMuted);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dvx.room.sound.muted', nextMuted);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(nextMuted ? 'Room sound off' : 'Room sound on')),
    );
  }

  Future<void> _setMicMode(String mode) async {
    if (!isRoomHost) return;
    final result = await widget.state.backend.setRoomControl(
      roomId: widget.room.id,
      userId: widget.state.userId,
      action: 'mic_mode',
      micMode: mode,
    );
    if (!mounted) return;
    if (result?['ok'] == true) {
      setState(() => roomMicMode = mode == 'apply' ? 'apply' : 'free');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            roomMicMode == 'free' ? 'Free mic enabled' : 'Request mic enabled',
          ),
        ),
      );
      await _loadRoomControls();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mic mode could not be changed')),
      );
    }
  }

  Future<void> _showMicModeControl() async {
    if (!isRoomHost) return;
    final selected = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Mic Type',
                  style: TextStyle(
                    color: TinniPalette.gold,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                subtitle: Text('Choose how users can take an empty mic.'),
              ),
              RadioListTile<String>(
                value: 'free',
                groupValue: roomMicMode,
                title: const Text('Free mic'),
                subtitle: const Text(
                  'Users can take any unlocked empty mic directly.',
                ),
                onChanged: (value) => Navigator.pop(sheetContext, value),
              ),
              RadioListTile<String>(
                value: 'apply',
                groupValue: roomMicMode,
                title: const Text('Request mic'),
                subtitle: const Text(
                  'Users send a request; owner/admin approves it.',
                ),
                onChanged: (value) => Navigator.pop(sheetContext, value),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null) await _setMicMode(selected);
  }

  Future<void> _showVipOnlyRoom() async {
    if (!isRoomHost) return;
    final selected = await NavGuard.showSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'VIP-only Room',
                  style: TextStyle(
                    color: TinniPalette.gold,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                subtitle: Text('Choose who can enter this room.'),
              ),
              RadioListTile<int>(
                value: 0,
                groupValue: roomVipOnly,
                title: const Text('Everyone'),
                subtitle: const Text('Any member can enter.'),
                onChanged: (value) => Navigator.pop(sheetContext, value),
              ),
              RadioListTile<int>(
                value: 1,
                groupValue: roomVipOnly,
                title: const Text('VIP 1+'),
                subtitle: const Text('VIP 1 to VIP 18 members can enter.'),
                onChanged: (value) => Navigator.pop(sheetContext, value),
              ),
              RadioListTile<int>(
                value: 5,
                groupValue: roomVipOnly,
                title: const Text('VIP 5+'),
                subtitle: const Text('Only VIP 5 and above can enter.'),
                onChanged: (value) => Navigator.pop(sheetContext, value),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (selected > 0 &&
        !VipPolicy.canEnterVipOnlyRoom(
          widget.state.vipLevel,
          active: widget.state.vipIsActive,
          requiredLevel: 10,
        )) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('VIP10 is required to make a VIP-only room'),
        ),
      );
      return;
    }
    final result = await widget.state.backend.setRoomControl(
      roomId: widget.room.id,
      userId: widget.state.userId,
      action: 'vip_only',
      vipOnly: selected,
    );
    if (!mounted) return;
    if (result?['ok'] == true) {
      setState(() => roomVipOnly = selected);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            selected == 0
                ? 'Room is open to everyone now'
                : 'Room is VIP $selected+ only now',
          ),
        ),
      );
    } else if (result?['error'] == 'vip_only_requires_vip10') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('VIP10 is required to make a VIP-only room'),
        ),
      );
    }
  }

  Future<void> _showMicRequests() async {
    if (!isRoomAdmin) return;
    await _loadRoomControls();
    if (!mounted) return;
    await NavGuard.showSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .58,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Mic Requests',
                            style: TextStyle(
                              color: TinniPalette.gold,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        Text('${seatRequests.length} pending'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: seatRequests.isEmpty
                        ? const Center(child: Text('No pending mic requests'))
                        : ListView.builder(
                            itemCount: seatRequests.length,
                            itemBuilder: (context, index) {
                              final request = seatRequests[index];
                              final userId =
                                  request['user_id']?.toString() ?? '';
                              final displayName = request['display_name']
                                  ?.toString()
                                  .trim();
                              final seat =
                                  int.tryParse(
                                    request['seat_index']?.toString() ?? '',
                                  ) ??
                                  0;
                              final avatar =
                                  request['avatar_key']?.toString() ?? '';
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundImage: avatar.isEmpty
                                      ? null
                                      : NetworkImage(
                                          widget.state.backend.fileUrl(avatar),
                                          headers:
                                              widget.state.backend.fileHeaders,
                                        ),
                                  child: avatar.isEmpty
                                      ? const Icon(Icons.person_rounded)
                                      : null,
                                ),
                                title: Text(
                                  displayName == null || displayName.isEmpty
                                      ? 'User'
                                      : displayName,
                                ),
                                subtitle: Text('Requests Seat ${seat + 1}'),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Reject',
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        color: Colors.redAccent,
                                      ),
                                      onPressed: () async {
                                        await widget.state.backend
                                            .resolveRoomSeatRequest(
                                              roomId: widget.room.id,
                                              userId: widget.state.userId,
                                              targetUserId: userId,
                                              approved: false,
                                            );
                                        await _loadRoomControls();
                                        if (sheetContext.mounted)
                                          refresh(() {});
                                      },
                                    ),
                                    IconButton(
                                      tooltip: 'Approve',
                                      icon: const Icon(
                                        Icons.check_rounded,
                                        color: Colors.greenAccent,
                                      ),
                                      onPressed: () async {
                                        final result = await widget
                                            .state
                                            .backend
                                            .resolveRoomSeatRequest(
                                              roomId: widget.room.id,
                                              userId: widget.state.userId,
                                              targetUserId: userId,
                                              approved: true,
                                            );
                                        if (result?['ok'] == true) {
                                          await _loadRoomMembers();
                                        }
                                        await _loadRoomControls();
                                        if (sheetContext.mounted)
                                          refresh(() {});
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showSeatControls(int seat) async {
    if (!isRoomAdmin || seat < 0 || seat >= roomSeatCount) return;
    final member = membersBySeat[seat];
    final locked = lockedSeats.contains(seat);
    final roomMuted = roomMutedSeats.contains(seat);
    final memberId = member?['user_id']?.toString() ?? '';
    final memberIsOwner =
        memberId.isNotEmpty && memberId == widget.room.ownerUserId;
    final memberIsAdmin = _seatMemberIsAdmin(member);

    if (member != null && !isRoomHost && (memberIsOwner || memberIsAdmin)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            memberIsOwner
                ? 'Admin cannot mute, lock or seat down the room owner.'
                : 'Admin cannot control another admin seat.',
          ),
        ),
      );
      return;
    }

    await NavGuard.showSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 18),
        decoration: BoxDecoration(
          // Floating options: 40% semi-transparent background, text saaf.
          color: const Color(0xFF140A2E).withValues(alpha: 0.60),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white24),
        ),
        child: SafeArea(
          key: const Key('reference-seat-control-panel'),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
            children: [
              ListTile(
                leading: const TinniGlowIcon(icon: Icons.event_seat_rounded),
                title: Text('Seat ${seat + 1}'),
                subtitle: Text(
                  member == null
                      ? (locked ? 'Empty • Locked' : 'Empty')
                      : (member['display_name']?.toString() ?? 'Occupied'),
                ),
              ),
              ListTile(
                key: const Key('seat-control-lock'),
                leading: Icon(
                  locked ? Icons.lock_open_rounded : Icons.lock_rounded,
                ),
                title: Text(locked ? 'Seat Unlock' : 'Seat Lock'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final result = await widget.state.backend.setRoomControl(
                    roomId: widget.room.id,
                    userId: widget.state.userId,
                    action: 'seat_lock',
                    seatIndex: seat,
                    locked: !locked,
                  );
                  if (result?['ok'] == true) {
                    await _loadRoomControls();
                  } else if (mounted) {
                    final error = result?['error']?.toString() ?? '';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          error.isEmpty
                              ? 'Seat lock could not be changed'
                              : error.replaceAll('_', ' '),
                        ),
                      ),
                    );
                  }
                },
              ),
              ListTile(
                key: const Key('seat-control-mute'),
                leading: Icon(
                  roomMuted ? Icons.mic_rounded : Icons.mic_off_rounded,
                ),
                title: Text(roomMuted ? 'Seat Unmute' : 'Seat Mute'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final result = await widget.state.backend.setRoomControl(
                    roomId: widget.room.id,
                    userId: widget.state.userId,
                    action: 'seat_mute',
                    seatIndex: seat,
                    muted: !roomMuted,
                  );
                  if (result?['ok'] == true) {
                    await _loadRoomMembers();
                    await _loadRoomControls();
                  } else if (mounted) {
                    final error = result?['error']?.toString() ?? '';
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          error.isEmpty
                              ? 'Seat mute could not be changed'
                              : error.replaceAll('_', ' '),
                        ),
                      ),
                    );
                  }
                },
              ),
              if (member == null)
                ListTile(
                  key: Key('room-seat-invite-$seat'),
                  leading: const Icon(
                    Icons.person_add_alt_1_rounded,
                    color: TinniPalette.gold,
                  ),
                  title: const Text('Invite'),
                  subtitle: Text(
                    'Invite an in-room off-seat user/admin to Seat No. ${seat + 1}.',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Future<void>.delayed(Duration.zero, () {
                      if (mounted) {
                        unawaited(_inviteOffSeatMemberToSeat(seat));
                      }
                    });
                  },
                ),
              if (member == null)
                ListTile(
                  key: const Key('seat-control-take'),
                  leading: const Icon(
                    Icons.event_seat_rounded,
                    color: TinniPalette.gold,
                  ),
                  title: const Text('Take Seat'),
                  subtitle: const Text(
                    'Owner/Admin can take this empty seat directly.',
                  ),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    if (mySeat != null && mySeat != seat) {
                      final left = await _leaveMySeat();
                      if (!left) return;
                    }
                    await _takeSeatDirect(seat);
                  },
                ),
              if (member != null &&
                  memberId != widget.state.userId &&
                  (isRoomHost || _canModerateSeatMember(member)))
                ListTile(
                  key: const Key('seat-control-down'),
                  leading: const Icon(
                    Icons.airline_seat_recline_normal_rounded,
                    color: TinniPalette.brightGold,
                  ),
                  title: const Text('Seat Down'),
                  subtitle: Text(
                    '${member['display_name']?.toString() ?? 'User'} ko audience me bheje',
                  ),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    final result = await widget.state.backend.setRoomControl(
                      roomId: widget.room.id,
                      userId: widget.state.userId,
                      action: 'seat_down',
                      seatIndex: seat,
                    );
                    if (result?['ok'] == true) {
                      await _loadRoomMembers();
                      await _loadRoomControls();
                    }
                  },
                ),
              if (mySeat == seat)
                ListTile(
                  key: const Key('seat-control-leave'),
                  leading: const Icon(
                    Icons.logout_rounded,
                    color: TinniPalette.brightGold,
                  ),
                  title: const Text('Leave this seat'),
                  onTap: () async {
                    Navigator.pop(sheetContext);
                    await _leaveMySeat();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setChatBan(String targetUserId, bool banned) async {
    final result = await widget.state.backend.setRoomControl(
      roomId: widget.room.id,
      userId: widget.state.userId,
      action: 'chat_ban',
      targetUserId: targetUserId,
      banned: banned,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result?['ok'] == true
              ? (banned ? 'User chat banned' : 'User chat unbanned')
              : 'Chat permission could not be changed',
        ),
      ),
    );
    if (result?['ok'] == true) await _loadRoomMembers();
  }

  Future<void> _showPublicScreen() async {
    if (!isRoomAdmin) {
      await NavGuard.showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Public Screen'),
          content: Text(
            publicScreenEnabled
                ? 'Everyone can type in room chat.'
                : 'Only room owner/admin can type in room chat.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
      return;
    }

    // action sheet: shows the option that is NOT active now.
    final action = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.black,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Public Screen',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            ListTile(
              title: Text(
                publicScreenEnabled
                    ? 'Room owner and admin comment only'
                    : 'Free comments on public screen',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () => Navigator.pop(
                sheetContext,
                publicScreenEnabled ? 'admin' : 'free',
              ),
            ),
            ListTile(
              title: const Text(
                'Clear comments',
                style: TextStyle(color: Colors.white),
              ),
              onTap: () => Navigator.pop(sheetContext, 'clear'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'clear') {
      await _clearRoomChat();
      return;
    }
    final enabled = action == 'free';
    final result = await widget.state.backend.setRoomControl(
      roomId: widget.room.id,
      userId: widget.state.userId,
      action: 'public_screen',
      enabled: enabled,
    );
    if (result?['ok'] == true && mounted) {
      setState(() => publicScreenEnabled = enabled);
    }
    await _loadRoomControls();
  }

  Future<void> _loadRoomEffectPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      effectsEnabled = prefs.getBool('dvx.room.effects.all') ?? true;
      roomNoticesEnabled = prefs.getBool('dvx.room.effects.notices') ?? true;
      giftEffectsEnabled = prefs.getBool('dvx.room.effects.gift') ?? true;
      giftSoundEnabled = prefs.getBool('dvx.room.effects.gift_sound') ?? true;
      giftFlyInEnabled = prefs.getBool('dvx.room.effects.gift_fly_in') ?? true;
      carEffectsEnabled = prefs.getBool('dvx.room.effects.car') ?? true;
      giftBubbleEnabled = prefs.getBool('dvx.room.effects.gift_bubble') ?? true;
      rocketBannerEnabled =
          prefs.getBool('dvx.room.effects.rocket_notice') ?? true;
      giftBannerEnabled = prefs.getBool('dvx.room.effects.gift_banner') ?? true;
      gameBannerEnabled = prefs.getBool('dvx.room.effects.game_banner') ?? true;
      blockCarEffects = prefs.getBool('dvx.room.block.car') ?? false;
      blockGiftEffects = prefs.getBool('dvx.room.block.gift') ?? false;
      blockGameplayEffects = prefs.getBool('dvx.room.block.gameplay') ?? false;
      blockGifAvatarEffects =
          prefs.getBool('dvx.room.block.gif_avatar') ?? false;
    });
  }

  Future<void> _setRoomEffectPreference(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> _showRoomEffects() async {
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .72,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 22),
                children: [
                  const ListTile(
                    leading: TinniGlowIcon(
                      icon: Icons.auto_awesome_rounded,
                      size: 22,
                      boxSize: 42,
                    ),
                    title: Text(
                      'Block effects',
                      style: TextStyle(
                        color: TinniPalette.gold,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    subtitle: Text(
                      'Choose exactly which room effects you want to see or hear.',
                    ),
                  ),
                  SwitchListTile(
                    title: const Text("Block car's effects"),
                    subtitle: const Text(
                      "After turning on, only your own car's effects will be played, others will not.",
                    ),
                    value: blockCarEffects,
                    onChanged: (value) {
                      setState(() => blockCarEffects = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference('dvx.room.block.car', value),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text("Block gift's effects"),
                    subtitle: const Text(
                      "After turned on, only effects of the gifts you sent will be played, others' will not.",
                    ),
                    value: blockGiftEffects,
                    onChanged: (value) {
                      setState(() => blockGiftEffects = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference('dvx.room.block.gift', value),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Block room gameplay effects'),
                    subtitle: Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(
                            text:
                                'After turning it on, gameplay effects such as rockets and lucky bags will not be played. ',
                          ),
                          TextSpan(
                            text:
                                'This may result in the inability to participate in certain gameplays. Please choose carefully.',
                            style: TextStyle(
                              color: Colors.orange.shade300,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                    value: blockGameplayEffects,
                    onChanged: (value) {
                      setState(() => blockGameplayEffects = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.block.gameplay',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Block GIF avatar effects'),
                    subtitle: const Text(
                      'After it is turned on, the GIF avatar will no longer be displayed. Only the first image of the GIF will be displayed.',
                    ),
                    value: blockGifAvatarEffects,
                    onChanged: (value) {
                      setState(() => blockGifAvatarEffects = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.block.gif_avatar',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('All Visual Effects'),
                    subtitle: const Text(
                      'Master switch for room visual effects.',
                    ),
                    value: effectsEnabled,
                    onChanged: (value) {
                      setState(() => effectsEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference('dvx.room.effects.all', value),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Room Notices'),
                    subtitle: const Text('Show or hide general room notices.'),
                    value: roomNoticesEnabled,
                    onChanged: (value) {
                      setState(() => roomNoticesEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.notices',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Gift Effects'),
                    subtitle: const Text('Gift animation and visual effects.'),
                    value: giftEffectsEnabled,
                    onChanged: (value) {
                      setState(() => giftEffectsEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.gift',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Gift Sound'),
                    subtitle: const Text(
                      'Sound played with supported gift effects.',
                    ),
                    value: giftSoundEnabled,
                    onChanged: (value) {
                      setState(() => giftSoundEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.gift_sound',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Gift Fly-in'),
                    subtitle: const Text(
                      'Gift entry/fly-in animation in the room.',
                    ),
                    value: giftFlyInEnabled,
                    onChanged: (value) {
                      setState(() => giftFlyInEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.gift_fly_in',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Vehicle Effect'),
                    subtitle: const Text('Vehicle room-entry animations.'),
                    value: carEffectsEnabled,
                    onChanged: (value) {
                      setState(() => carEffectsEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference('dvx.room.effects.car', value),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Gift Bubble'),
                    subtitle: const Text(
                      'Gift bubble/pop-up notices in the room.',
                    ),
                    value: giftBubbleEnabled,
                    onChanged: (value) {
                      setState(() => giftBubbleEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.gift_bubble',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Gift Banner'),
                    subtitle: const Text(
                      'Lucky win announcement and gift banners.',
                    ),
                    value: giftBannerEnabled,
                    onChanged: (value) {
                      setState(() => giftBannerEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.gift_banner',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Rocket Banner'),
                    subtitle: const Text(
                      'Rocket launch animation in the room.',
                    ),
                    value: rocketBannerEnabled,
                    onChanged: (value) {
                      setState(() => rocketBannerEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.rocket_notice',
                          value,
                        ),
                      );
                    },
                  ),
                  SwitchListTile(
                    title: const Text('Game Banner'),
                    subtitle: const Text(
                      '2-line banner at the top of the room (gift, Lucky win, Rocket, VIP entry).',
                    ),
                    value: gameBannerEnabled,
                    onChanged: (value) {
                      setState(() => gameBannerEnabled = value);
                      refresh(() {});
                      unawaited(
                        _setRoomEffectPreference(
                          'dvx.room.effects.game_banner',
                          value,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _giftReceiverAvatar(String receiverId) {
    for (final member in roomMembers) {
      if (member['user_id']?.toString() == receiverId) {
        final key = member['avatar_key']?.toString().trim() ?? '';
        if (key.isNotEmpty) return key;
      }
    }
    for (final member in membersBySeat.values) {
      if (member['user_id']?.toString() == receiverId) {
        final key = member['avatar_key']?.toString().trim() ?? '';
        if (key.isNotEmpty) return key;
      }
    }
    if (receiverId == widget.state.userId) return widget.state.avatarKey;
    return null;
  }

  String _jeevantMemberName(String? id, String fallback) {
    if (id == null || id.isEmpty) return fallback;
    if (id == widget.state.userId) return widget.state.displayName;
    for (final m in roomMembers) {
      if (m['user_id']?.toString() == id) {
        return m['display_name']?.toString() ??
            m['name']?.toString() ??
            fallback;
      }
    }
    for (final m in membersBySeat.values) {
      if (m['user_id']?.toString() == id) {
        return m['display_name']?.toString() ??
            m['name']?.toString() ??
            fallback;
      }
    }
    return fallback;
  }

  /// Jeevant counting strip registration (Mr. Wrong, 2026-12-17).
  /// Same sender+gift+receivers inside the combo window updates the
  /// same strip (xN grows in place); a different gift runs alongside
  /// in parallel, never queued. Receiver coins: normal gift 100%,
  /// Lucky gift 20% — the same rule as the seat heart.
  void _registerJeevantEffect(
    Map<String, dynamic> gift, {
    required List<String> receiverIds,
    String? senderId,
    String? senderName,
    String? receiverName,
  }) {
    if (!mounted || receiverIds.isEmpty) return;
    final jeevantCount = (int.tryParse(gift['count']?.toString() ?? '') ?? 1)
        .clamp(1, 7777);
    // coin_cost is the unit price in the catalog and the combo total
    // in server events; coin_cost_total, when present, is the total.
    final jeevantCost =
        int.tryParse(gift['coin_cost_total']?.toString() ?? '') ??
        (int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0) * jeevantCount;
    final category =
        (gift['category'] ?? gift['gift_category'] ?? gift['type'] ?? '')
            .toString()
            .toLowerCase();
    final jeevantLucky =
        gift['is_lucky'] == true ||
        gift['is_lucky'] == 1 ||
        gift['is_lucky']?.toString() == '1' ||
        category == 'lucky' ||
        (int.tryParse(gift['lucky_multiplier']?.toString() ?? '') ?? 0) > 0;
    final jeevantCoins = jeevantLucky ? (jeevantCost * 20) ~/ 100 : jeevantCost;
    final multiplier =
        int.tryParse(gift['lucky_multiplier']?.toString() ?? '') ?? 0;
    final winCoins =
        int.tryParse(gift['lucky_win_coins']?.toString() ?? '') ?? 0;
    if (winCoins > _jeevantHighestWinCoins) {
      _jeevantHighestWinCoins = winCoins;
    }
    final rawName = (gift['name']?.toString() ?? 'Gift').replaceFirst(
      RegExp(r' x\d+$'),
      '',
    );
    final jeevantKey =
        '${senderId ?? ''}:${gift['id']}:${receiverIds.join(',')}';
    final existing = _jeevantEffects
        .where((e) => e['key'] == jeevantKey)
        .firstOrNull;
    void armTimer(Map<String, dynamic> entry) {
      (entry['timer'] as Timer?)?.cancel();
      entry['timer'] = Timer(const Duration(milliseconds: 4200), () {
        if (!mounted) return;
        setState(() => _jeevantEffects.remove(entry));
      });
    }

    if (existing != null) {
      existing['count'] = (existing['count'] as int) + jeevantCount;
      existing['coins'] = (existing['coins'] as int) + jeevantCoins;
      if (multiplier > 0) existing['multiplier'] = multiplier;
      if (winCoins > 0) existing['win_coins'] = winCoins;
      armTimer(existing);
      setState(() {});
      return;
    }
    final entry = <String, dynamic>{
      'key': jeevantKey,
      'seq': ++_jeevantSeq,
      'sender_name': senderName ?? _jeevantMemberName(senderId, 'User'),
      'receiver_name':
          receiverName ??
          (receiverIds.length > 1
              ? 'All mics (${receiverIds.length})'
              : _jeevantMemberName(receiverIds.first, 'User')),
      'gift_name': rawName,
      'count': jeevantCount,
      'coins': jeevantCoins,
      'multiplier': multiplier,
      'win_coins': winCoins,
      'sender_avatar_key': _giftReceiverAvatar(senderId ?? ''),
    };
    armTimer(entry);
    _jeevantEffects.add(entry);
    while (_jeevantEffects.length > 4) {
      final old = _jeevantEffects.removeAt(0);
      (old['timer'] as Timer?)?.cancel();
    }
    setState(() {});
  }

  /// Attach a Lucky win to the matching counting strip (own press or
  /// another sender's announcement) so the win orb / card read it.
  void _updateJeevantWin({
    required int multiplier,
    required int winCoins,
    String? giftId,
  }) {
    if (!mounted || winCoins <= 0) return;
    if (winCoins > _jeevantHighestWinCoins) {
      _jeevantHighestWinCoins = winCoins;
    }
    Map<String, dynamic>? target;
    for (final e in _jeevantEffects.reversed) {
      if (giftId == null ||
          giftId.isEmpty ||
          (e['key'] as String).contains(':$giftId:')) {
        target = e;
        break;
      }
    }
    if (target == null) return;
    target['multiplier'] = multiplier;
    target['win_coins'] = winCoins;
    setState(() {});
  }

  /// Optimistic strip rollback: a failed send takes its xN / +coins
  /// back off the strip at once (same press, exactly once).
  void _rollbackJeevantEffect(
    Map<String, dynamic> gift,
    List<String> receiverIds,
    int comboCount,
  ) {
    if (!mounted || receiverIds.isEmpty) return;
    final key = '${widget.state.userId}:${gift['id']}:${receiverIds.join(',')}';
    final entry = _jeevantEffects.where((e) => e['key'] == key).firstOrNull;
    if (entry == null) return;
    final unit = int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0;
    final category =
        (gift['category'] ?? gift['gift_category'] ?? gift['type'] ?? '')
            .toString()
            .toLowerCase();
    final total = unit * comboCount;
    final coins = category == 'lucky' ? (total * 20) ~/ 100 : total;
    final nextCount = (entry['count'] as int) - comboCount;
    if (nextCount <= 0) {
      (entry['timer'] as Timer?)?.cancel();
      setState(() => _jeevantEffects.remove(entry));
      return;
    }
    entry['count'] = nextCount;
    final nextCoins = (entry['coins'] as int) - coins;
    entry['coins'] = nextCoins < 0 ? 0 : nextCoins;
    setState(() {});
  }

  void _playGiftEffect(
    Map<String, dynamic> gift, {
    required String receiverId,
    // Split send (Vinay, 2026-11-22): when one gift goes to several
    // users in a single go, pass ALL their ids here. One gift appears
    // in the screen centre and splits into one copy per receiver.
    List<String>? receiverIds,
    String? senderId,
    String? senderName,
    String? receiverName,
    bool registerJeevant = true,
  }) {
    if (!effectsEnabled || !giftEffectsEnabled) return;
    if (giftSoundEnabled) {
      unawaited(SystemSound.play(SystemSoundType.click));
    }
    if (!giftFlyInEnabled && !giftBubbleEnabled) return;
    final ids = <String>{
      ...?receiverIds,
      receiverId,
    }.where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return;
    if (registerJeevant) {
      _registerJeevantEffect(
        gift,
        receiverIds: ids.toList(),
        senderId: senderId,
        senderName: senderName,
        receiverName: receiverName,
      );
    }
    final now = DateTime.now();
    // Coalesce: the same gift from the same sender, sent again within
    // 600ms (the other copies of one multi-user batch arriving via the
    // poll or the LiveKit live feed), joins the effect already playing
    // instead of restarting it. The new receivers' seats start their
    // own flight from the same centre point, so the single gift visibly
    // splits. A DIFFERENT gift gets its own entry and plays in
    // parallel — it never queues behind or overwrites the first.
    Map<String, dynamic>? sameBatch;
    for (final e in _giftEffects) {
      final startedAt = e['started_at'] as DateTime?;
      if (senderId != null &&
          e['sender_id'] == senderId &&
          (e['gift'] as Map<String, dynamic>)['id']?.toString() ==
              gift['id']?.toString() &&
          startedAt != null &&
          now.difference(startedAt).inMilliseconds < 600) {
        sameBatch = e;
        break;
      }
    }
    // Dragon gifts (Vinay, 2026-11-22): the dragon flies in the
    // centre for 2 seconds, then 1 second to the receiver's DP —
    // the effect lives 3.2s in total, not 2.2s.
    final dragonEffect = _isDragonGift(gift);
    void armTimer(Map<String, dynamic> entry) {
      (entry['timer'] as Timer?)?.cancel();
      entry['timer'] = Timer(
        Duration(milliseconds: dragonEffect ? 3400 : 2600),
        () {
          if (!mounted) return;
          setState(() => _giftEffects.remove(entry));
        },
      );
    }

    if (sameBatch != null) {
      final entry = sameBatch;
      setState(() {
        (entry['receiver_ids'] as Set<String>).addAll(ids);
        // Continuous sending (2026-12-14 raat, Mr. Wrong: "Lucky
        // gift continuous sending karke bhi dikhao, gift har baar
        // saaf dikhe, combo ruke nahi"): every press restarts the
        // effect at full opacity in the centre, so a fast combo
        // never leaves the gift faded/transparent mid-flight.
        entry['started_at'] = now;
        entry['seq'] = ++giftEffectSequence;
      });
      armTimer(entry);
    } else {
      final entry = <String, dynamic>{
        'gift': Map<String, dynamic>.from(gift),
        'receiver_ids': ids,
        'sender_id': senderId,
        'started_at': now,
        'seq': ++giftEffectSequence,
      };
      setState(() {
        _giftEffects.add(entry);
        while (_giftEffects.length > 4) {
          final old = _giftEffects.removeAt(0);
          (old['timer'] as Timer?)?.cancel();
        }
      });
      armTimer(entry);
    }
  }

  // Top banner slide (Mr. Wrong, 2026-12-08 13:35-13:37 IST): the banner
  // slides in from the right, holds for 2s, then slides out to the
  // left. Total 2.7s (0.35s in + 2.0s hold + 0.35s out). Applies to
  // every banner (Lucky, rocket, game) — they share one slot, one at
  // a time, never stacked. (final, not const: Tween's constructor is
  // not const, so the subclass cannot be const either.)
  static final _topBannerSlideTween = _TopBannerSlideTween();

  // Top-of-room banner queue (Vinay, 2026-11-22): every banner event
  // — gift, Lucky win, Rocket launch, VIP entry — joins this queue,
  // and the banner shows one message at a time (right in, 2s hold,
  // left out — 2.7s per banner, Mr. Wrong 2026-12-08), then rotates
  // to the next. Deduped by a key so the same event (arriving via the
  // poll and the live event, or re-polled) shows once. The queue is
  // capped so a gift storm cannot grow it without bound.
  void _enqueueTopBanner({
    required String text,
    String? roomId,
    required String key,
    TopBannerKind kind = TopBannerKind.event,
    int? rocketLevel,
    String? avatarUrl,
    int? winCoins,
    int? multiplier,
    String? giftName,
    String? senderName,
    String? senderLevelLabel,
  }) {
    if (!mounted) return;
    if (!_seenTopBannerKeys.add(key)) return;
    _topBannerQueue.add({
      'banner_key': key,
      'text': text,
      'room_id': roomId,
      'kind': kind,
      'rocket_level': rocketLevel,
      'avatar_url': avatarUrl,
      'win_coins': winCoins,
      'multiplier': multiplier,
      'gift_name': giftName,
      'sender_name': senderName,
      'sender_level_label': senderLevelLabel,
    });
    if (_topBannerQueue.length > 10) _topBannerQueue.removeAt(0);
    if (_currentTopBanner == null) _showNextTopBanner();
  }

  void _showNextTopBanner() {
    if (!mounted) return;
    _topBannerTimer?.cancel();
    if (_topBannerQueue.isEmpty) {
      setState(() => _currentTopBanner = null);
      return;
    }
    setState(() => _currentTopBanner = _topBannerQueue.removeAt(0));
    // Fallback rotation (Mr. Wrong, 2026-12-08): the banner animation
    // itself runs 2.7s (right in, 2s hold, left out); this timer moves
    // to the next banner 3.2s after the current one started.
    _topBannerTimer = Timer(const Duration(milliseconds: 3200), () {
      if (!mounted) return;
      _showNextTopBanner();
    });
  }

  // Lucky win announcement (Vinay, 2026-11-22): when a gift event paid
  // its sender a win, everyone in the room sees this banner when the
  // gift plays. The sender's own screen shows the win in the send
  // snackbar and the room chat message instead, so this helper is only
  // called for other users' gifts (the sender skips their own events).
  void _showLuckyWinAnnouncement(
    Map<String, dynamic> event,
    String senderName,
    String giftName,
    String receiverName,
  ) {
    if (!mounted || !effectsEnabled || !giftBannerEnabled) return;
    final winCoins =
        int.tryParse(event['lucky_win_coins']?.toString() ?? '') ?? 0;
    if (winCoins <= 0) return;
    final multiplier =
        int.tryParse(event['lucky_multiplier']?.toString() ?? '') ?? 0;
    // Jeevant gate (Mr. Wrong, 2026-12-17): 1x-5x par bada orb /
    // banner nahi, sirf counting strip + chat card. Win orb, top
    // banner, rain and packages only above 5x (banner also keeps the
    // old 77-combo / 400,000 gate).
    final totalCost = int.tryParse(event['coin_cost']?.toString() ?? '') ?? 0;
    final comboCount = int.tryParse(event['count']?.toString() ?? '') ?? 1;
    final passesBannerGate =
        multiplier > 5 && (comboCount == 77 || totalCost >= 400000);
    _updateJeevantWin(
      multiplier: multiplier,
      winCoins: winCoins,
      giftId: event['gift_id']?.toString(),
    );
    if (multiplier <= 5) return;
    _showWinOrb(winCoins: winCoins, multiplier: multiplier);
    // Top-of-room banner (Vinay, 2026-11-22): the Lucky win shows in
    // the same gift banner as the gift itself, not a separate banner.
    // The banner names the room ID and who received the gift (Vinay,
    // 2026-11-22 13:38 IST: "Lucky gift per room id aur kisko mile ye
    // kyu nhi likha").
    final luckyText =
        '🎉 $senderName won $winCoins coins on a Lucky $giftName (${multiplier}×) for $receiverName in ${widget.room.name} (Room ID: ${widget.room.id})!';
    // Rich top banner (video-style, Vinay 2026-12-08): winner DP + name
    // + VIP level, "Win X by sending [gift]", big gold "×N Times".
    final senderAvatarKey = _giftReceiverAvatar(
      event['sender_user_id']?.toString() ?? '',
    );
    final senderAvatarUrl =
        senderAvatarKey != null && senderAvatarKey.isNotEmpty
        ? widget.state.backend.fileUrl(senderAvatarKey)
        : null;
    final senderVipLevel = giftRibbonVipLevelFromEvent(event);
    if (passesBannerGate) {
      // Shared win identity (Mr. Wrong, 2026-12-08): the same win key
      // in the event path, press path and global-feed path, so one win
      // never makes two banners.
      _enqueueTopBanner(
        text: luckyText,
        key: _luckyWinKey(winCoins, multiplier, totalCost),
        kind: TopBannerKind.lucky,
        avatarUrl: senderAvatarUrl,
        winCoins: winCoins,
        multiplier: multiplier,
        giftName: giftName,
        senderName: senderName,
        senderLevelLabel: senderVipLevel > 0 ? 'VIP$senderVipLevel' : '',
      );
      _triggerGoldCoinRain();
      _triggerLuckyPackagesBanner();
    }
    // No blue strip / receive button (Mr. Wrong, 2026-12-17): the
    // counting strip already shows sender, receiver, xN, +coins.
  }

  /// Shared Lucky win identity (Mr. Wrong, 2026-12-08): the same key in
  /// the event path, press path and global-feed path, so one win never
  /// makes two banners.
  String _luckyWinKey(int winCoins, int multiplier, int totalCost) =>
      'win:$winCoins:$multiplier:$totalCost';

  /// Win orb (Mr. Wrong, 2026-12-17): crystal-ball orb only above
  /// 5x, 3-4 seconds. 1x-5x shows only the counting strip + chat card.
  void _showWinOrb({required int winCoins, required int multiplier}) {
    if (!mounted || !effectsEnabled || !giftBannerEnabled) return;
    if (winCoins <= 0 || multiplier <= 5) return;
    _winOrbTimer?.cancel();
    setState(() {
      _winOrb = <String, dynamic>{
        'win_coins': winCoins,
        'multiplier': multiplier,
      };
    });
    _winOrbTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!mounted) return;
      setState(() => _winOrb = null);
    });
  }

  /// Gold coin rain (video-style, Mr. Wrong 2026-12-08): gold coins +
  /// glow + confetti, only on a gated big win. Auto-hides after 3s.
  void _triggerGoldCoinRain() {
    if (!mounted || !effectsEnabled || !giftBannerEnabled) return;
    _goldCoinRainTimer?.cancel();
    setState(() => _showGoldCoinRain = true);
    _goldCoinRainTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _showGoldCoinRain = false);
    });
  }

  /// Large lucky packages banner (video-style, Mr. Wrong 2026-12-08):
  /// orange banner, only on a gated big win. Auto-hides after 3s.
  void _triggerLuckyPackagesBanner() {
    if (!mounted || !effectsEnabled || !giftBannerEnabled) return;
    _luckyPackagesBannerTimer?.cancel();
    setState(() => _showLuckyPackagesBanner = true);
    _luckyPackagesBannerTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      setState(() => _showLuckyPackagesBanner = false);
    });
  }

  /// The sender's own Lucky win celebration (Mr. Wrong, 2026-12-17):
  /// win orb only above 5x; rain, packages and the own-win top banner
  /// only above 5x and on the old gate (77 combo or total >= 400,000).
  /// The counting strip is registered at tap time by the caller.
  void _showOwnLuckyWinCelebration({
    required int winCoins,
    required int multiplier,
    required int totalCost,
    required int comboCount,
    required String giftName,
    required String receiverLabel,
  }) {
    if (!mounted || !effectsEnabled || !giftBannerEnabled) return;
    if (winCoins <= 0) return;
    _updateJeevantWin(multiplier: multiplier, winCoins: winCoins);
    _showWinOrb(winCoins: winCoins, multiplier: multiplier);
    if (multiplier <= 5) return;
    if (comboCount != 77 && totalCost < 400000) return;
    _triggerGoldCoinRain();
    _triggerLuckyPackagesBanner();
    // Own-win top banner (sender = me). Shared win identity: if this
    // win was already shown (e.g. via the global feed), skip the
    // banner — one win makes one banner.
    if (_seenTopBannerKeys.add(_luckyWinKey(winCoins, multiplier, totalCost))) {
      final myAvatarUrl =
          widget.state.avatarKey != null && widget.state.avatarKey!.isNotEmpty
          ? widget.state.backend.fileUrl(widget.state.avatarKey!)
          : null;
      final myVipLevel = widget.state.vipLevel;
      _enqueueTopBanner(
        text:
            '🎉 ${widget.state.displayName} won $winCoins coins on a Lucky $giftName (${multiplier}×) for $receiverLabel in ${widget.room.name} (Room ID: ${widget.room.id})!',
        key: 'lucky-press:$winCoins:$multiplier:$totalCost',
        kind: TopBannerKind.lucky,
        avatarUrl: myAvatarUrl,
        winCoins: winCoins,
        multiplier: multiplier,
        giftName: giftName,
        senderName: widget.state.displayName,
        senderLevelLabel: myVipLevel > 0 ? 'VIP$myVipLevel' : '',
      );
    }
  }

  /// Large lucky packages banner widget (video-style, Mr. Wrong
  /// 2026-12-08): orange gradient banner, gift icon + "Large lucky
  /// packages! >>".
  Widget _buildLuckyPackagesBanner() {
    return Container(
      key: const Key('room-lucky-packages-banner'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFF6D00), Color(0xFFFFB300)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFFD700), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: const Row(
        children: [
          Icon(Icons.card_giftcard_rounded, color: Colors.white, size: 20),
          SizedBox(width: 8),
          Text(
            'Large lucky packages! >>',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w900,
            ),
          ),
        ],
      ),
    );
  }

  /// Receiver seat centre as an offset from the screen centre, for
  /// the big-gift flight. Zero (centre) when the seat is not found.
  Offset _giftFlightTargetOffset(String receiverId, Size screen) {
    int? seat;
    if (receiverId == widget.state.userId) seat = mySeat;
    if (seat == null) {
      for (final entry in membersBySeat.entries) {
        if (entry.value['user_id']?.toString() == receiverId) {
          seat = entry.key;
          break;
        }
      }
    }
    if (seat == null) return Offset.zero;
    final box =
        _seatKeys[seat]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return Offset.zero;
    final centre = box.localToGlobal(box.size.center(Offset.zero));
    return centre - Offset(screen.width / 2, screen.height / 2);
  }

  /// Screen-level big gift: centre me bada (62% width) pop-in, hold,
  /// fir receiver ki seat tak flight. [flightTarget] is the seat
  /// centre offset from the screen centre.
  Widget _buildSeatGiftImpactEffect(
    double seatDiameter, {
    required Map<String, dynamic> gift,
    required int seq,
    Offset flightTarget = Offset.zero,
  }) {
    const emoji = '';
    // Glass gifts (Vinay, 2026-11-22): when the gift has an R2 image
    // (asset_key), the flying gift IS that 3D glass image, not the emoji.
    // No emoji fallback (Vinay, 2026-12-07: "Emoji mat laga") — a gift
    // without an image shows empty, never an emoji.
    final assetKey = gift['asset_key']?.toString().trim() ?? '';
    final videoKey = gift['video_key']?.toString().trim() ?? '';
    final glbKey = gift['glb_key']?.toString().trim() ?? '';
    final svgaKey = gift['svga_key']?.toString().trim() ?? '';
    // Animation intensity (Vinay, 2026-11-22): gifts of 20,000 coins and
    // above get the FULL animation effect (SVGA plays in the centre);
    // gifts below 20,000 coins get only 20% animation — a small pop,
    // no SVGA, static image only. Judged on the gift's UNIT price
    // (coin_cost / count), not the combo total.
    // Jeevant (Mr. Wrong, 2026-12-17): har gift bada — SVGA har
    // price par, size screen width se (55-70%), seat se nahi. Chhota
    // Lucky gift bhi bada dikhega, photo na ho to designed fallback.
    final fullAnimation = svgaKey.isNotEmpty;
    // Dragon gifts (Vinay, 2026-11-22): BIG in the screen centre,
    // wings flapping for 2 seconds, then flying to the receiver's DP.
    final isDragon = _isDragonGift(gift);
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        key: ValueKey<int>(seq),
        tween: Tween<double>(begin: 0, end: 1),
        // 2.2s (2026-12-14 raat): the old 1.45s effect was over
        // before the gift photo even decoded, gift pure
        // transparent dikhta tha. Ab gift centre me saaf rukta
        // hai, fir seat ki taraf jata hai.
        duration: Duration(milliseconds: isDragon ? 3000 : 2200),
        curve: Curves.easeOutCubic,
        builder: (context, value, child) {
          // Small gifts (Vinay, 2026-11-22): the gift goes to the
          // screen centre, STAYS there showing its animation, then
          // flies to the receiver's DP. Hold phase = first 45% of the
          // tween stays at the centre (pop-in only); flight starts
          // after that. Dragons hold longer: 2 of the 3 seconds in
          // the centre, wings flapping, then 1 second to the DP.
          final holdEnd = isDragon ? 0.67 : 0.55;
          final flight = value < holdEnd
              ? 0.0
              : ((value - holdEnd) / (1 - holdEnd)).clamp(0.0, 1.0).toDouble();
          // Full opacity (2026-12-14 raat, Mr. Wrong: "Saare gift
          // saaf saaf dikhne chahiye, transparent bilkul nahi"):
          // opacity poori flight me 1.0, sirf bilkul aakhir me
          // halka fade (1.0 -> 0.35), kabhi pure transparent nahi.
          final fade = flight < .85
              ? 1.0
              : 1.0 - 0.65 * ((flight - .85) / .15).clamp(0.0, 1.0);
          // Full animation: the SVGA does its own pop-in, so the
          // Flutter scale stays at 1.0 during the hold. Dragons
          // (Vinay, 2026-11-22): shrink while flying to the DP —
          // the dragon gets smaller as it goes to the receiver's DP.
          // 20% animation: only a small pop (0.8 -> 1.0) instead of
          // the full pop.
          // Pop-in .35 -> 1 (easeOutBack) during the centre hold,
          // then shrink towards seat size while flying to the seat.
          final popScale = value < holdEnd
              ? .35 +
                    Curves.easeOutBack.transform(
                          (value / holdEnd).clamp(0.0, 1.0),
                        ) *
                        .65
              : 1.0;
          final scale = popScale * (1.0 - flight * 0.82);
          final rise = math.sin(math.pi * flight) * seatDiameter * .42;
          return Transform.translate(
            offset: Offset(
              flightTarget.dx * flight,
              flightTarget.dy * flight - rise,
            ),
            child: Transform(
              // Bada 3D look (Mr. Wrong, 2026-12-17): halka
              // perspective tilt, gift centre me 3D jaisa ghumta
              // hua lage, seat tak jaate hue seedha ho jaye.
              // Design same hai, sirf dikhna 3D hai.
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateY((1 - flight) * 0.45 * math.sin(value * math.pi))
                ..rotateX((1 - flight) * -0.12),
              child: Transform.scale(
                scale: scale,
                child: Opacity(
                  opacity: fade,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      // Jeevant: gol gold border hata diya, gift apne
                      // design me bada dikhega.
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: Color(0x66FFD45A),
                          blurRadius: 26,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: fullAnimation
                        ? SizedBox(
                            // Dragon: BIG in the centre (85% of screen
                            // width), looping so the wings keep flapping
                            // while it flies to the DP. Other gifts: big
                            // gifts (total > 200,000) show bigger than
                            // smaller gifts. Bada gift (Mr. Wrong,
                            // 2026-12-17: "Gift ko bada kar"): SVGA
                            // chhota 1.32x, bada 2.4x seat.
                            width: isDragon
                                ? MediaQuery.of(context).size.width * .85
                                : MediaQuery.of(context).size.width * .62,
                            height: isDragon
                                ? MediaQuery.of(context).size.width * .85
                                : MediaQuery.of(context).size.width * .62,
                            child: SVGAEasyPlayer(
                              resUrl: widget.state.backend.fileUrl(svgaKey),
                              loops: isDragon,
                            ),
                          )
                        : assetKey.isNotEmpty
                        ? SizedBox(
                            width: MediaQuery.of(context).size.width * .62,
                            height: MediaQuery.of(context).size.width * .62,
                            child: GiftMediaPreview(
                              backend: widget.state.backend,
                              videoKey: videoKey,
                              assetKey: assetKey,
                              fullSize: true,
                              glbKey: glbKey,
                              emoji: emoji,
                              fit: BoxFit.contain,
                            ),
                          )
                        : JeevantGiftFallback(
                            giftName: (gift['name']?.toString() ?? 'Gift')
                                .replaceFirst(RegExp(r' x\d+$'), ''),
                            size: MediaQuery.of(context).size.width * .55,
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Color get _seatThemeAccent => switch (roomSeatThemeId) {
    'neon-blue' => const Color(0xFF58B8FF),
    'rose-glow' => const Color(0xFFFF6EA9),
    _ => TinniPalette.brightGold,
  };

  Future<Map<String, dynamic>?> _saveRoomConfigurationResult({
    int? seatCount,
    String? themeId,
    String? seatThemeId,
    bool? groupPk,
    bool? locked,
    String? partyMode,
    String? nextRoomMode,
  }) async {
    final result = await widget.state.backend.saveRoomSettingsResult(
      roomId: widget.room.id,
      userId: widget.state.userId,
      name: roomName,
      seatCount: seatCount ?? roomSeatCount,
      locked: locked ?? roomLocked,
      announcement: roomAnnouncement ?? '',
      themeId: themeId ?? roomThemeId,
      partyMode: partyMode ?? roomPartyMode,
      roomMode: nextRoomMode ?? roomMode,
      groupPkEnabled: groupPk ?? groupPkEnabled,
      welcomeImageKey: roomWelcomeImageKey ?? '',
      seatThemeId: seatThemeId ?? roomSeatThemeId,
    );
    final ok = result?['ok'] == true;
    if (!mounted) return result;
    if (!ok) {
      // Retest fix, 2026-12-10: a failed room-settings save (theme,
      // seat count, lock, …) used to fail SILENTLY — a non-owner
      // applying a theme got a 403 room_admin_required and nothing
      // happened on screen. Say what went wrong.
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(roomSettingsErrorMessage(result))));
      return result;
    }
    if (ok) {
      final settings = result?['settings'];
      final generatedCode = settings is Map
          ? settings['lock_code']?.toString().trim() ?? ''
          : '';
      if (nextRoomMode != null &&
          nextRoomMode != 'live' &&
          cameraPublished &&
          rtc != null) {
        try {
          await rtc?.setCameraPublished(false);
          if (mounted) {
            cameraPublished = false;
          }
        } catch (_) {}
      }
      if (!mounted) return result;
      setState(() {
        if (seatCount != null) roomSeatCount = seatCount;
        if (themeId != null) roomThemeId = themeId;
        if (seatThemeId != null) roomSeatThemeId = seatThemeId;
        if (groupPk != null) groupPkEnabled = groupPk;
        if (locked != null) {
          roomLocked = locked;
          roomPasswordSet = locked;
          if (!locked) {
            roomLockCode = null;
          } else if (generatedCode.isNotEmpty) {
            roomLockCode = generatedCode;
          }
        }
        if (partyMode != null) roomPartyMode = partyMode;
        if (nextRoomMode != null) roomMode = nextRoomMode;
      });
      await widget.state.refreshRooms();
      if (themeId != null && mounted) {
        await _loadRoomSettings();
      }
    }
    return result;
  }

  Future<bool> _saveRoomConfiguration({
    int? seatCount,
    String? themeId,
    String? seatThemeId,
    bool? groupPk,
    bool? locked,
    String? partyMode,
    String? nextRoomMode,
  }) async {
    final result = await _saveRoomConfigurationResult(
      seatCount: seatCount,
      themeId: themeId,
      seatThemeId: seatThemeId,
      groupPk: groupPk,
      locked: locked,
      partyMode: partyMode,
      nextRoomMode: nextRoomMode,
    );
    return result?['ok'] == true;
  }

  Future<void> _showSeatCountSelector() async {
    if (!isRoomAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Only room owner/admin can change seats')),
      );
      return;
    }
    final options = isRoomHost
        ? <int>[for (var count = 8; count <= 42; count++) count]
        : <int>[
            for (var count = roomSeatCount + 1; count <= 42; count++) count,
          ];
    if (options.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('42 seats is already the maximum')),
      );
      return;
    }
    final selected = await NavGuard.showSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 18),
            children: [
              ListTile(
                title: Text(
                  isRoomHost ? 'Room Seats' : 'Increase Room Seats',
                  style: const TextStyle(
                    color: TinniPalette.gold,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                subtitle: Text(
                  isRoomHost
                      ? 'Owner can increase or decrease seats from 8 to 42.'
                      : 'Admin can only increase the current seat count.',
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final count in options)
                    ChoiceChip(
                      label: Text(count.toString()),
                      selected: count == roomSeatCount,
                      onSelected: count == roomSeatCount
                          ? null
                          : (_) => Navigator.pop(sheetContext, count),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || selected == roomSeatCount) return;
    final ok = await _saveRoomConfiguration(seatCount: selected);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Room seats changed to $selected.'
              : 'Room seats could not be changed.',
        ),
      ),
    );
  }

  Future<void> _createCustomRoomTheme() async {
    if (!isRoomHost || !widget.state.backendConnected) return;
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 88,
      maxWidth: 1440,
      maxHeight: 1920,
    );
    if (image == null) return;
    final ext = image.name.split('.').last.toLowerCase();
    final normalizedExt = ext == 'jpeg' ? 'jpg' : ext;
    final contentType = switch (normalizedExt) {
      'jpg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => null,
    };
    if (contentType == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a JPG, PNG or WebP image')),
        );
      }
      return;
    }

    final details = await NavGuard.showDialog<(String, bool)>(
      context: context,
      builder: (dialogContext) {
        final name = TextEditingController(text: 'My Room Theme');
        var confirmed = false;
        return StatefulBuilder(
          builder: (dialogContext, refresh) => AlertDialog(
            title: const Text('Add New Room Theme'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: 'Theme name'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: confirmed,
                  onChanged: (value) =>
                      refresh(() => confirmed = value == true),
                  title: const Text(
                    'I confirm this room cover is safe and allowed.',
                  ),
                ),
                const Text(
                  'User theme price: 10M coins • valid for 7 days.',
                  style: TextStyle(color: TinniPalette.muted, fontSize: 11),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: confirmed && name.text.trim().isNotEmpty
                    ? () => Navigator.pop(dialogContext, (
                        name.text.trim(),
                        confirmed,
                      ))
                    : null,
                child: const Text('Continue'),
              ),
            ],
          ),
        );
      },
    );
    if (details == null) return;

    final key = await widget.state.backend.uploadImage(
      key:
          'room-themes/${widget.state.userId}/theme-${DateTime.now().microsecondsSinceEpoch}.$normalizedExt',
      bytes: await image.readAsBytes(),
      contentType: contentType,
    );
    if (key == null || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Room theme image upload failed')),
        );
      }
      return;
    }

    final result = await widget.state.backend.createRoomTheme(
      roomId: widget.room.id,
      name: details.$1,
      assetKey: key,
      policyConfirmed: details.$2,
      durationDays: 7,
    );
    if (!mounted) return;
    if (result?['ok'] != true) {
      final error =
          result?['error']?.toString().replaceAll('_', ' ') ??
          'Room theme could not be created';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cleanErrorMessage(
              error,
              fallback: 'Room theme could not be created',
            ),
          ),
        ),
      );
      return;
    }
    final balance = int.tryParse(result?['coin_balance']?.toString() ?? '');
    if (balance != null) widget.state.setCoinBalance(balance);
    final rawTheme = result?['theme'];
    final themeId = rawTheme is Map
        ? rawTheme['id']?.toString().trim() ?? ''
        : '';
    if (themeId.isEmpty) return;
    final ok = await _saveRoomConfiguration(themeId: themeId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Room theme activated for 7 days.'
              : 'Theme created, but could not be activated.',
        ),
      ),
    );
  }

  Future<void> _showRoomThemeSelector() async {
    if (!isRoomHost) return;
    final response = await widget.state.backend.roomThemes(
      roomId: widget.room.id,
    );
    final rawThemes = response?['themes'];
    final customThemes = rawThemes is List
        ? rawThemes
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
        : const <Map<String, dynamic>>[];

    if (!mounted) return;
    final selected = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * .72,
            child: ListView(
              children: [
                const ListTile(
                  leading: Icon(Icons.image_rounded),
                  title: Text(
                    'Room Cover / Theme',
                    style: TextStyle(
                      color: TinniPalette.gold,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  subtitle: Text('Built-in and purchased room-wide covers'),
                ),
                ListTile(
                  key: const Key('room-theme-add-custom'),
                  leading: const Icon(
                    Icons.add_photo_alternate_rounded,
                    color: TinniPalette.gold,
                  ),
                  title: const Text('Add New Room Theme'),
                  subtitle: const Text('10M coins • 7 days'),
                  onTap: () => Navigator.pop(sheetContext, '__add__'),
                ),
                const Divider(),
                for (final entry in const <(String, String)>[
                  ('dark', 'Dark'),
                  ('midnight', 'Midnight'),
                  ('rose', 'Rose'),
                  ('forest', 'Forest'),
                  ('gold', 'Gold'),
                ])
                  RadioListTile<String>(
                    value: entry.$1,
                    groupValue: roomThemeId,
                    title: Text(entry.$2),
                    onChanged: (value) => Navigator.pop(sheetContext, value),
                  ),
                if (customThemes.isNotEmpty) const Divider(),
                for (final theme in customThemes)
                  RadioListTile<String>(
                    value: theme['id']?.toString() ?? '',
                    groupValue: roomThemeId,
                    secondary: const Icon(Icons.wallpaper_rounded),
                    title: Text(theme['name']?.toString() ?? 'Room Theme'),
                    subtitle: Text(
                      theme['expires_at'] == null
                          ? 'Permanent'
                          : 'Purchased room cover',
                    ),
                    onChanged: (value) => Navigator.pop(sheetContext, value),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null) return;
    if (selected == '__add__') {
      await _createCustomRoomTheme();
      return;
    }
    if (selected == roomThemeId) return;
    final result = await _saveRoomConfigurationResult(themeId: selected);
    if (!mounted || result?['ok'] == true) return;
    // The server gates room background on VIP3; surface that instead of
    // the generic error (the settings dialog hides the dropdown without
    // the privilege, but this selector offers every theme to any host).
    final error = result?['error']?.toString() ?? '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error == 'vip3_required_for_room_background'
              ? 'Room background unlocks at VIP3.'
              : 'Room theme could not be changed',
        ),
      ),
    );
  }

  Future<void> _showRoomModeSelector() async {
    if (!isRoomHost) return;
    final selected = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                leading: Icon(Icons.meeting_room_rounded),
                title: Text(
                  'Room Mode',
                  style: TextStyle(
                    color: TinniPalette.gold,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                subtitle: Text('Choose how this room is used'),
              ),
              for (final entry in const <(String, String, IconData)>[
                ('voice', 'Voice Room', Icons.mic_rounded),
                ('game', 'Game Room', Icons.sports_esports_rounded),
                ('live', 'Live Room', Icons.videocam_rounded),
              ])
                ListTile(
                  leading: Icon(entry.$3),
                  title: Text(entry.$2),
                  trailing: roomMode == entry.$1
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: TinniPalette.gold,
                        )
                      : null,
                  onTap: () => Navigator.pop(sheetContext, entry.$1),
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (selected == null || selected == roomMode) return;
    final ok = await _saveRoomConfiguration(nextRoomMode: selected);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Room changed to ${switch (selected) {
                  'game' => 'Game Room',
                  'live' => 'Live Room',
                  _ => 'Voice Room',
                }}.'
              : 'Room mode could not be changed.',
        ),
      ),
    );
  }

  // ignore: unused_element
  Future<void> _toggleGroupPk() async {
    if (!isRoomHost) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Only room owner can control Group PK')),
      );
      return;
    }
    final next = !groupPkEnabled;
    final ok = await _saveRoomConfiguration(groupPk: next);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (next ? 'Group PK enabled.' : 'Group PK disabled.')
              : 'Group PK could not be changed.',
        ),
      ),
    );
  }

  Future<void> _showChoosePartyMode() async {
    // "Choose party mode" sheet: Making friends / Event hosting mode
    // + number of mics (VybeD keeps 1-by-1 seat counts 8-42).
    if (!isRoomAdmin) return;
    var mode = roomPartyMode;
    var seats = roomSeatCount;
    final confirmed = await NavGuard.showSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: StatefulBuilder(
          builder: (sheetContext, refresh) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Choose party mode',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _partyModeCard(
                            label: 'Making friends',
                            icon: Icons.face_rounded,
                            selected: mode == 'Friends-making Party',
                            onTap: () =>
                                refresh(() => mode = 'Friends-making Party'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _partyModeCard(
                            label: 'Event hosting mode',
                            icon: Icons.chair_rounded,
                            selected: mode == 'Event hosting mode',
                            onTap: () =>
                                refresh(() => mode = 'Event hosting mode'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Number of mics',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text(
                      'Switching the number of mics, the position of the user may change.',
                      style: TextStyle(color: TinniPalette.muted),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: TinniPalette.panel2,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (var i = 0; i < seats; i++)
                            Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: TinniPalette.gold,
                                  width: 1.5,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 44,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: 35,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) {
                          final count = 8 + i;
                          final selected = count == seats;
                          return InkWell(
                            onTap: () => refresh(() => seats = count),
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: selected
                                    ? const Color(0xFF7B61FF)
                                    : TinniPalette.panel2,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '$count',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: () => Navigator.pop(sheetContext, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: const Color(0xFF7B61FF),
                      ),
                      child: const Text('Confirm'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    if (mode != roomPartyMode) {
      final modeName = mode == 'Event hosting mode'
          ? 'event hosting mode'
          : 'making friends mode';
      final go = await NavGuard.showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Switch party mode?'),
          content: Text(
            'Do you want to switch to the $modeName? The data in the current party gameplay will be cleared.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    await _saveRoomConfiguration(partyMode: mode, seatCount: seats);
  }

  Widget _partyModeCard({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        decoration: BoxDecoration(
          color: TinniPalette.panel2,
          borderRadius: BorderRadius.circular(14),
          border: selected
              ? Border.all(color: const Color(0xFF7B61FF), width: 2)
              : null,
        ),
        child: Stack(
          children: [
            Column(
              children: [
                Icon(icon, color: Colors.white, size: 36),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            if (selected)
              const Positioned(
                right: 0,
                top: 0,
                child: Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFF7B61FF),
                  size: 22,
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ignore: unused_element
  Future<void> _showRoomTypePanel() async {
    if (!isRoomAdmin) return;
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: DefaultTabController(
          length: 4,
          child: SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * .66,
              child: Column(
                children: [
                  const ListTile(
                    leading: Icon(Icons.dashboard_customize_rounded),
                    title: Text(
                      'Room Type',
                      style: TextStyle(
                        color: TinniPalette.gold,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  const TabBar(
                    isScrollable: true,
                    tabs: [
                      Tab(text: 'Mic Types'),
                      Tab(text: 'Cover'),
                      Tab(text: 'Mic Theme'),
                      Tab(text: 'Setting'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            ListTile(
                              leading: const Icon(Icons.event_seat_rounded),
                              title: const Text('Mic Types'),
                              subtitle: Text(
                                '$roomSeatCount seats • Tinni 8–42 layout',
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () {
                                Navigator.pop(sheetContext);
                                _showSeatCountSelector();
                              },
                            ),
                          ],
                        ),
                        ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            ListTile(
                              leading: const Icon(Icons.image_rounded),
                              title: const Text('Room Cover / Theme'),
                              subtitle: const Text(
                                'Change the room background or theme.',
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              enabled: isRoomHost,
                              onTap: !isRoomHost
                                  ? null
                                  : () {
                                      Navigator.pop(sheetContext);
                                      _showRoomThemeSelector();
                                    },
                            ),
                          ],
                        ),
                        ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            for (final entry in const <(String, String)>[
                              ('royal-gold', 'Royal Gold'),
                              ('neon-blue', 'Neon Blue'),
                              ('rose-glow', 'Rose Glow'),
                            ])
                              ListTile(
                                leading: Icon(
                                  roomSeatThemeId == entry.$1
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_off_rounded,
                                  color: roomSeatThemeId == entry.$1
                                      ? _seatThemeAccent
                                      : TinniPalette.muted,
                                ),
                                title: Text(entry.$2),
                                enabled: isRoomHost,
                                onTap: !isRoomHost
                                    ? null
                                    : () async {
                                        final ok = await _saveRoomConfiguration(
                                          seatThemeId: entry.$1,
                                        );
                                        if (ok && mounted) {
                                          Navigator.pop(sheetContext);
                                        }
                                      },
                              ),
                          ],
                        ),
                        ListView(
                          padding: const EdgeInsets.all(12),
                          children: [
                            if (isRoomHost)
                              ListTile(
                                leading: Icon(switch (roomMode) {
                                  'game' => Icons.sports_esports_rounded,
                                  'live' => Icons.videocam_rounded,
                                  _ => Icons.mic_rounded,
                                }),
                                title: const Text('Room Mode'),
                                subtitle: Text(switch (roomMode) {
                                  'game' => 'Game Room',
                                  'live' => 'Live Room',
                                  _ => 'Voice Room',
                                }),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  _showRoomModeSelector();
                                },
                              ),
                            ListTile(
                              leading: const Icon(Icons.event_seat_rounded),
                              title: const Text('Room Seats'),
                              subtitle: Text('$roomSeatCount seats'),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () {
                                Navigator.pop(sheetContext);
                                _showSeatCountSelector();
                              },
                            ),
                            if (isRoomHost)
                              ListTile(
                                leading: const Icon(
                                  Icons.mic_external_on_rounded,
                                ),
                                title: const Text('Mic Type'),
                                subtitle: Text(
                                  roomMicMode == 'free'
                                      ? 'Free mic'
                                      : 'Request mic',
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  _showMicModeControl();
                                },
                              ),
                            if (isRoomAdmin && seatRequests.isNotEmpty)
                              ListTile(
                                leading: const Icon(Icons.how_to_reg_rounded),
                                title: const Text('Mic Requests'),
                                subtitle: Text(
                                  '${seatRequests.length} pending',
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  _showMicRequests();
                                },
                              ),
                            if (isRoomHost)
                              SwitchListTile(
                                secondary: Icon(
                                  roomLocked
                                      ? Icons.lock_rounded
                                      : Icons.lock_open_rounded,
                                  color: TinniPalette.gold,
                                ),
                                title: const Text('Password Room'),
                                subtitle: Text(
                                  roomLocked
                                      ? (roomLockCode == null
                                            ? 'Password active'
                                            : 'Password$roomLockCode')
                                      : 'Off',
                                ),
                                value: roomLocked,
                                onChanged: (value) async {
                                  await _togglePrivateRoom();
                                  if (mounted) setState(() {});
                                },
                              ),
                            if (isRoomHost)
                              ListTile(
                                leading: const Icon(Icons.settings_rounded),
                                title: const Text('More room settings'),
                                subtitle: const Text(
                                  'Room type, name, notice, welcome picture and party mode',
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  _openRoomSettings();
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ignore: unused_element
  Widget _roomToolTile({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool enabled = true,
  }) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: label == 'Red Pocket (LP)'
                ? const [Color(0xFF5B0710), Color(0xFF220204)]
                : const [Color(0xFF120D04), Color(0xFF030303)],
          ),
          border: Border.all(
            color: TinniPalette.gold.withValues(alpha: enabled ? .88 : .28),
          ),
          boxShadow: enabled
              ? const [BoxShadow(color: Color(0x44FFD45A), blurRadius: 9)]
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TinniGlowIcon(icon: icon, size: 20, boxSize: 38),
            const SizedBox(height: 5),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: enabled ? TinniPalette.cream : TinniPalette.muted,
                fontSize: 9,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showRoomTools() async {
    // Basic tools panel: 5-column grid, semi-transparent.
    final onSeat = mySeat != null;
    final privateSubtext = roomLocked && roomLockCode != null
        ? 'Password$roomLockCode'
        : null;
    final publicLabel = publicScreenEnabled
        ? 'Public Screen'
        : 'Administrators only';
    final List<_BasicTool> baseToolItems;
    if (onSeat) {
      baseToolItems = [
        // Red Pocket first (Mr. Wrong, 2026-12-05: "Red pocket niche
        // kyu hai isko basic tools me add kar sabse uper").
        _BasicTool(
          label: 'Red Pocket (LP)',
          iconWidget: const _RedPocketIcon(),
          onTap: _showLuckyPouch,
        ),
        _BasicTool(
          label: 'Sound',
          icon: roomSoundMuted
              ? Icons.volume_off_rounded
              : Icons.volume_up_rounded,
          onTap: _toggleRoomSound,
        ),
        _BasicTool(
          label: 'BGM',
          icon: Icons.music_note_rounded,
          onTap: _showRoomMusic,
        ),
        _BasicTool(
          label: 'Room mode',
          icon: Icons.tune_rounded,
          onTap: _showChoosePartyMode,
        ),
        _BasicTool(
          label: 'Block effects',
          icon: Icons.shield_rounded,
          onTap: _showRoomEffects,
        ),
        _BasicTool(
          label: 'Room theme',
          icon: Icons.image_rounded,
          onTap: _showRoomThemeStore,
        ),
        _BasicTool(
          label: 'Seat',
          icon: Icons.event_seat_rounded,
          onTap: _showBasicToolsSeat,
        ),
        _BasicTool(
          label: 'Password Room',
          icon: roomLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
          subtext: privateSubtext,
          onTap: _togglePrivateRoom,
        ),
        _BasicTool(
          label: 'Counter',
          icon: Icons.calculate_rounded,
          badge: 'All',
          subtext: 'Click Settings',
          onTap: _toggleCharmCounter,
          onSettingsTap: _showCounterSettings,
        ),
        _BasicTool(
          label: publicLabel,
          icon: Icons.assignment_rounded,
          onTap: _showPublicScreen,
        ),
        _BasicTool(
          label: 'Setting',
          icon: Icons.settings_rounded,
          onTap: _openRoomSettings,
        ),
        _BasicTool(
          label: 'Report',
          icon: Icons.warning_rounded,
          onTap: _reportRoom,
        ),
        _BasicTool(
          label: 'Launch event',
          icon: Icons.flag_rounded,
          onTap: _showLaunchEvent,
        ),
        _BasicTool(
          label: 'Lucky number',
          textIcon: '777',
          badge: 'Free',
          subtext: 'Click Settings',
          onTap: _showLuckyNumber,
          onSettingsTap: _showLuckyNumberSettings,
        ),
      ];
    } else {
      baseToolItems = [
        // Red Pocket first (Mr. Wrong, 2026-12-05: "Red pocket niche
        // kyu hai isko basic tools me add kar sabse uper").
        _BasicTool(
          label: 'Red Pocket (LP)',
          iconWidget: const _RedPocketIcon(),
          onTap: _showLuckyPouch,
        ),
        _BasicTool(
          label: 'Sound',
          icon: roomSoundMuted
              ? Icons.volume_off_rounded
              : Icons.volume_up_rounded,
          onTap: _toggleRoomSound,
        ),
        // BGM hamesha dikhega, seat par ho ya na ho (Mr. Wrong,
        // 2026-12-14: BGM option kaha gaya). Seat par na ho to tap
        // par seat lene ka msg aata hai, option gayab nahi hota.
        _BasicTool(
          label: 'BGM',
          icon: Icons.music_note_rounded,
          onTap: _showRoomMusic,
        ),
        _BasicTool(
          label: 'Room mode',
          icon: Icons.tune_rounded,
          onTap: _showChoosePartyMode,
        ),
        _BasicTool(
          label: 'Room theme',
          icon: Icons.image_rounded,
          onTap: _showRoomThemeStore,
        ),
        _BasicTool(
          label: 'Block effects',
          icon: Icons.shield_rounded,
          onTap: _showRoomEffects,
        ),
        _BasicTool(
          label: 'Seat',
          icon: Icons.event_seat_rounded,
          onTap: _showBasicToolsSeat,
        ),
        _BasicTool(
          label: 'Password Room',
          icon: roomLocked ? Icons.lock_rounded : Icons.lock_open_rounded,
          subtext: privateSubtext,
          onTap: _togglePrivateRoom,
        ),
        _BasicTool(
          label: 'Counter',
          icon: Icons.calculate_rounded,
          badge: 'All',
          subtext: 'Click Settings',
          onTap: _toggleCharmCounter,
          onSettingsTap: _showCounterSettings,
        ),
        _BasicTool(
          label: publicLabel,
          icon: Icons.assignment_rounded,
          onTap: _showPublicScreen,
        ),
        _BasicTool(
          label: 'Setting',
          icon: Icons.settings_rounded,
          onTap: _openRoomSettings,
        ),
        _BasicTool(
          label: 'Report',
          icon: Icons.warning_rounded,
          onTap: _reportRoom,
        ),
        _BasicTool(
          label: 'Launch event',
          icon: Icons.flag_rounded,
          onTap: _showLaunchEvent,
        ),
        _BasicTool(
          label: 'Lucky number',
          textIcon: '777',
          badge: 'Free',
          subtext: 'Click Settings',
          onTap: _showLuckyNumber,
          onSettingsTap: _showLuckyNumberSettings,
        ),
      ];
    }
    // VybeD tools kept (never remove a function). Red Pocket moved to
    // the top of Basic Tools (Mr. Wrong, 2026-12-05), so it is not
    // listed here any more.
    final extraItems = <_BasicTool>[
      if (isRoomHost)
        _BasicTool(
          label: 'VIP-only Room',
          icon: Icons.workspace_premium_rounded,
          onTap: _showVipOnlyRoom,
        ),
      if (isRoomAdmin)
        _BasicTool(
          label: 'Chat clear',
          icon: Icons.delete_sweep_rounded,
          onTap: _clearRoomChat,
        ),
      _BasicTool(
        label: 'Messages',
        icon: Icons.mark_chat_unread_rounded,
        onTap: _openRoomInbox,
      ),
    ];
    final items = [...baseToolItems, ...extraItems];

    await NavGuard.showSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.fromRGBO(21, 14, 30, 0.58),
                Color.fromRGBO(21, 14, 30, 0.66),
              ],
            ),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Basic tools',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: items.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          childAspectRatio: .74,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 6,
                        ),
                    itemBuilder: (_, index) =>
                        _basicToolsItem(items[index], sheetContext),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _basicToolsItem(_BasicTool tool, BuildContext sheetContext) {
    final circle = Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color.fromRGBO(0, 0, 0, 0.45),
        border: Border.all(
          color: Colors.white.withValues(alpha: .85),
          width: 1.2,
        ),
      ),
      alignment: Alignment.center,
      child:
          tool.iconWidget ??
          (tool.textIcon != null
              ? Text(
                  tool.textIcon!,
                  style: const TextStyle(
                    color: Color(0xFFFFD76A),
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                  ),
                )
              : Icon(tool.icon, color: Colors.white, size: 22)),
    );
    final circled = tool.badge == null
        ? circle
        : Stack(
            clipBehavior: Clip.none,
            children: [
              circle,
              Positioned(
                right: -4,
                top: -4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF7B61FF),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    tool.badge!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 8,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          );
    return InkWell(
      onTap: () {
        Navigator.pop(sheetContext);
        Future<void>.delayed(const Duration(milliseconds: 220), tool.onTap);
      },
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          circled,
          const SizedBox(height: 5),
          Text(
            tool.label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (tool.subtext != null)
            InkWell(
              onTap: tool.onSettingsTap == null
                  ? null
                  : () {
                      Navigator.pop(sheetContext);
                      Future<void>.delayed(
                        const Duration(milliseconds: 220),
                        tool.onSettingsTap!,
                      );
                    },
              child: Text(
                tool.subtext!,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: tool.subtext == 'Click Settings'
                      ? const Color(0xFFFFD76A)
                      : Colors.white.withValues(alpha: .75),
                  fontSize: 8,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---- Basic tools handlers ----

  Future<void> _showBasicToolsSeat() async {
    if (mySeat != null) {
      await _showSeatControls(mySeat!);
      return;
    }
    for (var seat = 0; seat < roomSeatCount; seat++) {
      if (membersBySeat.containsKey(seat)) continue;
      if (lockedSeats.contains(seat)) continue;
      await _tapSeat(seat);
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('No empty seat right now')));
  }

  Future<void> _togglePrivateRoom() async {
    if (!isRoomHost) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Only the room owner can change this')),
      );
      return;
    }
    final next = !roomLocked;
    final ok = await _saveRoomConfiguration(locked: next);
    if (!ok || !mounted) return;
    setState(() {});
    await _showPasswordRoomPopup(next);
  }

  /// Lock/unlock popup (Mr. Wrong, 2026-12-13 screenshot): sirf room
  /// owner ko dikhega, 2 second me apne aap gayab. Lock par band
  /// taala + 4-digit password, unlock par khula taala.
  Future<void> _showPasswordRoomPopup(bool locked) async {
    if (!isRoomHost || !mounted) return;
    final dialogFuture = NavGuard.showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => Center(
        child: FractionallySizedBox(
          widthFactor: .64,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 21),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .5),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                  color: Colors.white,
                  size: 43,
                ),
                const SizedBox(height: 13),
                Text(
                  locked
                      ? 'Has been set as a password room\n'
                            'Entering the room requires a password: '
                            '${roomLockCode ?? ''}'
                      : 'No password required to enter the room\n'
                            'All unbanned users have access to the room',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: .72),
                    fontSize: 12.8,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    var dialogOpen = true;
    unawaited(dialogFuture.then((_) => dialogOpen = false));
    await Future<void>.delayed(const Duration(seconds: 2));
    if (dialogOpen && mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    await dialogFuture;
  }

  void _showRoomToast(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message, textAlign: TextAlign.center),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.black.withValues(alpha: .75),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _toggleCharmCounter() async {
    if (charmCounterEnabled) {
      // Counter is ON: show reset / turn-off buttons.
      final action = await NavGuard.showSheet<String>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (sheetContext) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, 'reset'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: const Color(0xFF7B61FF),
                  ),
                  child: const Text('reset counter'),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.pop(sheetContext, 'off'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: const Color(0xFF7B61FF),
                  ),
                  child: const Text('turn off the counter'),
                ),
              ],
            ),
          ),
        ),
      );
      if (action == null || !mounted) return;
      if (action == 'reset') {
        setState(() => charmCountsByUserId.clear());
      } else {
        setState(() {
          charmCounterEnabled = false;
          charmCountsByUserId.clear();
        });
      }
      return;
    }
    setState(() => charmCounterEnabled = true);
  }

  Future<void> _showCounterSettings() async {
    var scope = charmCounterScope;
    final saved = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Counter'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Gift calculation'),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _choicePill(
                      label: 'Unlimited',
                      selected: scope == 'all',
                      onTap: () => setDialogState(() => scope = 'all'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _choicePill(
                      label: 'Coin gifts only',
                      selected: scope == 'coin',
                      onTap: () => setDialogState(() => scope = 'coin'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    setState(() => charmCounterScope = scope);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dvx.counter.scope', scope);
  }

  Widget _choicePill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF7B61FF) : TinniPalette.panel2,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Future<void> _showLuckyNumberSettings() async {
    // Lucky Number MULTIPLAYER game settings (VybeD design, 2026-12-04):
    // Price (Free/10k/2lc/3lc/5lc, entry fee per player) + Range
    // (1-9/10-99/100-999) + Participate AUTO 10 (fixed, max 10 join).
    // Saving CREATES the game (owner/admin only); the floating panel
    // then opens for everyone to join.
    final prefs = await SharedPreferences.getInstance();
    var price = prefs.getInt('dvx.lucky_number.price') ?? 0;
    var range = prefs.getString('dvx.lucky_number.range') ?? '10-99';
    const prices = <(int, String)>[
      (0, 'Free'),
      (10000, '🪙 10k'),
      (200000, '🪙 2lc'),
      (300000, '🪙 3lc'),
      (500000, '🪙 5lc'),
    ];
    const ranges = <String>['1-9', '10-99', '100-999'];
    final saved = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Lucky Number settings'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Price'),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < prices.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      _choicePill(
                        label: prices[i].$2,
                        selected: price == prices[i].$1,
                        onTap: () => setDialogState(() => price = prices[i].$1),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text('Range'),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var i = 0; i < ranges.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _choicePill(
                        label: ranges[i],
                        selected: range == ranges[i],
                        onTap: () => setDialogState(() => range = ranges[i]),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              const Text('Participate'),
              const SizedBox(height: 12),
              // Participate is AUTO 10 (his order: 2 and 5 removed).
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF7B61FF),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  '10',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: const Color(0xFF7B61FF),
              ),
              child: const Text('Start game'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    await prefs.setInt('dvx.lucky_number.price', price);
    await prefs.setString('dvx.lucky_number.range', range);
    // Create the multiplayer game on the server, then open the panel.
    final result = await widget.state.backend.createLuckyGame(
      roomId: widget.room.id,
      price: price,
      range: range,
    );
    if (!mounted) return;
    if (result?['ok'] != true) {
      final reason = cleanErrorMessage(
        result?['error']?.toString().replaceAll('_', ' '),
        fallback: 'Could not start the Lucky Number game.',
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(reason)));
      return;
    }
    final game = result?['game'] as Map<String, dynamic>?;
    if (game != null) setState(() => luckyGame = game);
    _openLuckyGamePanel();
  }

  Future<void> _showRoomThemeStore() async {
    // Room theme store (Feature 6) — full page with Theme / Cover frame tabs.
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: DraggableScrollableSheet(
          initialChildSize: .92,
          minChildSize: .5,
          maxChildSize: .96,
          expand: false,
          builder: (_, scrollController) => _RoomThemeStoreSheet(
            state: this,
            scrollController: scrollController,
          ),
        ),
      ),
    );
  }

  Future<void> _showLaunchEvent() async {
    // Launch event (Feature 13) — Room activities page.
    await NavGuard.showSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: DraggableScrollableSheet(
          initialChildSize: .55,
          minChildSize: .4,
          maxChildSize: .92,
          expand: false,
          builder: (_, scrollController) => _RoomActivitiesSheet(
            state: this,
            scrollController: scrollController,
          ),
        ),
      ),
    );
  }

  Future<void> _openExitMenu() async {
    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('room-exit-minimize'),
              leading: const Icon(Icons.minimize_rounded),
              title: const Text('Minimize'),
              onTap: () {
                Navigator.pop(sheetContext);
                _minimizeRoom();
              },
            ),
            ListTile(
              key: const Key('room-exit-leave'),
              leading: const Icon(Icons.exit_to_app_rounded),
              title: const Text('Exit'),
              onTap: () {
                Navigator.pop(sheetContext);
                _leaveRoom();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openRoomMenu() async {
    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.copy_rounded),
                title: const Text('Copy room ID'),
                subtitle: Text(formatPublicUserId(widget.room.roomNumber)),
                onTap: () async {
                  await Clipboard.setData(
                    ClipboardData(text: widget.room.roomNumber),
                  );
                  if (!mounted) return;
                  Navigator.pop(sheetContext);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Room ID copied')),
                  );
                },
              ),
              if (isRoomHost)
                ListTile(
                  leading: const Icon(Icons.settings_rounded),
                  title: const Text('Room settings'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openRoomSettings();
                  },
                ),
              if (isRoomHost)
                ListTile(
                  leading: const Icon(Icons.add_a_photo_outlined),
                  title: const Text('Change room photo'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _pickRoomAvatar();
                  },
                ),
              if (widget.state.hasVipPrivilege('send_pictures'))
                ListTile(
                  key: const Key('room-send-photo-menu'),
                  leading: const Icon(Icons.photo_rounded),
                  title: const Text('Send room photo'),
                  subtitle: const Text('VIP10+ room image message'),
                  onTap: uploadingRoomImage
                      ? null
                      : () {
                          Navigator.pop(sheetContext);
                          Future<void>.delayed(
                            const Duration(milliseconds: 180),
                            _sendRoomImage,
                          );
                        },
                ),
              if (roomMode == 'live' && mySeat != null)
                ListTile(
                  key: const Key('room-camera-menu'),
                  leading: Icon(
                    cameraPublished
                        ? Icons.videocam_off_rounded
                        : Icons.videocam_rounded,
                  ),
                  title: Text(
                    cameraPublished ? 'Turn camera off' : 'Turn camera on',
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    Future<void>.delayed(
                      const Duration(milliseconds: 180),
                      _toggleCamera,
                    );
                  },
                ),
              if (!isRoomHost)
                ListTile(
                  leading: Icon(
                    followingRoom
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                  ),
                  title: Text(followingRoom ? 'Unfollow room' : 'Follow room'),
                  onTap: followBusy
                      ? null
                      : () {
                          Navigator.pop(sheetContext);
                          _toggleRoomFollow();
                        },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The lamp opens its H5 page in the same game overlay as the other H5
  /// pages. The page itself lives in H5 (R2) and talks to the server
  /// directly; the app only opens its URL, passing the room, the user and
  /// the session token as query params. The lamp button stays at the same
  /// place in the room header (Mr. Wrong, 2026-12-05).
  Future<void> _openLamp() async {
    if (!mounted) return;
    final String? token = BackendApi.sessionToken;
    if (token == null || token.trim().isEmpty) return;
    // Signed URL first (random one-time path, 120s expiry, tied to the
    // logged-in user) — the page link is never hardcoded and only the
    // app knows it. Retry once if minting fails on a slow network.
    String? signed = await const BackendApi().signH5Page(
      key: 'wishing-well.html',
    );
    signed ??= await const BackendApi().signH5Page(key: 'wishing-well.html');
    if (!mounted) return;
    if (signed == null || signed.isEmpty) return;
    final String t = DateTime.now().millisecondsSinceEpoch.toString();
    final String url =
        '$signed?roomId=${Uri.encodeComponent(widget.room.id)}'
        '&userId=${Uri.encodeComponent(widget.state.userId)}'
        '&roomName=${Uri.encodeComponent(widget.room.name)}'
        '&token=${Uri.encodeQueryComponent(token.trim())}&t=$t';
    // Lamp media disk cache (2026-12-07): the Wishing Well page's media
    // is downloaded once into lamp_media/ and never again; the page
    // itself still opens live from the signed URL above, so its tasks
    // keep updating from the server on every open.
    unawaited(MediaDiskCache.precacheLampPageMedia(pageUrl: url));
    setState(() => _overlayUrl = url);
  }

  Future<void> _playGiftGlb(
    Map<String, dynamic> gift, {
    required String receiverId,
    required String glbKey,
    String? senderId,
    String? senderName,
    String? receiverName,
    bool registerJeevant = true,
  }) async {
    // Video/GLB gifts respect the Gift Effects toggle (Vinay, 2026-11-22):
    // with Gift Effects off, no gift animation plays for this user.
    if (!mounted || !effectsEnabled || !giftEffectsEnabled) return;
    if (glbKey.trim().isEmpty) return;
    if (registerJeevant) {
      _registerJeevantEffect(
        gift,
        receiverIds: [receiverId],
        senderId: senderId ?? widget.state.userId,
        senderName: senderName,
        receiverName: receiverName,
      );
    }
    final receiver = membersBySeat.values.firstWhere(
      (member) => member['user_id']?.toString() == receiverId,
      orElse: () => <String, dynamic>{},
    );
    final glbReceiverName =
        (receiver['display_name'] ??
                receiver['name'] ??
                receiver['nickname'] ??
                (receiverId == widget.state.userId
                    ? widget.state.displayName
                    : receiverId))
            .toString();
    final giftName = (gift['name'] ?? 'Gift').toString();
    final senderDisplayName = widget.state.displayName;
    var closeTriggered = false;
    Timer? closeTimer;
    try {
      await NavGuard.showDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black,
        builder: (dialogContext) {
          closeTimer ??= Timer(
            Duration(
              milliseconds:
                  (int.tryParse(gift['animation_ms']?.toString() ?? '') ?? 5000)
                      .clamp(2000, 10000)
                      .toInt(),
            ),
            () {
              if (!closeTriggered && Navigator.of(dialogContext).canPop()) {
                closeTriggered = true;
                Navigator.of(dialogContext).pop();
              }
            },
          );
          return PopScope(
            canPop: true,
            child: Scaffold(
              backgroundColor: const Color(0xFF080611),
              body: SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: ModelViewer(
                        src: widget.state.backend.fileUrl(glbKey),
                        alt: giftName,
                        backgroundColor: const Color(0xFF080611),
                        autoRotate: true,
                        autoPlay: true,
                        ar: false,
                        cameraControls: false,
                        disableZoom: true,
                        shadowIntensity: 1,
                      ),
                    ),
                    Positioned(
                      top: 16,
                      left: 16,
                      right: 56,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xCC100D22),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0x669F88FF)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(13),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$senderDisplayName sent $giftName',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 17,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'To: $glbReceiverName',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton(
                        tooltip: 'Close 3D gift',
                        onPressed: () {
                          closeTriggered = true;
                          closeTimer?.cancel();
                          Navigator.of(dialogContext).pop();
                        },
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } catch (_) {
      // A malformed or unavailable GLB must not interfere with a completed gift send.
      if (mounted) _playGiftEffect(gift, receiverId: receiverId);
    } finally {
      closeTimer?.cancel();
    }
  }

  Future<void> _playGiftVideo(
    Map<String, dynamic> gift, {
    required String receiverId,
    required String videoKey,
    String? senderName,
    String? senderId,
    String? receiverName,
    bool registerJeevant = true,
  }) async {
    // Video/GLB gifts respect the Gift Effects toggle (Vinay, 2026-11-22):
    // with Gift Effects off, no gift animation plays for this user.
    if (!mounted || !effectsEnabled || !giftEffectsEnabled) return;
    if (registerJeevant) {
      _registerJeevantEffect(
        gift,
        receiverIds: [receiverId],
        senderId: senderId ?? widget.state.userId,
        senderName: senderName,
        receiverName: receiverName,
      );
    }
    gift_video.VideoPlayerController? controller;
    VoidCallback? playbackListener;
    var listenerAttached = false;
    var closeTriggered = false;
    try {
      // Video gift from disk cache (2026-12-13 perf): downloaded once,
      // then played from the phone; network only as fallback.
      final cachedVideo = await MediaDiskCache.download(
        area: MediaCacheArea.gift,
        fileUrl: widget.state.backend.fileUrl(videoKey),
        headers: widget.state.backend.fileHeaders,
      );
      if (!mounted) return;
      final player = cachedVideo != null
          ? gift_video.VideoPlayerController.file(cachedVideo)
          : gift_video.VideoPlayerController.networkUrl(
              Uri.parse(widget.state.backend.fileUrl(videoKey)),
              httpHeaders: widget.state.backend.fileHeaders,
            );
      controller = player;
      await player.initialize();
      await player.setLooping(false);
      await player.setVolume(1.0);
      if (!mounted) return;

      final receiver = membersBySeat.values.firstWhere(
        (member) => member['user_id']?.toString() == receiverId,
        orElse: () => <String, dynamic>{},
      );
      final receiverName =
          (receiver['display_name'] ??
                  receiver['name'] ??
                  receiver['nickname'] ??
                  (receiverId == widget.state.userId
                      ? widget.state.displayName
                      : receiverId))
              .toString();
      final giftName = (gift['name'] ?? 'Gift').toString();
      final senderDisplayName = senderName?.trim().isNotEmpty == true
          ? senderName!.trim()
          : widget.state.displayName;

      await NavGuard.showDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black,
        builder: (dialogContext) {
          playbackListener ??= () {
            if (!player.value.isInitialized ||
                !player.value.isCompleted ||
                closeTriggered) {
              return;
            }
            closeTriggered = true;
            if (Navigator.of(dialogContext).canPop()) {
              Navigator.of(dialogContext).pop();
            }
          };
          if (!listenerAttached) {
            player.addListener(playbackListener!);
            listenerAttached = true;
          }
          if (!player.value.isPlaying && !player.value.isCompleted) {
            unawaited(player.play());
          }
          return PopScope(
            canPop: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Center(
                      child: AspectRatio(
                        aspectRatio: player.value.aspectRatio > 0
                            ? player.value.aspectRatio
                            : 9 / 16,
                        child: gift_video.VideoPlayer(player),
                      ),
                    ),
                    Positioned(
                      top: 14,
                      left: 16,
                      right: 16,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xB8000000),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$senderDisplayName sent $giftName',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 17,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'To: $receiverName',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton(
                        tooltip: 'Close gift video',
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    } catch (_) {
      // Keep gift sending usable if R2 playback is temporarily unavailable.
      if (mounted) _playGiftEffect(gift, receiverId: receiverId);
    } finally {
      if (controller != null && playbackListener != null) {
        controller.removeListener(playbackListener!);
      }
      await controller?.dispose();
    }
  }

  /// Big-gift threshold (Vinay, 2026-11-22): big gifts play full-screen
  /// (SVGA / video / GLB dialog); small gifts play at the screen centre,
  /// pause, then fly to the receiver's DP. 500,000 coins (5 lakh) —
  /// gifts under 5 lakh are small, 5 lakh and above are big.
  static const int _bigGiftCoinThreshold = 500000;

  // Kept intentionally (gift fix, 2026-12-07): the SVGA gate was removed
  // so any gift with an svga_key plays; the helper stays for the tests.
  // ignore: unused_element
  bool _isBigGift(Map<String, dynamic> gift) {
    final cost = int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0;
    return cost >= _bigGiftCoinThreshold;
  }

  /// Dragon gifts (Vinay, 2026-11-22): Fire Dragon and Cosmic Dragon
  /// Palace do NOT play full-screen. They fly in the CENTRE of the
  /// screen, wings flapping, for 2-3 seconds, then fly to the
  /// receiver's DP — like a small gift, but BIG and with the wing-flap
  /// SVGA animation. (Golden Dragon was REMOVED from the catalog by
  /// Vinay, 2026-11-22: "Tu is dragon ko hta de ye rahega hi nhi".)
  static const Set<String> _dragonGiftIds = <String>{
    'fire-dragon',
    'cosmic-dragon-palace',
  };

  bool _isDragonGift(Map<String, dynamic> gift) {
    return _dragonGiftIds.contains(gift['id']?.toString());
  }

  /// Plays an SVGA gift animation (Vinay, 2026-11-22): SVGA files are
  /// made from pictures + animation keyframes (scale, move, fade,
  /// sparkle), NOT video files. The SVGA background is transparent, so
  /// the dialog is transparent too — the room shows through behind the
  /// gift, unlike the black video dialog. Plays once, then closes.
  /// Falls back to the simple effect if the SVGA cannot load.
  /// Optimistic gift effects (2026-12-13 perf): effect plays
  /// the moment the send starts; the server confirm runs in the
  /// background. Combo stays parallel/continuous and the 2.0x /
  /// big-gift size rule inside the effect players is unchanged.
  void _playOptimisticSendEffects({
    required List<Map<String, dynamic>> flyGifts,
    required List<Map<String, dynamic>> mediaGifts,
    required List<String> recipientIds,
    required int comboCount,
    required String giftName,
  }) {
    for (final gift in flyGifts) {
      final displayGift = Map<String, dynamic>.from(gift);
      displayGift['count'] = comboCount;
      if (comboCount > 1) {
        displayGift['name'] = '${gift['name'] ?? 'Gift'} x$comboCount';
      }
      // Counting strip tap ke saath turant (optimistic); server fail
      // par rollback ho jata hai.
      _registerJeevantEffect(
        displayGift,
        receiverIds: recipientIds,
        senderId: widget.state.userId,
        senderName: widget.state.displayName,
      );
      _playGiftEffect(
        displayGift,
        receiverId: recipientIds.first,
        receiverIds: recipientIds,
        senderId: widget.state.userId,
        registerJeevant: false,
      );
    }
    for (final gift in mediaGifts) {
      if (!mounted) return;
      final displayGift = Map<String, dynamic>.from(gift);
      displayGift['count'] = comboCount;
      if (comboCount > 1) {
        displayGift['name'] = '${gift['name'] ?? 'Gift'} x$comboCount';
      }
      _registerJeevantEffect(
        displayGift,
        receiverIds: recipientIds,
        senderId: widget.state.userId,
        senderName: widget.state.displayName,
      );
      final videoKey = (gift['video_key'] ?? gift['videoKey'] ?? '')
          .toString()
          .trim();
      final glbKey = (gift['glb_key'] ?? gift['glbKey'] ?? '')
          .toString()
          .trim();
      final svgaKey = (gift['svga_key'] ?? gift['svgaKey'] ?? '')
          .toString()
          .trim();
      if (!blockGiftEffects &&
          svgaKey.isNotEmpty &&
          !_isDragonGift(displayGift)) {
        unawaited(
          _playGiftSvga(
            displayGift,
            receiverId: recipientIds.first,
            svgaKey: svgaKey,
            registerJeevant: false,
          ),
        );
      } else if (!blockGiftEffects && videoKey.isNotEmpty) {
        unawaited(
          _playGiftVideo(
            displayGift,
            receiverId: recipientIds.first,
            videoKey: videoKey,
            registerJeevant: false,
          ),
        );
      } else if (!blockGiftEffects && glbKey.isNotEmpty) {
        unawaited(
          _playGiftGlb(
            displayGift,
            receiverId: recipientIds.first,
            glbKey: glbKey,
            registerJeevant: false,
          ),
        );
      } else {
        _playGiftEffect(
          displayGift,
          receiverId: recipientIds.first,
          receiverIds: recipientIds,
          senderId: widget.state.userId,
          registerJeevant: false,
        );
      }
    }
  }

  Future<void> _playGiftSvga(
    Map<String, dynamic> gift, {
    required String receiverId,
    required String svgaKey,
    String? senderName,
    String? senderId,
    String? receiverName,
    bool registerJeevant = true,
  }) async {
    // SVGA gifts respect the Gift Effects toggle (Vinay, 2026-11-22):
    // with Gift Effects off, no gift animation plays for this user.
    if (!mounted || !effectsEnabled || !giftEffectsEnabled) return;
    if (registerJeevant) {
      _registerJeevantEffect(
        gift,
        receiverIds: [receiverId],
        senderId: senderId ?? widget.state.userId,
        senderName: senderName,
        receiverName: receiverName,
      );
    }
    try {
      final receiver = membersBySeat.values.firstWhere(
        (member) => member['user_id']?.toString() == receiverId,
        orElse: () => <String, dynamic>{},
      );
      final receiverName =
          (receiver['display_name'] ??
                  receiver['name'] ??
                  receiver['nickname'] ??
                  (receiverId == widget.state.userId
                      ? widget.state.displayName
                      : receiverId))
              .toString();
      final giftName = (gift['name'] ?? 'Gift').toString();
      final senderDisplayName = senderName?.trim().isNotEmpty == true
          ? senderName!.trim()
          : widget.state.displayName;
      final svgaAssetKey = gift['asset_key']?.toString().trim() ?? '';
      Timer? svgaCloseTimer;

      await NavGuard.showDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.transparent,
        builder: (dialogContext) {
          var closeTriggered = false;
          // Band hone ka timer (2026-12-14 raat): SVGA load fail ho
          // ya onFinished kabhi na aaye to transparent dialog atka
          // rehta tha, gift pure transparent. Ab 6s me khud band.
          svgaCloseTimer ??= Timer(const Duration(seconds: 6), () {
            if (!closeTriggered &&
                dialogContext.mounted &&
                Navigator.of(dialogContext).canPop()) {
              closeTriggered = true;
              Navigator.of(dialogContext).pop();
            }
          });
          return PopScope(
            canPop: true,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Gift photo peeche saaf (2026-12-14 raat): SVGA
                    // load hote hue bhi gift dikhe, transparent nahi.
                    if (svgaAssetKey.isNotEmpty)
                      Center(
                        child: SizedBox(
                          width: 280,
                          height: 280,
                          child: GiftMediaPreview(
                            backend: widget.state.backend,
                            videoKey: '',
                            assetKey: svgaAssetKey,
                            fullSize: true,
                            emoji: '',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    // Dragon flies at the TOP of the screen (Vinay,
                    // 2026-11-22: "Screen ke uper udega ye") — the
                    // SVGA sits at the top, below the sender card,
                    // instead of in the screen centre.
                    Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 96),
                        child: SVGAEasyPlayer(
                          resUrl: widget.state.backend.fileUrl(svgaKey),
                          loops: false,
                          onFinished: () {
                            if (!closeTriggered &&
                                Navigator.of(dialogContext).canPop()) {
                              closeTriggered = true;
                              Navigator.of(dialogContext).pop();
                            }
                          },
                        ),
                      ),
                    ),
                    Positioned(
                      top: 14,
                      left: 16,
                      right: 16,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xB8000000),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$senderDisplayName sent $giftName',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 17,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'To: $receiverName',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton(
                        tooltip: 'Close gift animation',
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        icon: const Icon(Icons.close, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
      svgaCloseTimer?.cancel();
    } catch (_) {
      // Keep gift sending usable if SVGA playback is temporarily
      // unavailable.
      if (mounted) _playGiftEffect(gift, receiverId: receiverId);
    }
  }

  Future<bool> _sendGiftByDefinition(
    Map<String, dynamic> gift,
    String receiverId, {
    int count = 1,
    // Split send (Vinay, 2026-11-22): a bulk send passes playEffect
    // false so each copy does NOT play its own effect; the caller plays
    // ONE split effect for the whole batch (one gift in the centre that
    // splits to every receiver) after the loop.
    bool playEffect = true,
    // Fast combo (Mr. Wrong, 2026-12-07): a combo press sends to
    // several recipients at once. Each call stays quiet (silent) and
    // skips its own balance/effect/ranking work (batchMode) — the
    // combo driver does those once for the whole press after all
    // sends land, so parallel replies cannot overwrite each other.
    bool silent = false,
    bool batchMode = false,
    // Batch totals (combo only): each landed send appends the actual
    // charged total here, so the driver can show one true summary.
    List<int>? batchTotals,
    bool charmCounted = false,
  }) async {
    final giftId = gift['id']?.toString() ?? '';
    final giftCost = int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0;
    if (giftId.isEmpty || giftCost <= 0 || receiverId.isEmpty) return false;
    Map<String, dynamic>? result;
    try {
      result = await widget.state.backend.sendGift(
        roomId: widget.room.id,
        senderUserId: widget.state.userId,
        receiverUserId: receiverId,
        giftId: giftId,
        coinCost: giftCost,
        count: count,
      );
    } catch (_) {
      // _json throws on a network drop; a failed send must show a
      // snackbar instead of crashing the gift flow.
      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Gift could not be sent. Check your connection and try again.',
            ),
          ),
        );
      }
      return false;
    }
    final remoteBalance = int.tryParse(
      result?['sender_coin_balance']?.toString() ?? '',
    );
    final receiverDiamondBalance = int.tryParse(
      result?['receiver_diamond_balance']?.toString() ?? '',
    );
    if (receiverId == widget.state.userId && receiverDiamondBalance != null) {
      widget.state.setDiamondBalance(receiverDiamondBalance);
    }
    if (remoteBalance != null) {
      // Gift combo (Vinay, 2026-11-21): the server confirms how many
      // copies were sent and the total charged; the room shows "xN".
      final sentCount =
          (int.tryParse(result?['gift_count']?.toString() ?? '') ?? count)
              .clamp(1, 7777);
      final sentTotal =
          int.tryParse(result?['gift_total_cost']?.toString() ?? '') ??
          (giftCost * sentCount);
      batchTotals?.add(sentTotal);
      final displayGiftName = sentCount > 1
          ? '${gift['name'] ?? 'Gift'} x$sentCount'
          : (gift['name'] ?? 'Gift').toString();
      // Lucky win (Vinay, 2026-11-22): the send response carries the
      // roll for this send — 0 means no win, otherwise the sender won
      // lucky_win_coins in-app coins on top of the gift.
      final luckyMultiplier =
          int.tryParse(result?['lucky_multiplier']?.toString() ?? '') ?? 0;
      final luckyWinCoins =
          int.tryParse(result?['lucky_win_coins']?.toString() ?? '') ?? 0;
      final displayGift = Map<String, dynamic>.from(gift)
        ..['count'] = sentCount
        ..['name'] = displayGiftName;
      // Press-level Lucky win total: each gift×recipient pair of one
      // press rolls separately; the strip shows the press total once,
      // after the press lands (not one strip per pair).
      if (batchMode && luckyWinCoins > 0) {
        _pressLuckyWinCoins += luckyWinCoins;
        _pressLuckyWinGift ??= Map<String, dynamic>.from(displayGift);
        if (luckyMultiplier > _pressLuckyWinMultiplier) {
          _pressLuckyWinMultiplier = luckyMultiplier;
        }
      }
      final committedEventId = result?['event_id']?.toString() ?? '';
      if (committedEventId.isNotEmpty) {
        // Own send marks the event seen, so the poll path will skip
        // it; calculate the receiver's seat heart here exactly once.
        if (_seenGiftEventIds.add(committedEventId) && !charmCounted) {
          _recordCharmForGiftEvent(<String, dynamic>{
            'receiver_user_id': receiverId,
            'coin_cost': sentTotal,
            'is_lucky': result?['is_lucky'],
            'category':
                gift['category'] ?? gift['gift_category'] ?? gift['type'],
          });
        }
        final adapter = rtc;
        if (adapter != null) {
          unawaited(
            adapter
                .publishGiftEvent(<String, dynamic>{
                  'type': 'gift',
                  'id': committedEventId,
                  'sender_user_id': widget.state.userId,
                  'receiver_user_id': receiverId,
                  'sender_name': widget.state.displayName,
                  'gift_id': giftId,
                  'gift_name': displayGiftName,
                  'emoji': gift['emoji']?.toString() ?? '🎁',
                  'coin_cost': sentTotal,
                  'count': sentCount,
                  'video_key': (gift['video_key'] ?? gift['videoKey'] ?? '')
                      .toString(),
                  'glb_key': (gift['glb_key'] ?? gift['glbKey'] ?? '')
                      .toString(),
                  'asset_key': (gift['asset_key'] ?? gift['asset'] ?? '')
                      .toString(),
                })
                .catchError((_) {
                  // The committed Worker event feed remains the recovery path if a
                  // LiveKit data packet can fail transiently; committed Worker feed is the fallback.
                }),
          );
        }
      }
      // Batch mode: the combo driver refreshes the wallet once after
      // all parallel sends land (per-send balances arrive out of
      // order and would overwrite each other).
      if (!batchMode) widget.state.setCoinBalance(remoteBalance);
      final videoKey = (gift['video_key'] ?? gift['videoKey'] ?? '')
          .toString()
          .trim();
      final glbKey = (gift['glb_key'] ?? gift['glbKey'] ?? '')
          .toString()
          .trim();
      final svgaKey = (gift['svga_key'] ?? gift['svgaKey'] ?? '')
          .toString()
          .trim();
      final receiver = membersBySeat.values.firstWhere(
        (member) => member['user_id']?.toString() == receiverId,
        orElse: () => <String, dynamic>{},
      );
      final receiverName =
          (receiver['display_name'] ??
                  receiver['name'] ??
                  receiver['nickname'] ??
                  (receiverId == widget.state.userId
                      ? widget.state.displayName
                      : receiverId))
              .toString();
      final giftName = displayGiftName;
      // Keep the gift visible in the room chat as a normal room event too.
      // A Lucky win is announced in the same message, so the whole room
      // sees it (the receiver's screen also shows a win banner when the
      // gift plays).
      final winSuffix = luckyWinCoins > 0
          ? ' 🎉 Lucky win: +$luckyWinCoins coins (${luckyMultiplier}×)!'
          : '';
      unawaited(
        widget.state.backend.sendRoomMessage(
          roomId: widget.room.id,
          userId: widget.state.userId,
          text:
              '🎁 ${widget.state.displayName} sent $giftName to $receiverName$winSuffix',
        ),
      );
      if (playEffect && !batchMode) {
        // Dragon gifts skip the full-screen SVGA dialog (Vinay,
        // 2026-11-22): they fly in the screen centre, then to the DP.
        // Block gift effects ON: every gift shows SIMPLE, no full-screen.
        if (!blockGiftEffects &&
            svgaKey.isNotEmpty &&
            !_isDragonGift(displayGift)) {
          unawaited(
            _playGiftSvga(
              displayGift,
              receiverId: receiverId,
              svgaKey: svgaKey,
            ),
          );
        } else if (!blockGiftEffects && videoKey.isNotEmpty) {
          unawaited(
            _playGiftVideo(
              displayGift,
              receiverId: receiverId,
              videoKey: videoKey,
            ),
          );
        } else if (!blockGiftEffects && glbKey.isNotEmpty) {
          unawaited(
            _playGiftGlb(displayGift, receiverId: receiverId, glbKey: glbKey),
          );
        } else {
          _playGiftEffect(
            displayGift,
            receiverId: receiverId,
            senderId: widget.state.userId,
          );
        }
      }
      // Batch mode: the combo driver refreshes level + ranking once
      // for the whole press and shows one summary snackbar.
      if (!batchMode) {
        await widget.state.refreshIdLevel(notify: false);
        if (!mounted) return false;
        unawaited(_loadRoomGiftRanking());
      }
      // No black bottom notification patti on gift send.
      return true;
    }
    if (!mounted) return false;
    if (silent) return false;
    final error = result?['error']?.toString() ?? '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error.isEmpty
              ? 'Gift was not sent. Check access and coin balance.'
              : error.replaceAll('_', ' '),
        ),
      ),
    );
    return false;
  }

  void _startGiftComboTimer() {
    // Combo (Vinay, 2026-11-21): a new key restarts the 5s ring around
    // the button. If the button is not touched again within 5s, the
    // ring drains to zero and the bubble disappears (onEnd below).
    if (!mounted) return;
    _giftComboHideTimer?.cancel();
    _giftComboHideTimer = Timer(const Duration(seconds: 5), _hideGiftCombo);
    setState(() => _giftComboTimerKey++);
  }

  void _hideGiftCombo() {
    // Repeat sahi time par ruke (Mr. Wrong, 2026-12-17): pehle send
    // chalte time 5s ring khatam hoti to hide ignore ho jata tha aur
    // onEnd dobara fire nahi hota tha — Repeat button bohot der tak
    // screen par atka rehta tha. Ab ring khatam = button hide, chahe
    // server send background me chal raha ho. Jo taps pehle se queue
    // me hain wo drop nahi hote — loop ke paas gifts/recipients ki
    // apni copy hai, wo poore honge; sirf naya tap nahi lagega.
    _giftComboHideTimer?.cancel();
    _giftComboHideTimer = null;
    if (!mounted) return;
    setState(() {
      _giftComboGifts = null;
      _giftComboRecipientIds = null;
      _giftComboTotal = 0;
    });
  }

  /// Gift combo (Vinay, 2026-11-21): re-sends the last gift-box gift to
  /// the same users, as many times as the user wants, inside the 5s
  /// window. Each press sends the same batch again (users x combo
  /// count) and restarts the 5s timer. To change users, re-select from
  /// the gift box (a new gift-box send replaces this combo).
  ///
  /// Fast + continuous (Mr. Wrong, 2026-12-07): a press used to await
  /// one network send per recipient in a row (4 users = 3-4s per press)
  /// and a tap while a send ran was dropped, so rapid taps felt slow and
  /// broken. Now all recipients of one press go out in parallel (one
  /// round-trip), and taps that land mid-send are queued and run
  /// back-to-back — no tap is ever dropped.
  Future<void> _sendGiftCombo() async {
    final gifts = _giftComboGifts;
    final recipientIds = _giftComboRecipientIds;
    if (gifts == null ||
        gifts.isEmpty ||
        recipientIds == null ||
        recipientIds.isEmpty) {
      return;
    }
    // Touching the combo button restarts the 5s timer, whether or not
    // this press can afford the send — and a tap is never dropped: while
    // a send runs, presses queue up and run back-to-back after it.
    _giftComboQueuedPresses++;
    _startGiftComboTimer();
    // Speed (Mr. Wrong, 2026-12-17): har combo tap par gift TURANT
    // dikhe. Pehle dusra tap pehle press ke server confirm (2 sec+)
    // ke baad hi dikhta tha, kyunki effect queue ke andar tha.
    // Server send ab bhi queue me ek-ek karke jata hai (duplicate
    // charge nahi), sirf dikhna tap ke saath hota hai.
    final pressCost =
        gifts.fold<int>(
          0,
          (total, gift) =>
              total + (int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0),
        ) *
        recipientIds.length *
        _giftComboCount;
    if (widget.state.backendConnected &&
        widget.state.coins >= _giftComboPendingCost + pressCost) {
      _giftComboPendingCost += pressCost;
      final flyGifts = <Map<String, dynamic>>[];
      final mediaGifts = <Map<String, dynamic>>[];
      for (final gift in gifts) {
        final isFlyGift =
            (gift['video_key']?.toString().trim() ?? '').isEmpty &&
            (gift['glb_key']?.toString().trim() ?? '').isEmpty;
        if (isFlyGift) {
          flyGifts.add(gift);
        } else {
          mediaGifts.add(gift);
        }
      }
      _playOptimisticSendEffects(
        flyGifts: flyGifts,
        mediaGifts: mediaGifts,
        recipientIds: recipientIds,
        comboCount: _giftComboCount,
        giftName: _giftComboCount > 1
            ? '${gifts.first['name'] ?? 'Gift'} x$_giftComboCount'
            : (gifts.first['name'] ?? 'Gift').toString(),
      );
      // Har tap par counting turant (2026-12-17): seat heart,
      // gola bubble aur xN count tap ke saath badhte hain.
      _recordOptimisticCharm(gifts, recipientIds, _giftComboCount);
      setState(() {
        _giftComboTotal += gifts.length * recipientIds.length * _giftComboCount;
      });
    }
    // A second tap while a send is still running must not start a
    // second loop (it would send — and charge — the batch twice).
    // Queued presses run in the same loop, one at a time.
    if (_giftComboSending) return;
    _giftComboSending = true;
    var lastSentCopies = -1;
    try {
      // Continue (Mr. Wrong, 2026-12-07): the driver keeps running
      // while presses are queued — sending goes on continuously,
      // lagatar, bina ruke, until the queue is empty.
      while (_giftComboQueuedPresses > 0 && mounted) {
        _giftComboQueuedPresses--;
        lastSentCopies = await _runSingleComboPress(gifts, recipientIds);
        final doneCost =
            gifts.fold<int>(
              0,
              (total, gift) =>
                  total +
                  (int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0),
            ) *
            recipientIds.length *
            _giftComboCount;
        _giftComboPendingCost = math.max(0, _giftComboPendingCost - doneCost);
        if (lastSentCopies == 0) {
          // Cannot send any more (no connection / not enough coins) —
          // drop the rest of the queue instead of spamming errors.
          _giftComboQueuedPresses = 0;
          _giftComboPendingCost = 0;
          break;
        }
      }
    } finally {
      _giftComboSending = false;
      // Nothing was sent and the ring already drained while the send
      // was running (its hide was ignored — see _hideGiftCombo), so
      // the button would otherwise sit there with a dead ring. A
      // failed combo hides, as it did before.
      if (mounted && lastSentCopies == 0) _hideGiftCombo();
    }
  }

  /// One combo press: the same gift-box batch, sent to every recipient in
  /// parallel (server-side the debit is one conditional D1 batch per send,
  /// so concurrent sends cannot spend the same balance twice). Effects,
  /// balance and ranking are done once for the whole press, not per send.
  /// Returns how many copies were sent (0 = nothing sent).
  Future<int> _runSingleComboPress(
    List<Map<String, dynamic>> gifts,
    List<String> recipientIds,
  ) async {
    if (!mounted) return 0;
    if (!widget.state.backendConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to the server to send a gift')),
      );
      return 0;
    }
    final totalCost =
        gifts.fold<int>(
          0,
          (total, gift) =>
              total + (int.tryParse(gift['coin_cost']?.toString() ?? '') ?? 0),
        ) *
        recipientIds.length *
        _giftComboCount;
    if (widget.state.coins < totalCost) {
      if (!mounted) return 0;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Not enough coins — need $totalCost, you have ${widget.state.coins}.',
          ),
        ),
      );
      return 0;
    }
    // Split send (Vinay, 2026-11-22): fly-effect gifts (no video, no
    // GLB) play ONE split effect for the whole batch below (one gift in
    // the centre that splits to every receiver's DP); video/GLB gifts
    // play ONE dialog per gift below (not one per recipient any more —
    // the per-recipient dialogs were the "bohot show" repeat).
    // All recipients of this press go out together — one round-trip
    // instead of one per recipient (4 users = 3-4s before).
    // Kitne bhi logo ko gift bheje, ek saath jana chahiye (Mr. Wrong,
    // 2026-12-07): no cap on recipients — every (gift x recipient)
    // pair goes out in the same Future.wait, chahe 4 log ho ya 10 ya
    // kitne bhi.
    // Fresh press: reset the press-level Lucky win total (the strip
    // shows the press total once, after the press lands).
    _pressLuckyWinCoins = 0;
    _pressLuckyWinMultiplier = 0;
    _pressLuckyWinGift = null;
    final batchTotals = <int>[];
    final resultsFuture = Future.wait<bool>([
      for (final gift in gifts)
        for (final id in recipientIds)
          _sendGiftByDefinition(
            gift,
            id,
            count: _giftComboCount,
            playEffect: false,
            silent: true,
            batchMode: true,
            batchTotals: batchTotals,
            charmCounted: true,
          ),
    ]);
    // Effect har tap par turant _sendGiftCombo me dikhta hai
    // (2026-12-17 speed fix) — yahan dobara nahi, warna ek tap par
    // gift do baar restart hota.
    final results = await resultsFuture;
    if (!mounted) return 0;
    var pairIndex = 0;
    var failedPairs = 0;
    for (final gift in gifts) {
      for (final id in recipientIds) {
        if (pairIndex < results.length && !results[pairIndex]) {
          failedPairs++;
          _rollbackOptimisticCharm(gift, id, _giftComboCount);
          _rollbackJeevantEffect(gift, recipientIds, _giftComboCount);
        }
        pairIndex++;
      }
    }
    if (failedPairs > 0 && mounted) {
      setState(() {
        _giftComboTotal = math.max(
          0,
          _giftComboTotal - failedPairs * _giftComboCount,
        );
      });
    }
    final sentCopies = results.where((sent) => sent).length * _giftComboCount;
    if (sentCopies <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gift was not sent. Check access and coin balance.'),
        ),
      );
      return 0;
    }
    // One wallet + ranking + level refresh for the whole press
    // (per-send balance updates would arrive out of order).
    unawaited(widget.state.refreshWallet());
    unawaited(_loadRoomGiftRanking());
    unawaited(widget.state.refreshIdLevel(notify: false));
    // xN count tap par hi badh gaya tha (optimistic) — yahan
    // dobara nahi, warna double count hoga.
    // Repeat sahi time par ruke (2026-12-17): send complete hone par
    // 5s ring RESTART nahi hogi. Pehle har queued press ke land hone
    // par ring phir se 5s chalti thi, isliye last tap ke baad bhi
    // button bohot der tak screen par rehta tha. Ring sirf tap se
    // chalegi; queue wale taps phir bhi poore honge.
    // Jeevant: no counting gola, no blue strip (see press path).
    if (_pressLuckyWinCoins > 0) {
      final singleReceiver = recipientIds.length == 1
          ? membersBySeat.values.firstWhere(
              (member) => member['user_id']?.toString() == recipientIds.first,
              orElse: () => <String, dynamic>{},
            )
          : null;
      final receiverLabel = recipientIds.length > 1
          ? 'All mics'
          : (singleReceiver?['display_name'] ??
                    singleReceiver?['name'] ??
                    singleReceiver?['nickname'] ??
                    (recipientIds.first == widget.state.userId
                        ? widget.state.displayName
                        : recipientIds.first))
                .toString();
      // Own-win celebration (Mr. Wrong, 2026-12-08): orb on every win;
      // coin rain + packages + top banner only on the gate (77 combo or
      // total >= 400,000). Must run before the press totals reset.
      _showOwnLuckyWinCelebration(
        winCoins: _pressLuckyWinCoins,
        multiplier: _pressLuckyWinMultiplier,
        totalCost: totalCost,
        comboCount: _giftComboCount,
        giftName: (gifts.first['name'] ?? 'Gift').toString(),
        receiverLabel: receiverLabel,
      );
      _pressLuckyWinCoins = 0;
      _pressLuckyWinMultiplier = 0;
      _pressLuckyWinGift = null;
    }
    // No black bottom notification patti on combo press.
    return sentCopies;
  }

  Future<void> _sendGift() async {
    if (!widget.state.backendConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connect to the server to send a gift')),
      );
      return;
    }

    // Open the complete Gift Box first: recipient DPs and all seven category
    // chips are visible together, and the user chooses recipients in that box.
    await _sendGiftToSeatUser('');
  }

  /// @mention autocomplete (Mr. Wrong, 2026-12-06): "@" type karne par
  /// room me maujood users ki list aati hai. Cursor se pehle "@query"
  /// ho to list dikhao, nahi to band karo.
  void _onRoomChatTextChanged() {
    final value = roomChatController.value;
    final cursor = value.selection.baseOffset;
    final query = parseMentionQuery(value.text, cursor);
    final nextQuery = query?.query;
    final nextStart = query?.start ?? -1;
    if (nextQuery == _mentionQuery && nextStart == _mentionStart) return;
    setState(() {
      _mentionQuery = nextQuery;
      _mentionStart = nextStart;
    });
  }

  /// Input se focus hatne par mention list band karo.
  void _onRoomChatFocusChanged() {
    if (!_roomChatFocusNode.hasFocus &&
        (_mentionQuery != null || _mentionStart != -1)) {
      setState(() {
        _mentionQuery = null;
        _mentionStart = -1;
      });
    }
  }

  /// Room me maujood users (sirf current room members) — naam / UID se
  /// filter. Khud ko list me nahi dikhate.
  List<MentionCandidate> get _mentionCandidates {
    if (_mentionQuery == null || !_roomChatFocusNode.hasFocus) {
      return const <MentionCandidate>[];
    }
    final q = _mentionQuery!.toLowerCase();
    final out = <MentionCandidate>[];
    for (final member in roomMembers) {
      final id = member['user_id']?.toString() ?? '';
      if (id.isEmpty || id == widget.state.userId) continue;
      final name = member['display_name']?.toString().trim() ?? '';
      if (name.isEmpty) continue;
      final publicId = member['public_id']?.toString() ?? '';
      if (q.isNotEmpty &&
          !name.toLowerCase().contains(q) &&
          !publicId.toLowerCase().contains(q)) {
        continue;
      }
      final avatarKey = member['avatar_key']?.toString().trim() ?? '';
      out.add(
        MentionCandidate(
          id: id,
          name: name,
          subtitle: publicId.isEmpty
              ? ''
              : 'ID ${formatPublicUserId(publicId)}',
          avatarUrl: avatarKey.isEmpty
              ? null
              : widget.state.backend.fileUrl(avatarKey),
          avatarHeaders: widget.state.backend.fileHeaders,
        ),
      );
    }
    return out;
  }

  /// List se user select karne par "@query" ki jagah "@Name " daalo.
  void _insertMention(MentionCandidate candidate) {
    final cursor = roomChatController.selection.baseOffset;
    applyMention(roomChatController, _mentionStart, cursor, candidate.name);
  }

  Future<void> _sendInlineMessage([String? override]) async {
    if (roomMessageSending) return;
    if (chatBanned) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Room owner/admin has chat banned this ID'),
        ),
      );
      return;
    }
    if (!publicScreenEnabled && !isRoomAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Public Screen is owner/admin only')),
      );
      return;
    }
    final value = (override ?? roomChatController.text).trim();
    if (value.isEmpty) return;

    if (mounted) setState(() => roomMessageSending = true);
    try {
      if (widget.state.backendConnected) {
        final result = await widget.state.backend.sendRoomMessageResult(
          roomId: widget.room.id,
          userId: widget.state.userId,
          text: value,
        );
        if (result == null || result['ok'] != true) {
          if (mounted) {
            // Strong security (Vinay, 2026-11-22): the server blocks
            // gaaliyan, porn, political content and other apps' names.
            final blocked = result?['error'] == 'content_blocked';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  blocked
                      ? 'Ye message nahi bheja ja sakta — isme mana kiya hua shabd hai.'
                      : 'Message was not sent. Check your connection.',
                ),
              ),
            );
          }
          return;
        }

        // Retest fix, 2026-12-10: the sent text stayed in the input box.
        // clear() while the field is focused lets the open keyboard
        // (IME) restore the composing text — unfocus FIRST so the IME
        // detaches, then clear and reset the value outright.
        FocusManager.instance.primaryFocus?.unfocus();
        roomChatController.clear();
        roomChatController.value = const TextEditingValue(text: '');
        if (!mounted) return;
        final serverMessage = result['message'];
        final message = serverMessage is Map
            ? Map<String, dynamic>.from(serverMessage)
            : <String, dynamic>{
                'id': result['message_id'],
                'user_id': widget.state.userId,
                'display_name': widget.state.displayName,
                'text': value,
                'created_at': result['created_at'],
                'active_bubble_id': widget.state.activeCosmetic('bubble'),
              };
        message['display_name'] ??= widget.state.displayName;
        message['active_bubble_id'] ??= widget.state.activeCosmetic('bubble');
        // The echo shows the sender's own DP + frame at once (Vinay,
        // 2026-11-23): the server message carries them, but a bare
        // fallback echo must not show the grey avatar meanwhile.
        message['avatar_key'] ??= widget.state.avatarKey;
        message['active_vip_level'] ??= widget.state.vipLevel;
        final id = message['id']?.toString();
        if (id == null ||
            id.isEmpty ||
            !chat.any((item) => item['id']?.toString() == id)) {
          setState(() => chat.add(message));
        }
        _scrollChatToLatest();
        unawaited(_loadRoomMessages());
        return;
      }

      if (!mounted) return;
      // Same unfocus-first clear as the connected branch above (retest
      // fix, 2026-12-10): the offline echo must not leave the text in
      // the box either.
      FocusManager.instance.primaryFocus?.unfocus();
      roomChatController.clear();
      roomChatController.value = const TextEditingValue(text: '');
      setState(
        () => chat.add(<String, dynamic>{
          'user_id': widget.state.userId,
          'display_name': widget.state.displayName,
          'text': value,
          'active_bubble_id': widget.state.activeCosmetic('bubble'),
          // Own DP + VIP level, so the offline echo shows the
          // sender's DP + frame too (Vinay, 2026-11-23).
          'avatar_key': widget.state.avatarKey,
          'active_vip_level': widget.state.vipLevel,
        }),
      );
      _scrollChatToLatest();
    } finally {
      if (mounted) setState(() => roomMessageSending = false);
    }
  }

  /// Emoji panel with two tabs: "Emoji" (the unicode emojis, inserted
  /// into the chat text field as before) and "Panda" (the 20 full-body
  /// panda emotes). Tapping a panda emote sends it at once — the
  /// `[panda:<name>]` marker goes out as a room message and the panda
  /// VAP video plays on the sender's seat, above the DP. The marker
  /// text is never shown in the chat.
  Future<void> _showEmojiPicker() async {
    const emojis = <String>[
      '😀',
      '😂',
      '😍',
      '🥰',
      '😎',
      '🥳',
      '😭',
      '😡',
      '❤️',
      '🔥',
      '👏',
      '👍',
      '🎉',
      '🎁',
      '⭐',
      '💯',
      '🌹',
      '💎',
      '👑',
      '🎤',
      '🎵',
      '🤝',
      '😘',
      '🙏',
    ];
    // CP (couple) emojis and Level emojis: tapping one sends it as a
    // room message (just the emoji), so it shows as a reaction ON the
    // user's seat ().
    const cpEmojis = <String>[
      '💕',
      '💑',
      '💏',
      '❤️‍🔥',
      '💖',
      '💘',
      '💝',
      '💞',
      '💓',
      '💗',
      '💙',
      '💚',
      '💛',
      '🧡',
      '💜',
      '🤍',
      '🫶',
      '👫',
      '👩‍❤️‍👨',
      '💍',
      '🌹',
      '💌',
      '😘',
      '🥰',
    ];
    const levelEmojis = <String>[
      '⭐',
      '🌟',
      '✨',
      '💫',
      '🏆',
      '👑',
      '💎',
      '🔥',
      '🎖️',
      '🏅',
      '🥇',
      '🥈',
      '🥉',
      '🎯',
      '💯',
      '🚀',
      '👑',
      '🌠',
      '🎆',
      '🎇',
      '💪',
      '🦁',
      '🐉',
      '👑',
    ];
    final result = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: DefaultTabController(
            length: 4,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const TabBar(
                    labelColor: TinniPalette.brightGold,
                    unselectedLabelColor: Colors.white70,
                    indicatorColor: TinniPalette.brightGold,
                    tabs: [
                      Tab(text: 'Default'),
                      Tab(text: 'VIP'),
                      Tab(text: 'CP'),
                      Tab(text: 'Level'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 340,
                    child: TabBarView(
                      children: [
                        // Default tab: unicode emojis, inserted into the
                        // chat text field (unchanged behaviour).
                        GridView.count(
                          crossAxisCount: 5,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          children: [
                            for (final value in emojis)
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => Navigator.pop(sheetContext, value),
                                child: Center(
                                  child: Text(
                                    value,
                                    style: const TextStyle(fontSize: 36),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        // VIP tab: the 20 full-body panda emotes.
                        // Tapping one returns its marker, which the
                        // caller sends at once as a seat reaction.
                        GridView.count(
                          crossAxisCount: 4,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.72,
                          children: [
                            for (final name in kPandaEmoteNames)
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () => Navigator.pop(
                                  sheetContext,
                                  pandaEmoteMarkerForName(name),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Expanded(
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.network(
                                          pandaEmoteThumbUrlForName(name) ?? '',
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Center(
                                                child: Text(
                                                  '🐼',
                                                  style: TextStyle(
                                                    fontSize: 36,
                                                  ),
                                                ),
                                              ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      kPandaEmoteLabels[name] ?? name,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        // CP tab: couple emojis — sent as a seat reaction.
                        GridView.count(
                          crossAxisCount: 5,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          children: [
                            for (final value in cpEmojis)
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () =>
                                    Navigator.pop(sheetContext, '[seat]$value'),
                                child: Center(
                                  child: Text(
                                    value,
                                    style: const TextStyle(fontSize: 36),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        // Level tab: level emojis — sent as a seat reaction.
                        GridView.count(
                          crossAxisCount: 5,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          children: [
                            for (final value in levelEmojis)
                              InkWell(
                                borderRadius: BorderRadius.circular(12),
                                onTap: () =>
                                    Navigator.pop(sheetContext, '[seat]$value'),
                                child: Center(
                                  child: Text(
                                    value,
                                    style: const TextStyle(fontSize: 36),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    // A "[seat]<emoji>" marker (CP / Level tabs) is sent at once as a
    // room message (just the emoji), so it shows as a reaction ON the
    // user's seat. A panda marker is sent at once as a seat reaction;
    // a unicode emoji is inserted into the chat text field as before.
    if (result.startsWith('[seat]')) {
      final emoji = result.substring('[seat]'.length);
      if (emoji.isNotEmpty) unawaited(_sendInlineMessage(emoji));
      return;
    }
    final String? pandaName = pandaEmoteNameFromMarker(result);
    if (pandaName != null) {
      final String? marker = pandaEmoteMarkerForName(pandaName);
      if (marker != null) unawaited(_sendInlineMessage(marker));
      return;
    }
    roomChatController
      ..text += result
      ..selection = TextSelection.collapsed(
        offset: roomChatController.text.length,
      );
  }

  Future<void> _openRoomInbox() async {
    await widget.state.refreshInbox();
    if (!mounted) return;
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => MessagesScreen(state: widget.state, standalone: true),
      ),
    );
  }

  Future<void> _sendRoomImage() async {
    if (!widget.state.hasVipPrivilege('send_pictures')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Room photo messages unlock at VIP10.')),
      );
      return;
    }
    // Same gates as text messages: a chat-banned user must not reach the
    // picker at all — the old code uploaded the image to R2 first and
    // only failed at send time, leaving an orphaned file behind.
    if (chatBanned) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Room owner/admin has chat banned this ID'),
        ),
      );
      return;
    }
    if (!publicScreenEnabled && !isRoomAdmin) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Public Screen is owner/admin only')),
      );
      return;
    }
    if (!widget.state.backendConnected || uploadingRoomImage) return;
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 82,
      maxWidth: 1440,
      maxHeight: 1440,
    );
    if (file == null) return;
    final ext = file.name.split('.').last.toLowerCase();
    final contentType = switch (ext) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => null,
    };
    if (contentType == null) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a JPG, PNG or WebP image.')),
        );
      return;
    }
    setState(() => uploadingRoomImage = true);
    try {
      final bytes = await file.readAsBytes();
      final normalizedExt = ext == 'jpeg' ? 'jpg' : ext;
      final key = await widget.state.backend.uploadImage(
        key:
            'messages/${widget.state.userId}/room-${widget.room.id}-${DateTime.now().microsecondsSinceEpoch}.$normalizedExt',
        bytes: bytes,
        contentType: contentType,
      );
      if (key == null) throw StateError('upload_failed');
      final result = await widget.state.backend.sendRoomMessageResult(
        roomId: widget.room.id,
        userId: widget.state.userId,
        imageKey: key,
      );
      if (result == null || result['ok'] != true)
        throw StateError('send_failed');
      if (!mounted) return;
      final serverMessage = result['message'];
      final message = serverMessage is Map
          ? Map<String, dynamic>.from(serverMessage)
          : <String, dynamic>{
              'id': result['message_id'],
              'user_id': widget.state.userId,
              'display_name': widget.state.displayName,
              'text': '',
              'image_key': key,
              'created_at': result['created_at'],
              'active_bubble_id': widget.state.activeCosmetic('bubble'),
            };
      message['display_name'] ??= widget.state.displayName;
      message['image_key'] ??= key;
      final id = message['id']?.toString();
      if (id == null ||
          id.isEmpty ||
          !chat.any((item) => item['id']?.toString() == id)) {
        setState(() => chat.add(message));
      }
      _scrollChatToLatest();
      unawaited(_loadRoomMessages());
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Photo could not be sent. Check your connection and try again.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => uploadingRoomImage = false);
    }
  }

  Widget _videoStage() {
    if (roomMode != 'live') return const SizedBox.shrink();
    final adapter = rtc;
    if (adapter is! LiveKitRtcAdapter) {
      return const SizedBox.shrink();
    }
    final entries = <MapEntry<String, VideoTrack>>[];
    final localTrack = adapter.localVideoTrack;
    if (localTrack != null) {
      entries.add(MapEntry<String, VideoTrack>('You', localTrack));
    }
    entries.addAll(adapter.remoteVideoTracks.entries);
    if (entries.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 180,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        scrollDirection: Axis.horizontal,
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return SizedBox(
            width: 132,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: ColoredBox(
                      color: Colors.black,
                      child: VideoTrackRenderer(entry.value),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  entry.key,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final spec = SeatLayoutSpec.forCount(roomSeatCount);
    final typingMode = MediaQuery.viewInsetsOf(context).bottom > 0;
    final bottomBarHeight = _bottomBarKey.currentContext?.size?.height ?? 64;
    final musicPanelShown =
        _musicPanelVisible &&
        roomMusic.current != null &&
        _overlayGamePage == null &&
        _overlayUrl == null;

    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // Back = chota music panel screen se hat jaye, song bajta
        // rahe (Mr. Wrong, 2026-12-15). Panel band ho tabhi room
        // minimize hoga.
        if (_musicPanelVisible) {
          setState(() => _musicPanelVisible = false);
          return;
        }
        unawaited(_minimizeRoom());
      },
      child: Stack(
        children: [
          Scaffold(
            resizeToAvoidBottomInset: false,
            backgroundColor: _roomThemeColor,
            appBar: AppBar(
              automaticallyImplyLeading: false,
              title: Row(
                children: [
                  InkWell(
                    key: const Key('room-dp-settings'),
                    onTap: _openRoomMenu,
                    customBorder: const CircleBorder(),
                    child: CircleAvatar(
                      radius: 19,
                      backgroundImage: roomAvatarKey == null
                          ? null
                          : NetworkImage(
                              widget.state.backend.fileUrl(roomAvatarKey!),
                              headers: widget.state.backend.fileHeaders,
                            ),
                      child: roomAvatarKey == null
                          ? const Icon(Icons.mic_rounded, size: 18)
                          : null,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          roomName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'ID ${formatPublicUserId(widget.room.roomNumber)} • ${switch (roomMode) {
                            'game' => 'Game Room',
                            'live' => 'Live Room',
                            _ => 'Voice Room',
                          }} • ${roomPartyMode == 'Event hosting mode' ? 'Event Mode' : 'Friends Party'} • $voiceStatus',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  onPressed: rtc is LiveKitRtcAdapter ? _toggleSpeaker : null,
                  tooltip: speakerphoneOn ? 'Use earpiece' : 'Use speaker',
                  icon: TinniGlowIcon(
                    icon: speakerphoneOn
                        ? Icons.volume_up_rounded
                        : Icons.hearing_rounded,
                    size: 18,
                    boxSize: 34,
                  ),
                ),
                if (roomMode == 'live')
                  IconButton(
                    onPressed: mySeat == null ? null : _toggleCamera,
                    tooltip: cameraPublished
                        ? 'Turn camera off'
                        : 'Turn camera on',
                    icon: TinniGlowIcon(
                      icon: cameraPublished
                          ? Icons.videocam_off_rounded
                          : Icons.videocam_rounded,
                      size: 18,
                      boxSize: 34,
                    ),
                  ),
                IconButton(
                  onPressed: _showRoomShareSheet,
                  tooltip: 'Share room',
                  icon: const TinniGlowIcon(
                    icon: Icons.share_rounded,
                    size: 18,
                    boxSize: 34,
                  ),
                ),
                IconButton(
                  onPressed: _openExitMenu,
                  tooltip: 'Exit or minimize',
                  icon: const TinniGlowIcon(
                    icon: Icons.power_settings_new_rounded,
                    size: 18,
                    boxSize: 34,
                  ),
                ),
              ],
            ),
            body: Stack(
              children: [
                // Official room theme (Mr. Wrong, 2026-12-06): bundled 3D black
                // dragon image as the room background. A server custom theme
                // (roomThemeAssetKey) paints over it when present.
                if (roomThemeId == 'official')
                  Positioned.fill(
                    child: Image.asset(
                      'assets/images/room_theme_official.webp',
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const ColoredBox(color: Color(0xA61E0B33)),
                    ),
                  ),
                if (roomThemeAssetKey != null)
                  Positioned.fill(
                    child: Image(
                      image: NetworkImage(
                        widget.state.backend.fileUrl(roomThemeAssetKey!),
                        headers: widget.state.backend.fileHeaders,
                      ),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          ColoredBox(color: _roomThemeColor),
                    ),
                  ),
                if (roomThemeAssetKey != null)
                  Positioned.fill(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: .28),
                    ),
                  ),
                Positioned.fill(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
                        child: Row(
                          children: [
                            // Top bar total (Vinay, 2026-11-23): the real gold trophy
                            // image + the room's coins total — no 'Ranking' text, no
                            // painted trophy icon. Tapping the trophy opens the
                            // ranking page.
                            TinniPanel(
                              key: const Key('room-header-total'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              onTap: _showRoomGiftRanking,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset(
                                    'assets/images/gold_trophy.png',
                                    key: const Key('room-header-gold-trophy'),
                                    height: 17,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    _compactRoomCoins(roomGiftLifetimeTotal),
                                    style: const TextStyle(
                                      color: TinniPalette.gold,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Month's top-gifter ID pill removed permanently (Vinay,
                            // 2026-11-23: "hamesha ke liye hata de"). The getter
                            // _monthTopGifterInRoom stays (never-delete rule), only the
                            // visible pill is gone.
                            // Top-3 gift senders (flame pill): flame + the
                            // day's total + the Top 3 senders' DPs, Top 1 first.
                            TinniPanel(
                              key: const Key('room-flame-top3'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 5,
                              ),
                              onTap: _showRoomGiftRanking,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    '🔥',
                                    style: TextStyle(fontSize: 13),
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    _compactRoomCoins(roomGiftDailyTotal),
                                    style: const TextStyle(
                                      color: TinniPalette.gold,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  if (roomGiftRanking.isNotEmpty) ...[
                                    const SizedBox(width: 6),
                                    SizedBox(
                                      width:
                                          18.0 +
                                          ((roomGiftRanking.take(3).length -
                                                  1) *
                                              12.0),
                                      height: 18,
                                      child: Stack(
                                        children: [
                                          for (
                                            var index = 0;
                                            index <
                                                roomGiftRanking.take(3).length;
                                            index++
                                          )
                                            Positioned(
                                              left: index * 12.0,
                                              child: CircleAvatar(
                                                radius: 9,
                                                backgroundColor:
                                                    TinniPalette.panel2,
                                                backgroundImage:
                                                    roomGiftRanking[index]['avatar_key']
                                                            ?.toString()
                                                            .isNotEmpty ==
                                                        true
                                                    ? NetworkImage(
                                                        widget.state.backend
                                                            .fileUrl(
                                                              roomGiftRanking[index]['avatar_key']
                                                                  .toString(),
                                                            ),
                                                        headers: widget
                                                            .state
                                                            .backend
                                                            .fileHeaders,
                                                      )
                                                    : null,
                                                child:
                                                    roomGiftRanking[index]['avatar_key']
                                                            ?.toString()
                                                            .isNotEmpty ==
                                                        true
                                                    ? null
                                                    : const Icon(
                                                        Icons.person_rounded,
                                                        size: 10,
                                                      ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            // Daily ranking (): "No ranking yet" until the
                            // Charm counter is ON and gifts arrive, then the daily total.
                            TinniPanel(
                              key: const Key('room-daily-ranking'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              onTap: _showRoomGiftRanking,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.emoji_events_rounded,
                                    color: TinniPalette.gold,
                                    size: 14,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    charmCounterEnabled &&
                                            roomGiftDailyTotal > 0
                                        ? 'Daily ranking ${_compactRoomCoins(roomGiftDailyTotal)}'
                                        : 'No ranking yet',
                                    style: const TextStyle(
                                      color: TinniPalette.gold,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            _RoomLampButton(onTap: _openLamp),
                            const SizedBox(width: 6),
                            TinniPanel(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 4,
                              ),
                              onTap: _openRoomMembers,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (roomMembers.isNotEmpty)
                                    SizedBox(
                                      width:
                                          28.0 +
                                          ((roomMembers.take(3).length - 1) *
                                              17.0),
                                      height: 28,
                                      child: Stack(
                                        children: [
                                          for (
                                            var index = 0;
                                            index < roomMembers.take(3).length;
                                            index++
                                          )
                                            Positioned(
                                              left: index * 17.0,
                                              child: GestureDetector(
                                                onTap: _openRoomMembers,
                                                child: CircleAvatar(
                                                  radius: 13,
                                                  backgroundColor:
                                                      TinniPalette.panel2,
                                                  backgroundImage:
                                                      roomMembers[index]['avatar_key']
                                                              ?.toString()
                                                              .isNotEmpty ==
                                                          true
                                                      ? NetworkImage(
                                                          widget.state.backend
                                                              .fileUrl(
                                                                roomMembers[index]['avatar_key']
                                                                    .toString(),
                                                              ),
                                                          headers: widget
                                                              .state
                                                              .backend
                                                              .fileHeaders,
                                                        )
                                                      : null,
                                                  child:
                                                      roomMembers[index]['avatar_key']
                                                              ?.toString()
                                                              .isNotEmpty ==
                                                          true
                                                      ? null
                                                      : const Icon(
                                                          Icons.person_rounded,
                                                          size: 13,
                                                        ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.groups_rounded,
                                      size: 17,
                                      color: TinniPalette.cream,
                                    ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '${roomMembers.length}',
                                    style: const TextStyle(
                                      color: TinniPalette.cream,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Room BGM broadcast (VybeD, 2026-12-04): when someone on a
                      // seat broadcasts a song, every member sees the "now playing"
                      // bar. Songs are NEVER saved on the server — only the song
                      // info is shared; each phone plays from its own local songs.
                      if (roomBgm != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 2, 10, 2),
                          child: TinniPanel(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            onTap: () async {
                              // Tap the bar: if this phone has the same song in
                              // its local library, play it; otherwise just show it.
                              final title =
                                  roomBgm!['song_title']
                                      ?.toString()
                                      .toLowerCase() ??
                                  '';
                              for (final s in roomMusic.library) {
                                if (s.title.toLowerCase() == title) {
                                  roomMusic.addToQueue(s, widget.state.userId);
                                  await roomMusic.playNext();
                                  break;
                                }
                              }
                            },
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.music_note_rounded,
                                  color: Colors.green,
                                  size: 14,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    'Playing: ${roomBgm!['song_title'] ?? ''} — ${roomBgm!['started_by_name'] ?? ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: () async {
                                    await widget.state.backend.stopRoomBgm(
                                      roomId: widget.room.id,
                                    );
                                    unawaited(_refreshRoomBgm());
                                  },
                                  child: const Icon(
                                    Icons.stop_rounded,
                                    color: Colors.white70,
                                    size: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      // Top-of-room banner (Vinay, 2026-11-22): the 2-line banner
                      // for every event (gift, Lucky win, Rocket, VIP entry). One
                      // message at a time, rotating; hidden when the queue is
                      // empty. Gated by the Game Banner toggle (top-of-room banner).
                      if (effectsEnabled &&
                          gameBannerEnabled &&
                          _currentTopBanner != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 2, 10, 2),
                          // Slide animation (Oyaar video, Vinay 2026-11-22; Mr. Wrong
                          // 2026-12-08): right in, 2s hold, left out (2.7s total).
                          // The builder restarts per banner (key = the banner's
                          // unique enqueue key).
                          child: TweenAnimationBuilder<Offset>(
                            key: ValueKey(
                              _currentTopBanner!['banner_key']?.toString() ??
                                  _currentTopBanner!['text']?.toString() ??
                                  '',
                            ),
                            tween: _topBannerSlideTween,
                            duration: const Duration(milliseconds: 2700),
                            builder: (context, offset, child) {
                              return FractionalTranslation(
                                translation: offset,
                                child: child,
                              );
                            },
                            child: TopRoomBanner(
                              text:
                                  _currentTopBanner!['text']?.toString() ?? '',
                              kind:
                                  _currentTopBanner!['kind']
                                      as TopBannerKind? ??
                                  TopBannerKind.event,
                              rocketLevel:
                                  _currentTopBanner!['rocket_level'] as int?,
                              avatarUrl: _currentTopBanner!['avatar_url']
                                  ?.toString(),
                              winCoins: _currentTopBanner!['win_coins'] as int?,
                              multiplier:
                                  _currentTopBanner!['multiplier'] as int?,
                              giftName: _currentTopBanner!['gift_name']
                                  ?.toString(),
                              senderName: _currentTopBanner!['sender_name']
                                  ?.toString(),
                              senderLevelLabel:
                                  _currentTopBanner!['sender_level_label']
                                      ?.toString(),
                              onTap:
                                  _currentTopBanner!['room_id']
                                          ?.toString()
                                          .isNotEmpty ==
                                      true
                                  ? () => _onTopBannerTap(
                                      _currentTopBanner!['room_id'].toString(),
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      _videoStage(),
                      LayoutBuilder(
                        key: const Key('vybed-seat-grid'),
                        builder: (context, constraints) {
                          final compactSeats = roomSeatCount >= 31;
                          // Three fixed seat sizes: 57px (8-12 seats), 48px (13-24),
                          // 40px (25-42). Capped by width so seats always fit.
                          final tierSize = seatSizeTierForCount(roomSeatCount);
                          final widthSeatDiameter = spec.seatDiameter(
                            constraints.maxWidth - 8,
                          );
                          final diameter = (tierSize < widthSeatDiameter
                              ? tierSize
                              : widthSeatDiameter);
                          final rowLabelSpace = compactSeats
                              ? 32.0
                              : (diameter < 48 ? 42.0 : 54.0);
                          final gridHeight =
                              (diameter + rowLabelSpace) * spec.rows;
                          final seatWidth =
                              (diameter + (diameter < 44 ? 8 : 16))
                                  .clamp(38.0, 78.0)
                                  .toDouble();

                          Widget seatTile(int seat) {
                            final mine = mySeat == seat;
                            final member = membersBySeat[seat];
                            final avatarRaw =
                                member?['avatar_key']?.toString().trim() ?? '';
                            final avatarUrlRaw =
                                member?['avatar_url']?.toString().trim() ?? '';
                            final avatar = avatarRaw.isNotEmpty
                                ? avatarRaw
                                : avatarUrlRaw.isNotEmpty
                                ? avatarUrlRaw
                                : (mine ? (widget.state.avatarKey ?? '') : '');
                            final vipLevel =
                                int.tryParse(
                                  member?['active_vip_level']?.toString() ?? '',
                                ) ??
                                0;
                            final activeFrame = member?['active_frame_id']
                                ?.toString();
                            final activeFrameAssetKey =
                                member?['active_frame_asset_key']
                                    ?.toString()
                                    .trim() ??
                                '';
                            final activeEntry = mine
                                ? widget.state.activeCosmetic('entry')
                                : member?['active_entry_id']?.toString();
                            // Animal frame URL: the member payload's asset key first
                            // (equipped custom frame, or the worker's animal-frame
                            // fallback); otherwise the level's animal frame still,
                            // direct from R2. frames/ keys must NOT go through
                            // backend.fileUrl() — /api/files rejects them.
                            final String? seatFrameAssetUrl =
                                activeFrameAssetKey.isNotEmpty
                                ? resolveVipVisualAssetUrl(
                                    activeFrameAssetKey,
                                    widget.state.backend.fileUrl,
                                  )
                                : vipFrameStillUrlForVipLevel(vipLevel);
                            final frameTier = switch (activeFrame) {
                              'frame_royal' => 1,
                              'frame_king' => 18,
                              'frame_phoenix' => 8,
                              'frame_sapphire' => 4,
                              _ => vipLevel,
                            };
                            final micOn =
                                member != null &&
                                (member['mic_muted'] == 0 ||
                                    member['mic_muted']?.toString() == '0');
                            final memberId =
                                member?['user_id']?.toString() ?? '';
                            final seatUserId = memberId.isNotEmpty
                                ? memberId
                                : (mine ? widget.state.userId : '');
                            final seatReaction =
                                activeSeatReactions[seatUserId];
                            final seatPandaEmote =
                                activeSeatPandaEmotes[seatUserId];
                            final seatPandaEmoteMessageId =
                                activeSeatPandaEmoteMessageIds[seatUserId];
                            final speakingUserId = memberId.isNotEmpty
                                ? memberId
                                : (mine ? widget.state.userId : null);
                            final isMicBlocked = mine
                                ? muted
                                : (!micOn || roomMutedSeats.contains(seat));

                            return SizedBox(
                              width: seatWidth,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => unawaited(_tapSeat(seat)),
                                onLongPress: () {
                                  if (isRoomAdmin) {
                                    unawaited(_showSeatControls(seat));
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Only the room owner or room admin can control seats.',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Stack(
                                      clipBehavior: Clip.none,
                                      alignment: Alignment.center,
                                      children: [
                                        Container(
                                          key: _seatKeys.putIfAbsent(
                                            seat,
                                            () => GlobalKey(),
                                          ),
                                          width: diameter,
                                          height: diameter,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            // Golden throne frame is painted by
                                            // _ThroneSeatArt; the border only
                                            // highlights my own seat.
                                            border: Border.all(
                                              width: mine ? 3 : 1.2,
                                              color: mine
                                                  ? TinniPalette.brightGold
                                                  : Colors.transparent,
                                            ),
                                            boxShadow: effectsEnabled
                                                ? [
                                                    BoxShadow(
                                                      color: _seatThemeAccent
                                                          .withValues(
                                                            alpha: .18,
                                                          ),
                                                      blurRadius: 9,
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                          child: member != null
                                              ? VipAnimatedFrame.auto(
                                                  // Auto-sizing: the frame reads the
                                                  // seat diameter at runtime (the seat
                                                  // container is diameter x diameter)
                                                  // and scales ring/gems/head/plate
                                                  // proportionally. No fixed size.
                                                  enabled:
                                                      activeFrame != null ||
                                                      seatFrameAssetUrl !=
                                                          null ||
                                                      vipLevel >= 7 ||
                                                      (vipLevel >= 16 && micOn),
                                                  level: frameTier,
                                                  styleId: activeFrame,
                                                  assetUrl: seatFrameAssetUrl,
                                                  // VAP alpha-video: only when the
                                                  // frame shown IS the animal frame
                                                  // (custom frames have no VAP video
                                                  // and show the still).
                                                  videoUrl:
                                                      vipFrameVapUrlForDisplay(
                                                        activeFrameAssetKey,
                                                        vipLevel,
                                                      ),
                                                  assetHeaders: widget
                                                      .state
                                                      .backend
                                                      .fileHeaders,
                                                  child: CircleAvatar(
                                                    radius: (diameter / 2) - 1,
                                                    backgroundImage:
                                                        avatar.isNotEmpty
                                                        ? NetworkImage(
                                                            avatar.startsWith(
                                                                  'http',
                                                                )
                                                                ? avatar
                                                                : widget
                                                                      .state
                                                                      .backend
                                                                      .fileUrl(
                                                                        avatar,
                                                                      ),
                                                            headers: widget
                                                                .state
                                                                .backend
                                                                .fileHeaders,
                                                          )
                                                        : null,
                                                    child: Stack(
                                                      alignment:
                                                          Alignment.bottomRight,
                                                      children: [
                                                        if (avatar.isEmpty)
                                                          const Center(
                                                            child: Icon(
                                                              Icons
                                                                  .person_rounded,
                                                            ),
                                                          ),
                                                        Icon(
                                                          micOn
                                                              ? Icons
                                                                    .mic_rounded
                                                              : Icons
                                                                    .mic_off_rounded,
                                                          size: diameter < 48
                                                              ? 11
                                                              : 13,
                                                          color: Colors.white,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                )
                                              : Stack(
                                                  clipBehavior: Clip.none,
                                                  children: [
                                                    // Empty seat shows the throne:
                                                    // red for Host, green for the
                                                    // rest. Locked seat + lock are
                                                    // both 60% transparent.
                                                    Positioned.fill(
                                                      child: Opacity(
                                                        opacity:
                                                            lockedSeats
                                                                .contains(seat)
                                                            ? 0.40
                                                            : 1,
                                                        child: _ThroneSeatArt(
                                                          host: seat == 0,
                                                        ),
                                                      ),
                                                    ),
                                                    if (lockedSeats.contains(
                                                      seat,
                                                    ))
                                                      Center(
                                                        child: Icon(
                                                          Icons.lock_rounded,
                                                          size: diameter * 0.52,
                                                          color: const Color(
                                                            0xFFFFC400,
                                                          ),
                                                          shadows: const [
                                                            Shadow(
                                                              color: Colors
                                                                  .black54,
                                                              blurRadius: 4,
                                                            ),
                                                          ],
                                                        ),
                                                      )
                                                    else if (mine)
                                                      Positioned(
                                                        right: 1,
                                                        bottom: 1,
                                                        child: Icon(
                                                          muted
                                                              ? Icons
                                                                    .mic_off_rounded
                                                              : Icons
                                                                    .mic_rounded,
                                                          size: diameter < 48
                                                              ? 11
                                                              : 13,
                                                          color: Colors.white,
                                                        ),
                                                      )
                                                    // Retest fix, 2026-12-10: a
                                                    // seat the server 409d while
                                                    // the members list was
                                                    // failing is occupied — show
                                                    // a person on the throne.
                                                    else if (_knownOccupiedSeats
                                                        .contains(seat))
                                                      Center(
                                                        child: Icon(
                                                          Icons.person_rounded,
                                                          size: diameter < 48
                                                              ? 17
                                                              : 22,
                                                          color: TinniPalette
                                                              .cream,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                        ),
                                        // DP sits inside the same golden
                                        // decorative frame as the throne.
                                        if (member != null)
                                          IgnorePointer(
                                            child: SizedBox(
                                              width: diameter,
                                              height: diameter,
                                              child: _ThroneSeatArt(
                                                host: seat == 0,
                                                throne: false,
                                              ),
                                            ),
                                          ),
                                        if (seatReaction != null)
                                          Positioned(
                                            top: -(compactSeats ? 15.0 : 22.0),
                                            child: IgnorePointer(
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: const Color(
                                                    0xCC15102E,
                                                  ),
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color:
                                                        TinniPalette.brightGold,
                                                    width: .8,
                                                  ),
                                                  boxShadow: const [
                                                    BoxShadow(
                                                      color: Color(0x665A2DFF),
                                                      blurRadius: 8,
                                                    ),
                                                  ],
                                                ),
                                                child: Padding(
                                                  padding: EdgeInsets.all(
                                                    compactSeats ? 2 : 4,
                                                  ),
                                                  child: Text(
                                                    seatReaction,
                                                    style: TextStyle(
                                                      fontSize: compactSeats
                                                          ? 13
                                                          : 20,
                                                      height: 1,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        // Panda seat emote: the full-body panda
                                        // VAP video plays above the DP, bigger
                                        // than the text-emoji badge (the panda is
                                        // the big animated reaction). It plays
                                        // once and clears itself via onDone.
                                        if (seatPandaEmote != null &&
                                            seatPandaEmoteMessageId != null)
                                          Positioned(
                                            bottom:
                                                diameter -
                                                (compactSeats ? 6.0 : 10.0),
                                            child: IgnorePointer(
                                              child: SeatPandaEmote(
                                                key: ValueKey<String>(
                                                  'panda-$seatUserId-$seatPandaEmoteMessageId',
                                                ),
                                                videoUrl:
                                                    pandaEmoteVapUrlForName(
                                                      seatPandaEmote,
                                                    ) ??
                                                    '',
                                                width: compactSeats ? 64 : 96,
                                                height: compactSeats
                                                    ? 114
                                                    : 170,
                                                onDone: () =>
                                                    _clearSeatPandaEmote(
                                                      seatUserId,
                                                      seatPandaEmoteMessageId,
                                                    ),
                                              ),
                                            ),
                                          ),
                                        if (speakingUserId != null)
                                          Positioned(
                                            left: -(compactSeats ? 9.0 : 12.0),
                                            top: -(compactSeats ? 9.0 : 12.0),
                                            child: IgnorePointer(
                                              child: ValueListenableBuilder<Map<String, double>>(
                                                valueListenable:
                                                    rtc?.speakingLevelsListenable ??
                                                    _silentSpeakingLevels,
                                                builder: (context, levels, child) {
                                                  return ValueListenableBuilder<
                                                    bool
                                                  >(
                                                    valueListenable: roomMusic
                                                        .playingListenable,
                                                    builder: (context, musicPlaying, _) {
                                                      // Song baj raha ho to apni DP
                                                      // ke bahar sound rings nikalti
                                                      // hain, mic band ho tab bhi.
                                                      final musicRings =
                                                          mine && musicPlaying;
                                                      final level = musicRings
                                                          ? 0.65
                                                          : (levels[speakingUserId] ??
                                                                0.0);
                                                      if (!musicRings &&
                                                          (isMicBlocked ||
                                                              level <= 0)) {
                                                        return const SizedBox.shrink();
                                                      }
                                                      // Exclusive Mic Emoticon (VIP9+):
                                                      // while speaking, a pulsing gold
                                                      // mic badge rides the speaking
                                                      // rings; VIP16+ also gets the
                                                      // gold rings (Exclusive Mic Effect).
                                                      return Stack(
                                                        children: <Widget>[
                                                          _LiveMicWaves(
                                                            level: level,
                                                            compact:
                                                                compactSeats,
                                                            diameter: diameter,
                                                            premium:
                                                                vipLevel >= 16,
                                                          ),
                                                          if (vipLevel >= 9)
                                                            Positioned(
                                                              right:
                                                                  compactSeats
                                                                  ? 2.0
                                                                  : 4.0,
                                                              bottom:
                                                                  compactSeats
                                                                  ? 2.0
                                                                  : 4.0,
                                                              child: _VipMicEmoteBadge(
                                                                compact:
                                                                    compactSeats,
                                                              ),
                                                            ),
                                                        ],
                                                      );
                                                    },
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        if (_seatTapLoadingSeat == seat)
                                          const Positioned.fill(
                                            child: IgnorePointer(
                                              child: Center(
                                                child: SizedBox(
                                                  width: 22,
                                                  height: 22,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2.5,
                                                        color:
                                                            TinniPalette.gold,
                                                      ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    SizedBox(height: compactSeats ? 1 : 3),
                                    if (activeEntry != null &&
                                        activeEntry.startsWith('entrance-vip-'))
                                      EntranceNameplatePreview(
                                        compact: true,
                                        styleId: activeEntry,
                                        displayName: mine
                                            ? (widget
                                                      .state
                                                      .vipAnonymousEverywhere
                                                  ? 'Anonymous'
                                                  : widget.state.displayName)
                                            : (member?['display_name']
                                                      ?.toString() ??
                                                  (seat == 0
                                                      ? 'Hos'
                                                            't'
                                                      : 'No.${seat + 1}')),
                                        vipLevel: vipLevel.clamp(1, 18).toInt(),
                                      )
                                    else
                                      Text(
                                        mine
                                            ? (widget
                                                      .state
                                                      .vipAnonymousEverywhere
                                                  ? 'Anonymous'
                                                  : widget.state.displayName)
                                            : (member?['display_name']
                                                      ?.toString() ??
                                                  (seat == 0
                                                      ? 'Hos'
                                                            't'
                                                      : 'No.${seat + 1}')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: compactSeats
                                              ? 8
                                              : (diameter < 48 ? 9 : 11),
                                          color: TinniPalette.cream,
                                        ),
                                      ),
                                    if (member == null && !mine)
                                      Container(
                                        margin: const EdgeInsets.only(top: 1),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 1,
                                        ),
                                        // No black strip under the name.
                                        decoration: const BoxDecoration(),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.favorite_rounded,
                                              size: compactSeats ? 8 : 10,
                                              color: const Color(0xFFFF5C8A),
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              '0',
                                              style: TextStyle(
                                                fontSize: compactSeats ? 8 : 10,
                                                color: Colors.white,
                                                fontWeight: FontWeight.w700,
                                                height: 1,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    // Calculator heart: same heart pill as the
                                    // empty seat, under the occupied seat name,
                                    // with the live calculated count.
                                    if (charmCounterEnabled &&
                                        (member != null || mine))
                                      Container(
                                        margin: const EdgeInsets.only(top: 1),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 1,
                                        ),
                                        // No black strip under the name.
                                        decoration: const BoxDecoration(),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.favorite_rounded,
                                              size: compactSeats ? 8 : 10,
                                              color: const Color(0xFFFF5C8A),
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              _compactCharm(
                                                charmCountsByUserId[seatUserId] ??
                                                    0,
                                              ),
                                              style: TextStyle(
                                                fontSize: compactSeats ? 9 : 11,
                                                // Counting blue par, saaf contrast.
                                                color: const Color(0xFF4FC3F7),
                                                fontWeight: FontWeight.w900,
                                                height: 1,
                                                shadows: const [
                                                  Shadow(
                                                    color: Colors.black87,
                                                    blurRadius: 3,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    if (mine &&
                                        widget.state.hasVipPrivilege(
                                          'mic_chair',
                                        ))
                                      const Icon(
                                        Icons.chair_alt_rounded,
                                        size: 12,
                                        color: TinniPalette.brightGold,
                                      ),
                                  ],
                                ),
                              ),
                            );
                          }

                          return SizedBox(
                            height: gridHeight,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(4, 0, 4, 2),
                              child: Column(
                                children: [
                                  for (var row = 0; row < spec.rows; row++)
                                    Expanded(
                                      child: Builder(
                                        builder: (context) {
                                          final range = spec.rangeForRow(row);
                                          return Row(
                                            key: Key('vybed-seat-row-$row'),
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.center,
                                            children: [
                                              for (
                                                var seat = range.$1;
                                                seat < range.$2;
                                                seat++
                                              )
                                                SizedBox(
                                                  width: seatWidth,
                                                  child: seatTile(seat),
                                                ),
                                            ],
                                          );
                                        },
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      Expanded(
                        flex: 9,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                          decoration: const BoxDecoration(
                            border: Border(
                              top: BorderSide(color: Colors.white12),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_pinnedPriorityMessage case final priority?)
                                VipPriorityMessageBanner(
                                  message: priority,
                                  onDismissed: () => setState(
                                    () => _dismissedPriorityMessage = priority,
                                  ),
                                ),
                              Expanded(
                                child: ListView.builder(
                                  key: const Key('room-chat-list'),
                                  controller: roomChatScrollController,
                                  padding: const EdgeInsets.only(bottom: 14),
                                  itemCount: chat.length + 1,
                                  itemBuilder: (context, index) {
                                    if (index == 0) {
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          if (_rulesBannerVisible)
                                            Card(
                                              key: const Key(
                                                'official-announcement',
                                              ),
                                              color: const Color(0xFF2A1F12),
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  10,
                                                ),
                                                child: Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const Expanded(
                                                      child: Text(
                                                        'Be respectful. No harassment, explicit or unlawful content, scams, or sharing private information. Room chat and voice are visible to participants.',
                                                      ),
                                                    ),
                                                    InkWell(
                                                      onTap: () => setState(
                                                        () =>
                                                            _rulesBannerVisible =
                                                                false,
                                                      ),
                                                      child: const Icon(
                                                        Icons.close_rounded,
                                                        size: 18,
                                                        color: Colors.white70,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          if (roomNoticesEnabled &&
                                              (roomAnnouncement != null ||
                                                  roomWelcomeImageKey
                                                          ?.isNotEmpty ==
                                                      true))
                                            Card(
                                              key: const Key(
                                                'room-owner-greeting',
                                              ),
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  10,
                                                ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const Text(
                                                      'Room owner greeting',
                                                      style: TextStyle(
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                    if (roomAnnouncement !=
                                                        null)
                                                      Text(roomAnnouncement!),
                                                    if (roomWelcomeImageKey
                                                            ?.isNotEmpty ==
                                                        true)
                                                      Image.network(
                                                        widget.state.backend
                                                            .fileUrl(
                                                              roomWelcomeImageKey!,
                                                            ),
                                                        height: 116,
                                                        fit: BoxFit.cover,
                                                        errorBuilder:
                                                            (
                                                              _,
                                                              __,
                                                              ___,
                                                            ) => const Text(
                                                              'Welcome picture unavailable',
                                                            ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          // Announcement reward card ():
                                          // "Set room announcements of >= 20 words"
                                          // +16200 coins, one-time, owner only.
                                          if (isRoomHost &&
                                              !announcementRewardClaimed &&
                                              (roomAnnouncement == null ||
                                                  roomAnnouncement!
                                                          .trim()
                                                          .split(RegExp(r'\s+'))
                                                          .where(
                                                            (w) => w.isNotEmpty,
                                                          )
                                                          .length <
                                                      20))
                                            Card(
                                              key: const Key(
                                                'announcement-reward',
                                              ),
                                              color: const Color(0xFF2A1F12),
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                onTap: () =>
                                                    _openRoomSettings(),
                                                child: const Padding(
                                                  padding: EdgeInsets.all(10),
                                                  child: Row(
                                                    children: [
                                                      Expanded(
                                                        child: Text(
                                                          'Set room announcements of ≥ 20 words',
                                                          style: TextStyle(
                                                            fontWeight:
                                                                FontWeight.w800,
                                                          ),
                                                        ),
                                                      ),
                                                      Text(
                                                        '+16200',
                                                        style: TextStyle(
                                                          color: TinniPalette
                                                              .brightGold,
                                                          fontWeight:
                                                              FontWeight.w900,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      );
                                    }
                                    final message = chat[index - 1];
                                    // System note ("Room chat clear", Mr. Wrong,
                                    // 2026-12-05): chat area ke beech me grey text,
                                    // na avatar na naam — sirf note dikhe.
                                    if (message['system_note'] == true) {
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 8,
                                        ),
                                        child: Center(
                                          child: Text(
                                            message['text']?.toString() ?? '',
                                            style: const TextStyle(
                                              color: Colors.white54,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ),
                                      );
                                    }
                                    final giftCard = _jeevantChatGiftCard(
                                      index - 1,
                                    );
                                    if (giftCard != null) return giftCard;
                                    final name = message['display_name']
                                        ?.toString()
                                        .trim();
                                    // A panda emote marker ("[panda:happy]") is a seat
                                    // reaction, not chat text — the marker itself is
                                    // never shown; the chat line reads as an emote
                                    // action instead, while the panda video plays on
                                    // the sender's seat.
                                    final String rawText =
                                        message['text']?.toString() ?? '';
                                    final String? pandaMarkerName =
                                        pandaEmoteNameFromMarker(rawText);
                                    final text = pandaMarkerName != null
                                        ? '🐼 sent a panda emote (${kPandaEmoteLabels[pandaMarkerName] ?? pandaMarkerName})'
                                        : rawText;
                                    final imageKey = message['image_key']
                                        ?.toString();
                                    final senderId =
                                        message['user_id']?.toString() ?? '';
                                    // The message carries the sender's active VIP level;
                                    // the header resolves the animal frame + golden tag
                                    // from it (frame still = direct R2 URL).
                                    final senderVipLevel =
                                        int.tryParse(
                                          message['active_vip_level']
                                                  ?.toString() ??
                                              '',
                                        ) ??
                                        0;
                                    final bubbleId =
                                        senderId == widget.state.userId
                                        ? widget.state.activeCosmetic('bubble')
                                        : message['active_bubble_id']
                                              ?.toString();
                                    final bubbleAssetKey =
                                        message['active_bubble_asset_key']
                                            ?.toString()
                                            .trim() ??
                                        '';
                                    final hasBubble =
                                        (bubbleId != null &&
                                            bubbleId.isNotEmpty) ||
                                        bubbleAssetKey.isNotEmpty;
                                    final effectiveBubbleId =
                                        bubbleId?.isNotEmpty == true
                                        ? bubbleId!
                                        : 'bubble-dream';
                                    final messageContent = Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (text.isNotEmpty)
                                          hasBubble
                                              ? BubbleChatText(text: text)
                                              : Text(
                                                  text,
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                        if (imageKey != null &&
                                            imageKey.isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              child: Image.network(
                                                widget.state.backend.fileUrl(
                                                  imageKey,
                                                ),
                                                width: 192,
                                                height: 160,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) =>
                                                    const SizedBox(
                                                      width: 192,
                                                      height: 64,
                                                      child: Center(
                                                        child: Text(
                                                          'Photo unavailable',
                                                        ),
                                                      ),
                                                    ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    );
                                    final rawTags = message['profile_tags'];
                                    final profileTags = rawTags is List
                                        ? rawTags
                                              .whereType<Map>()
                                              .map(
                                                (tag) =>
                                                    Map<String, dynamic>.from(
                                                      tag,
                                                    ),
                                              )
                                              .toList(growable: false)
                                        : const <Map<String, dynamic>>[];
                                    final rawMedals = message['medals'];
                                    final profileMedals = rawMedals is List
                                        ? rawMedals
                                              .whereType<Map>()
                                              .map(
                                                (medal) =>
                                                    Map<String, dynamic>.from(
                                                      medal,
                                                    ),
                                              )
                                              .toList(growable: false)
                                        : const <Map<String, dynamic>>[];
                                    final avatarKey =
                                        message['avatar_key']
                                            ?.toString()
                                            .trim() ??
                                        '';
                                    final messageBubble = hasBubble
                                        ? bubbleAssetKey.isNotEmpty
                                              // Custom uploaded bubble art supplies its own
                                              // outline: show it as before.
                                              ? StretchableCosmeticBubble(
                                                  styleId: effectiveBubbleId,
                                                  assetImageUrl: widget
                                                      .state
                                                      .backend
                                                      .fileUrl(bubbleAssetKey),
                                                  assetImageHeaders: widget
                                                      .state
                                                      .backend
                                                      .fileHeaders,
                                                  maxWidth: 280,
                                                  minWidth: 100,
                                                  minHeight: 44,
                                                  contentPadding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 44,
                                                        vertical: 10,
                                                      ),
                                                  child: messageContent,
                                                )
                                              : VipChatBubble(
                                                  styleId: effectiveBubbleId,
                                                  maxWidth: 280,
                                                  minWidth: 100,
                                                  minHeight: 44,
                                                  contentPadding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 44,
                                                        vertical: 10,
                                                      ),
                                                  child: messageContent,
                                                )
                                        : ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 280,
                                            ),
                                            child: messageContent,
                                          );
                                    // Lucky number draw: red banner in the chat.
                                    if (message['is_lucky_number'] == true) {
                                      final lucky =
                                          message['lucky_number']?.toString() ??
                                          '';
                                      return Padding(
                                        key: Key('room-chat-message-$index'),
                                        padding: const EdgeInsets.fromLTRB(
                                          0,
                                          4,
                                          76,
                                          4,
                                        ),
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 5,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFD32F2F),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'Lucky number $lucky',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }
                                    // Long-press par Copy / Report options (Mr. Wrong,
                                    // 2026-12-06) — sirf normal messages par, system
                                    // note aur lucky number banner par nahi.
                                    return GestureDetector(
                                      onLongPress: text.isEmpty
                                          ? null
                                          : () => _showChatMessageOptions(
                                              text: text,
                                              senderId: senderId,
                                              senderName:
                                                  name == null || name.isEmpty
                                                  ? 'User'
                                                  : name,
                                            ),
                                      child: Padding(
                                        key: Key('room-chat-message-$index'),
                                        // Keep every room message visually separate and
                                        // reserve the floating Rocket/Game lane on the right.
                                        padding: const EdgeInsets.fromLTRB(
                                          0,
                                          7,
                                          76,
                                          7,
                                        ),
                                        child: Align(
                                          alignment: Alignment.centerLeft,
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 280,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                RoomChatSenderHeader(
                                                  displayName:
                                                      name == null ||
                                                          name.isEmpty
                                                      ? 'User'
                                                      : name,
                                                  avatarUrl: avatarKey.isEmpty
                                                      ? null
                                                      : widget.state.backend
                                                            .fileUrl(avatarKey),
                                                  avatarHeaders: widget
                                                      .state
                                                      .backend
                                                      .fileHeaders,
                                                  avatarAsset:
                                                      message['avatar_asset']
                                                          ?.toString(),
                                                  tags: profileTags,
                                                  medals: profileMedals,
                                                  vipLevel: senderVipLevel,
                                                  dollarLevel:
                                                      int.tryParse(
                                                        message['dollar_level']
                                                                ?.toString() ??
                                                            '',
                                                      ) ??
                                                      0,
                                                  idLevel: int.tryParse(
                                                    message['id_level']
                                                            ?.toString() ??
                                                        '',
                                                  ),
                                                  roleTag: message['role_tag']
                                                      ?.toString(),
                                                  // Animal frame still (VIP5-18) with its
                                                  // VAP alpha-video; the frame animates
                                                  // once and then shows the still.
                                                  frameAssetUrl:
                                                      vipFrameStillUrlForVipLevel(
                                                        senderVipLevel,
                                                      ),
                                                  frameVideoUrl:
                                                      vipFrameVapUrlForVipLevel(
                                                        senderVipLevel,
                                                      ),
                                                  // Tapping the sender's DP or name in
                                                  // room chat opens their profile card
                                                  // (Vinay, 2026-11-20); tapping the card
                                                  // itself opens their main profile page.
                                                  onAvatarTap: senderId.isEmpty
                                                      ? null
                                                      : () =>
                                                            _openRoomUserProfile(
                                                              senderId,
                                                              name,
                                                              avatarKey,
                                                            ),
                                                ),
                                                const SizedBox(height: 4),
                                                messageBubble,
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (groupPkEnabled)
                  Positioned(
                    left: 12,
                    top: 8,
                    child: Chip(
                      avatar: const Icon(Icons.bolt_rounded, size: 18),
                      label: const Text('GROUP PK MODE'),
                      backgroundColor: const Color(0xFF5D1E65),
                    ),
                  ),
                // Rocket/Game Center buttons are navigation, not a banner —
                // the Rocket Banner toggle only hides the rocket launch
                // animation, never these buttons (Vinay, 2026-11-22).
                if (!typingMode && effectsEnabled)
                  Positioned(
                    key: const Key('room-game-floating-position'),
                    right: 8,
                    bottom: 118,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      // Right-aligned: the Game Center button keeps its exact
                      // spot; the wider events banner below it extends left.
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Semantics(
                          button: true,
                          label: 'Rocket',
                          child: InkResponse(
                            key: const Key('room-rocket-floating-button'),
                            radius: 24,
                            onTap: _openRocketRoom,
                            child: RoomStealthRocketLogo(
                              size: 42,
                              level: _currentRocketLevel,
                            ),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          width: 28,
                          height: 3,
                          decoration: BoxDecoration(
                            color: const Color(0xFF111214),
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(
                              color: const Color(0xFF5D6065),
                              width: .8,
                            ),
                            boxShadow: const <BoxShadow>[
                              BoxShadow(
                                color: Color(0x44FF8A1F),
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 5),
                        Semantics(
                          button: true,
                          label: 'Game Center',
                          child: InkResponse(
                            key: const Key('room-game-floating-button'),
                            radius: 26,
                            onTap: _openGames,
                            child: const RoomGameRemoteLogo(size: 54),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Room events banner (Mr. Wrong, 2026-12-10): one box
                        // below the Game Center button — picture + name,
                        // auto-changes every 2s, tap opens the H5 events page
                        // FULL SCREEN (Mr. Wrong: "Full screen page khulega").
                        // H5 (2026-12-10): the shared H5 carousel
                        // (room-events-banners.html) is primary now — content
                        // changes from H5 only, no APK. The native PageView
                        // stays as the fallback when the H5 page fails to load
                        // (same pattern as the Party page banner).
                        SizedBox(
                          key: const Key('room-events-banner'),
                          width: 76,
                          height: 60,
                          child: _roomEventsH5Failed
                              ? PageView.builder(
                                  controller: _roomEventsPageController,
                                  itemCount: _roomEventLabels.length,
                                  onPageChanged: (page) {
                                    if (mounted) {
                                      setState(
                                        () => _roomEventsCurrentPage = page,
                                      );
                                    }
                                  },
                                  itemBuilder: (context, index) {
                                    return Semantics(
                                      button: true,
                                      label: _roomEventLabels[index],
                                      child: GestureDetector(
                                        onTap: () => _openRoomEvent(index),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                            border: Border.all(
                                              color: TinniPalette.brightGold,
                                              width: 1.5,
                                            ),
                                          ),
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(
                                              9,
                                            ),
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                _roomEventPicture(index),
                                                // Dark gradient at the bottom for the label.
                                                const DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      colors: <Color>[
                                                        Colors.transparent,
                                                        Color(0xB3140A28),
                                                      ],
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      stops: <double>[0.55, 1],
                                                    ),
                                                  ),
                                                ),
                                                // Dots (1/3) top-right.
                                                Positioned(
                                                  top: 4,
                                                  right: 5,
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: List<Widget>.generate(
                                                      _roomEventLabels.length,
                                                      (dot) => Container(
                                                        width: 5,
                                                        height: 5,
                                                        margin:
                                                            const EdgeInsets.only(
                                                              left: 2,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          shape:
                                                              BoxShape.circle,
                                                          color:
                                                              dot ==
                                                                  _roomEventsCurrentPage
                                                              ? TinniPalette
                                                                    .brightGold
                                                              : Colors.white54,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                // Event name bottom-left.
                                                Positioned(
                                                  left: 5,
                                                  right: 5,
                                                  bottom: 3,
                                                  child: Text(
                                                    _roomEventLabels[index],
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 9,
                                                      height: 1.1,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      shadows: <Shadow>[
                                                        Shadow(
                                                          color: Colors.black87,
                                                          blurRadius: 2,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                )
                              : H5WebView(
                                  page: H5Page.roomEventsBanners,
                                  state: widget.state,
                                  queryParams: const <String, String>{
                                    'app': 'vybed',
                                  },
                                  onEventBannersMessage:
                                      _handleEventBannersMessage,
                                  onLoadError: () {
                                    if (!mounted || _roomEventsH5Failed) return;
                                    setState(() => _roomEventsH5Failed = true);
                                  },
                                ),
                        ),
                        // LP pouch events ke niche (Mr. Wrong, 2026-12-15):
                        // LP laga ho to lal pouch yahan show ho; touch par
                        // beech me sirf Open popup. Claim/khatam par hat jaye.
                        if (_lpPouch != null) ...[
                          const SizedBox(height: 8),
                          GestureDetector(
                            key: const Key('room-lp-pouch'),
                            onTap: _openLpPopup,
                            child: const _LpPouch(),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (_giftComboGifts != null &&
                    _giftComboGifts!.isNotEmpty &&
                    _giftComboRecipientIds != null &&
                    _giftComboRecipientIds!.isNotEmpty)
                  Positioned(
                    // Gift combo (Vinay, 2026-11-21; Bigo reference): below the
                    // Rocket, slightly to the right, a BIG prominent button —
                    // Bigo's is a large red "Combo" button pressed again and
                    // again while the multiplier climbs. The count above the
                    // button shows how many copies were sent in this combo.
                    // The gold ring drains over 5s; untouched for 5s and the
                    // bubble disappears. Every touch restarts the ring.
                    right: 2,
                    bottom: 34,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          key: const Key('room-gift-combo-count'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xCC1A1022),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: TinniPalette.brightGold),
                          ),
                          child: Text(
                            'x$_giftComboTotal',
                            style: const TextStyle(
                              color: TinniPalette.brightGold,
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        TweenAnimationBuilder<double>(
                          key: ValueKey<int>(_giftComboTimerKey),
                          tween: Tween<double>(begin: 1, end: 0),
                          duration: const Duration(seconds: 5),
                          onEnd: _hideGiftCombo,
                          builder: (context, value, child) {
                            return SizedBox(
                              width: 76,
                              height: 76,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  SizedBox(
                                    width: 76,
                                    height: 76,
                                    child: CircularProgressIndicator(
                                      value: value,
                                      strokeWidth: 3,
                                      color: TinniPalette.brightGold,
                                      backgroundColor: const Color(0x33FFFFFF),
                                    ),
                                  ),
                                  child!,
                                ],
                              ),
                            );
                          },
                          child: Semantics(
                            button: true,
                            label: 'Gift combo',
                            child: InkResponse(
                              key: const Key('room-gift-combo-button'),
                              radius: 36,
                              onTap: _sendGiftCombo,
                              child: Container(
                                width: 68,
                                height: 68,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: const LinearGradient(
                                    colors: <Color>[
                                      Color(0xFFFF5252),
                                      Color(0xFFFFB300),
                                    ],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  ),
                                  border: Border.all(
                                    color: TinniPalette.brightGold,
                                    width: 2,
                                  ),
                                  boxShadow: const <BoxShadow>[
                                    BoxShadow(
                                      color: Color(0x88FF5252),
                                      blurRadius: 14,
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    // Combo button shows the gift's image, never
                                    // an emoji (Vinay, 2026-12-07: "Emoji mat
                                    // laga") — empty when the gift has no image.
                                    SizedBox(
                                      width: 28,
                                      height: 28,
                                      child: GiftMediaPreview(
                                        backend: widget.state.backend,
                                        videoKey:
                                            _giftComboGifts!.first['video_key']
                                                ?.toString() ??
                                            '',
                                        assetKey:
                                            _giftComboGifts!.first['asset_key']
                                                ?.toString() ??
                                            '',
                                        glbKey:
                                            _giftComboGifts!.first['glb_key']
                                                ?.toString() ??
                                            '',
                                        emoji: '',
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                    const Text(
                                      'Combo',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                // Jeevant big gift overlay (2026-12-17): screen-level, so
                // the 62%-width gift is not clamped to a seat tile. Every
                // parallel gift and every receiver copy plays at once.
                if (_giftEffects.isNotEmpty &&
                    effectsEnabled &&
                    giftEffectsEnabled)
                  for (final effect in _giftEffects)
                    for (final receiverId
                        in (effect['receiver_ids'] as Set<String>))
                      Positioned.fill(
                        key: ValueKey<String>(
                          'gift-${effect['seq']}-$receiverId',
                        ),
                        child: IgnorePointer(
                          child: Center(
                            child: _buildSeatGiftImpactEffect(
                              57,
                              gift: effect['gift'] as Map<String, dynamic>,
                              seq: effect['seq'] as int,
                              flightTarget: _giftFlightTargetOffset(
                                receiverId,
                                MediaQuery.sizeOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                // Jeevant rain + win orb + counting strips (2026-12-17).
                // Light flower/coin rain with every gift; win orb only
                // above 5x; small counting strips above the chat, one per
                // parallel gift. All IgnorePointer — taps never block.
                if (_jeevantEffects.isNotEmpty &&
                    effectsEnabled &&
                    giftEffectsEnabled)
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey<int>(_jeevantEffects.last['seq'] as int),
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 2600),
                      builder: (context, value, child) => JeevantRain(
                        progress: value,
                        seed: _jeevantEffects.last['seq'] as int,
                      ),
                    ),
                  ),
                if (_showGoldCoinRain && effectsEnabled && giftBannerEnabled)
                  Positioned.fill(
                    child: TweenAnimationBuilder<double>(
                      key: const Key('room-gold-coin-rain'),
                      tween: Tween<double>(begin: 0, end: 1),
                      duration: const Duration(seconds: 3),
                      builder: (context, value, child) =>
                          JeevantRain(progress: value, seed: 99),
                    ),
                  ),
                if (_winOrb != null &&
                    effectsEnabled &&
                    giftBannerEnabled &&
                    ((_winOrb!['multiplier'] as int?) ?? 0) > 5)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: MediaQuery.sizeOf(context).height * 0.2,
                    child: Center(
                      child: TweenAnimationBuilder<double>(
                        key: ValueKey<String>(
                          'win-${_winOrb!['multiplier']}-${_winOrb!['win_coins']}',
                        ),
                        tween: Tween<double>(begin: 0, end: 1),
                        duration: const Duration(milliseconds: 650),
                        builder: (context, value, child) => JeevantWinOrb(
                          multiplier: _winOrb!['multiplier'] as int,
                          winCoins: _winOrb!['win_coins'] as int,
                          progress: value,
                        ),
                      ),
                    ),
                  ),
                if (_jeevantEffects.isNotEmpty &&
                    effectsEnabled &&
                    giftEffectsEnabled)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 150,
                    child: IgnorePointer(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final e in _jeevantEffects)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: JeevantCountingStrip(
                                senderName:
                                    e['sender_name']?.toString() ?? 'User',
                                receiverName:
                                    e['receiver_name']?.toString() ?? 'User',
                                giftName: e['gift_name']?.toString() ?? 'Gift',
                                count: (e['count'] as int?) ?? 1,
                                coins: (e['coins'] as int?) ?? 0,
                                senderAvatar:
                                    (e['sender_avatar_key']?.toString() ?? '')
                                        .isNotEmpty
                                    ? NetworkImage(
                                        widget.state.backend.fileUrl(
                                          e['sender_avatar_key'].toString(),
                                        ),
                                        headers:
                                            widget.state.backend.fileHeaders,
                                      )
                                    : null,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                // Large lucky packages banner (video-style, Mr. Wrong
                // 2026-12-08): orange banner on a gated big win. top: 72 so
                // it never collides with the shared top banner slot.
                // IgnorePointer — it never blocks taps on the room below.
                if (_showLuckyPackagesBanner &&
                    effectsEnabled &&
                    giftBannerEnabled)
                  Positioned(
                    left: 10,
                    right: 10,
                    top: 72,
                    child: IgnorePointer(child: _buildLuckyPackagesBanner()),
                  ),
                // Purple gift strip removed (Mr. Wrong, 2026-12-16):
                // gift still flies to the seat, no purple patti below.
                // VIP entry banner (entry effect, Vehicle Effect toggle):
                // the Game Banner toggle controls the 2-line top banner,
                // not this entry effect — it is gated by the vehicle
                // effect (or the built-in VIP entrance effect) only.
                if (arrivalEffectMember != null &&
                    effectsEnabled &&
                    (carEffectsEnabled ||
                        (arrivalEffectMember?['active_entry_id']?.toString() ??
                                '')
                            .startsWith('entrance-vip-')) &&
                    shouldShowVipEntryBanner(
                      int.tryParse(
                            arrivalEffectMember?['active_vip_level']
                                    ?.toString() ??
                                '',
                          ) ??
                          0,
                    ))
                  Positioned(
                    // Animal entry banner (VIP1-18): full-width top banner with
                    // the arriving user's DP in its transparent circle. Sizes
                    // itself to the room width (aspect ratio per level).
                    left: 0,
                    right: 0,
                    top: 0,
                    child: IgnorePointer(
                      child: VipEntryEffectBanner(
                        vipLevel:
                            int.tryParse(
                              arrivalEffectMember?['active_vip_level']
                                      ?.toString() ??
                                  '',
                            ) ??
                            0,
                        avatarUrl:
                            (arrivalEffectMember?['avatar_key']
                                    ?.toString()
                                    .trim()
                                    .isNotEmpty ==
                                true)
                            ? widget.state.backend.fileUrl(
                                arrivalEffectMember!['avatar_key'].toString(),
                              )
                            : null,
                        avatarHeaders: widget.state.backend.fileHeaders,
                      ),
                    ),
                  ),
                if (arrivalEffectMember != null &&
                    effectsEnabled &&
                    (carEffectsEnabled ||
                        (arrivalEffectMember?['active_entry_id']?.toString() ??
                                '')
                            .startsWith('entrance-vip-')) &&
                    shouldShowVehicleEntryOverlay(
                      level:
                          int.tryParse(
                            arrivalEffectMember?['active_vip_level']
                                    ?.toString() ??
                                '',
                          ) ??
                          0,
                      vehicleId: arrivalEffectMember?['active_vehicle_id']
                          ?.toString(),
                      entryId: arrivalEffectMember?['active_entry_id']
                          ?.toString(),
                    ))
                  Builder(
                    builder: (context) {
                      final int arrivalVipLevel =
                          int.tryParse(
                            arrivalEffectMember?['active_vip_level']
                                    ?.toString() ??
                                '',
                          ) ??
                          0;
                      final Size arrivalScreenSize = MediaQuery.sizeOf(context);
                      // Animal vehicle layout (Vinay, 2026-11-18): VIP5-15
                      // bottom-anchored, 40% of screen height; VIP16-18
                      // full-screen. entryRectForVipLevel() is the single
                      // source of truth; the fallback matches it exactly.
                      final Rect arrivalRect =
                          entryRectForVipLevel(
                            arrivalVipLevel,
                            arrivalScreenSize,
                          ) ??
                          Rect.fromLTWH(
                            0,
                            arrivalScreenSize.height * 0.60,
                            arrivalScreenSize.width,
                            arrivalScreenSize.height *
                                bottomEntryHeightFraction,
                          );
                      final String memberVideoKey =
                          ((arrivalEffectMember?['active_vehicle_video_key'] ??
                                  '')
                              .toString()
                              .trim()
                              .isNotEmpty)
                          ? arrivalEffectMember!['active_vehicle_video_key']
                                .toString()
                          : (arrivalEffectMember?['active_entry_video_key'] ??
                                    '')
                                .toString();
                      // A custom equipped/Owner video key wins and keeps its
                      // Worker /api/files path; otherwise the animal video
                      // plays DIRECTLY from R2 (never through /api/files,
                      // whose allowlist rejects vehicles/ keys).
                      final String? directAnimalVideoUrl =
                          _directAnimalVideoUrlForMember(arrivalEffectMember!);
                      return Positioned(
                        left: arrivalRect.left,
                        top: arrivalRect.top,
                        width: arrivalRect.width,
                        height: arrivalRect.height,
                        child:
                            ((arrivalEffectMember?['active_entry_id']
                                        ?.toString() ??
                                    '')
                                .startsWith('entrance-vip-'))
                            ? IgnorePointer(
                                child: Center(
                                  child: EntranceNameplatePreview(
                                    styleId:
                                        arrivalEffectMember!['active_entry_id']
                                            .toString(),
                                    displayName:
                                        arrivalEffectMember?['display_name']
                                            ?.toString() ??
                                        'VIP member',
                                    vipLevel: arrivalVipLevel
                                        .clamp(1, 18)
                                        .toInt(),
                                  ),
                                ),
                              )
                            : CustomAssetEffectPlayback(
                                backend: widget.state.backend,
                                videoKey: directAnimalVideoUrl != null
                                    ? ''
                                    : memberVideoKey,
                                directVideoUrl: directAnimalVideoUrl,
                                glbKey:
                                    ((arrivalEffectMember?['active_vehicle_glb_key'] ??
                                            '')
                                        .toString()
                                        .trim()
                                        .isNotEmpty)
                                    ? arrivalEffectMember!['active_vehicle_glb_key']
                                          .toString()
                                    : (arrivalEffectMember?['active_entry_glb_key'] ??
                                              '')
                                          .toString(),
                                fallback: VehicleEntryEffect(
                                  displayName:
                                      (arrivalEffectMember?['display_name']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true)
                                      ? arrivalEffectMember!['display_name']
                                            .toString()
                                      : 'VIP member',
                                  level: arrivalVipLevel,
                                  showVehicle: true,
                                  customVehicle:
                                      arrivalEffectMember?['active_vehicle_id']
                                              ?.toString() ==
                                          'vehicle_dragon' ||
                                      arrivalEffectMember?['active_entry_id'] !=
                                          null ||
                                      arrivalVipLevel >= 18,
                                  vehicleId:
                                      (arrivalEffectMember?['active_vehicle_id']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true)
                                      ? arrivalEffectMember!['active_vehicle_id']
                                            .toString()
                                      : arrivalEffectMember?['active_entry_id']
                                            ?.toString(),
                                  vehicleLabel:
                                      arrivalEffectMember?['active_vehicle_id']
                                          ?.toString() ??
                                      'VEHICLE ENTRY',
                                ),
                              ),
                      );
                    },
                  ),
                // Half-screen game overlay (Vinay, 2026-12-03): Girls Party /
                // Greedy Girl play in the bottom half OVER the room — the room
                // (header + seats + chat) stays visible in the top half.
                // 60% height (Mr. Wrong, 2026-12-04): the full game shows from
                // the start, no scrolling. The overlay covers the bottom bar too.
                if (_overlayGamePage != null || _overlayUrl != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: MediaQuery.sizeOf(context).height * 0.75,
                    child: Container(
                      decoration: const BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(18),
                        ),
                      ),
                      child: Stack(
                        children: [
                          if (_overlayUrl != null)
                            GenericWebView(url: _overlayUrl!)
                          else
                            H5WebView(
                              key: _gameWebViewKey,
                              page: _overlayGamePage!,
                              state: widget.state,
                              onContentTop: (top) {
                                if (mounted) {
                                  setState(
                                    () =>
                                        _overlayGameTop = top >= 0 ? top : null,
                                  );
                                }
                              },
                            ),
                          Positioned(
                            // Game X sits just above the measured topbar
                            // (48px button + 8px gap); lamp X stays at the
                            // overlay top (its page content starts there).
                            top:
                                _overlayGamePage != null &&
                                    _overlayGameTop != null
                                ? (_overlayGameTop! - 56).clamp(
                                    8.0,
                                    double.infinity,
                                  )
                                : 8,
                            right: 8,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                shape: BoxShape.circle,
                              ),
                              child: IconButton(
                                onPressed: () {
                                  unawaited(_disconnectGameLive());
                                  setState(() {
                                    _overlayGamePage = null;
                                    _overlayUrl = null;
                                    _overlayGameTop = null;
                                  });
                                },
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: TinniPalette.cream,
                                ),
                                tooltip: _overlayUrl != null
                                    ? 'Close'
                                    : 'Close game',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Launch event "Previewing" tag (): pink pill at
                // the room bottom-right while an event is launched.
                if (eventPreviewing)
                  Positioned(
                    right: 12,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF8FA3),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'Previewing',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            // Game open = game screen sits ON TOP of the bottom bar (Mr. Wrong,
            // 2026-12-04): chat, mic, gift and the rest stay behind the game and
            // come back when the game closes.
            bottomNavigationBar:
                (_overlayGamePage != null || _overlayUrl != null)
                ? null
                : AnimatedPadding(
                    key: _bottomBarKey,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // @mention suggestions (Mr. Wrong, 2026-12-06): "@" type
                          // karne par room members ki list input ke upar dikhti hai.
                          if (_mentionCandidates.isNotEmpty)
                            MentionSuggestionList(
                              candidates: _mentionCandidates,
                              onSelect: _insertMention,
                            ),
                          Container(
                            // Smaller + semi-transparent dark purple (Mr. Wrong,
                            // 2026-12-05: "Niche ka dark wala bohot bada hai usko thoda
                            // chota kar aur uska colour semi transparent kar" + video:
                            // reference app ka bottom bar dark purple, semi-transparent).
                            padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                            decoration: BoxDecoration(
                              color: const Color(
                                0xFF1E0B33,
                              ).withValues(alpha: 0.5),
                              border: Border(
                                top: BorderSide(color: TinniPalette.bronze),
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const Key('room-chat-composer'),
                                    controller: roomChatController,
                                    focusNode: _roomChatFocusNode,
                                    enabled:
                                        !chatBanned &&
                                        (publicScreenEnabled || isRoomAdmin),
                                    textInputAction: TextInputAction.send,
                                    minLines: 1,
                                    maxLines: 3,
                                    maxLength: 200,
                                    scrollPadding: const EdgeInsets.only(
                                      bottom: 96,
                                    ),
                                    buildCounter:
                                        (
                                          BuildContext context, {
                                          required int currentLength,
                                          required bool isFocused,
                                          required int? maxLength,
                                        }) => null,
                                    decoration: InputDecoration(
                                      hintText: chatBanned
                                          ? 'Chat banned'
                                          : (!publicScreenEnabled &&
                                                    !isRoomAdmin
                                                ? 'Owner/Admin only'
                                                : 'Type a message'),
                                      isDense: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 9,
                                          ),
                                    ),
                                    onTap: () {
                                      Future<void>.delayed(
                                        const Duration(milliseconds: 220),
                                        _scrollChatToLatest,
                                      );
                                    },
                                    onTapOutside: (_) {
                                      FocusManager.instance.primaryFocus
                                          ?.unfocus();
                                    },
                                    onSubmitted: (_) => _sendInlineMessage(),
                                  ),
                                ),
                                if (typingMode)
                                  ValueListenableBuilder<TextEditingValue>(
                                    valueListenable: roomChatController,
                                    builder: (context, value, child) {
                                      if (value.text.trim().isEmpty) {
                                        return const SizedBox.shrink();
                                      }
                                      return IconButton(
                                        key: const Key('room-chat-send-button'),
                                        tooltip: 'Send',
                                        onPressed: roomMessageSending
                                            ? null
                                            : () => _sendInlineMessage(),
                                        // Plain white icon, no circle (reference app).
                                        icon: const Icon(
                                          Icons.send_rounded,
                                          color: Colors.white,
                                          size: 22,
                                        ),
                                      );
                                    },
                                  ),
                                if (!typingMode) ...<Widget>[
                                  // Bottom bar: on seat = chat, smiley, mic, gift,
                                  // gamepad, envelope, 9-dot grid; not on seat = chat,
                                  // gift, gamepad, envelope, 9-dot grid.
                                  if (mySeat != null)
                                    IconButton(
                                      tooltip: 'Emoji & Emotes',
                                      onPressed: () {
                                        FocusManager.instance.primaryFocus
                                            ?.unfocus();
                                        _showEmojiPicker();
                                      },
                                      // Plain white icon, no circle (reference app).
                                      icon: const Icon(
                                        Icons.emoji_emotions_rounded,
                                        color: Colors.white,
                                        size: 24,
                                      ),
                                    ),
                                  if (mySeat != null)
                                    IconButton(
                                      tooltip: 'Microphone',
                                      onPressed: () {
                                        FocusManager.instance.primaryFocus
                                            ?.unfocus();
                                        _toggleMic();
                                      },
                                      // Plain white mic, no circle (Mr. Wrong, 2026-12-05:
                                      // "Mic ka sab ka" — reference app me mic plain hai).
                                      icon: Icon(
                                        muted
                                            ? Icons.mic_off_rounded
                                            : Icons.mic_rounded,
                                        color: Colors.white,
                                        size: 24,
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: 'Gifts',
                                    onPressed: () {
                                      FocusManager.instance.primaryFocus
                                          ?.unfocus();
                                      _sendGift();
                                    },
                                    icon: const _GiftBoxIcon(),
                                  ),
                                  // Envelope (DM inbox) — reference app me bottom bar me
                                  // hai (Mr. Wrong, 2026-12-05: "Sab kuch achhe se dekh
                                  // le aur 100% sahi se add kar de isko"). Plain white
                                  // icon, no circle.
                                  IconButton(
                                    tooltip: 'Messages',
                                    onPressed: () {
                                      FocusManager.instance.primaryFocus
                                          ?.unfocus();
                                      _openRoomInbox();
                                    },
                                    icon: const Icon(
                                      Icons.mail_rounded,
                                      color: Colors.white,
                                      size: 24,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: '4-Box',
                                    onPressed: _showRoomTools,
                                    // Plain white icon, no circle (reference app).
                                    icon: const Icon(
                                      Icons.grid_view_rounded,
                                      color: Colors.white,
                                      size: 24,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          // Panel ke bahar screen par kahin bhi touch (upar, niche,
          // side) karte hi panel turant gayab — song bajta rahe,
          // pause state waisi hi rahe (Mr. Wrong, 2026-12-15).
          // Panel is layer ke upar hai, isliye panel ke andar touch
          // (khali jagah bhi) se panel gayab nahi hota; pause/off
          // button apna kaam karte hain.
          if (musicPanelShown)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _musicPanelVisible = false),
                child: const ColoredBox(color: Colors.transparent),
              ),
            ),
          if (musicPanelShown)
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomBarHeight,
              child: _RoomMusicPlayerBar(
                music: roomMusic,
                onOpenPlaylist: _openBgmPlaylist,
                onHide: () => setState(() => _musicPanelVisible = false),
                onStateChanged: () => setState(() {
                  if (roomMusic.current == null) {
                    _musicPanelVisible = false;
                  }
                }),
              ),
            ),
        ],
      ),
    );
  }
}

/// LP lal pouch (Mr. Wrong, 2026-12-15): events ke niche bana hua
/// pouch dikhe, sirf text/icon nahi.
class _LpPouch extends StatelessWidget {
  const _LpPouch();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 62,
      height: 76,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Positioned(
            top: 12,
            child: Container(
              width: 58,
              height: 62,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFE53935), Color(0xFFB71C1C)],
                ),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(14),
                  topRight: Radius.circular(14),
                  bottomLeft: Radius.circular(28),
                  bottomRight: Radius.circular(28),
                ),
                border: Border.all(color: const Color(0xFFFFD76A), width: 1.6),
                boxShadow: const [
                  BoxShadow(color: Colors.black45, blurRadius: 8),
                ],
              ),
            ),
          ),
          Positioned(
            top: 6,
            child: Container(
              width: 30,
              height: 12,
              decoration: BoxDecoration(
                color: const Color(0xFFFFD76A),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
          Positioned(
            top: 32,
            child: Container(
              width: 30,
              height: 30,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFFFD76A),
              ),
              alignment: Alignment.center,
              child: const Text(
                'LP',
                style: TextStyle(
                  color: Color(0xFFB71C1C),
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Gold gift box with a red ribbon (Mr. Wrong, 2026-12-05: "Isme gift
/// box ko gift box jaisa bana red gift box rebbon wala jaise hota hai"
/// + "Ya gold ka bana de" + "Chamakna chahiye gold me" + "Or red
/// rebbon bhi" + "Circle me nhi hona chahiye gift box sirf dikhega
/// aise hi hilta hua"): a shining gold box, red ribbon + bow, gold
/// sparkle — NO circle, just the box, gently rocking left-right like
/// the reference app.
class _GiftBoxIcon extends StatefulWidget {
  const _GiftBoxIcon();

  @override
  State<_GiftBoxIcon> createState() => _GiftBoxIconState();
}

class _GiftBoxIconState extends State<_GiftBoxIcon>
    with SingleTickerProviderStateMixin {
  static const _gold = Color(0xFFFFD76A);
  static const _goldDark = Color(0xFFD4A017);
  static const _red = Color(0xFFE53935);

  late final AnimationController _rock;

  @override
  void initState() {
    super.initState();
    // Gentle rock: -0.12 to +0.12 rad, back and forth, forever.
    _rock = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _rock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _rock,
      builder: (context, child) {
        // -0.12 .. +0.12 rad rock.
        final angle = -0.12 + _rock.value * 0.24;
        return Transform.rotate(angle: angle, child: child);
      },
      child: SizedBox(
        width: 30,
        height: 30,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // Box body (gold gradient).
            Positioned(
              left: 4,
              top: 13,
              child: Container(
                width: 22,
                height: 15,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_gold, _goldDark],
                  ),
                ),
              ),
            ),
            // Lid (gold, slightly wider).
            Positioned(
              left: 3,
              top: 8,
              child: Container(
                width: 24,
                height: 6,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_gold, _goldDark],
                  ),
                ),
              ),
            ),
            // Red ribbon: vertical stripe down lid + body.
            Positioned(
              left: 13,
              top: 8,
              child: Container(width: 4, height: 20, color: _red),
            ),
            // Red ribbon: horizontal stripe across the lid.
            Positioned(
              left: 3,
              top: 10,
              child: Container(width: 24, height: 2, color: _red),
            ),
            // Bow: two red loops + gold knot.
            Positioned(
              left: 7,
              top: 3,
              child: Container(
                width: 7,
                height: 6,
                decoration: const BoxDecoration(
                  color: _red,
                  borderRadius: BorderRadius.all(Radius.elliptical(7, 6)),
                ),
              ),
            ),
            Positioned(
              left: 16,
              top: 3,
              child: Container(
                width: 7,
                height: 6,
                decoration: const BoxDecoration(
                  color: _red,
                  borderRadius: BorderRadius.all(Radius.elliptical(7, 6)),
                ),
              ),
            ),
            Positioned(
              left: 13,
              top: 4,
              child: Container(
                width: 4,
                height: 4,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: _gold,
                ),
              ),
            ),
            // Gold shine: diagonal white streak across the box.
            Positioned(
              left: 7,
              top: 9,
              child: Transform.rotate(
                angle: 0.5,
                child: Container(
                  width: 3,
                  height: 17,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: .85),
                        Colors.white.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Gold sparkle.
            const Positioned(
              right: 0,
              top: 0,
              child: Icon(Icons.star_rounded, color: _gold, size: 8),
            ),
          ],
        ),
      ),
    );
  }
}

/// Red Pocket icon (Mr. Wrong, 2026-12-05: "Red colour ka envelope
/// jaisa bana ke" + "Red aur gold ka"): a red envelope with a gold
/// seal, like a traditional red packet.
class _RedPocketIcon extends StatelessWidget {
  const _RedPocketIcon();

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        const Icon(Icons.mail_rounded, color: Color(0xFFE53935), size: 26),
        Container(
          width: 9,
          height: 9,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Color(0xFFFFD76A),
          ),
        ),
      ],
    );
  }
}

class _BasicTool {
  const _BasicTool({
    required this.label,
    this.icon,
    this.iconWidget,
    this.textIcon,
    this.badge,
    this.subtext,
    required this.onTap,
    this.onSettingsTap,
  });

  final String label;
  final IconData? icon;
  final Widget? iconWidget;
  final String? textIcon;
  final String? badge;
  final String? subtext;
  final VoidCallback onTap;
  final VoidCallback? onSettingsTap;
}

class _RoomThemeItem {
  const _RoomThemeItem({
    required this.id,
    required this.name,
    required this.price,
    required this.colors,
  });

  final String id;
  final String name;
  final int price;
  final List<Color> colors;
}

const List<_RoomThemeItem> _roomThemeStoreItems = [
  // Official theme (Mr. Wrong, 2026-12-06): free, default for new rooms.
  // Display name is "VybeD" — the word "Official" stays off the UI.
  _RoomThemeItem(
    id: 'official',
    name: 'VybeD',
    price: 0,
    colors: [Color(0xFF1E0B33), Color(0xFF8B5D82)],
  ),
  _RoomThemeItem(
    id: 'halloween',
    name: 'Halloween',
    price: 15000000,
    colors: [Color(0xFF0B3D3A), Color(0xFFFF7A1A)],
  ),
  _RoomThemeItem(
    id: 'star-girl',
    name: 'Star Girl',
    price: 12000000,
    colors: [Color(0xFF1B1040), Color(0xFFFFD76A)],
  ),
  _RoomThemeItem(
    id: 'knight-errant',
    name: 'Knight-errant',
    price: 9000000,
    colors: [Color(0xFF3B1F5E), Color(0xFFB388FF)],
  ),
  _RoomThemeItem(
    id: 'voyage',
    name: 'Voyage sailing ship',
    price: 6000000,
    colors: [Color(0xFF0A1E3C), Color(0xFF2E6F9E)],
  ),
  _RoomThemeItem(
    id: 'throne',
    name: 'Throne',
    price: 3000000,
    colors: [Color(0xFF2A1A05), Color(0xFFFFD76A)],
  ),
  _RoomThemeItem(
    id: 'mystic-camel',
    name: 'Mystic Camel Trail',
    price: 12000000,
    colors: [Color(0xFF4A2C0A), Color(0xFFE8B04B)],
  ),
  _RoomThemeItem(
    id: 'giftbox',
    name: 'Giftbox Celebration',
    price: 30000,
    colors: [Color(0xFF5E1040), Color(0xFFFFD76A)],
  ),
  _RoomThemeItem(
    id: 'heartbeat',
    name: 'Heartbeat Birthday',
    price: 30000,
    colors: [Color(0xFF7A1030), Color(0xFFFF8FA3)],
  ),
  _RoomThemeItem(
    id: 'blossom',
    name: 'Blossom Shore',
    price: 3000000,
    colors: [Color(0xFF8E4A7A), Color(0xFF7FD4E8)],
  ),
  _RoomThemeItem(
    id: 'misty',
    name: 'Misty Tropic Lagoon',
    price: 3000000,
    colors: [Color(0xFF0B4A3A), Color(0xFF4ADE80)],
  ),
  _RoomThemeItem(
    id: 'oriental',
    name: 'Oriental Vintage Courtyard',
    price: 6000000,
    colors: [Color(0xFF6B0F0F), Color(0xFFFFD76A)],
  ),
  _RoomThemeItem(
    id: 'sapphire',
    name: 'Sapphire Noble Hall',
    price: 6000000,
    colors: [Color(0xFF0F2A6B), Color(0xFF9DB8E8)],
  ),
];

class _RoomThemeStoreSheet extends StatefulWidget {
  const _RoomThemeStoreSheet({
    required this.state,
    required this.scrollController,
  });

  final _RoomScreenState state;
  final ScrollController scrollController;

  @override
  State<_RoomThemeStoreSheet> createState() => _RoomThemeStoreSheetState();
}

class _RoomThemeStoreSheetState extends State<_RoomThemeStoreSheet> {
  var _tab = 0; // 0 = Theme, 1 = Cover frame

  // Retest-2 fix, 2026-12-10: a failed theme apply must be VISIBLE
  // in this sheet. The store is a bottom sheet, so the SnackBar the
  // room screen shows renders UNDER the sheet, invisible — the 403
  // room_admin_required was shown, just never seen. The error renders
  // as an inline banner at the top of the sheet instead.
  String? _applyError;

  _RoomScreenState get _s => widget.state;

  Future<bool> _isThemeOwned(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final until = prefs.getInt('dvx.theme.owned.$id') ?? 0;
    return DateTime.now().millisecondsSinceEpoch < until;
  }

  Future<void> _previewTheme(_RoomThemeItem theme) async {
    // Official theme is free (default for new rooms) — never purchased.
    final owned =
        theme.id == 'default' ||
        theme.id == 'official' ||
        await _isThemeOwned(theme.id);
    if (!mounted) return;
    final use = await NavGuard.showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .85),
      builder: (dialogContext) => Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: theme.colors,
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  Text(
                    theme.name,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    child: FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: const Color(0xFF7B61FF),
                      ),
                      child: Text(
                        owned
                            ? 'Use themes'
                            : 'Use themes (${theme.price} / 7 days)',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (use != true || !mounted) return;
    if (!owned) {
      if (_s.widget.state.coins < theme.price) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Not enough coins — need ${theme.price}, you have ${_s.widget.state.coins}.',
            ),
          ),
        );
        return;
      }
      final result = await _s.widget.state.backend.purchaseCosmetic(
        userId: _s.widget.state.userId,
        // 2026-12-09: the catalog id IS the theme id ('official',
        // 'halloween', ...). The old 'room-theme-' prefix matched no
        // catalog row, so every paid theme purchase failed with 404
        // cosmetic_not_found.
        itemId: theme.id,
      );
      if (result?['ok'] != true) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Purchase failed. Please try again.')),
        );
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'dvx.theme.owned.${theme.id}',
        DateTime.now().millisecondsSinceEpoch +
            const Duration(days: 7).inMilliseconds,
      );
      await _s.widget.state.refreshWallet();
    }
    final result = await _s.applyRoomTheme(theme.id);
    if (!mounted) return;
    if (result?['ok'] == true) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            theme.id == 'official'
                ? '${theme.name} theme applied'
                : '${theme.name} theme applied for 7 days',
          ),
        ),
      );
    } else {
      // Retest-2 fix, 2026-12-10: the preview dialog has already
      // popped, and the sheet is still open — show the failure as an
      // inline banner in the sheet (a SnackBar would render under it).
      setState(() => _applyError = _s.roomSettingsErrorMessage(result));
    }
  }

  Future<void> _customizeBackground() async {
    var days = 1;
    final buy = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Customize room background'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'If you are not satisfied, you can click to upload again',
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                height: 120,
                decoration: BoxDecoration(
                  color: TinniPalette.panel2,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.add_rounded,
                  color: Colors.white,
                  size: 40,
                ),
              ),
              const SizedBox(height: 14),
              const Text('Days of purchase'),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    onPressed: days > 1
                        ? () => setDialogState(() => days--)
                        : null,
                    icon: const Icon(Icons.remove_rounded),
                  ),
                  Text(
                    '$days',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  IconButton(
                    onPressed: () => setDialogState(() => days++),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              Text('Price: ${1500000 * days} coins (1500000 / day)'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('purchase'),
            ),
          ],
        ),
      ),
    );
    if (buy != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Pick a picture from your gallery to use as the room background',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: TinniPalette.pageGradient,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const Expanded(
                child: Text(
                  'Room theme',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _tabPill(
                label: 'Theme',
                selected: _tab == 0,
                onTap: () => setState(() => _tab = 0),
              ),
              const SizedBox(width: 8),
              _tabPill(
                label: 'Cover frame',
                selected: _tab == 1,
                onTap: () => setState(() => _tab = 1),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_applyError != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: .16),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.red.withValues(alpha: .45)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: Colors.redAccent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _applyError!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () => setState(() => _applyError = null),
                    child: const Icon(
                      Icons.close_rounded,
                      color: Colors.white70,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (_tab == 0) ...[
            // 2026-12-09: the Theme tab used to be a Row (customize +
            // default) followed by a shrinkWrap GridView — on the
            // emulator AND in the re-test it rendered nothing at all
            // below the pills (no exception in logcat), while the Cover
            // frame tab (one lone GridView) rendered fine. The Theme
            // tab now uses the same lone-GridView shape: customize +
            // default are the first two grid cells, themes follow.
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _roomThemeStoreItems.length + 2,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: .78,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemBuilder: (_, index) {
                if (index == 0) {
                  return InkWell(
                    onTap: _customizeBackground,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      decoration: BoxDecoration(
                        color: TinniPalette.panel2,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: 36,
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Customize room\nbackground',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                if (index == 1) {
                  return _themeCard(
                    name: 'default theme',
                    priceLabel: null,
                    colors: const [Color(0xFF2A1A05), Color(0xFFFFD76A)],
                    selected: _s.roomThemeId == 'dark',
                    onTap: () async {
                      final result = await _s.applyRoomTheme('dark');
                      if (!mounted) return;
                      if (result?['ok'] == true) {
                        Navigator.pop(context);
                      } else {
                        // Retest-2 fix, 2026-12-10: show the failure
                        // inline in the sheet — a SnackBar renders
                        // under this bottom sheet, invisible.
                        setState(
                          () =>
                              _applyError = _s.roomSettingsErrorMessage(result),
                        );
                      }
                    },
                  );
                }
                final theme = _roomThemeStoreItems[index - 2];
                return _themeCard(
                  name: theme.name,
                  priceLabel: theme.price == 0 ? null : '${theme.price}/7 days',
                  colors: theme.colors,
                  selected: _s.roomThemeId == theme.id,
                  onTap: () => _previewTheme(theme),
                );
              },
            ),
          ] else ...[
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 4,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: .78,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemBuilder: (_, index) {
                const frames = [
                  ('Storm', [Color(0xFF0F2A6B), Color(0xFF7FD4E8)]),
                  ('Blaze', [Color(0xFF6B0F0F), Color(0xFFFF7A1A)]),
                  ('Tide', [Color(0xFF0A3D5E), Color(0xFF2E9E9E)]),
                  ('diwali cover fr…', [Color(0xFF4A1A6B), Color(0xFFFFD76A)]),
                ];
                final frame = frames[index];
                return _themeCard(
                  name: frame.$1,
                  priceLabel: 'Unlock event',
                  colors: frame.$2,
                  selected: false,
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('This cover frame unlocks from an event'),
                      ),
                    );
                  },
                );
              },
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              const Icon(
                Icons.monetization_on_rounded,
                color: TinniPalette.gold,
                size: 20,
              ),
              const SizedBox(width: 6),
              Text(
                '${_s.widget.state.coins}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tabPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF7B61FF) : TinniPalette.panel2,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _themeCard({
    required String name,
    required String? priceLabel,
    required List<Color> colors,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: colors,
          ),
          borderRadius: BorderRadius.circular(14),
          border: selected
              ? Border.all(color: const Color(0xFF7B61FF), width: 2)
              : null,
        ),
        child: Stack(
          children: [
            if (priceLabel != null)
              Positioned(
                left: 0,
                top: 0,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: const BoxDecoration(
                    color: Color(0xFFFFD76A),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(14),
                      bottomRight: Radius.circular(10),
                    ),
                  ),
                  child: Text(
                    priceLabel,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (selected)
              const Positioned(
                right: 8,
                bottom: 8,
                child: Icon(
                  Icons.check_circle_rounded,
                  color: Color(0xFF7B61FF),
                  size: 22,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RoomActivitiesSheet extends StatefulWidget {
  const _RoomActivitiesSheet({
    required this.state,
    required this.scrollController,
  });

  final _RoomScreenState state;
  final ScrollController scrollController;

  @override
  State<_RoomActivitiesSheet> createState() => _RoomActivitiesSheetState();
}

class _RoomActivitiesSheetState extends State<_RoomActivitiesSheet> {
  var _page = 0; // 0 = activities, 1 = event type, 2 = event information
  var _eventType = 'Birthday Party';
  var _eventTheme = '';
  var _eventIntro = '';
  var _launched = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: TinniPalette.pageGradient,
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (_page == 0) ...[
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Room activities',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _page = 1),
                  child: const Text(
                    'Organize',
                    style: TextStyle(color: Color(0xFFB388FF)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (!_launched)
              const Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    'No events',
                    style: TextStyle(color: TinniPalette.muted),
                  ),
                ),
              )
            else
              _eventCard(),
          ] else if (_page == 1) ...[
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Event type',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 170,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _eventTypeCard(
                    'Birthday Party',
                    const Color(0xFF7B2D8B),
                    const Color(0xFFFF8FA3),
                    Icons.cake_rounded,
                  ),
                  const SizedBox(width: 12),
                  _eventTypeCard(
                    'Dating',
                    const Color(0xFFD6336C),
                    const Color(0xFFFF8FA3),
                    Icons.favorite_rounded,
                  ),
                  const SizedBox(width: 12),
                  _eventTypeCard(
                    'Party Night',
                    const Color(0xFF2D4A8B),
                    const Color(0xFF7FD4E8),
                    Icons.celebration_rounded,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => setState(() => _page = 2),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: const Color(0xFF7B61FF),
              ),
              child: const Text('Next'),
            ),
          ] else ...[
            Row(
              children: [
                IconButton(
                  onPressed: () => setState(() => _page = 1),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const Expanded(
                  child: Text(
                    'Event information',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 48),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Event Time',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: TinniPalette.panel2,
                borderRadius: BorderRadius.circular(10),
                border: const Border(
                  bottom: BorderSide(color: Colors.orange, width: 2),
                ),
              ),
              child: const Text('Today 17:58 — 18:58 (1 hour)'),
            ),
            const SizedBox(height: 16),
            const Text(
              'Event theme',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            TextField(
              maxLength: 30,
              decoration: const InputDecoration(
                hintText: 'Enter the event theme',
                counterText: '',
              ),
              onChanged: (value) => setState(() => _eventTheme = value),
            ),
            Text(
              '${_eventTheme.length}/30',
              textAlign: TextAlign.right,
              style: const TextStyle(color: TinniPalette.muted),
            ),
            const SizedBox(height: 8),
            const Text(
              'Event introduction',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            TextField(
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Enter the event introduction',
              ),
              onChanged: (value) => setState(() => _eventIntro = value),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () {
                setState(() {
                  _launched = true;
                  _page = 0;
                });
                widget.state.setState(() {
                  widget.state.eventPreviewing = true;
                });
              },
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: const Color(0xFF7B61FF),
              ),
              child: const Text('Launch event'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _eventTypeCard(String type, Color c1, Color c2, IconData icon) {
    final selected = _eventType == type;
    return InkWell(
      onTap: () => setState(() => _eventType = type),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 150,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [c1, c2],
          ),
          borderRadius: BorderRadius.circular(16),
          border: selected
              ? Border.all(color: const Color(0xFF7B61FF), width: 3)
              : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 44),
            const SizedBox(height: 10),
            Text(
              type,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _eventCard() {
    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF8E2D6B), Color(0xFFFF8FA3)],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .35),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _eventType,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _eventTheme.isEmpty ? 'My event' : _eventTheme,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Today 17:58 - 18:58',
            style: TextStyle(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Text(
              'Previewing',
              style: TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (_eventIntro.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(_eventIntro, style: const TextStyle(color: Colors.white)),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .25),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text(
                  '0 persons joined >',
                  style: TextStyle(color: Colors.white),
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: () async {
                  final confirm = await NavGuard.showDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Cancel event?'),
                      content: const Text(
                        'Do you want to cancel ending this event?',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(dialogContext, false),
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialogContext, true),
                          child: const Text('Confirm'),
                        ),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    setState(() => _launched = false);
                    widget.state.setState(() {
                      widget.state.eventPreviewing = false;
                    });
                  }
                },
                icon: const Icon(Icons.delete_rounded, color: Colors.white),
              ),
              IconButton(
                onPressed: () => setState(() => _page = 1),
                icon: const Icon(Icons.edit_rounded, color: Colors.white),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Chota music panel (Mr. Wrong, 2026-12-15): continue nahi dikhta.
/// Basic tools > BGM touch par room ke neeche show hota hai — gaane
/// ka naam, volume slider, aur Repeat / Previous / Pause / Next /
/// Stop-Off / Playlist buttons. Back (ya neeche wala arrow) dabane
/// par hat jata hai, song bajta rehta hai.
class _RoomMusicPlayerBar extends StatefulWidget {
  const _RoomMusicPlayerBar({
    required this.music,
    required this.onOpenPlaylist,
    required this.onHide,
    required this.onStateChanged,
  });

  final KtvService music;
  final VoidCallback onOpenPlaylist;
  final VoidCallback onHide;
  final VoidCallback onStateChanged;

  @override
  State<_RoomMusicPlayerBar> createState() => _RoomMusicPlayerBarState();
}

class _RoomMusicPlayerBarState extends State<_RoomMusicPlayerBar> {
  KtvService get _music => widget.music;

  void _refresh() {
    if (mounted) setState(() {});
    widget.onStateChanged();
  }

  @override
  Widget build(BuildContext context) {
    final song = _music.current?.song;
    if (song == null) return const SizedBox.shrink();
    final playing = _music.isPlaying;
    final volume = _music.volume;
    final muted = _music.outputMuted || volume <= 0;
    final repeat = _music.repeatMode;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(
        color: const Color(0xFF1E0B33).withValues(alpha: 0.5),
        border: Border(top: BorderSide(color: TinniPalette.bronze)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Song title.
          Row(
            children: [
              const Icon(
                Icons.music_note_rounded,
                color: Colors.green,
                size: 14,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              // Panel chhupao (back jaisa) — song band nahi hota,
              // dubara BGM touch par panel wapas aata hai.
              IconButton(
                tooltip: 'Hide panel',
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: widget.onHide,
                icon: const Icon(
                  Icons.close_rounded,
                  color: Colors.white70,
                  size: 22,
                ),
              ),
            ],
          ),
          // Volume slider (speaker + slider + %).
          Row(
            children: [
              GestureDetector(
                onTap: () async {
                  await _music.setOutputMuted(!_music.outputMuted);
                  _refresh();
                },
                child: Icon(
                  muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: Colors.white70,
                  size: 20,
                ),
              ),
              Expanded(
                child: Slider(
                  value: muted ? 0.0 : volume,
                  onChanged: (v) async {
                    await _music.setVolume(v);
                    _refresh();
                  },
                  activeColor: const Color(0xFFFFD76A),
                  inactiveColor: Colors.white24,
                ),
              ),
              SizedBox(
                width: 36,
                child: Text(
                  '${((muted ? 0.0 : volume) * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          // Controls: Repeat | Previous | Pause | Next | Playlist.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: 'Repeat',
                onPressed: () {
                  _music.cycleRepeatMode();
                  _refresh();
                },
                icon: Icon(
                  repeat == KtvRepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  color: repeat == KtvRepeatMode.off
                      ? Colors.white54
                      : repeat == KtvRepeatMode.one
                      ? const Color(0xFFB388FF)
                      : Colors.white,
                  size: 24,
                ),
              ),
              IconButton(
                tooltip: 'Previous',
                onPressed: _music.canPlayPrevious
                    ? () async {
                        await _music.playPrevious();
                        _refresh();
                      }
                    : null,
                icon: const Icon(
                  Icons.skip_previous_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
              // Big purple pause/play button, naam ke saath saaf
              // dikhe (Mr. Wrong, 2026-12-15: BGM touch par pause/off
              // ka option khulna chahiye).
              GestureDetector(
                onTap: () async {
                  await _music.togglePlayPause();
                  _refresh();
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: const BoxDecoration(
                        color: Color(0xFF7B61FF),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      playing ? 'Pause' : 'Play',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Next',
                onPressed: _music.canPlayNext
                    ? () async {
                        await _music.playNext();
                        _refresh();
                      }
                    : null,
                icon: const Icon(
                  Icons.skip_next_rounded,
                  color: Colors.white,
                  size: 30,
                ),
              ),
              // Song pura off/stop (Mr. Wrong, 2026-12-15): dabate
              // hi song band aur panel turant gayab.
              GestureDetector(
                onTap: () async {
                  await _music.stopRoomPlayback();
                  _refresh();
                },
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.stop_circle_rounded,
                      color: Color(0xFFFF6B81),
                      size: 34,
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Off',
                      style: TextStyle(
                        color: Color(0xFFFF6B81),
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Playlist',
                onPressed: widget.onOpenPlaylist,
                icon: const Icon(
                  Icons.queue_music_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BgmPlaylistPage extends StatefulWidget {
  const _BgmPlaylistPage({
    required this.state,
    required this.onRefresh,
    required this.onAddMusic,
  });

  final _RoomScreenState state;
  final VoidCallback onRefresh;
  final Future<void> Function() onAddMusic;

  @override
  State<_BgmPlaylistPage> createState() => _BgmPlaylistPageState();
}

class _BgmPlaylistPageState extends State<_BgmPlaylistPage> {
  var _query = '';
  var _deleteMode = false;
  final _selected = <String>{};

  KtvService get _music => widget.state.roomMusic;

  @override
  Widget build(BuildContext context) {
    final queue = _music.queue;
    final current = _music.current;
    final q = _query.trim().toLowerCase();
    bool matches(KtvQueueEntry e) =>
        q.isEmpty ||
        e.song.title.toLowerCase().contains(q) ||
        e.song.singer.toLowerCase().contains(q);
    // Baj raha gaana sabse uper dikhe (Mr. Wrong, 2026-12-05): playlist
    // kabhi "empty" nahi dikhegi jab gaana baj raha ho — bajne wala
    // gaana queue se nikal jata hai (startNext), isliye use yahan jodte
    // hain. Queue me dobara add hua ho to duplicate na dikhe.
    final shown = <KtvQueueEntry>[
      if (current != null && matches(current)) current,
      ...queue.where((e) => e.song.id != current?.song.id && matches(e)),
    ];
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            const Expanded(
              child: Text(
                'playlist',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton(
              onPressed: shown.isEmpty
                  ? null
                  : () async {
                      if (_deleteMode) {
                        var currentRemoved = false;
                        for (final id in _selected) {
                          if (_music.current?.song.id == id) {
                            currentRemoved = true;
                          }
                          _music.queue.removeWhere((e) => e.song.id == id);
                        }
                        if (currentRemoved) {
                          await _music.stopPlayback();
                          _music.current = null;
                          if (_music.queue.isNotEmpty) {
                            await _music.playNext();
                          }
                        }
                        setState(() {
                          _deleteMode = false;
                          _selected.clear();
                        });
                        widget.onRefresh();
                      } else {
                        setState(() => _deleteMode = true);
                      }
                    },
              child: Text(
                _deleteMode ? 'Done' : 'Delete',
                style: const TextStyle(color: Color(0xFFB388FF)),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'search for music',
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: shown.isEmpty
              ? const Center(
                  child: Text(
                    'empty playlist',
                    style: TextStyle(color: TinniPalette.muted),
                  ),
                )
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final entry = shown[i];
                    final song = entry.song;
                    final playing =
                        _music.current?.song.id == song.id && _music.isPlaying;
                    return ListTile(
                      leading: playing
                          ? const Icon(
                              Icons.equalizer_rounded,
                              color: Colors.green,
                            )
                          : const Icon(Icons.music_note_rounded),
                      title: Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(song.singer),
                      trailing: _deleteMode
                          ? Checkbox(
                              value: _selected.contains(song.id),
                              onChanged: (v) => setState(() {
                                if (v == true) {
                                  _selected.add(song.id);
                                } else {
                                  _selected.remove(song.id);
                                }
                              }),
                            )
                          : null,
                      onTap: _deleteMode
                          ? () => setState(() {
                              if (_selected.contains(song.id)) {
                                _selected.remove(song.id);
                              } else {
                                _selected.add(song.id);
                              }
                            })
                          : () async {
                              if (playing) {
                                await _music.togglePlayPause();
                              } else {
                                _music.queue.removeWhere(
                                  (e) => e.song.id == song.id,
                                );
                                _music.queue.insert(0, entry);
                                await _music.playNext();
                              }
                              setState(() {});
                              widget.onRefresh();
                            },
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            children: [
              // Play for room: broadcast the currently playing song to
              // the WHOLE room (Worker shares the now-playing info;
              // the song itself stays local on each phone).
              if (_music.current != null)
                FilledButton.icon(
                  onPressed: () async {
                    final song = _music.current!.song;
                    final result = await widget.state.widget.state.backend
                        .broadcastRoomBgm(
                          roomId: widget.state.widget.room.id,
                          songTitle: song.title,
                          singer: song.singer,
                        );
                    if (!context.mounted) return;
                    if (result?['ok'] == true) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Playing for the room: ${song.title}'),
                        ),
                      );
                      widget.onRefresh();
                    } else {
                      final reason = cleanErrorMessage(
                        result?['error']?.toString().replaceAll('_', ' '),
                        fallback: 'Could not broadcast.',
                      );
                      ScaffoldMessenger.of(
                        context,
                      ).showSnackBar(SnackBar(content: Text(reason)));
                    }
                  },
                  icon: const Icon(Icons.campaign_rounded),
                  label: const Text('Play for room'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    backgroundColor: const Color(0xFF43A047),
                  ),
                ),
              if (_music.current != null) const SizedBox(height: 8),
              if (_music.current != null)
                OutlinedButton.icon(
                  onPressed: () async {
                    await _music.stopRoomPlayback();
                    setState(() {});
                    widget.onRefresh();
                  },
                  icon: const Icon(Icons.stop_circle_rounded),
                  label: const Text('Stop song'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    foregroundColor: const Color(0xFFFF6B81),
                  ),
                ),
              if (_music.current != null) const SizedBox(height: 8),
              FilledButton(
                onPressed: () async {
                  await widget.onAddMusic();
                  setState(() {});
                },
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  backgroundColor: const Color(0xFF7B61FF),
                ),
                child: const Text('add music'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BgmLocalMusicPage extends StatefulWidget {
  const _BgmLocalMusicPage({required this.state, required this.onRefresh});

  final _RoomScreenState state;
  final VoidCallback onRefresh;

  @override
  State<_BgmLocalMusicPage> createState() => _BgmLocalMusicPageState();
}

class _BgmLocalMusicPageState extends State<_BgmLocalMusicPage> {
  var _query = '';
  var _scanning = false;
  final _selected = <String>{};
  // Phone ke saare local songs (Mr. Wrong, 2026-12-05): MediaStore se
  // aate hain, sirf import kiye hue nahi. Device songs ki id
  // 'device-<id>' hoti hai, unka sourcePath phone ka original path hai.
  var _deviceSongs = <Song>[];
  var _deviceLoading = false;
  var _deviceDenied = false;

  KtvService get _music => widget.state.roomMusic;

  List<Song> get _localSongs => _music.library.where((s) => s.local).toList();

  /// Library songs + phone ke saare songs (path se dedupe — jo library
  /// me hai wo dobara na dikhe).
  List<Song> get _allSongs {
    final knownPaths = _localSongs
        .map((s) => s.sourcePath)
        .whereType<String>()
        .toSet();
    return <Song>[
      ..._localSongs,
      ..._deviceSongs.where(
        (s) => s.sourcePath == null || !knownPaths.contains(s.sourcePath),
      ),
    ];
  }

  @override
  void initState() {
    super.initState();
    _loadDeviceSongs();
  }

  /// Phone ke saare audio songs MediaStore se lao (permission maang kar).
  Future<void> _loadDeviceSongs() async {
    if (_deviceLoading) return;
    setState(() => _deviceLoading = true);
    try {
      final granted = await OnAudioQuery().permissionsRequest();
      if (!granted) {
        if (mounted) setState(() => _deviceDenied = true);
        return;
      }
      final models = await OnAudioQuery().querySongs(
        sortType: SongSortType.TITLE,
        uriType: UriType.EXTERNAL,
      );
      if (!mounted) return;
      setState(() {
        _deviceSongs = models
            .where((m) => m.data.isNotEmpty)
            .map(
              (m) => Song(
                id: 'device-${m.id}',
                title: m.title.trim().isEmpty ? m.displayNameWOExt : m.title,
                singer: (m.artist ?? '').trim().isEmpty
                    ? 'From phone'
                    : m.artist!,
                local: true,
                sourcePath: m.data,
              ),
            )
            .toList();
      });
    } catch (_) {
      // Query fail ho to sirf library songs dikhenge.
    } finally {
      if (mounted) setState(() => _deviceLoading = false);
    }
  }

  Future<void> _autoScan() async {
    final allow = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(
          'Allow VybeD to access photos and media on your device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text("Don't allow"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Allow'),
          ),
        ],
      ),
    );
    if (allow != true || !mounted) return;
    setState(() => _scanning = true);
    try {
      final files = await FilePicker.pickFiles(type: FileType.audio);
      for (final file in files) {
        final path = file.path;
        if (path == null) continue;
        try {
          await _music.importLocalSong(fileName: file.name, sourcePath: path);
        } catch (_) {}
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
    widget.onRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final songs = q.isEmpty
        ? _allSongs
        : _allSongs
              .where(
                (s) =>
                    s.title.toLowerCase().contains(q) ||
                    s.singer.toLowerCase().contains(q),
              )
              .toList();
    final allSelected =
        songs.isNotEmpty && songs.every((s) => _selected.contains(s.id));
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            const Expanded(
              child: Text(
                'local music',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton(
              onPressed: _scanning ? null : _autoScan,
              child: Text(
                _scanning ? 'Scanning...' : 'auto scan',
                style: TextStyle(
                  color: _scanning ? Colors.grey : const Color(0xFFB388FF),
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'search for local music',
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        const SizedBox(height: 8),
        if (_scanning || _deviceLoading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Scanning local music for you...'),
          ),
        if (_deviceDenied)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              'Phone songs dikhane ke liye media permission chahiye — '
              'Allow karo ya "auto scan" se file chuno.',
              style: TextStyle(color: TinniPalette.muted, fontSize: 12),
            ),
          ),
        Expanded(
          child: songs.isEmpty
              ? const Center(
                  child: Text(
                    'No local music yet',
                    style: TextStyle(color: TinniPalette.muted),
                  ),
                )
              : ListView.builder(
                  itemCount: songs.length,
                  itemBuilder: (_, i) {
                    final song = songs[i];
                    return CheckboxListTile(
                      value: _selected.contains(song.id),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          _selected.add(song.id);
                        } else {
                          _selected.remove(song.id);
                        }
                      }),
                      title: Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(song.singer),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              Checkbox(
                value: allSelected,
                onChanged: songs.isEmpty
                    ? null
                    : (v) => setState(() {
                        if (allSelected) {
                          _selected.clear();
                        } else {
                          _selected.addAll(songs.map((s) => s.id));
                        }
                      }),
              ),
              const Text('select all'),
              const Spacer(),
              FilledButton(
                onPressed: _selected.isEmpty
                    ? null
                    : () async {
                        final userId = widget.state.widget.state.userId;
                        for (final id in _selected) {
                          final song = _allSongs.firstWhere(
                            (s) => s.id == id,
                            orElse: () => _allSongs.first,
                          );
                          // Device song (abhi import nahi hua): pehle app
                          // me copy karo, phir playlist me daalo.
                          // Library song: seedha queue me.
                          if (song.id.startsWith('device-') &&
                              song.sourcePath != null) {
                            try {
                              final fileName = song.sourcePath!.split('/').last;
                              final imported = await _music.importLocalSong(
                                fileName: fileName,
                                sourcePath: song.sourcePath!,
                              );
                              _music.addToQueue(imported, userId);
                            } catch (_) {}
                          } else {
                            _music.addToQueue(song, userId);
                          }
                        }
                        if (!mounted) return;
                        Navigator.pop(context);
                        widget.onRefresh();
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF7B61FF),
                ),
                child: const Text('add to playlist'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Room Score List (): purple gradient, Daily/Monthly/Total
/// tabs, top-3 podium with crowns, ranks 4-20, the current user's row at
/// the bottom, and a "?" help page (member group help: upgrade table,
/// monthly rewards, points table). Scores come from the room gift
/// ranking (gift_events): the score is the coins a member sent in the
/// room in that period.
class _RoomScoreListSheet extends StatefulWidget {
  const _RoomScoreListSheet({required this.roomId, required this.backend});

  final String roomId;
  final BackendApi backend;

  @override
  State<_RoomScoreListSheet> createState() => _RoomScoreListSheetState();
}

class _RoomScoreListSheetState extends State<_RoomScoreListSheet> {
  var _period = 'day';
  List<Map<String, dynamic>> _rows = const [];
  var _loading = true;
  var _showHelp = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final value = await widget.backend.roomGiftRanking(
      roomId: widget.roomId,
      period: _period,
    );
    if (!mounted) return;
    final raw = value?['ranking'];
    setState(() {
      _rows = raw is List
          ? raw
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList(growable: false)
          : const <Map<String, dynamic>>[];
      _loading = false;
    });
  }

  String _compact(int value) {
    if (value >= 1000000000)
      return '${(value / 1000000000).toStringAsFixed(1)}B';
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}k';
    return value.toString();
  }

  @override
  Widget build(BuildContext context) {
    final top3 = _rows.take(3).toList();
    final rest = _rows.skip(3).take(17).toList();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF7B61FF), Color(0xFF4A2E8A), Color(0xFF1E0B33)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(
                    Icons.arrow_back_rounded,
                    color: Colors.white,
                  ),
                ),
                const Expanded(
                  child: Text(
                    'Room Score List',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _showHelp = !_showHelp),
                  icon: const Icon(
                    Icons.help_outline_rounded,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
            if (_showHelp)
              Expanded(
                child: _RoomScoreHelpPage(
                  onClose: () => setState(() => _showHelp = false),
                ),
              )
            else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final entry in const [
                    ('day', 'Daily'),
                    ('month', 'Monthly'),
                    ('lifetime', 'Total'),
                  ])
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: ChoiceChip(
                        label: Text(entry.$2),
                        selected: _period == entry.$1,
                        selectedColor: Colors.white,
                        labelStyle: TextStyle(
                          color: _period == entry.$1
                              ? const Color(0xFF7B61FF)
                              : Colors.white,
                        ),
                        onSelected: (_) {
                          setState(() => _period = entry.$1);
                          _load();
                        },
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (_loading)
                const Expanded(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_rows.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text(
                      'No one on the list',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    children: [
                      // Top-3 podium.
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (var i = 0; i < top3.length; i++)
                            _podiumPlace(top3[i], i + 1),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (var i = 0; i < rest.length; i++)
                        _rankRow(rest[i], i + 4),
                    ],
                  ),
                ),
              // Bottom row: the current user's rank + score.
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: const BoxDecoration(
                  color: Colors.black26,
                  border: Border(top: BorderSide(color: Colors.white24)),
                ),
                child: Row(
                  children: [
                    const Text(
                      '99+',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('You', style: TextStyle(color: Colors.white70)),
                    const Spacer(),
                    Text(
                      _compact(
                        _rows.fold<int>(
                          0,
                          (sum, row) =>
                              sum +
                              (int.tryParse(
                                    row['sent_coins']?.toString() ?? '',
                                  ) ??
                                  0),
                        ),
                      ),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _podiumPlace(Map<String, dynamic> row, int place) {
    final avatar = row['avatar_key']?.toString() ?? '';
    final name = row['display_name']?.toString() ?? 'User';
    final score = int.tryParse(row['sent_coins']?.toString() ?? '') ?? 0;
    final height = place == 1 ? 90.0 : (place == 2 ? 70.0 : 60.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        children: [
          if (place == 1)
            const Icon(
              Icons.emoji_events_rounded,
              color: Colors.amber,
              size: 28,
            ),
          CircleAvatar(
            radius: place == 1 ? 30 : 24,
            backgroundImage: avatar.isNotEmpty
                ? NetworkImage(
                    widget.backend.fileUrl(avatar),
                    headers: widget.backend.fileHeaders,
                  )
                : null,
            child: avatar.isNotEmpty
                ? null
                : const Icon(Icons.person_rounded, color: Colors.white),
          ),
          const SizedBox(height: 4),
          SizedBox(
            width: 72,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            _compact(score),
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: 72,
            height: height * 0.4,
            decoration: BoxDecoration(
              color: place == 1
                  ? Colors.amber.shade700
                  : (place == 2 ? Colors.grey.shade400 : Colors.brown.shade400),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(8),
              ),
            ),
            alignment: Alignment.topCenter,
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '$place',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rankRow(Map<String, dynamic> row, int rank) {
    final name = row['display_name']?.toString() ?? 'User';
    final score = int.tryParse(row['sent_coins']?.toString() ?? '') ?? 0;
    return ListTile(
      leading: Text(
        '$rank',
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
        ),
      ),
      title: Text(
        name,
        style: const TextStyle(color: Colors.white),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        _compact(score),
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// Member group help page (Room Score List "?"): upgrade table L1-30,
/// monthly rewards, and the points table.
class _RoomScoreHelpPage extends StatelessWidget {
  const _RoomScoreHelpPage({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Member group help',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            TextButton(
              onPressed: onClose,
              child: const Text('Close', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
        _helpSection(
          title: 'How to upgrade the room level',
          body:
              'The room level grows with the total score of all members. Higher levels allow more admins and members.',
        ),
        _helpSection(
          title: 'Upgrade table (admins / members)',
          body:
              'L1: 10 admins / 30 members\nL5: 15 admins / 100 members\nL10: 20 admins / 200 members\nL15: 25 admins / 300 members\nL20: 30 admins / 400 members\nL25: 35 admins / 500 members\nL30: 45 admins / 600 members\nRoom logo and themes upgrade at levels 5, 10, 15, 20, 25 and 30.',
        ),
        _helpSection(
          title: 'Monthly rewards',
          body:
              'TOP1: Room cover frame 15 days + Room background 15 days + Rename tags 3 times\nTOP2: Room cover frame 15 days + Room background 15 days + Rename tags 2 times\nTOP3: Rename tags 1 time\nTOP4-10: Rename tags 1 time',
        ),
        _helpSection(
          title: 'How points are earned',
          body:
              'Room activity 10 min: 81000 points/min (non-member), 162000/min (member)\nUse microphone 10 min: 81000 / 162000\nConsume in room: no limit, 1 point per coin, 2 points per coin (member)',
        ),
        _helpSection(
          title: 'Member Contribution List',
          body:
              'The contribution list ranks members by the score they earned in this room (gifts sent + activity).',
        ),
      ],
    );
  }

  Widget _helpSection({required String title, required String body}) {
    return ExpansionTile(
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
      iconColor: Colors.white,
      collapsedIconColor: Colors.white70,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Text(body, style: const TextStyle(color: Colors.white70)),
        ),
      ],
    );
  }
}

/// Membership Center (): Member List / Review application
/// tabs, search by nickname, join settings (gear), and the Member
/// Contribution List (bar chart icon).
class _MembershipCenterSheet extends StatefulWidget {
  const _MembershipCenterSheet({required this.state});

  final _RoomScreenState state;

  @override
  State<_MembershipCenterSheet> createState() => _MembershipCenterSheetState();
}

class _MembershipCenterSheetState extends State<_MembershipCenterSheet> {
  var _query = '';
  List<Map<String, dynamic>> _requests = const [];
  var _requestsLoading = false;

  _RoomScreenState get _room => widget.state;

  Future<void> _loadRequests() async {
    setState(() => _requestsLoading = true);
    final rows = await _room.widget.state.backend.roomJoinRequests(
      roomId: _room.widget.room.id,
    );
    if (!mounted) return;
    setState(() {
      _requests = rows;
      _requestsLoading = false;
    });
  }

  Future<void> _showJoinSettings() async {
    final current = await _room.widget.state.backend.roomJoinMode(
      roomId: _room.widget.room.id,
    );
    if (!mounted) return;
    final picked = await NavGuard.showSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  'Join settings',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              for (final entry in const [
                ('direct', 'Users join directly'),
                (
                  'approval',
                  'Join after approval by the room owner or administrator',
                ),
                ('prohibit', 'Prohibit joining'),
              ])
                RadioListTile<String>(
                  title: Text(entry.$2),
                  value: entry.$1,
                  groupValue: current,
                  onChanged: (value) {
                    if (value != null) Navigator.pop(sheetContext, value);
                  },
                ),
              TextButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('Cancel'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    final ok = await _room.widget.state.backend.setRoomJoinMode(
      roomId: _room.widget.room.id,
      joinMode: picked,
    );
    if (mounted && ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Join settings updated')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final members = _room.roomMembers
        .where(
          (m) =>
              q.isEmpty ||
              (m['display_name']?.toString().toLowerCase() ?? '').contains(q),
        )
        .toList();
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            const Expanded(
              child: Text(
                'Membership Center',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              tooltip: 'Join settings',
              onPressed: _showJoinSettings,
              icon: const Icon(Icons.settings_rounded),
            ),
            IconButton(
              tooltip: 'Member Contribution List',
              onPressed: () {
                Navigator.pop(context);
                _room._showRoomScoreList();
              },
              icon: const Icon(Icons.bar_chart_rounded),
            ),
          ],
        ),
        const TabBar(
          labelColor: TinniPalette.brightGold,
          unselectedLabelColor: Colors.white70,
          indicatorColor: TinniPalette.brightGold,
          tabs: [
            Tab(text: 'Member List'),
            Tab(text: 'Review application'),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            decoration: const InputDecoration(
              hintText: "Please enter your friend's nickname",
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        Expanded(
          child: TabBarView(
            children: [
              members.isEmpty
                  ? const Center(
                      child: Text(
                        'No members yet',
                        style: TextStyle(color: TinniPalette.muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: members.length,
                      itemBuilder: (_, i) {
                        final m = members[i];
                        final userId = m['user_id']?.toString() ?? '';
                        final name = m['display_name']?.toString() ?? 'User';
                        final avatar = m['avatar_key']?.toString() ?? '';
                        final isMe = userId == _room.widget.state.userId;
                        return ListTile(
                          leading: CircleAvatar(
                            backgroundImage: avatar.isNotEmpty
                                ? NetworkImage(
                                    _room.widget.state.backend.fileUrl(avatar),
                                    headers:
                                        _room.widget.state.backend.fileHeaders,
                                  )
                                : null,
                            child: avatar.isNotEmpty
                                ? null
                                : const Icon(Icons.person_rounded),
                          ),
                          title: Text(name),
                          subtitle: Text(userId),
                          trailing: isMe
                              ? const Text(
                                  'Myself',
                                  style: TextStyle(color: TinniPalette.muted),
                                )
                              : null,
                        );
                      },
                    ),
              _ReviewApplicationTab(
                requests: _requests,
                loading: _requestsLoading,
                onLoad: _loadRequests,
                onResolve: (targetId, action) async {
                  final ok = await _room.widget.state.backend
                      .resolveJoinRequest(
                        roomId: _room.widget.room.id,
                        targetUserId: targetId,
                        action: action,
                      );
                  if (ok) await _loadRequests();
                },
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'All content loaded',
            style: TextStyle(color: TinniPalette.muted),
          ),
        ),
      ],
    );
  }
}

class _ReviewApplicationTab extends StatefulWidget {
  const _ReviewApplicationTab({
    required this.requests,
    required this.loading,
    required this.onLoad,
    required this.onResolve,
  });

  final List<Map<String, dynamic>> requests;
  final bool loading;
  final Future<void> Function() onLoad;
  final Future<void> Function(String targetId, String action) onResolve;

  @override
  State<_ReviewApplicationTab> createState() => _ReviewApplicationTabState();
}

class _ReviewApplicationTabState extends State<_ReviewApplicationTab> {
  @override
  void initState() {
    super.initState();
    widget.onLoad();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (widget.requests.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.home_rounded, size: 48, color: TinniPalette.muted),
            SizedBox(height: 8),
            Text(
              'No user application yet',
              style: TextStyle(color: TinniPalette.muted),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      itemCount: widget.requests.length,
      itemBuilder: (_, i) {
        final r = widget.requests[i];
        final userId = r['user_id']?.toString() ?? '';
        final name = r['display_name']?.toString() ?? 'User';
        final avatar = r['avatar_key']?.toString() ?? '';
        return ListTile(
          leading: CircleAvatar(
            backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
            child: avatar.isNotEmpty ? null : const Icon(Icons.person_rounded),
          ),
          title: Text(name),
          subtitle: Text(userId),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => widget.onResolve(userId, 'reject'),
                child: const Text('Reject'),
              ),
              FilledButton(
                onPressed: () => widget.onResolve(userId, 'approve'),
                child: const Text('Approve'),
              ),
            ],
          ),
        );
      },
    );
  }
}

// Lucky Number MULTIPLAYER game panel (VybeD design, 2026-12-04).
// SMALL, semi-transparent, in the middle of the screen (his order:
// "bada nhi hoga chota hi hoga"). 10 small seats; tap a seat ->
// Join/Cancel; Join -> DP shows on that seat. Live countdown seconds.
// Creator sees Cancel (left) + Start (right); Start is GRAY until 2
// join, GREEN when 2+ join. After start the join option is removed
// at once; the panel shows only name + number (in front of the name),
// serial wise; tied players see "same number try again" (also in
// chat); removed players show "removed" in front of their name.
class _LuckyGamePanel extends StatefulWidget {
  const _LuckyGamePanel({required this.state});

  final _RoomScreenState state;

  @override
  State<_LuckyGamePanel> createState() => _LuckyGamePanelState();
}

class _LuckyGamePanelState extends State<_LuckyGamePanel> {
  Timer? _pollTimer;
  Timer? _tickTimer;
  var _busy = false;
  // Last tie round announced in chat (so "same number try again"
  // is posted once per round, in the panel AND in the chat area).
  var _lastTieRound = 0;

  _RoomScreenState get _s => widget.state;

  @override
  void initState() {
    super.initState();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _refresh();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final current = await _s.widget.state.backend.getLuckyGame(
      roomId: _s.widget.room.id,
    );
    if (!mounted) return;
    final game = current?['game'] as Map<String, dynamic>?;
    _s.setState(() => _s.luckyGame = game);
    if (mounted) setState(() {});
    if (game != null && game['status'] == 'finished') {
      _pollTimer?.cancel();
    }
    // Tie: "same number try again" goes to the chat area too
    // (once per round), tagging the tied players by name.
    if (game != null && game['status'] == 'drawing') {
      final round = int.tryParse(game['round']?.toString() ?? '') ?? 1;
      final players = (game['players'] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final drawn = players
          .where((p) => p['status'] == 'drawn' && p['drawn_number'] != null)
          .toList();
      if (drawn.isNotEmpty && round > 1 && round != _lastTieRound) {
        _lastTieRound = round;
        final maxNum = drawn
            .map((p) => int.tryParse(p['drawn_number']?.toString() ?? '') ?? 0)
            .reduce((a, b) => a > b ? a : b);
        final tiedNames = drawn
            .where(
              (p) =>
                  (int.tryParse(p['drawn_number']?.toString() ?? '') ?? 0) ==
                  maxNum,
            )
            .map((p) => p['display_name']?.toString() ?? 'User')
            .join(', ');
        _s.setState(
          () => _s.chat.add(<String, dynamic>{
            'user_id': _s.widget.state.userId,
            'display_name': _s.widget.state.displayName,
            'text': '$tiedNames — same number try again',
            'is_lucky_number': true,
            'lucky_number': maxNum,
            'avatar_key': _s.widget.state.avatarKey,
            'active_vip_level': _s.widget.state.vipLevel,
          }),
        );
        _s._scrollChatToLatest();
      }
    }
  }

  Map<String, dynamic>? get _game => _s.luckyGame;
  List<Map<String, dynamic>> get _players {
    final raw = _game?['players'] as List? ?? [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  bool get _isCreator =>
      _game?['creator_user_id']?.toString() == _s.widget.state.userId;
  bool get _isJoining => _game?['status'] == 'joining';
  bool get _isDrawing => _game?['status'] == 'drawing';
  bool get _isFinished => _game?['status'] == 'finished';
  bool get _iJoined =>
      _players.any((p) => p['user_id']?.toString() == _s.widget.state.userId);
  Map<String, dynamic>? get _me {
    for (final p in _players) {
      if (p['user_id']?.toString() == _s.widget.state.userId) return p;
    }
    return null;
  }

  int _secondsLeft() {
    final game = _game;
    if (game == null) return 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_isJoining) {
      final deadline =
          int.tryParse(game['join_deadline_at']?.toString() ?? '') ?? 0;
      return ((deadline - nowMs) / 1000).ceil().clamp(0, 60);
    }
    if (_isDrawing) {
      final deadline =
          int.tryParse(game['draw_deadline_at']?.toString() ?? '') ?? 0;
      return ((deadline - nowMs) / 1000).ceil().clamp(0, 120);
    }
    return 0;
  }

  String _priceLabel(int price) {
    if (price <= 0) return 'Free';
    if (price >= 100000) return '🪙 ${price ~/ 100000}lc';
    return '🪙 ${price ~/ 1000}k';
  }

  Future<void> _joinSeat(int seatIndex) async {
    if (_busy || _game == null) return;
    final price = int.tryParse(_game!['price']?.toString() ?? '') ?? 0;
    if (price > 0 && _s.widget.state.coins < price) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not enough coins to join.')),
      );
      return;
    }
    setState(() => _busy = true);
    final result = await _s.widget.state.backend.joinLuckyGame(
      roomId: _s.widget.room.id,
      gameId: _game!['id'].toString(),
      seatIndex: seatIndex,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result?['ok'] != true) {
      final reason = cleanErrorMessage(
        result?['error']?.toString().replaceAll('_', ' '),
        fallback: 'Could not join.',
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(reason)));
      return;
    }
    await _refresh();
  }

  Future<void> _startGame() async {
    if (_busy || _game == null || !_isCreator) return;
    setState(() => _busy = true);
    final result = await _s.widget.state.backend.startLuckyGame(
      roomId: _s.widget.room.id,
      gameId: _game!['id'].toString(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result?['ok'] != true) {
      final reason = cleanErrorMessage(
        result?['error']?.toString().replaceAll('_', ' '),
        fallback: 'Could not start the game.',
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(reason)));
      return;
    }
    await _s.widget.state.refreshWallet();
    await _refresh();
  }

  Future<void> _cancelGame() async {
    if (_busy || _game == null || !_isCreator) return;
    setState(() => _busy = true);
    final result = await _s.widget.state.backend.cancelLuckyGame(
      roomId: _s.widget.room.id,
      gameId: _game!['id'].toString(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result?['ok'] == true) {
      _s.setState(() => _s.luckyGame = null);
      Navigator.of(context).pop();
    }
  }

  Future<void> _drawNumber() async {
    if (_busy || _game == null) return;
    setState(() => _busy = true);
    final result = await _s.widget.state.backend.drawLuckyGame(
      roomId: _s.widget.room.id,
      gameId: _game!['id'].toString(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result?['ok'] != true) {
      final reason = cleanErrorMessage(
        result?['error']?.toString().replaceAll('_', ' '),
        fallback: 'Could not draw.',
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(reason)));
      return;
    }
    final number = result?['number'];
    if (number != null) {
      _s.setState(
        () => _s.chat.add(<String, dynamic>{
          'user_id': _s.widget.state.userId,
          'display_name': _s.widget.state.displayName,
          'text': 'Lucky number $number',
          'is_lucky_number': true,
          'lucky_number': number,
          'avatar_key': _s.widget.state.avatarKey,
          'active_vip_level': _s.widget.state.vipLevel,
        }),
      );
      _s._scrollChatToLatest();
    }
    await _refresh();
  }

  void _onSeatTap(int seatIndex) {
    if (!_isJoining || _game == null) return;
    final occupant = _players.firstWhere(
      (p) => (p['seat_index'] as int?) == seatIndex,
      orElse: () => <String, dynamic>{},
    );
    if (occupant.isNotEmpty) return;
    if (_iJoined) return;
    NavGuard.showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Join Lucky Number?'),
        content: Text(
          'Seat ${seatIndex + 1} — entry ${_priceLabel(int.tryParse(_game!['price']?.toString() ?? '') ?? 0)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _joinSeat(seatIndex);
            },
            child: const Text('Join'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final game = _game;
    if (game == null) {
      return const SizedBox.shrink();
    }
    final price = int.tryParse(game['price']?.toString() ?? '') ?? 0;
    final seconds = _secondsLeft();
    final joinedCount = _players.where((p) => p['status'] != 'removed').length;
    final canStart = joinedCount >= 2;
    final me = _me;
    final myDrawn = me != null && me['status'] == 'drawn';
    // Tied players (same highest number) see "same number try again".
    final drawn = _players
        .where((p) => p['status'] == 'drawn' && p['drawn_number'] != null)
        .toList();
    var tied = false;
    if (drawn.isNotEmpty) {
      final maxNum = drawn
          .map((p) => int.tryParse(p['drawn_number']?.toString() ?? '') ?? 0)
          .reduce((a, b) => a > b ? a : b);
      final top = drawn
          .where(
            (p) =>
                (int.tryParse(p['drawn_number']?.toString() ?? '') ?? 0) ==
                maxNum,
          )
          .length;
      tied = top > 1 && _isDrawing;
    }
    final winnerId = game['winner_user_id']?.toString();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1025).withValues(alpha: .82),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text(
                'Lucky Number',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF7B61FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _priceLabel(price),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Spacer(),
              // Live countdown seconds, ticking in the panel.
              if (!_isFinished)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: .4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${seconds}s',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // 10 small seats (2 rows of 5). Join option is removed at
          // once when the game starts.
          if (_isJoining)
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
              ),
              itemCount: 10,
              itemBuilder: (_, i) {
                final occupant = _players.firstWhere(
                  (p) => (p['seat_index'] as int?) == i,
                  orElse: () => <String, dynamic>{},
                );
                final taken = occupant.isNotEmpty;
                final avatarKey = taken
                    ? (occupant['avatar_key']?.toString() ?? '')
                    : '';
                return GestureDetector(
                  onTap: () => _onSeatTap(i),
                  child: Container(
                    decoration: BoxDecoration(
                      color: taken
                          ? const Color(0xFF7B61FF).withValues(alpha: .5)
                          : Colors.white.withValues(alpha: .08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: taken ? const Color(0xFFFFD76A) : Colors.white24,
                      ),
                    ),
                    child: taken
                        ? (avatarKey.isNotEmpty
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.network(
                                    _s.widget.state.backend.fileUrl(avatarKey),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => const Icon(
                                      Icons.person_rounded,
                                      color: Colors.white,
                                    ),
                                  ),
                                )
                              : const Icon(
                                  Icons.person_rounded,
                                  color: Colors.white,
                                ))
                        : const Icon(Icons.add_rounded, color: Colors.white54),
                  ),
                );
              },
            ),
          // After start: only name + number, in front of the name,
          // serial wise. Removed players show "removed".
          if (!_isJoining)
            ..._players.map((p) {
              final name = p['display_name']?.toString() ?? 'User';
              final status = p['status']?.toString() ?? '';
              final number = p['drawn_number'];
              final isWinner =
                  winnerId != null && winnerId == p['user_id']?.toString();
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    if (number != null)
                      Text(
                        '$number',
                        style: const TextStyle(
                          color: Color(0xFFFFD76A),
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    if (number != null) const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (status == 'removed')
                      const Text(
                        'removed',
                        style: TextStyle(
                          color: Colors.redAccent,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    if (isWinner)
                      const Text(
                        'Winner',
                        style: TextStyle(
                          color: Color(0xFFFFD76A),
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                  ],
                ),
              );
            }),
          if (tied)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'same number try again',
                style: TextStyle(
                  color: Color(0xFFFFD76A),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          const SizedBox(height: 12),
          // Creator: Cancel (left) + Start (right). Start is GRAY
          // until 2 join, GREEN when 2+ join.
          if (_isJoining && _isCreator)
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : _cancelGame,
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: (_busy || !canStart) ? null : _startGame,
                    style: FilledButton.styleFrom(
                      backgroundColor: canStart
                          ? const Color(0xFF43A047)
                          : Colors.grey,
                    ),
                    child: const Text('Start'),
                  ),
                ),
              ],
            ),
          // Participant: draw your number during the 120s window.
          if (_isDrawing && _iJoined && !myDrawn)
            FilledButton(
              onPressed: _busy ? null : _drawNumber,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: const Color(0xFF7B61FF),
              ),
              child: const Text('Draw your number'),
            ),
          if (_isDrawing && _iJoined && myDrawn)
            const Text(
              'You drew. Waiting for others...',
              style: TextStyle(color: Colors.white70),
            ),
          if (_isFinished && winnerId != null)
            Text(
              'Winner: ${_players.firstWhere((p) => p['user_id']?.toString() == winnerId, orElse: () => <String, dynamic>{})['display_name'] ?? ''}',
              style: const TextStyle(
                color: Color(0xFFFFD76A),
                fontWeight: FontWeight.w900,
              ),
            ),
        ],
      ),
    );
  }
}

/// Throne seat art (reference screenshot 2026-12-13): a golden circular
/// decorative frame with a throne inside — red cushion for the Host seat,
/// green cushion for every other seat. With [throne] false only the golden
/// frame ring is drawn, so an occupied seat keeps its DP inside the same
/// golden frame.
class _ThroneSeatArt extends StatelessWidget {
  const _ThroneSeatArt({required this.host, this.throne = true});

  final bool host;
  final bool throne;

  @override
  Widget build(BuildContext context) {
    if (throne) {
      return Image.asset(
        host
            ? 'assets/images/throne_host_luxury.png'
            : 'assets/images/throne_guest_luxury.png',
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
      );
    }
    return CustomPaint(
      painter: _ThroneSeatPainter(host: host, throne: throne),
      size: Size.infinite,
    );
  }
}

class _ThroneSeatPainter extends CustomPainter {
  const _ThroneSeatPainter({required this.host, required this.throne});

  final bool host;
  final bool throne;

  static const _gold = Color(0xFFD4AF37);
  static const _goldLight = Color(0xFFF6D97B);
  static const _goldDark = Color(0xFF8A6D1F);

  @override
  void paint(Canvas canvas, Size size) {
    final d = size.shortestSide;
    final c = Offset(size.width / 2, size.height / 2);
    Offset p(double x, double y) =>
        Offset(c.dx + (x - .5) * d, c.dy + (y - .5) * d);

    if (throne) {
      // Dark backdrop inside the frame.
      final bg = Paint()
        ..shader = RadialGradient(
          colors: host
              ? const [Color(0xFF4A0E14), Color(0xFF1D0508)]
              : const [Color(0xFF0E3B2E), Color(0xFF04150F)],
        ).createShader(Rect.fromCircle(center: c, radius: d * .48));
      canvas.drawCircle(c, d * .48, bg);
      canvas.save();
      canvas.clipPath(
        Path()..addOval(Rect.fromCircle(center: c, radius: d * .47)),
      );
      _paintThrone(canvas, d, p);
      canvas.restore();
    }
    _paintGoldFrame(canvas, d, c);
  }

  void _paintThrone(
    Canvas canvas,
    double d,
    Offset Function(double, double) p,
  ) {
    final cushion = host ? const Color(0xFFC8102E) : const Color(0xFF0E7A5F);
    final cushionLight = host
        ? const Color(0xFFE8455A)
        : const Color(0xFF2FA37E);
    final cushionDark = host
        ? const Color(0xFF7A0A1E)
        : const Color(0xFF06402F);
    final gold = Paint()..color = _gold;
    final goldLight = Paint()..color = _goldLight;

    // Backrest: tall rounded cushion with a golden trim.
    final back = RRect.fromRectAndCorners(
      Rect.fromPoints(p(.315, .20), p(.685, .70)),
      topLeft: Radius.circular(d * .16),
      topRight: Radius.circular(d * .16),
      bottomLeft: Radius.circular(d * .04),
      bottomRight: Radius.circular(d * .04),
    );
    canvas.drawRRect(
      back,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [cushionLight, cushion, cushionDark],
        ).createShader(Rect.fromPoints(p(.315, .20), p(.685, .70))),
    );
    canvas.drawRRect(
      back,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = d * .035
        ..color = _gold,
    );
    // Tufting: diamond stitch lines + buttons (clipped to the cushion).
    canvas.save();
    canvas.clipRRect(back);
    final stitch = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = d * .008
      ..color = Colors.black.withValues(alpha: .28);
    for (var i = -2; i <= 2; i++) {
      canvas.drawLine(p(.36 + i * .09, .24), p(.50 + i * .09, .66), stitch);
      canvas.drawLine(p(.64 - i * .09, .24), p(.50 - i * .09, .66), stitch);
    }
    final button = Paint()..color = _goldLight;
    for (final y in [.34, .46, .58]) {
      for (final x in [.43, .50, .57]) {
        canvas.drawCircle(p(x, y), d * .012, button);
      }
    }
    canvas.restore();
    // Crown crest on top of the backrest + side finials.
    final crown = Path()
      ..moveTo(p(.42, .20).dx, p(.42, .20).dy)
      ..lineTo(p(.44, .115).dx, p(.44, .115).dy)
      ..lineTo(p(.475, .17).dx, p(.475, .17).dy)
      ..lineTo(p(.50, .095).dx, p(.50, .095).dy)
      ..lineTo(p(.525, .17).dx, p(.525, .17).dy)
      ..lineTo(p(.56, .115).dx, p(.56, .115).dy)
      ..lineTo(p(.58, .20).dx, p(.58, .20).dy)
      ..close();
    canvas.drawPath(crown, gold);
    canvas.drawCircle(p(.44, .105), d * .018, goldLight);
    canvas.drawCircle(p(.50, .085), d * .022, goldLight);
    canvas.drawCircle(p(.56, .105), d * .018, goldLight);
    canvas.drawCircle(p(.315, .22), d * .028, gold);
    canvas.drawCircle(p(.685, .22), d * .028, gold);

    // Armrests with posts.
    for (final side in [0, 1]) {
      final x0 = side == 0 ? .235 : .655;
      final arm = RRect.fromRectAndRadius(
        Rect.fromPoints(p(x0, .545), p(x0 + .11, .615)),
        Radius.circular(d * .035),
      );
      canvas.drawRRect(arm, gold);
      canvas.drawCircle(p(x0 + .055, .545), d * .030, goldLight);
      canvas.drawRect(
        Rect.fromPoints(p(x0 + .035, .615), p(x0 + .075, .76)),
        Paint()..color = _goldDark,
      );
    }
    // Seat cushion.
    final seat = RRect.fromRectAndRadius(
      Rect.fromPoints(p(.30, .675), p(.70, .775)),
      Radius.circular(d * .04),
    );
    canvas.drawRRect(
      seat,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [cushionLight, cushionDark],
        ).createShader(Rect.fromPoints(p(.30, .675), p(.70, .775))),
    );
    canvas.drawRRect(
      seat,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = d * .025
        ..color = _gold,
    );
    // Golden base + legs.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromPoints(p(.33, .775), p(.67, .83)),
        Radius.circular(d * .02),
      ),
      gold,
    );
    canvas.drawRect(Rect.fromPoints(p(.36, .83), p(.40, .895)), gold);
    canvas.drawRect(Rect.fromPoints(p(.60, .83), p(.64, .895)), gold);
  }

  void _paintGoldFrame(Canvas canvas, double d, Offset c) {
    // Outer golden ring, bead dots, inner thin ring.
    canvas.drawCircle(
      c,
      d * .478,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = d * .040
        ..color = _gold,
    );
    canvas.drawCircle(
      c,
      d * .478,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = d * .014
        ..color = _goldLight,
    );
    final bead = Paint()..color = _goldLight;
    for (var i = 0; i < 28; i++) {
      final a = i * math.pi * 2 / 28;
      canvas.drawCircle(
        c + Offset(math.cos(a), math.sin(a)) * d * .478,
        d * .013,
        bead,
      );
    }
    canvas.drawCircle(
      c,
      d * .445,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = d * .010
        ..color = _goldDark,
    );
  }

  @override
  bool shouldRepaint(_ThroneSeatPainter oldDelegate) =>
      oldDelegate.host != host || oldDelegate.throne != throne;
}

class _LiveMicWaves extends StatefulWidget {
  const _LiveMicWaves({
    required this.level,
    required this.compact,
    required this.diameter,
    this.premium = false,
  });

  final double level;
  final bool compact;
  final double diameter;

  /// Premium (gold) speaking rings for the Exclusive Mic Effect
  /// (VIP16+). Standard rings are purple-to-teal.
  final bool premium;

  @override
  State<_LiveMicWaves> createState() => _LiveMicWavesState();
}

class _LiveMicWavesState extends State<_LiveMicWaves>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 760),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outerPadding = widget.compact ? 9.0 : 12.0;
    final size = Size.square(widget.diameter + outerPadding * 2);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => CustomPaint(
          size: size,
          painter: _LiveMicWavePainter(
            level: widget.level,
            phase: _controller.value,
            compact: widget.compact,
            avatarDiameter: widget.diameter,
            premium: widget.premium,
          ),
        ),
      ),
    );
  }
}

/// Pulsing gold mic badge for the Exclusive Mic Emoticon (VIP9+).
/// Shown while the user is speaking, riding the speaking rings.
class _VipMicEmoteBadge extends StatefulWidget {
  const _VipMicEmoteBadge({required this.compact});

  final bool compact;

  @override
  State<_VipMicEmoteBadge> createState() => _VipMicEmoteBadgeState();
}

class _VipMicEmoteBadgeState extends State<_VipMicEmoteBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double size = widget.compact ? 18 : 22;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final double scale = 1.0 + _controller.value * 0.18;
        return Transform.scale(
          scale: scale,
          child: Container(
            width: size,
            height: size,
            decoration: const BoxDecoration(
              color: Color(0xFFFFD700),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.mic_rounded,
              size: size * 0.62,
              color: const Color(0xFF000000),
            ),
          ),
        );
      },
    );
  }
}

class _LiveMicWavePainter extends CustomPainter {
  const _LiveMicWavePainter({
    required this.level,
    required this.phase,
    required this.compact,
    required this.avatarDiameter,
    this.premium = false,
  });

  final double level;
  final double phase;
  final bool compact;
  final double avatarDiameter;

  /// Gold rings for the Exclusive Mic Effect (VIP16+).
  final bool premium;

  @override
  void paint(Canvas canvas, Size size) {
    final normalized = level.clamp(0.0, 1.0).toDouble();
    final center = Offset(size.width / 2, size.height / 2);
    final outerPadding = compact ? 9.0 : 12.0;
    final baseRadius = avatarDiameter / 2 + (compact ? 1.2 : 1.8);
    final liveColor = premium
        ? Color.lerp(
            const Color(0xFFFFD700),
            const Color(0xFFFFB11B),
            (.30 + normalized * .70).clamp(0.0, 1.0),
          )!
        : Color.lerp(
            const Color(0xFF8B7CFF),
            const Color(0xFF56F2C2),
            (.30 + normalized * .70).clamp(0.0, 1.0),
          )!;

    final edgePaint = Paint()
      ..color = liveColor.withValues(
        alpha: (.30 + normalized * .55).clamp(.30, .90),
      )
      ..style = PaintingStyle.stroke
      ..strokeWidth = (compact ? 1.15 : 1.45) + normalized * .85;
    canvas.drawCircle(center, baseRadius, edgePaint);

    for (var index = 0; index < 3; index++) {
      final progress = (phase + index / 3) % 1.0;
      final radius = baseRadius + progress * outerPadding;
      final fade = 1.0 - progress;
      final opacity = (fade * (.20 + normalized * .68)).clamp(0.0, .88);
      if (opacity <= .02) continue;
      final wavePaint = Paint()
        ..color = liveColor.withValues(alpha: opacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth =
            (compact ? 1.0 : 1.25) + normalized * (compact ? .75 : 1.05);
      canvas.drawCircle(center, radius, wavePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _LiveMicWavePainter oldDelegate) {
    return oldDelegate.level != level ||
        oldDelegate.phase != phase ||
        oldDelegate.compact != compact ||
        oldDelegate.avatarDiameter != avatarDiameter;
  }
}

class _RoomLampButton extends StatelessWidget {
  const _RoomLampButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Lamp',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            width: 42,
            height: 36,
            child: Padding(
              padding: const EdgeInsets.all(3),
              // Real gold lamp image (Vinay, 2026-11-23): the same gold
              // Magic Lamp render as the gift — not the old painted
              // CustomPaint lamp.
              child: Image.asset(
                'assets/images/gold_lamp.png',
                key: const Key('room-header-gold-lamp'),
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
