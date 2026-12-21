import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';

import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../call/call_ringtone.dart';
import '../i18n/vybed_localization.dart';
import '../infra/backend_api.dart';
import '../infra/display_cache.dart';
import '../infra/local_message_cache.dart';
import '../ui/tinni_style.dart';
import '../vip/vip_policy.dart';

class RoomSummary {
  const RoomSummary({
    required this.id,
    required this.name,
    required this.ownerName,
    required this.ownerUserId,
    required this.online,
    this.displayId,
    this.seatCount = 12,
    this.avatarKey,
    this.partyMode = 'Friends-making Party',
    this.roomMode = 'voice',
    this.vipOnlyLevel = 0,
    this.pinPosition,
    this.giftToday = 0,
  });

  final String id;
  final String? displayId;
  String get roomNumber =>
      displayId?.trim().isNotEmpty == true ? displayId!.trim() : id;
  final String name;
  final String ownerName;
  final String ownerUserId;
  final int online;
  final int seatCount;
  final String? avatarKey;
  final String partyMode;
  final String roomMode;

  /// VIP-only entry threshold: 0 = open to everyone, 1 = VIP1+,
  /// 5 = VIP5+ (Vinay, 2026-11-20).
  final int vipOnlyLevel;

  /// Owner Panel pin: fixed room-list position (1..100), or null
  /// when the room is not pinned (Mr. Wrong, 2026-12-12).
  final int? pinPosition;

  /// Today's room gifting total (Lucky counts 20%, same as room
  /// gift ranking) — feeds the gifting + online list order.
  final int giftToday;
}

/// Room list order (Mr. Wrong, 2026-12-12): a pinned room always
/// sits at its fixed number; every other room fills the remaining
/// slots by score = online + 5 * log10(1 + giftToday), so more
/// gifting and more people both push a room up. A completely
/// empty room (0 online, pinned or not) is hidden until people
/// return; regular users alone keep a room visible. This is the
/// public list order; Mine/My room reads state.rooms directly, so
/// the owner still finds their own room there.
/// [baseCompare] overrides the
/// unpinned order (e.g. the Party "new" tab sorts by id) while pin
/// slots and the empty-pin rule still apply. Mirrors
/// orderPinnedRooms in the worker (room_pin.js).
List<RoomSummary> orderRoomsForDisplay(
  Iterable<RoomSummary> rooms, {
  int Function(RoomSummary a, RoomSummary b)? baseCompare,
}) {
  final visible =
      rooms.where((room) => room.online > 0).toList(growable: false);
  final pinnedByPosition = <int, RoomSummary>{};
  final rest = <RoomSummary>[];
  for (final room in visible) {
    final position = room.pinPosition;
    if (position != null &&
        position >= 1 &&
        position <= 100 &&
        !pinnedByPosition.containsKey(position)) {
      pinnedByPosition[position] = room;
    } else {
      rest.add(room);
    }
  }
  double score(RoomSummary room) =>
      room.online + 5 * (log(1 + max(0, room.giftToday)) / ln10);
  rest.sort(baseCompare ??
      (a, b) {
        final byScore = score(b).compareTo(score(a));
        if (byScore != 0) return byScore;
        final byOnline = b.online.compareTo(a.online);
        if (byOnline != 0) return byOnline;
        return b.giftToday.compareTo(a.giftToday);
      });
  final pinnedQueue = pinnedByPosition.entries.toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final ordered = <RoomSummary>[];
  var restIndex = 0;
  for (var slot = 1; ordered.length < visible.length; slot++) {
    final pinned = pinnedByPosition[slot];
    if (pinned != null) {
      ordered.add(pinned);
      pinnedQueue.removeWhere((entry) => entry.key == slot);
    } else if (restIndex < rest.length) {
      ordered.add(rest[restIndex++]);
    } else {
      ordered.add(pinnedQueue.removeAt(0).value);
    }
  }
  return ordered;
}

class DirectMessage {
  const DirectMessage({
    required this.id,
    required this.name,
    required this.preview,
    this.unread = 0,
    this.muted = false,
    this.avatarKey,
    this.createdAt = 0,
  });

  /// One inbox row from GET /api/messages/inbox. The server is the
  /// source of truth for both the unread count and the muted flag —
  /// the count comes from unread direct_messages, the flag from the
  /// user's message-mute list, so no extra round-trip is needed.
  factory DirectMessage.fromRow(Map<String, dynamic> row) =>
      DirectMessage(
        id: row['id']?.toString() ?? '',
        name: row['name']?.toString() ?? 'User',
        preview: row['preview']?.toString() ?? '',
        unread: int.tryParse(row['unread']?.toString() ?? '') ?? 0,
        muted: row['muted'] == true ||
            row['muted'] == 1 ||
            row['muted']?.toString() == '1',
        avatarKey: row['avatar_key']?.toString(),
        createdAt: int.tryParse(row['created_at']?.toString() ?? '') ?? 0,
      );

  final String id;
  final String name;
  final String preview;
  final int unread;

  /// True when the user muted messages from this person (inbox
  /// long-press menu): messages still arrive, only the push is silent.
  final bool muted;
  final String? avatarKey;
  final int createdAt;
}

class AppState extends ChangeNotifier {
  AppState() {
    // Mid-session connectivity (full-app audit 2026-11-20): BackendApi
    // reports every transport failure/success, so backendConnected
    // flips the moment the network drops instead of only at login.
    // Guards flip only on change, so a healthy session never spams
    // listeners. _disposed keeps a late report from notifying a dead
    // state (tests create throwaway AppStates).
    BackendApi.onConnectivityChanged = (connected) {
      if (_disposed || backendConnected == connected) return;
      backendConnected = connected;
      notifyListeners();
    };
    // Old session rejected by the server: clear it and route to
    // Google login with a clear message (never a stuck session).
    BackendApi.onReloginRequired = () {
      if (_disposed || _reloginInFlight) return;
      _reloginInFlight = true;
      () async {
        try {
          if (isAuthenticated || sessionToken != null) await signOut();
          authError = 'Please sign in again with Google.';
          notifyListeners();
        } finally {
          _reloginInFlight = false;
        }
      }();
    };
  }

  bool _disposed = false;
  bool _reloginInFlight = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // Persist the signed-in account so normal app restarts do not return to Login.
  static const String _sessionTokenKey = 'vybed.session_token';
  static const String _sessionProviderKey = 'vybed.session_provider';
  static const String _sessionUserIdKey = 'vybed.session_user_id';
  static const String _sessionDisplayNameKey = 'vybed.session_display_name';
  static const String _sessionDateOfBirthKey = 'vybed.session_date_of_birth';
  static const String _sessionNeedsProfileSetupKey =
      'vybed.session_needs_profile_setup';
  static const String _sessionPublicIdKey = 'vybed.session_public_id';
  static const String _roomsCacheKey = 'vybed.rooms_cache';
  static const String _deviceKeyPref = 'vybed.device_key';

  final BackendApi backend = const BackendApi();
  final DisplayCache displayCache = DisplayCache();

  String userId = '91000001';
  String publicId = '9100001';
  String displayName = 'VybeD User';
  String userRole = 'user';
  /// Role-tag slug the owner assigned to this ID in the Owner Panel
  /// (e.g. 'coin-seller'), from the profile endpoint's `role_tag`.
  /// Null = no tag assigned; the tag shows only when this is set.
  String? userRoleTag;
  String? avatarKey;
  String? dateOfBirth;
  String countryCode = '';
  String countryName = '';
  String flagEmoji = '';
  String gender = '';
  String bio = '';
  int ageChangeCount = 0;
  int countryChangeCount = 0;
  int genderChangeCount = 0;
  int get ageChangesRemaining => (3 - ageChangeCount).clamp(0, 3).toInt();
  int get countryChangesRemaining => (3 - countryChangeCount).clamp(0, 3).toInt();
  int get genderChangesRemaining => (3 - genderChangeCount).clamp(0, 3).toInt();
  final ValueNotifier<String> languagePreference = ValueNotifier<String>('English');
  String? sessionToken;
  String? authProvider;
  bool backendConnected = false;
  // In-flight coalesce (2026-12-13 perf): duplicate refresh calls
  // share one request instead of hitting the backend twice.
  Future<void>? _roomsInFlight;
  Future<void>? _walletInFlight;
  bool isInitializing = true;
  bool isAuthenticated = false;
  // True only when a signed-in account is missing required profile fields.
  // Existing complete profiles proceed straight to HomeShell.
  bool needsProfileSetup = false;
  bool signingIn = false;
  bool googleSignInReady = false;
  bool _googleInitialized = false;
  bool _loginLanguageSelected = false;
  String? authError;
  String? _googleWebClientId;

  int coins = 0;
  int diamonds = 120;

  bool weeklySignInReady = false;
  bool weeklySignInLoading = false;
  bool weeklySignInClaimedToday = false;
  int weeklySignInDay = 1;
  int weeklySignInClaimedThrough = 0;
  int weeklySignInLastReward = 0;
  int weeklySignInLastClaimedDay = 0;
  String? weeklySignInError;
  int idLevel = 0;
  int idLevelExp = 0;
  int idLevelExpToNext = 10000;
  String? activeFrameId;
  String? activeFrameAssetKey;
  String? activeVehicleId;
  final Map<String, String> activeCosmetics = <String, String>{};

  String? activeCosmetic(String kind) => activeCosmetics[kind];
  int vipLevel = 0;
  double vipExpBalance = 0;
  int vipTotalReceivedCoins = 0;
  int vipFreeSayHiRemaining = VipPolicy.freeSayHiUses;
  int dailyRewardAmount = 0;
  bool dailyRewardClaimedToday = false;
  bool dailyRewardEligible = false;
  bool dailyRewardReady = false;
  int dailyRewardClaimedCoins = 0;
  bool dailyRewardLoading = false;
  // Welcome pack (Vinay, 2026-11-24): a new user's VIP1 trial grant
  // (source "welcome_pack", 15 days). Ready while the grant is the
  // effective level; seen is a per-user local flag so the pop-up
  // shows once, not on every app open during the 15 days.
  bool welcomePackReady = false;
  DateTime? welcomePackExpiresAt;
  DateTime? welcomePackGrantedAt;
  bool welcomePackSeen = false;

  /// True only while the welcome-pack grant is FRESH (granted within
  /// the last 24h). Retest fix, 2026-12-10: the local "seen" flag
  /// dies on an app-data wipe, so an old grant re-showed the
  /// "+500,000 coins" claim days after signup while the wallet never
  /// moved. The dialog must only ever fire for a genuinely new user.
  bool get welcomePackFresh {
    if (!welcomePackReady || welcomePackGrantedAt == null) return false;
    return DateTime.now().difference(welcomePackGrantedAt!).inHours < 24;
  }

  // Recent rooms (retest fix, 2026-12-10): the list lives HERE, on the
  // shared AppState, not on one tab's State — the Party tab, the Mine
  // tab and the Discover tab all record visits, and all three read the
  // same list. It is persisted to SharedPreferences so it survives a
  // restart (before this it was in-memory only AND the Party/Discover
  // cards bypassed the recording call entirely, so Recents stayed
  // empty after 5 visits).
  static const String _recentRoomIdsKey = 'recent_room_ids';
  final List<String> recentRoomIds = <String>[];

  Future<void> loadRecentRoomIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_recentRoomIdsKey) ?? const <String>[];
      recentRoomIds
        ..clear()
        ..addAll(saved.take(4));
      notifyListeners();
    } catch (_) {
      // Best-effort: Recents is a convenience list, never a crash.
    }
  }

  Future<void> recordRecentRoom(String roomId) async {
    recentRoomIds
      ..remove(roomId)
      ..insert(0, roomId);
    if (recentRoomIds.length > 4) {
      recentRoomIds.removeRange(4, recentRoomIds.length);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentRoomIdsKey, recentRoomIds);
    } catch (_) {
      // Best-effort: Recents is a convenience list, never a crash.
    }
  }

  Future<void> clearRecentRooms() async {
    recentRoomIds.clear();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_recentRoomIdsKey);
    } catch (_) {
      // Best-effort: Recents is a convenience list, never a crash.
    }
  }
  DateTime? vipActiveUntil;
  String? customVipId;
  String? vipError;
  final Map<String, bool> vipPreferences = <String, bool>{};
  bool get vipAnonymousEverywhere =>
      hasVipPrivilege('anonymous_everywhere') &&
      (vipPreferences['anonymous_everywhere'] ?? false);

  bool get vipIsActive =>
      vipLevel > 0 &&
      (vipActiveUntil == null || vipActiveUntil!.isAfter(DateTime.now()));

  bool hasVipPrivilege(String id) {
    if (!vipIsActive) return false;
    for (final privilege in VipPolicy.privileges) {
      if (privilege.id == id) return privilege.isUnlockedAt(vipLevel);
    }
    return false;
  }

  final List<Map<String, dynamic>> walletLedger = <Map<String, dynamic>>[];

  // Only server-confirmed rooms or the owner's cached room belong in live UI.
  // Starting with demo rooms can show fake people/rooms during network failures.
  final List<RoomSummary> rooms = <RoomSummary>[];

  RoomSummary? minimizedRoom;
  VoidCallback? minimizedRoomResume;
  Future<void> Function()? minimizedRoomClose;

  /// Navigation-free full exit of the minimized room (Mr. Wrong,
  /// 2026-12-21): entering another room successfully must exit the
  /// minimized room completely (seat/presence/voice + bubble), while
  /// a failed entry (wrong password/block/kick) leaves it untouched.
  /// The minimized RoomScreen registers this; it stops its poll,
  /// leaves on the server, disconnects voice, clears the bubble and
  /// removes only its own route — never popUntil/pop, which would
  /// also throw the user out of the room they just entered.
  Future<void> Function()? minimizedRoomExit;

  /// Banner entry from inside a room (2026-12-21): the current room
  /// is not minimized, so its silent exit is armed here and runs only
  /// after the target room join succeeds. Entry failure = the armed
  /// exit never runs and the current room stays exactly as it was.
  String? _pendingRoomExitId;
  Future<void> Function()? _pendingRoomExit;

  final List<DirectMessage> messages = <DirectMessage>[];

  // Call mute + ringtone (Vinay, 2026-11-21): mute all incoming calls,
  // mute calls from selected persons, pick the caller tune. The server
  // is the source of truth (survives reinstall); the ringtone choice
  // is also mirrored to SharedPreferences so the native FCM service
  // can play the selected tone while the app is closed.
  static const String callRingtonePrefKey = 'dvx.call.ringtone';
  bool callMuteAll = false;
  String callRingtoneId = defaultCallRingtoneId;
  final Set<String> mutedCallUserIds = <String>{};

  void showMinimizedRoom({
    required RoomSummary room,
    required VoidCallback onResume,
    required Future<void> Function() onClose,
    Future<void> Function()? onExit,
  }) {
    minimizedRoom = room;
    minimizedRoomResume = onResume;
    minimizedRoomClose = onClose;
    minimizedRoomExit = onExit;
    notifyListeners();
  }

  void clearMinimizedRoom({String? roomId}) {
    if (roomId != null && minimizedRoom?.id != roomId) return;
    minimizedRoom = null;
    minimizedRoomResume = null;
    minimizedRoomClose = null;
    minimizedRoomExit = null;
    notifyListeners();
  }

  /// Arm the current (non-minimized) room's silent exit for a banner
  /// entry into another room. Runs only from [exitOtherRoomAfterJoin]
  /// after that room's join succeeds.
  void armRoomExitOnNextJoin({
    required String roomId,
    required Future<void> Function() onExit,
  }) {
    _pendingRoomExitId = roomId;
    _pendingRoomExit = onExit;
  }

  /// A room join just succeeded (ok, not approval-pending). One ID
  /// lives in one room only (Mr. Wrong, 2026-12-21): fully exit any
  /// minimized room and any banner-armed room that is not the room
  /// just joined. Joining the minimized room itself is a resume and
  /// exits nothing.
  Future<void> exitOtherRoomAfterJoin(String joinedRoomId) async {
    final pendingId = _pendingRoomExitId;
    final pendingExit = _pendingRoomExit;
    _pendingRoomExitId = null;
    _pendingRoomExit = null;
    if (pendingExit != null && pendingId != joinedRoomId) {
      await pendingExit();
    }
    final minimized = minimizedRoom;
    final exit = minimizedRoomExit;
    if (minimized != null && minimized.id != joinedRoomId && exit != null) {
      await exit();
    }
  }

  Future<void> initialize() async {
    isInitializing = true;
    authError = null;
    notifyListeners();

    try {
      await _ensureDeviceKey();
      final localPrefs = await SharedPreferences.getInstance();
      final savedLoginLanguage = localPrefs.getString('dvx.language')?.trim() ?? '';
      if (darkVibeXIsSupportedLanguage(savedLoginLanguage)) {
        setLanguagePreference(savedLoginLanguage);
      }
      // Retest fix, 2026-12-10: Recents is persisted — load it at
      // startup so the Mine tab shows yesterday's visits.
      final savedRecentIds =
          localPrefs.getStringList(_recentRoomIdsKey) ?? const <String>[];
      recentRoomIds
        ..clear()
        ..addAll(savedRecentIds.take(4));
      if (!backend.configured) {
        authError = 'Server is not configured.';
        return;
      }

      // A temporary profile/API failure must not abort the rest of startup or
      // replace the real Google sign-in error with a generic restore error.
      try {
        final restored = await _restorePersistedSession();
        if (restored) return;
      } catch (error) {
        BackendApi.sessionToken = null;
        debugPrint('VybeD persisted session could not be checked: $error');
      }

    } on GoogleSignInException catch (error) {
      authError = _googleSignInErrorMessage(error);
      debugPrint(
        'VybeD Google Sign-In initialization failed: '
        '${error.code} ${error.description ?? ''}',
      );
    } catch (error) {
      authError =
          'Could not connect to VybeD. Check your internet connection and try again.';
      debugPrint('VybeD startup/auth check failed: $error');
    } finally {
      isInitializing = false;
      notifyListeners();
    }
  }

  Future<void> _ensureDeviceKey() async {
    final prefs = await SharedPreferences.getInstance();
    var value = prefs.getString(_deviceKeyPref)?.trim() ?? '';
    if (value.isEmpty) {
      final random = Random.secure();
      final bytes = List<int>.generate(24, (_) => random.nextInt(256));
      value = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await prefs.setString(_deviceKeyPref, value);
    }
    BackendApi.deviceKey = value;
  }

  Future<bool> _restorePersistedSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_sessionTokenKey)?.trim() ?? '';
    final provider = prefs.getString(_sessionProviderKey)?.trim() ?? '';
    final savedUserId = prefs.getString(_sessionUserIdKey)?.trim() ?? '';
    if (savedUserId.isEmpty || provider.isEmpty) return false;

    // Instant display from the permanent phone cache while the server
    // session check runs; server fresh overwrites it in _applySession.
    displayCache.bindSession(savedUserId);
    final Map<String, dynamic>? cachedProfile =
        await displayCache.read('profile');
    if (cachedProfile != null) {
      final String cachedName =
          (cachedProfile['displayName'] ?? '').toString().trim();
      if (cachedName.isNotEmpty) displayName = cachedName;
      final String cachedDp =
          (cachedProfile['dpMediaKey'] ?? '').toString().trim();
      if (cachedDp.isNotEmpty) avatarKey = cachedDp;
    }

    if (token.isNotEmpty) {
      BackendApi.sessionToken = token;
      // Speed (2026-12-15): saved session hai to app TURANT khulega --
      // phone cache (naam/DP/party list) se pehla frame, server verify
      // peeche. Pehle refreshSession ka network wait splash par atka
      // rakhta tha. Terminal error (ban/expired) par background verify
      // session saaf karke login par bhej dega; offline/transient par
      // cached session chalta rahega.
      sessionToken = token;
      authProvider = provider;
      userId = savedUserId;
      final savedPublicId = prefs.getString(_sessionPublicIdKey)?.trim() ?? '';
      if (savedPublicId.isNotEmpty) publicId = savedPublicId;
      final savedName = prefs.getString(_sessionDisplayNameKey)?.trim() ?? '';
      if (displayName == 'VybeD User' && savedName.isNotEmpty) {
        displayName = savedName;
      }
      dateOfBirth = prefs.getString(_sessionDateOfBirthKey);
      needsProfileSetup =
          prefs.getBool(_sessionNeedsProfileSetupKey) ?? false;
      backendConnected = true;
      isAuthenticated = true;
      await _loadCachedRooms();
      unawaited(_loadRemoteData().catchError((Object error) {
        debugPrint('VybeD background post-login refresh failed: $error');
      }));
      unawaited(_verifyRestoredSession(token, provider, savedUserId));
      return true;
    }
    await _clearPersistedSession();
    return false;
  }

  /// Background verify for the optimistic cold start above: refresh the
  /// session (7-day expiry never becomes a logout), fall back to the
  /// profile, and only a confirmed terminal error clears the login.
  Future<void> _verifyRestoredSession(
    String token,
    String provider,
    String savedUserId,
  ) async {
    try {

      // Refresh first so closing/reopening the app never turns a normal
      // 7-day access-token expiry into a logout or a new user ID.
      final refreshed = await backend.refreshSession(token: token);
      final refreshedProvider =
          refreshed?['provider']?.toString().trim() ?? '';
      if (refreshed?['ok'] == true &&
          refreshed?['token'] is String &&
          refreshed?['user'] is Map) {
        await _applySession(
          <String, dynamic>{
            'token': refreshed!['token'],
            'user': Map<String, dynamic>.from(refreshed['user'] as Map),
          },
          provider: refreshedProvider.isNotEmpty ? refreshedProvider : provider,
          notify: false,
          loadRemote: false,
        );
        return;
      }

      // If refresh is temporarily unreachable, an unexpired token may still
      // restore normally. Never erase the saved login for a network/API hiccup.
      final profile = await backend.userProfile(userId: savedUserId);
      final user = profile?['user'];
      if (profile?['ok'] == true && user is Map) {
        await _applySession(
          <String, dynamic>{
            'token': token,
            'user': Map<String, dynamic>.from(user),
          },
          provider: provider,
          notify: false,
          loadRemote: false,
        );
        return;
      }

      final refreshError = refreshed?['error']?.toString().trim() ?? '';
      final profileError = profile?['error']?.toString().trim() ?? '';
      const terminalErrors = <String>{
        'user_not_found',
        'invalid_session',
        'session_expired',
        'session_relogin_required',
        'unauthorized',
        'forbidden',
        'user_banned',
        'user_suspended',
      };
      final refreshIsTerminal = terminalErrors.contains(refreshError);
      final profileIsTerminal = terminalErrors.contains(profileError);
      if (refreshed == null &&
          profile == null ||
          (!refreshIsTerminal && !profileIsTerminal)) {
        return; // transient: cached session chalta rahega
      }
      if (refreshError == 'session_relogin_required' ||
          profileError == 'session_relogin_required') {
        authError = 'Please sign in again with Google.';
      }
      // Only a confirmed invalid/revoked account or token is cleared.
      BackendApi.sessionToken = null;
      sessionToken = null;
      isAuthenticated = false;
      backendConnected = false;
      await _clearPersistedSession();
      notifyListeners();

    } catch (error) {
      debugPrint('VybeD background session verify failed: $error');
    }
  }

  Future<void> _persistSession() async {
    final token = sessionToken?.trim() ?? '';
    final provider = authProvider?.trim() ?? '';
    if (token.isEmpty || provider.isEmpty || userId.trim().isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionTokenKey, token);
    await prefs.setString(_sessionProviderKey, provider);
    await prefs.setString(_sessionUserIdKey, userId);
    await prefs.setString(_sessionDisplayNameKey, displayName);
    await prefs.setBool(_sessionNeedsProfileSetupKey, needsProfileSetup);
    await prefs.setString(_sessionPublicIdKey, publicId);
    final dob = dateOfBirth?.trim() ?? '';
    if (dob.isEmpty) {
      await prefs.remove(_sessionDateOfBirthKey);
    } else {
      await prefs.setString(_sessionDateOfBirthKey, dob);
    }
  }

  Future<void> _clearPersistedSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionTokenKey);
    await prefs.remove(_sessionProviderKey);
    await prefs.remove(_sessionUserIdKey);
    await prefs.remove(_sessionDisplayNameKey);
    await prefs.remove(_sessionDateOfBirthKey);
    await prefs.remove(_sessionNeedsProfileSetupKey);
    await prefs.remove(_sessionPublicIdKey);
  }

  Future<bool> signInWithGoogle() async {
    if (signingIn) return false;
    signingIn = true;
    authError = null;
    notifyListeners();
    debugPrint('[CRASH-PROBE] signInWithGoogle start');

    try {
      if (!await _ensureGoogleSignInInitialized()) {
        return false;
      }

      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        authError = 'Google Login is not supported on this device.';
        return false;
      }

      final account = await GoogleSignIn.instance.authenticate();
      debugPrint('[CRASH-PROBE] credential received from Google');
      return await _completeGoogleSignIn(account);
    } on GoogleSignInException catch (error) {
      authError = _googleSignInErrorMessage(error);
      debugPrint(
        'VybeD Google Sign-In failed: '
        '${error.code} ${error.description ?? ''}',
      );
      return false;
    } catch (error) {
      authError = 'Google Login failed. Please try again.';
      debugPrint('VybeD Google Sign-In failed: $error');
      return false;
    } finally {
      signingIn = false;
      notifyListeners();
    }
  }

  Future<bool> bindGoogleAccount() async {
    if (!isAuthenticated || signingIn) return false;
    signingIn = true;
    authError = null;
    notifyListeners();
    try {
      if (!await _ensureGoogleSignInInitialized()) return false;
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        authError = 'Google Login is not supported on this device.';
        return false;
      }
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        authError = 'Google did not return a valid sign-in token.';
        return false;
      }
      final result = await backend.bindGoogleIdentity(idToken: idToken);
      if (result?['ok'] != true) {
        final code = result?['error']?.toString();
        authError = switch (code) {
          'google_account_already_bound' =>
            'This Google account is already linked to another VybeD ID.',
          'user_already_bound_to_google' =>
            'This VybeD ID is already linked to another Google account.',
          'google_auth_not_configured' =>
            'Google Login is not configured on the server yet.',
          _ => 'Google account could not be linked.',
        };
        return false;
      }
      authProvider = 'google';
      await _persistSession();
      return true;
    } on GoogleSignInException catch (error) {
      authError = _googleSignInErrorMessage(error);
      return false;
    } catch (_) {
      authError = 'Google account could not be linked.';
      return false;
    } finally {
      signingIn = false;
      notifyListeners();
    }
  }

  Future<bool> _ensureGoogleSignInInitialized() async {
    if (_googleInitialized) {
      googleSignInReady = true;
      return true;
    }

    final config = await backend.googleAuthConfig();
    _googleWebClientId = config?['google_web_client_id']?.toString().trim();
    if (_googleWebClientId == null || _googleWebClientId!.isEmpty) {
      googleSignInReady = false;
      authError = 'Google Login is not configured on the server yet.';
      return false;
    }

    await GoogleSignIn.instance.initialize(
      serverClientId: _googleWebClientId,
    );
    _googleInitialized = true;
    googleSignInReady = true;
    return true;
  }

  String _googleSignInErrorMessage(GoogleSignInException error) {
    final description = error.description?.trim();
    final detail = description == null || description.isEmpty
        ? ''
        : ' ($description)';

    return switch (error.code) {
      GoogleSignInExceptionCode.canceled =>
        'Google Login could not be completed. Please try again$detail',
      GoogleSignInExceptionCode.clientConfigurationError =>
        'Google Login is temporarily unavailable. Please try again later$detail',
      GoogleSignInExceptionCode.providerConfigurationError =>
        'Google Login is temporarily unavailable on this device$detail',
      GoogleSignInExceptionCode.interrupted =>
        'Google Login was interrupted before it could finish$detail',
      GoogleSignInExceptionCode.uiUnavailable =>
        'Google Login UI could not be opened$detail',
      _ => 'Google Login failed$detail',
    };
  }


  Future<bool> _completeGoogleSignIn(
    GoogleSignInAccount account, {
    bool notify = true,
  }) async {
    final idToken = account.authentication.idToken;
    if (idToken == null || idToken.isEmpty) {
      authError = 'Google did not return a valid sign-in token.';
      if (notify) notifyListeners();
      return false;
    }

    debugPrint('[CRASH-PROBE] token exchange start');
    final session = await backend.startGoogleSession(idToken: idToken);
    debugPrint(
      '[CRASH-PROBE] token exchange end '
      'error=${session?['error']?.toString() ?? 'none'}',
    );
    final backendError = session?['error']?.toString().trim() ?? '';
    if (backendError.isNotEmpty) {
      debugPrint('VybeD Google session rejected: $backendError');
      authError = switch (backendError) {
        'session_secret_not_configured' =>
          'Login server setup is incomplete. Please try again after the server update.',
        'google_auth_not_configured' =>
          'Google Login is not configured on the server yet.',
        'invalid_google_audience' =>
          'Google Login configuration does not match this app build.',
        'invalid_google_token' =>
          'Google sign-in token was rejected. Please sign in again.',
        'google_identity_conflict' =>
          'This email ID is linked to a different Google account. Sign in with the original Google account.',
        'google_email_not_verified' =>
          'This Google account email is not verified.',
        'google_session_storage_failed' =>
          'Login storage is being repaired on the server. Please try again.',
        'google_session_policy_failed' =>
          'Login reached the server but account checks could not finish.',
        'google_session_token_failed' =>
          'Login reached the server but the session token could not be created.',
        'user_banned' =>
          'This account is banned.',
        'user_suspended' =>
          'This account is suspended.',
        _ => 'Google Login reached the server, but the session could not be created.',
      };
      if (notify) notifyListeners();
      return false;
    }
    debugPrint('[CRASH-PROBE] applying session');
    return _applySession(session, provider: 'google', notify: notify);
  }

  Future<bool> _applySession(
    Map<String, dynamic>? session, {
    required String provider,
    bool notify = true,
    bool loadRemote = true,
  }) async {
    final token = session?['token']?.toString();
    final user = session?['user'];

    if (token == null || token.isEmpty || user is! Map) {
      authError = 'Login could not be completed.';
      backendConnected = false;
      isAuthenticated = false;
      if (notify) notifyListeners();
      return false;
    }

    sessionToken = token;
    BackendApi.sessionToken = token;
    authProvider = provider;
    backendConnected = true;
    isAuthenticated = true;

    userId = user['id']?.toString() ?? userId;
    final incomingPublicId = user['public_id']?.toString().trim() ?? '';
    if ((incomingPublicId.length == 7 || incomingPublicId.length == 8) &&
        int.tryParse(incomingPublicId) != null &&
        !incomingPublicId.startsWith('0')) {
      // Keep the stored value canonical so legacy room references still resolve.
      publicId = incomingPublicId;
    }
    displayName = user['display_name']?.toString() ?? displayName;
    userRole = user['role']?.toString() ?? userRole;
    userRoleTag = user['role_tag']?.toString();
    avatarKey = user['avatar_key']?.toString();
    dateOfBirth = user['date_of_birth']?.toString();
    countryCode = user['country_code']?.toString().trim() ?? '';
    countryName = user['country_name']?.toString().trim() ?? '';
    flagEmoji = user['flag_emoji']?.toString().trim() ?? '';
    gender = user['gender']?.toString().trim().toLowerCase() ?? '';
    bio = user['bio']?.toString().trim() ?? '';
    ageChangeCount =
        int.tryParse(user['age_change_count']?.toString() ?? '') ?? 0;
    countryChangeCount =
        int.tryParse(user['country_change_count']?.toString() ?? '') ?? 0;
    genderChangeCount =
        int.tryParse(user['gender_change_count']?.toString() ?? '') ?? 0;
    final preLoginLanguage =
        _loginLanguageSelected ? languagePreference.value.trim() : '';
    var restoredLanguage = preLoginLanguage.isNotEmpty
        ? preLoginLanguage
        : (user['language']?.toString().trim() ?? '');
    if (!darkVibeXIsSupportedLanguage(restoredLanguage)) {
      restoredLanguage =
          (await SharedPreferences.getInstance()).getString('dvx.language') ??
              'English';
    }
    setLanguagePreference(restoredLanguage);
    if (preLoginLanguage.isNotEmpty) {
      _loginLanguageSelected = false;
      // Do not hold first login behind a preference-sync request.
      unawaited(() async {
        try {
          await backend.setUserLanguage(
            userId: userId,
            language: restoredLanguage,
          );
          await (await SharedPreferences.getInstance())
              .setString('dvx.language', restoredLanguage);
        } catch (error) {
          debugPrint('VybeD login language could not be synced: $error');
        }
      }());
    }
    if (dateOfBirth == null || dateOfBirth!.trim().isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      dateOfBirth = prefs.getString(_sessionDateOfBirthKey);
    }
    final profileSetupFlag = user['profile_setup_required'];
    final googleProfileSetupRequired = provider == 'google' &&
        (session?['needs_profile_setup'] == true ||
            profileSetupFlag == true ||
            profileSetupFlag == 1 ||
            profileSetupFlag?.toString() == '1');
    needsProfileSetup = provider == 'google'
        ? googleProfileSetupRequired
        : (dateOfBirth?.trim().isNotEmpty != true) ||
            countryCode.trim().isEmpty ||
            !const <String>{'male', 'female'}
                .contains(gender.trim().toLowerCase());
    coins = int.tryParse(user['coins']?.toString() ?? '') ?? coins;
    diamonds = int.tryParse(user['diamonds']?.toString() ?? '') ?? diamonds;
    // Phone display cache (2026-12-12): DP/naam/settings permanent
    // phone par, app delete tak. Coins/diamond/ID/token is cache me
    // kabhi nahi — wo server par hi rehte hain, yahan sirf display.
    displayCache.bindSession(userId);
    unawaited(displayCache.saveFromServer(<String, dynamic>{
      'displayName': displayName,
      'dpMediaKey': avatarKey,
      'bio': bio,
      'settings': <String, dynamic>{'language': languagePreference.value},
    }));
    vipLevel = int.tryParse(user['vip_level']?.toString() ?? '') ?? vipLevel;
    welcomePackSeen =
        (await SharedPreferences.getInstance())
                .getBool('dvx.welcome_pack_seen_$userId') ??
            false;

    await _persistSession();
    debugPrint(
      '[CRASH-PROBE] session applied needsProfileSetup=$needsProfileSetup '
      '-> ${needsProfileSetup ? 'profile form' : 'HomeShell'}',
    );
    // Enter the app as soon as authentication/profile checks succeed.
    // Wallet, rooms, VIP and inbox refresh in the background instead of
    // serially delaying the login transition.
    if (notify) notifyListeners();
    if (loadRemote) {
      debugPrint('[CRASH-PROBE] starting background _loadRemoteData');
      unawaited(_loadRemoteData().catchError((Object error) {
        debugPrint('VybeD background post-login refresh failed: $error');
      }));
    }
    return true;
  }

  Future<void> _loadRemoteData() async {
    debugPrint('[CRASH-PROBE] _loadRemoteData start');
    // These are optional dashboard resources. One failed endpoint must not
    // prevent the remaining functions from refreshing after login/reconnect.
    Future<void> loadOptional(
      String resource,
      Future<void> Function() operation,
    ) async {
      try {
        debugPrint('[CRASH-PROBE] loadRemoteData $resource start');
        await operation();
        debugPrint('[CRASH-PROBE] loadRemoteData $resource end');
      } catch (error) {
        debugPrint('VybeD $resource refresh failed: $error');
      }
    }

    // Rooms + wallet first, in parallel (2026-12-13 perf): the Party
    // list and balance show at once; the rest loads in parallel
    // behind them. Same request count, no extra backend load.
    await Future.wait<void>([
      loadOptional('wallet', () => refreshWallet(notify: false)),
      loadOptional('rooms', () async {
        final remoteRooms = await backend.listRooms();
        if (remoteRooms != null) {
          await _replaceRoomsFromRemote(remoteRooms);
        }
      }),
    ]);
    notifyListeners();
    await Future.wait<void>([
      loadOptional('weekly sign-in', () => refreshWeeklySignIn(notify: false)),
      loadOptional('VIP', () => refreshVip(notify: false)),
      loadOptional('ID level', () => refreshIdLevel(notify: false)),
      loadOptional('cosmetics', () => refreshCosmetics(notify: false)),
      loadOptional('inbox', () => refreshInbox(notify: false)),
      loadOptional('call settings', () => refreshCallSettings(notify: false)),
    ]);
    // 2026-12-09: _replaceRoomsFromRemote mutates `rooms` without
    // notifying, so the Party tab built before this finished kept
    // showing "0 rooms" until something else rebuilt it. Notify once
    // here so the cold-start room list appears.
    notifyListeners();
    debugPrint('[CRASH-PROBE2] _loadRemoteData end (all resources done)');
  }

  /// Room se bahar aate hi online count turant ghatao (2026-12-14):
  /// server list refresh slow hai, isliye My room par online 1
  /// dikhta rehta tha jabki user bahar aa chuka tha. Local count
  /// ek ghata kar turant dikhao; peeche wala refreshRooms server
  /// ka asal count le aayega.
  void markRoomLeft(String roomId) {
    var changed = false;
    for (var i = 0; i < rooms.length; i++) {
      final room = rooms[i];
      if (room.id == roomId && room.online > 0) {
        rooms[i] = RoomSummary(
          id: room.id,
          displayId: room.displayId,
          name: room.name,
          ownerName: room.ownerName,
          ownerUserId: room.ownerUserId,
          online: room.online - 1,
          seatCount: room.seatCount,
          avatarKey: room.avatarKey,
          partyMode: room.partyMode,
          roomMode: room.roomMode,
          vipOnlyLevel: room.vipOnlyLevel,
          pinPosition: room.pinPosition,
          giftToday: room.giftToday,
        );
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  Future<void> refreshRooms({bool notify = true}) async {
    final running = _roomsInFlight;
    if (running != null) {
      await running;
      if (notify) notifyListeners();
      return;
    }
    final future = _refreshRoomsOnce(notify: notify);
    _roomsInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_roomsInFlight, future)) _roomsInFlight = null;
    }
  }

  Future<void> _refreshRoomsOnce({bool notify = true}) async {
    // 2026-12-09: NO backendConnected gate — the flag flips false on
    // any single background-poll timeout and then no foreground
    // refresh ever runs again. A failed fetch preserves the last list
    // (see below), so attempting is always safe.
    final remoteRooms = await backend.listRooms();
    // Preserve the last successful list when the API fails or sends an
    // invalid payload. Only a valid rooms array (including a true empty
    // array) is allowed to replace the visible room state.
    if (remoteRooms != null) {
      await _replaceRoomsFromRemote(remoteRooms);
    }
    if (notify) notifyListeners();
  }

  Future<void> refreshInbox({bool notify = true}) async {
    // 2026-12-09: NO backendConnected gate (same stuck-flag reason) —
    // inbox() returns [] on failure, so attempting is always safe.
    final remoteInbox = await backend.inbox(userId: userId);
    final latestFirst = remoteInbox
        .map(DirectMessage.fromRow)
        .toList(growable: false)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    messages
      ..clear()
      ..addAll(latestFirst);
    if (notify) notifyListeners();
  }

  Future<bool> setMessagePushNotificationsEnabled(bool enabled) async {
    if (!backendConnected || !isAuthenticated) return false;
    final ok = await backend.setMessagePushEnabled(
      userId: userId,
      enabled: enabled,
    );
    notifyListeners();
    return ok;
  }

  // Call mute + ringtone (Vinay, 2026-11-21).
  void _applyCallMuteSettings(Map<String, dynamic> value) {
    callMuteAll = value['mute_all'] == true;
    callRingtoneId =
        callRingtoneForId(value['ringtone']?.toString() ?? defaultCallRingtoneId).id;
    final muted = value['muted_user_ids'];
    mutedCallUserIds
      ..clear()
      ..addAll(
        muted is List
            ? muted.map((e) => e.toString()).where((e) => e.isNotEmpty)
            : const <String>[],
      );
  }

  Future<void> refreshCallSettings({bool notify = true}) async {
    if (!backendConnected || !isAuthenticated) return;
    // Local mirror first so the ringtone is available instantly even
    // before the server round-trip finishes.
    final prefs = await SharedPreferences.getInstance();
    final localRingtone = prefs.getString(callRingtonePrefKey);
    if (localRingtone != null && localRingtone.isNotEmpty) {
      callRingtoneId = callRingtoneForId(localRingtone).id;
    }
    final value = await backend.callMuteSettings(userId: userId);
    if (value?['ok'] != true) {
      if (notify) notifyListeners();
      return;
    }
    _applyCallMuteSettings(value!);
    await prefs.setString(callRingtonePrefKey, callRingtoneId);
    if (notify) notifyListeners();
  }

  Future<bool> setCallMuteAll(bool value) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved = await backend.setCallMuteSettings(userId: userId, muteAll: value);
    if (saved?['ok'] != true) return false;
    _applyCallMuteSettings(saved!);
    notifyListeners();
    return true;
  }

  Future<bool> setCallRingtone(String ringtoneId) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved =
        await backend.setCallMuteSettings(userId: userId, ringtone: ringtoneId);
    if (saved?['ok'] != true) return false;
    _applyCallMuteSettings(saved!);
    await (await SharedPreferences.getInstance())
        .setString(callRingtonePrefKey, callRingtoneId);
    notifyListeners();
    return true;
  }

  Future<bool> muteCallUser(String otherUserId) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved = await backend.muteCallUser(userId: userId, mutedUserId: otherUserId);
    if (saved?['ok'] != true) return false;
    _applyCallMuteSettings(saved!);
    notifyListeners();
    return true;
  }

  Future<bool> unmuteCallUser(String otherUserId) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved =
        await backend.unmuteCallUser(userId: userId, mutedUserId: otherUserId);
    if (saved?['ok'] != true) return false;
    _applyCallMuteSettings(saved!);
    notifyListeners();
    return true;
  }

  // Inbox message mute + delete (Vinay, 2026-11-21). Muting one
  // person silences only that chat's push notifications — messages
  // still arrive. Deleting a conversation deletes all messages with
  // that person. Both are server-enforced; the inbox refreshes after
  // every change so the muted flag and unread counts stay true.
  Future<bool> muteMessageUser(String otherUserId) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved =
        await backend.muteMessageUser(userId: userId, mutedUserId: otherUserId);
    if (saved?['ok'] != true) return false;
    await refreshInbox(notify: false);
    notifyListeners();
    return true;
  }

  Future<bool> unmuteMessageUser(String otherUserId) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved = await backend.unmuteMessageUser(
        userId: userId, mutedUserId: otherUserId);
    if (saved?['ok'] != true) return false;
    await refreshInbox(notify: false);
    notifyListeners();
    return true;
  }

  Future<bool> deleteConversation(String otherUserId) async {
    if (!backendConnected || !isAuthenticated) return false;
    final saved = await backend.deleteConversation(
        userId: userId, otherUserId: otherUserId);
    if (saved?['ok'] != true) return false;
    messages.removeWhere((item) => item.id == otherUserId);
    // The conversation's local cache must go with it — otherwise the
    // deleted messages would resurrect from the cache on reopen
    // (Vinay, 2026-11-22: messages stay in the app, but a deleted
    // conversation stays deleted).
    await LocalMessageCache.clear(LocalMessageCache.dmKey(userId, otherUserId));
    await refreshInbox(notify: false);
    notifyListeners();
    return true;
  }

  Future<void> signOut() async {
    if (authProvider == 'google') {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
    }

    await _clearPersistedSession();
    // Logout par display cache delete NAHI hota — sirf access band.
    displayCache.unbindSession();
    sessionToken = null;
    BackendApi.sessionToken = null;
    authProvider = null;
    backendConnected = false;
    isAuthenticated = false;
    needsProfileSetup = false;
    authError = null;
    userId = '91000001';
    publicId = '9100001';
    displayName = 'VybeD User';
    userRole = 'user';
    userRoleTag = null;
    avatarKey = null;
    dateOfBirth = null;
    countryCode = '';
    countryName = '';
    flagEmoji = '';
    gender = '';
    bio = '';
    ageChangeCount = 0;
    countryChangeCount = 0;
    genderChangeCount = 0;
    languagePreference.value = 'English';
    messages.clear();
    rooms.clear();
    minimizedRoom = null;
    minimizedRoomResume = null;
    minimizedRoomClose = null;
    minimizedRoomExit = null;
    _pendingRoomExitId = null;
    _pendingRoomExit = null;
    coins = 0;
    diamonds = 120;
    weeklySignInReady = false;
    weeklySignInLoading = false;
    weeklySignInClaimedToday = false;
    weeklySignInDay = 1;
    weeklySignInClaimedThrough = 0;
    weeklySignInLastReward = 0;
    weeklySignInLastClaimedDay = 0;
    weeklySignInError = null;
    idLevel = 0;
    idLevelExp = 0;
    idLevelExpToNext = 10000;
    vipLevel = 0;
    vipExpBalance = 0;
    vipTotalReceivedCoins = 0;
    activeFrameId = null;
    activeFrameAssetKey = null;
    activeVehicleId = null;
    activeCosmetics.clear();
    vipFreeSayHiRemaining = VipPolicy.freeSayHiUses;
    dailyRewardAmount = 0;
    dailyRewardClaimedToday = false;
    dailyRewardEligible = false;
    dailyRewardReady = false;
    dailyRewardClaimedCoins = 0;
    dailyRewardLoading = false;
    welcomePackReady = false;
    welcomePackExpiresAt = null;
    welcomePackSeen = false;
    vipActiveUntil = null;
    customVipId = null;
    vipError = null;
    vipPreferences.clear();
    walletLedger.clear();
    notifyListeners();
  }

  /// Apply a live wallet balance (Mr. Wrong, 2026-12-05). The server
  /// pushes coins/diamonds the instant they change (gift, bet, win,
  /// recharge) — this updates the balance without a wallet fetch.
  void applyWalletUpdate({int? coins, int? diamonds}) {
    var changed = false;
    if (coins != null && coins != this.coins) {
      this.coins = coins;
      changed = true;
    }
    if (diamonds != null && diamonds != this.diamonds) {
      this.diamonds = diamonds;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  Future<void> refreshWallet({bool notify = true}) async {
    final running = _walletInFlight;
    if (running != null) {
      await running;
      if (notify) notifyListeners();
      return;
    }
    final future = _refreshWalletOnce(notify: notify);
    _walletInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_walletInFlight, future)) _walletInFlight = null;
    }
  }

  Future<void> _refreshWalletOnce({bool notify = true}) async {
    debugPrint('[CRASH-PROBE2] wallet fetch start');
    if (!backendConnected) return;
    debugPrint('[CRASH-PROBE2] wallet backend call start');
    final value = await backend.wallet(userId: userId);
    debugPrint('[CRASH-PROBE2] wallet backend call end ok=${value != null}');
    final wallet = value?['wallet'];
    if (wallet is Map) {
      coins = int.tryParse(wallet['coins']?.toString() ?? '') ?? coins;
      diamonds = int.tryParse(wallet['diamonds']?.toString() ?? '') ?? diamonds;
      userRole = wallet['role']?.toString() ?? userRole;
      vipLevel = int.tryParse(wallet['vip_level']?.toString() ?? '') ?? vipLevel;
    }
    final rows = value?['ledger'];
    if (rows is List) {
      walletLedger
        ..clear()
        ..addAll(
          rows
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row)),
        );
    }
    if (notify) notifyListeners();
    debugPrint('[CRASH-PROBE2] wallet fetch end coins=$coins diamonds=$diamonds');
  }

  void _applyWeeklySignInStatus(Map<String, dynamic>? value) {
    if (value?['ok'] != true) {
      weeklySignInReady = false;
      weeklySignInError =
          value?['error']?.toString() ?? 'Weekly sign-in is unavailable.';
      return;
    }
    weeklySignInReady = true;
    weeklySignInError = null;
    weeklySignInDay =
        (int.tryParse(value?['current_day']?.toString() ?? '') ?? 1)
            .clamp(1, 7)
            .toInt();
    weeklySignInClaimedThrough =
        (int.tryParse(value?['claimed_through']?.toString() ?? '') ?? 0)
            .clamp(0, 7)
            .toInt();
    weeklySignInClaimedToday =
        value?['claimed_today'] == true ||
        value?['claimed_today']?.toString() == '1';
  }

  Future<void> refreshWeeklySignIn({bool notify = true}) async {
    // 2026-12-09: NO backendConnected gate — the flag flips false on
    // any single background-poll timeout and then the weekly dialog
    // never becomes ready (it never appeared in the whole re-test).
    // A failed status fetch sets ready=false safely (see below).
    if (!isAuthenticated) {
      weeklySignInReady = false;
      if (notify) notifyListeners();
      return;
    }
    final value = await backend.weeklySignInStatus(userId: userId);
    _applyWeeklySignInStatus(value);
    debugPrint(
      '[CRASH-PROBE] weekly status ready=$weeklySignInReady '
      'claimedToday=$weeklySignInClaimedToday day=$weeklySignInDay',
    );
    if (notify) notifyListeners();
  }

  Future<bool> claimWeeklySignIn() async {
    // 2026-12-09: NO backendConnected gate (same stuck-flag reason) —
    // the claim call itself reports failure, so attempting is safe.
    if (!isAuthenticated ||
        weeklySignInLoading ||
        weeklySignInClaimedToday) {
      return false;
    }
    final requestedDay = weeklySignInDay;
    weeklySignInLoading = true;
    weeklySignInError = null;
    notifyListeners();
    try {
      final value = await backend.claimWeeklySignIn(userId: userId);
      if (value?['ok'] != true) {
        weeklySignInError = switch (value?['error']?.toString()) {
          'already_claimed_today' => 'Today\'s reward is already claimed.',
          _ => 'Weekly sign-in reward could not be claimed.',
        };
        return false;
      }
      weeklySignInLastReward =
          int.tryParse(value?['reward']?.toString() ?? '') ?? 0;
      weeklySignInLastClaimedDay =
          (int.tryParse(value?['receipt_day']?.toString() ?? '') ??
                  int.tryParse(value?['claimed_day']?.toString() ?? '') ??
                  requestedDay)
              .clamp(1, 7)
              .toInt();
      final balance =
          int.tryParse(value?['coin_balance']?.toString() ?? '');
      if (balance != null) coins = balance;
      _applyWeeklySignInStatus(value);
      await refreshWallet(notify: false);
      return true;
    } catch (_) {
      weeklySignInError = 'Weekly sign-in reward could not be claimed.';
      return false;
    } finally {
      weeklySignInLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshCosmetics({bool notify = true}) async {
    // 2026-12-09: NO backendConnected gate (same stuck-flag reason as
    // refreshRooms above) — a failed fetch leaves owned/catalogs
    // untouched, so attempting is always safe.
    final value = await backend.cosmetics(userId: userId);
    final rows = value?['owned'];
    final catalogRows = value?['items'];
    final catalogById = <String, Map<String, dynamic>>{};
    if (catalogRows is List) {
      for (final item in catalogRows.whereType<Map>()) {
        final map = Map<String, dynamic>.from(item);
        final id = map['id']?.toString() ?? '';
        if (id.isNotEmpty) catalogById[id] = map;
      }
    }
    if (rows is List) {
      activeFrameId = null;
      activeFrameAssetKey = null;
      activeVehicleId = null;
      activeCosmetics.clear();
      for (final row in rows.whereType<Map>()) {
        if (row['active'] != true && row['active']?.toString() != '1') {
          continue;
        }
        final kind = row['kind']?.toString() ?? '';
        final itemId = row['item_id']?.toString() ?? '';
        if (kind.isEmpty || itemId.isEmpty) continue;
        activeCosmetics[kind] = itemId;
        if (kind == 'frame') {
          activeFrameId = itemId;
          activeFrameAssetKey =
              catalogById[itemId]?['asset_key']?.toString().trim();
        }
        if (kind == 'vehicle') activeVehicleId = itemId;
      }
    }
    if (notify) notifyListeners();
  }

  Future<void> refreshVip({bool notify = true}) async {
    if (!backendConnected) return;
    final value = await backend.vipStatus(userId: userId);
    final vip = value?['vip'];
    if (vip is Map) {
      vipLevel = int.tryParse(vip['level']?.toString() ?? '') ?? vipLevel;
      vipExpBalance =
          double.tryParse(vip['exp_balance']?.toString() ?? '') ?? vipExpBalance;
      vipTotalReceivedCoins =
          int.tryParse(vip['total_received_coins']?.toString() ?? '') ??
              vipTotalReceivedCoins;
      final activeUntilMs =
          int.tryParse(vip['active_until']?.toString() ?? '');
      vipActiveUntil = activeUntilMs == null || activeUntilMs <= 0
          ? null
          : DateTime.fromMillisecondsSinceEpoch(activeUntilMs);
      // Welcome pack: the trial grant is the effective level only
      // while it is unexpired. A bought VIP level above the grant
      // hides it (grant_source is only present when the grant lifts
      // the level), so the pop-up never shows to a paying VIP.
      final grantExpiresMs =
          int.tryParse(vip['grant_expires_at']?.toString() ?? '');
      welcomePackReady = vip['grant_source']?.toString() ==
              'welcome_pack' &&
          grantExpiresMs != null &&
          grantExpiresMs > DateTime.now().millisecondsSinceEpoch;
      welcomePackExpiresAt = welcomePackReady
          ? DateTime.fromMillisecondsSinceEpoch(grantExpiresMs!)
          : null;
      // Retest fix, 2026-12-10: the 500,000 coins ARE the starting
      // balance, credited once at signup — but the dialog kept
      // re-appearing days later (after an app-data wipe the local
      // "seen" flag was gone and the grant was still unexpired), so it
      // claimed "+500,000 coins added" while the wallet never moved.
      // The pop-up is only for a FRESH grant (granted within 24h).
      // The server sends grant_granted_at; older payloads fall back to
      // expires_at minus the 15-day grant length.
      final grantGrantedMs =
          int.tryParse(vip['grant_granted_at']?.toString() ?? '');
      welcomePackGrantedAt = welcomePackReady
          ? (grantGrantedMs != null && grantGrantedMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(grantGrantedMs)
              : DateTime.fromMillisecondsSinceEpoch(
                  grantExpiresMs! - 15 * 24 * 60 * 60 * 1000,
                ))
          : null;
      customVipId = vip['custom_id']?.toString();
      final prefs = vip['preferences'];
      vipFreeSayHiRemaining = int.tryParse(vip['free_say_hi_remaining']?.toString() ?? '') ?? vipFreeSayHiRemaining;
      if (prefs is Map) {
        vipPreferences
          ..clear()
          ..addEntries(
            prefs.entries.map(
              (entry) => MapEntry(
                entry.key.toString(),
                entry.value == true ||
                    entry.value == 1 ||
                    entry.value.toString() == 'true',
              ),
            ),
          );
      }
    }
    await refreshDailyReward(notify: false);
    if (notify) notifyListeners();
  }

  /// Marks the welcome-pack pop-up as shown for this user, so it
  /// never appears again (the 15-day trial itself keeps running).
  Future<void> markWelcomePackSeen() async {
    welcomePackSeen = true;
    await (await SharedPreferences.getInstance())
        .setBool('dvx.welcome_pack_seen_$userId', true);
    notifyListeners();
  }

  void _applyDailyRewardStatus(Map<String, dynamic>? value) {
    if (value == null) return;
    dailyRewardEligible = value['eligible'] == true;
    dailyRewardAmount =
        int.tryParse(value['amount_coins']?.toString() ?? '') ?? 0;
    dailyRewardClaimedToday = value['claimed_today'] == true;
    dailyRewardClaimedCoins =
        int.tryParse(value['claimed_coins']?.toString() ?? '') ?? 0;
    dailyRewardReady = true;
  }

  Future<void> refreshDailyReward({bool notify = true}) async {
    if (!backendConnected || !isAuthenticated) {
      dailyRewardEligible = false;
      dailyRewardAmount = 0;
      dailyRewardClaimedToday = false;
      dailyRewardReady = false;
      dailyRewardClaimedCoins = 0;
      if (notify) notifyListeners();
      return;
    }
    final value = await backend.vipDailyRewardStatus(userId: userId);
    _applyDailyRewardStatus(value);
    if (notify) notifyListeners();
  }

  Future<bool> claimDailyReward() async {
    if (!backendConnected ||
        !isAuthenticated ||
        dailyRewardLoading ||
        dailyRewardClaimedToday ||
        !dailyRewardEligible) {
      return false;
    }
    dailyRewardLoading = true;
    vipError = null;
    notifyListeners();
    try {
      final value = await backend.claimVipDailyReward(userId: userId);
      if (value?['ok'] != true) {
        vipError = switch (value?['error']?.toString()) {
          'vip_daily_reward_locked' =>
            'Daily rewards unlock at VIP 5.',
          'vip_inactive' => 'Daily rewards need an active VIP.',
          _ => 'Daily reward could not be claimed.',
        };
        return false;
      }
      dailyRewardClaimedCoins =
          int.tryParse(value?['reward']?.toString() ?? '') ?? 0;
      final balance =
          int.tryParse(value?['coin_balance']?.toString() ?? '');
      if (balance != null) coins = balance;
      _applyDailyRewardStatus(value);
      await refreshWallet(notify: false);
      return true;
    } finally {
      dailyRewardLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshIdLevel({bool notify = true}) async {
    if (!backendConnected) return;
    final value = await backend.idLevelStatus(userId: userId);
    final level = value?['level'];
    if (level is Map) {
      idLevel = int.tryParse(level['level']?.toString() ?? '') ?? idLevel;
      idLevelExp = int.tryParse(level['exp']?.toString() ?? '') ?? idLevelExp;
      idLevelExpToNext = int.tryParse(level['exp_to_next']?.toString() ?? '') ?? idLevelExpToNext;
    }
    if (notify) notifyListeners();
  }

  bool vipPreference(String key) => vipPreferences[key] ?? false;

  Future<bool> setVipPreference(String key, bool enabled) async {
    vipError = null;
    if (!backendConnected) {
      vipPreferences[key] = enabled;
      notifyListeners();
      return true;
    }
    final result = await backend.updateVipPreference(
      userId: userId,
      key: key,
      enabled: enabled,
    );
    if (result?['ok'] != true) {
      vipError = cleanErrorMessage(
        result?['error']?.toString(),
        fallback: 'VIP setting could not be saved.',
      );
      notifyListeners();
      return false;
    }
    vipPreferences[key] = enabled;
    notifyListeners();
    return true;
  }

  Future<bool> sendVipSayHi({required String receiverUserId, required String message}) async {
    vipError = null;
    if (!backendConnected || !hasVipPrivilege('free_say_hi')) {
      vipError = 'Active VIP5 is required for Free Say Hi.';
      notifyListeners();
      return false;
    }
    final result = await backend.sendVipSayHi(
      userId: userId,
      receiverUserId: receiverUserId,
      message: message,
    );
    if (result?['ok'] != true) {
      vipError = cleanErrorMessage(
        result?['error']?.toString(),
        fallback: 'Free Say Hi could not be sent.',
      );
      notifyListeners();
      return false;
    }
    final usage = result?['usage'];
    if (usage is Map) {
      vipFreeSayHiRemaining = int.tryParse(usage['remaining']?.toString() ?? '') ?? vipFreeSayHiRemaining;
    }
    await refreshInbox(notify: false);
    notifyListeners();
    return true;
  }

  Future<bool> changeVipUniqueId(String value) async {
    vipError = null;
    final clean = value.trim();
    if (clean.isEmpty) return false;
    if (!backendConnected) {
      customVipId = clean;
      notifyListeners();
      return true;
    }
    final result = await backend.changeVipUniqueId(
      userId: userId,
      customId: clean,
    );
    if (result?['ok'] != true) {
      vipError = cleanErrorMessage(
        result?['error']?.toString(),
        fallback: 'Unique ID could not be changed.',
      );
      notifyListeners();
      return false;
    }
    customVipId = result?['custom_id']?.toString() ?? clean;
    await refreshVip(notify: false);
    notifyListeners();
    return true;
  }

  Future<bool> completeLoginProfile({
    required String name,
    required String dateOfBirthValue,
    String? countryCodeValue,
    String? countryNameValue,
    String? flagEmojiValue,
    String? genderValue,
    String? bioValue,
    String? languageValue,
    Uint8List? avatarBytes,
    String avatarExtension = 'jpg',
    String avatarContentType = 'image/jpeg',
  }) async {
    if (!isAuthenticated || !backendConnected) return false;
    final cleanName = name.trim();
    if (cleanName.isEmpty) return false;

    final nextCountryCode = (countryCodeValue ?? countryCode).trim().toUpperCase();
    final nextCountryName = (countryNameValue ?? countryName).trim();
    final nextFlagEmoji = (flagEmojiValue ?? flagEmoji).trim();
    final nextGender = (genderValue ?? gender).trim().toLowerCase();
    final nextBio = (bioValue ?? bio).trim();
    final requestedLanguage =
        (languageValue ?? languagePreference.value).trim();
    final nextLanguage = darkVibeXIsSupportedLanguage(requestedLanguage)
        ? requestedLanguage
        : 'English';

    final profile = await backend.saveUserProfile(
      userId: userId,
      displayName: cleanName,
      dateOfBirth: dateOfBirthValue.trim(),
      countryCode: nextCountryCode,
      countryName: nextCountryName,
      flagEmoji: nextFlagEmoji,
      gender: nextGender,
      bio: nextBio,
      language: nextLanguage,
    );
    if (profile?['ok'] != true) {
      final code = profile?['error']?.toString() ?? '';
      authError = switch (code) {
        'age_change_limit_reached' =>
          'Age/date of birth can only be changed 3 times.',
        'country_change_limit_reached' =>
          'Country can only be changed 3 times.',
        'gender_change_limit_reached' =>
          'Gender can only be changed 3 times.',
        'profile_change_conflict_retry' =>
          'Profile changed elsewhere. Reopen profile and try again.',
        // Strong security (Vinay, 2026-11-22): the server blocks
        // gaaliyan, porn, political content and other apps' names.
        'content_blocked' =>
          'Name or bio contains a blocked word. Please change it and try again.',
        _ => code.isEmpty
            ? 'Profile details could not be saved.'
            : code.replaceAll('_', ' '),
      };
      notifyListeners();
      return false;
    }

    final returnedUser = profile?['user'];
    final previousCountry = countryCode;
    displayName = cleanName;
    dateOfBirth = dateOfBirthValue.trim();
    countryCode = nextCountryCode;
    countryName = nextCountryName;
    flagEmoji = nextFlagEmoji;
    gender = nextGender;
    bio = nextBio;
    if (returnedUser is Map) {
      dateOfBirth =
          returnedUser['date_of_birth']?.toString() ?? dateOfBirth;
      countryCode =
          returnedUser['country_code']?.toString().trim() ?? countryCode;
      countryName =
          returnedUser['country_name']?.toString().trim() ?? countryName;
      flagEmoji =
          returnedUser['flag_emoji']?.toString().trim() ?? flagEmoji;
      gender =
          returnedUser['gender']?.toString().trim().toLowerCase() ?? gender;
      bio = returnedUser['bio']?.toString().trim() ?? bio;
      ageChangeCount =
          int.tryParse(returnedUser['age_change_count']?.toString() ?? '') ??
              ageChangeCount;
      countryChangeCount =
          int.tryParse(returnedUser['country_change_count']?.toString() ?? '') ??
              countryChangeCount;
      genderChangeCount =
          int.tryParse(returnedUser['gender_change_count']?.toString() ?? '') ??
              genderChangeCount;
    }
    setLanguagePreference(nextLanguage);
    await (await SharedPreferences.getInstance())
        .setString('dvx.language', nextLanguage);

    if (avatarBytes != null && avatarBytes.isNotEmpty) {
      final ext = avatarExtension.toLowerCase() == 'jpeg'
          ? 'jpg'
          : avatarExtension.toLowerCase();
      // A DP goes to the PRIVATE bucket (users/<userId>/dp/...), not
      // the public one. When the user changes their DP, the Worker
      // deletes the old file from R2 at once (/api/users/avatar).
      final key = await backend.uploadUserFile(
        key: 'users/$userId/dp/${DateTime.now().microsecondsSinceEpoch}.$ext',
        bytes: avatarBytes,
        contentType: avatarContentType,
      );
      if (key != null &&
          await backend.setUserAvatar(userId: userId, avatarKey: key)) {
        avatarKey = key;
      }
    }

    authError = null;
    needsProfileSetup = false;
    await _persistSession();
    if (previousCountry != countryCode) {
      await refreshRooms(notify: false);
    }
    notifyListeners();
    return true;
  }

  void setLanguagePreference(String value) {
    final normalized = value.trim();
    languagePreference.value =
        darkVibeXIsSupportedLanguage(normalized) ? normalized : 'English';
  }

  Future<void> saveLoginLanguagePreference(String value) async {
    final normalized = value.trim();
    if (!darkVibeXIsSupportedLanguage(normalized)) return;
    _loginLanguageSelected = true;
    setLanguagePreference(normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dvx.language', normalized);
    notifyListeners();
  }

  Future<bool> saveLanguagePreference(String value) async {
    final normalized = value.trim();
    if (!darkVibeXIsSupportedLanguage(normalized)) return false;
    // Apply locally first: language changes must never wait for a network round-trip.
    setLanguagePreference(normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dvx.language', normalized);
    notifyListeners();

    // The signed-in user's preference is synced independently to their account.
    // A temporary network failure must not roll back the live UI selection.
    if (!isAuthenticated || !backendConnected) return true;
    try {
      final result = await backend.setUserLanguage(
        userId: userId,
        language: normalized,
      );
      if (result?['ok'] == true) {
        authError = null;
        return true;
      }
      authError = cleanErrorMessage(
        result?['error']?.toString(),
        fallback:
            'Language is active on this device; account sync will retry later.',
      );
      notifyListeners();
      return false;
    } catch (error) {
      debugPrint('VybeD language preference sync failed: $error');
      authError = 'Language is active on this device; account sync is temporarily unavailable.';
      notifyListeners();
      return false;
    }
  }

  void setAvatarKey(String? key) {
    avatarKey = key;
    notifyListeners();
  }

  void setRoomAvatarKey(String roomId, String key) {
    final index = rooms.indexWhere((room) => room.id == roomId);
    if (index < 0) return;
    final room = rooms[index];
    rooms[index] = RoomSummary(
      id: room.id, displayId: room.displayId,
      name: room.name, ownerName: room.ownerName,
      ownerUserId: room.ownerUserId, online: room.online,
      seatCount: room.seatCount, avatarKey: key, partyMode: room.partyMode,
      roomMode: room.roomMode, vipOnlyLevel: room.vipOnlyLevel,
      pinPosition: room.pinPosition, giftToday: room.giftToday,
    );
    notifyListeners();
  }

  String get _ownedRoomCacheKey => 'vybed.owned_room.$userId';

  Future<RoomSummary?> _readOwnedRoomCache() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_ownedRoomCacheKey)?.trim() ?? '';
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final id = decoded['id']?.toString().trim() ?? '';
      final ownerId = decoded['ownerUserId']?.toString().trim() ?? '';
      if (id.isEmpty || ownerId != userId) return null;
      return RoomSummary(
        id: id,
        displayId: decoded['displayId']?.toString(),
        name: decoded['name']?.toString() ?? 'My Room',
        ownerName: decoded['ownerName']?.toString() ?? displayName,
        ownerUserId: ownerId,
        online: int.tryParse(decoded['online']?.toString() ?? '') ?? 0,
        seatCount: int.tryParse(decoded['seatCount']?.toString() ?? '') ?? 12,
        avatarKey: decoded['avatarKey']?.toString(),
        partyMode: decoded['partyMode']?.toString() ?? 'Friends-making Party',
        roomMode: decoded['roomMode']?.toString() ?? 'voice',
        vipOnlyLevel: int.tryParse(decoded['vipOnlyLevel']?.toString() ?? '') ?? 0,
        pinPosition: int.tryParse(decoded['pinPosition']?.toString() ?? ''),
        giftToday: int.tryParse(decoded['giftToday']?.toString() ?? '') ?? 0,
      );
    } catch (_) {
      await preferences.remove(_ownedRoomCacheKey);
      return null;
    }
  }

  Future<void> _writeOwnedRoomCache(RoomSummary room) async {
    if (room.id.trim().isEmpty || room.ownerUserId != userId) return;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _ownedRoomCacheKey,
      jsonEncode(<String, Object?>{
        'id': room.id,
        'displayId': room.displayId,
        'name': room.name,
        'ownerName': room.ownerName,
        'ownerUserId': room.ownerUserId,
        'online': room.online,
        'seatCount': room.seatCount,
        'avatarKey': room.avatarKey,
        'partyMode': room.partyMode,
        'roomMode': room.roomMode,
        'vipOnlyLevel': room.vipOnlyLevel,
        'pinPosition': room.pinPosition,
        'giftToday': room.giftToday,
      }),
    );
  }

  /// Party list phone cache (2026-12-15): cold start par pichhli list
  /// turant dikhegi, server fresh list aakar overwrite kar degi.
  /// Sirf public room info hai -- coins/token kabhi nahi.
  Future<void> _loadCachedRooms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_roomsCacheKey)?.trim() ?? '';
      if (raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final cached = <RoomSummary>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final id = item['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        cached.add(RoomSummary(
          id: id,
          displayId: item['displayId']?.toString(),
          name: item['name']?.toString() ?? 'Room',
          ownerName: item['ownerName']?.toString() ?? '',
          ownerUserId: item['ownerUserId']?.toString() ?? '',
          online: int.tryParse(item['online']?.toString() ?? '') ?? 0,
          seatCount: int.tryParse(item['seatCount']?.toString() ?? '') ?? 12,
          avatarKey: item['avatarKey']?.toString(),
          partyMode: item['partyMode']?.toString() ?? 'Friends-making Party',
          roomMode: item['roomMode']?.toString() ?? 'voice',
          vipOnlyLevel:
              int.tryParse(item['vipOnlyLevel']?.toString() ?? '') ?? 0,
          pinPosition: int.tryParse(item['pinPosition']?.toString() ?? ''),
          giftToday: int.tryParse(item['giftToday']?.toString() ?? '') ?? 0,
        ));
      }
      if (cached.isNotEmpty && rooms.isEmpty) {
        rooms
          ..clear()
          ..addAll(cached);
      }
    } catch (_) {
      // Cache best-effort hai; startup isse kabhi nahi rukta.
    }
  }

  Future<void> _saveCachedRooms() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _roomsCacheKey,
        jsonEncode(<Map<String, Object?>>[
          for (final room in rooms.take(60))
            <String, Object?>{
              'id': room.id,
              'displayId': room.displayId,
              'name': room.name,
              'ownerName': room.ownerName,
              'ownerUserId': room.ownerUserId,
              'online': room.online,
              'seatCount': room.seatCount,
              'avatarKey': room.avatarKey,
              'partyMode': room.partyMode,
              'roomMode': room.roomMode,
              'vipOnlyLevel': room.vipOnlyLevel,
              'pinPosition': room.pinPosition,
              'giftToday': room.giftToday,
            },
        ]),
      );
    } catch (_) {}
  }

  Future<void> _replaceRoomsFromRemote(List<Map<String, dynamic>> rows) async {
    final cachedOwnedRoom = await _readOwnedRoomCache();
    final byId = <String, RoomSummary>{};
    for (final row in rows) {
      final room = RoomSummary(
        id: row['id']?.toString() ?? '',
        displayId: row['display_id']?.toString(),
        name: row['name']?.toString() ?? 'Room',
        ownerName: row['owner_name']?.toString() ?? '',
        ownerUserId: row['owner_user_id']?.toString() ?? '',
        online: int.tryParse(row['online']?.toString() ?? '') ?? 0,
        seatCount: int.tryParse(row['seat_count']?.toString() ?? '') ?? 12,
        avatarKey: row['avatar_key']?.toString(),
        partyMode: row['party_mode']?.toString() ?? 'Friends-making Party',
        roomMode: row['room_mode']?.toString() ?? 'voice',
        vipOnlyLevel: int.tryParse(row['vip_only']?.toString() ?? '') ?? 0,
        pinPosition: int.tryParse(row['pin_position']?.toString() ?? ''),
        giftToday: int.tryParse(row['gift_today']?.toString() ?? '') ?? 0,
      );
      // B3 (2026-12-09): zero-online rows are kept, not dropped — the
      // server lists a room as long as it has any member, and its
      // online count is just stale between polls. Dropping them here
      // is what turned Party/Discover into "0 rooms".
      if (room.id.isEmpty) {
        continue;
      }
      byId[room.id] = room;
    }
    final hasOwnedRoom = byId.values.any((room) => room.ownerUserId == userId);
    if (!hasOwnedRoom && cachedOwnedRoom != null) {
      byId[cachedOwnedRoom.id] = cachedOwnedRoom;
    }
    rooms
      ..clear()
      ..addAll(byId.values);
    for (final room in rooms) {
      if (room.ownerUserId == userId) {
        await _writeOwnedRoomCache(room);
        break;
      }
    }
    unawaited(_saveCachedRooms());
  }

  Future<RoomSummary> createRoom(
    String name, {
    int seatCount = 12,
    String partyMode = 'Friends-making Party',
    String roomMode = 'voice',
    int vipOnly = 0,
  }) async {
    final cleanName = name.trim().isEmpty ? 'New Room' : name.trim();
    final allowedSeats =
        seatCount.clamp(8, VipPolicy.maxRoomSeats(vipLevel)).toInt();
    // NO backendConnected gate (2026-12-14): ek slow rooms-list poll
    // (13-17s, app timeout 15s) flag false kar deta tha aur create
    // POST server tak jata hi nahi tha — sheet band, room nahi.
    // refreshRooms/inbox wala hi rule: hamesha try karo, server ka
    // asal jawab/error neeche map hota hai.
    final result = await backend.createRoomResult(
      ownerUserId: userId,
      ownerName: displayName,
      name: cleanName,
      seatCount: allowedSeats,
      partyMode: partyMode,
      roomMode: roomMode,
      vipOnly: vipOnly,
    );
    final roomId = result?['room_id']?.toString() ?? '';
    if (roomId.isEmpty) {
      final code = result?['error']?.toString().trim() ?? '';
      final message = switch (code) {
        'unauthorized' || 'forbidden' =>
          'Your login session expired. Sign in again and create the room.',
        'room_creation_disabled' =>
          'Room creation is disabled on the server.',
        'invalid_seat_count' =>
          'Choose a room size between 8 and 42 seats.',
        'invalid_create_room_mode' =>
          'Choose Voice Room, Game Room or Live Room.',
        'owner_and_name_required' || 'room_name_required' =>
          'Room name is required.',
        'room_banned' =>
          'This room is banned and cannot be opened.',
        'invalid_room' =>
          'A room ID could not be allocated. Please try again.',
        'country_required_for_room' =>
          'Select your country before creating a room.',
        'room_create_storage_failed' =>
          'Room storage could not save the room. The server is being repaired.',
        'vip_only_requires_vip10' =>
          'VIP10 is required to make a VIP-only room.',
        'invalid_vip_only' =>
          'Choose Everyone, VIP 1+ or VIP 5+ for this room.',
        'room_id_taken' || 'room_id_unavailable' =>
          'A room ID could not be allocated. Please try again.',
        'user_banned' || 'user_suspended' =>
          'This account cannot create a room right now.',
        _ => code.isEmpty
            ? 'The server did not return a room ID. Please try again.'
            : 'The server could not create this room ($code).',
      };
      throw StateError(message);
    }

    final resolvedName = result?['name']?.toString().trim();
    final resolvedSeatCount =
        int.tryParse(result?['seat_count']?.toString() ?? '');
    final resolvedOnline =
        int.tryParse(result?['online']?.toString() ?? '');
    final room = RoomSummary(
      id: roomId,
      displayId: result?['display_id']?.toString() ?? publicId,
      name: resolvedName?.isNotEmpty == true ? resolvedName! : cleanName,
      ownerName: displayName,
      ownerUserId: userId,
      online: resolvedOnline ?? (result?['existing'] == true ? 0 : 1),
      seatCount: resolvedSeatCount ?? allowedSeats,
      partyMode: result?['party_mode']?.toString() ?? partyMode,
      roomMode: result?['room_mode']?.toString() ?? roomMode,
      vipOnlyLevel:
          int.tryParse(result?['vip_only']?.toString() ?? '') ?? vipOnly,
    );
    final existingIndex = rooms.indexWhere(
      (existing) => existing.id == room.id || existing.ownerUserId == userId,
    );
    if (existingIndex >= 0) {
      rooms[existingIndex] = room;
    } else {
      rooms.insert(0, room);
    }
    await _writeOwnedRoomCache(room);
    notifyListeners();
    return room;
  }

  bool spendCoins(int amount) {
    if (amount <= 0 || amount > coins) return false;
    coins -= amount;
    notifyListeners();
    return true;
  }

  void addCoins(int amount) {
    if (amount <= 0) return;
    coins += amount;
    notifyListeners();
  }

  void addDiamonds(int amount) {
    if (amount <= 0) return;
    diamonds += amount;
    notifyListeners();
  }

  void setCoinBalance(int value) {
    if (value < 0) return;
    coins = value;
    notifyListeners();
  }

  void setDiamondBalance(int value) {
    if (value < 0) return;
    diamonds = value;
    notifyListeners();
  }
}
