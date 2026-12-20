import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../core/hidden_url.dart';
import 'display_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BackendApi {
  const BackendApi();

  /// This build serves exactly one app; every request carries it so the
  /// backend can never mix one app's data into another (2026-12-12).
  static const String appId = DisplayCache.appId;

  /// Idempotency key (Wallet audit H1, 2026-11-22): one key per money
  /// attempt, so a retried transfer / gift send returns the original
  /// result instead of moving the money twice. Generated per call;
  /// callers that add their own retry must pass the SAME key again.
  static String idempotencyKey() =>
      '${DateTime.now().millisecondsSinceEpoch}-'
      '${math.Random().nextInt(1 << 32)}-${math.Random().nextInt(1 << 32)}';

  static final RegExp _moneyPath = RegExp(
    r'(gift|transfer|bet|purchase|claim|red-envelope|lucky-pouch|'
    r'weekly-signin|daily-reward|withdraw|exchange|offer|play/verify|'
    r'wallet|convert|lucky-game|rocket|lamp|tasks)',
  );

  static String? sessionToken;
  static String? deviceKey;

  /// Fired whenever the transport proves the server reachable (true) or
  /// unreachable (false). AppState subscribes so `backendConnected`
  /// flips the moment the network drops mid-session, instead of only
  /// at login/sign-out. Only called when the value actually changes is
  /// the subscriber's job; this just reports what _json observed.
  static void Function(bool connected)? onConnectivityChanged;

  /// Fired when the server rejects the saved session as an old
  /// session (401 session_relogin_required): the user must sign
  /// in again with Google. AppState clears the session and
  /// routes to the Google login screen with a clear message.
  static void Function()? onReloginRequired;

  /// Ghost2 app-problem hook (2026-12-19): slow request / gift rukna
  /// yahan se CrashReporter ko jata hai, sirf apne GCloud backend
  /// route par. Report wale route khud isme nahi aate, warna report
  /// ki report banti rahegi.
  static void Function({
    required String type,
    required String route,
    int? durationMs,
    String? errorCode,
    String? giftId,
    String? roomId,
  })? onProblem;

  static String problemRoute(String path) {
    final clean = path.split('?').first;
    return clean.split('/').map((part) {
      return part.length > 24 ? ':id' : part;
    }).join('/');
  }

  static bool isReloginBody(Map<String, dynamic> body) =>
      body['error']?.toString() == 'session_relogin_required' ||
      body['relogin_required'] == true;

  /// One shared client for every request (full-app audit 2026-11-20):
  /// a fresh HttpClient + TLS handshake per call churned a connection
  /// on every 4s/5s/8s poll. Created lazily so tests that never hit
  /// the network never open one.
  /// `connectionTimeout` (bug fix, 2026-12-09) bounds the connect phase
  /// (DNS + TCP + TLS); the response wait is bounded by the `.timeout()`
  /// calls inside [_json], so no request can hang forever.
  static HttpClient? _sharedClient;
  static HttpClient get _client {
    var client = _sharedClient;
    if (client == null) {
      client = HttpClient();
      try {
        // Bounds the connect phase (DNS + TCP + TLS).
        client.connectionTimeout = _defaultRequestTimeout;
      } catch (_) {
        // Test fakes installed via HttpOverrides may not implement the
        // setter; the per-request .timeout() calls in _json still bound
        // every request, so the client stays usable.
      }
      _sharedClient = client;
    }
    return client;
  }

  /// Per-request timeout (bug fix, 2026-12-09): `_json` had no timeout,
  /// so a stalled request hung forever — frozen spinner / dead tap with
  /// no error (profile ~20s, task ~16s, Me-tab profile never loading).
  /// 15s covers slow mobile connections. Callers that need a tighter
  /// bound pass [timeout] to [_json].
  static const Duration _defaultRequestTimeout = Duration(seconds: 15);

  /// Last-good server gift catalog (gift fix, 2026-12-07): when the
  /// catalog fetch fails, return the last list the server gave us, so the
  /// Gift Box never flips to the stale local list or goes empty.
  static List<Map<String, dynamic>> _lastGoodCatalog = [];

  /// Last server error string for the gift-catalog fetch (2026-12-09):
  /// a failed fetch used to vanish silently and the gift box just
  /// showed "No gifts available". Screens read this to show the real
  /// error + Retry instead of an empty state.
  static String? lastCatalogError;

  /// Same, for the activity feed (2026-12-09).
  static String? lastActivityError;


  // The backend address is stored in fragments (see hidden_url.dart)
  // so it never appears as a readable URL anywhere in the app. It is
  // assembled and decoded only at runtime. A build-time
  // --dart-define VYBED_API_ORIGIN overrides it.
  static const String _envOrigin = String.fromEnvironment(
    'VYBED_API_ORIGIN',
    defaultValue: '',
  );

  static String get origin => _envOrigin.isNotEmpty
      ? _envOrigin
      : decodeHidden(kHiddenApiOriginFragments);

  bool get configured => origin.trim().isNotEmpty;

  Map<String, String> get fileHeaders {
    final bearer = sessionToken;
    final headers = <String, String>{};
    if (bearer != null && bearer.trim().isNotEmpty) {
      headers[HttpHeaders.authorizationHeader] = 'Bearer ${bearer.trim()}';
    }
    final device = deviceKey?.trim() ?? '';
    if (device.isNotEmpty) headers['x-device-id'] = device;
    headers['x-app-id'] = appId;
    return headers;
  }

  Future<Map<String, dynamic>?> _json(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? authToken,
    bool returnErrorBody = false,
    Duration? timeout,
    String? idempotencyKeyOverride,
  }) async {
    final startedAt = DateTime.now();
    final result = await _jsonOnce(
      method,
      path,
      body: body,
      authToken: authToken,
      returnErrorBody: returnErrorBody,
      timeout: timeout,
      idempotencyKeyOverride: idempotencyKeyOverride,
    );
    final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
    if (elapsed >= 3000 &&
        !path.startsWith('/api/ghost2/') &&
        !path.startsWith('/api/crash-report')) {
      onProblem?.call(
        type: 'slow_request',
        route: problemRoute(path),
        durationMs: elapsed,
        errorCode: result == null ? 'no_response' : '',
      );
    }
    return result;
  }

  Future<Map<String, dynamic>?> _jsonOnce(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? authToken,
    bool returnErrorBody = false,
    Duration? timeout,
    String? idempotencyKeyOverride,
  }) async {
    // Money requests always carry an idempotency_key (2026-12-12): a
    // retried gift/bet/purchase/claim returns the original result
    // instead of moving money twice. Callers retrying one user action
    // pass the SAME key via idempotencyKeyOverride / body; otherwise
    // one key per attempt is generated here, centrally.
    if (method == 'POST' && body != null && body['idempotency_key'] == null
        && _moneyPath.hasMatch(path)) {
      body = <String, dynamic>{
        ...body,
        'idempotency_key': idempotencyKeyOverride ?? idempotencyKey(),
      };
    }
    if (!configured) return null;
    // Transport failures return null instead of throwing (full-app
    // audit 2026-11-20): every poller and action handler calls _json,
    // and a SocketException mid-session used to escape as an unhandled
    // async error every tick. Callers already treat null as "no data /
    // not ok", so this is the single-point fix. A received HTTP
    // response (any status) proves the server is reachable.
    final client = _client;
    // Timeout (bug fix, 2026-12-09): a stalled request used to hang
    // forever. A timeout is a transport failure like the others below,
    // so it returns null (callers already treat null as "no data") and
    // reports unreachable — it never escapes as an unhandled async
    // error into the pollers that call _json every few seconds.
    final effectiveTimeout = timeout ?? _defaultRequestTimeout;
    try {
      final uri = Uri.parse('$origin$path');
      final request = switch (method) {
        'GET' => await client.getUrl(uri),
        'POST' => await client.postUrl(uri),
        'PUT' => await client.putUrl(uri),
        _ => await client.openUrl(method, uri),
      };
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set('x-app-id', appId);
      final device = deviceKey?.trim() ?? '';
      if (device.isNotEmpty) request.headers.set('x-device-id', device);
      final bearer = authToken ?? sessionToken;
      if (bearer != null && bearer.trim().isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${bearer.trim()}');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(effectiveTimeout);
      onConnectivityChanged?.call(true);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(effectiveTimeout);
      if (text.trim().isEmpty) {
        if (response.statusCode < 200 || response.statusCode >= 300) {
          // 2026-12-09 (#21): an empty error body used to fail silently
          // (no log line at all), so a runtime-killed request looked
          // exactly like "no data" in every screen.
          debugPrint(
              'BackendApi $method $path -> ${response.statusCode} <empty body>');
        }
        return response.statusCode >= 200 && response.statusCode < 300
            ? <String, dynamic>{'ok': true}
            : null;
      }
      Map<String, dynamic>? value;
      try {
        final decoded = jsonDecode(text);
        value = decoded is Map<String, dynamic> ? decoded : null;
      } on FormatException {
        // 2026-12-09 (#21): a non-JSON error body (e.g. a runtime-level
        // Cloudflare error page when the Worker is killed) used to fail
        // silently. Log the status + a snippet so the cause is visible.
        final snippet = text.length > 120 ? text.substring(0, 120) : text;
        debugPrint(
            'BackendApi $method $path -> ${response.statusCode} <non-json body> $snippet');
        return null;
      }
      if (value == null) return null;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // 2026-12-09: the server's error string used to be thrown away
        // here, so a 401/403/400 read exactly like "no data" in every
        // screen (empty gift box, empty activity, empty themes).
        // Retest-3 fix, 2026-12-10: 131x bare `-> 503` (empty error)
        // could not be diagnosed — the 503 body was a JSON map with NO
        // `error` field (a platform-level 503, not Worker code). Log
        // the raw body snippet in that case so the next retest can
        // name the cause instead of guessing.
        final errorText = value['error']?.toString() ?? '';
        if (errorText.isEmpty) {
          final snippet = text.length > 200 ? text.substring(0, 200) : text;
          debugPrint(
              'BackendApi $method $path -> ${response.statusCode} <no error field> $snippet');
        } else {
          debugPrint(
              'BackendApi $method $path -> ${response.statusCode} $errorText');
        }
        if (isReloginBody(value)) onReloginRequired?.call();
        return returnErrorBody ? value : null;
      }
      return value;
    } on SocketException {
      onConnectivityChanged?.call(false);
      return null;
    } on HttpException {
      onConnectivityChanged?.call(false);
      return null;
    } on HandshakeException {
      onConnectivityChanged?.call(false);
      return null;
    } on TimeoutException {
      onConnectivityChanged?.call(false);
      return null;
    }
  }

  /// True when [key] is a private user-info file key
  /// (users/<userId>/<id-number|dp|sms|misc>/<file>) — it lives in the
  /// private bucket and must never be fetched from /api/files.
  static bool isPrivateUserFileKey(String key) =>
      RegExp(r'^users/[^/]+/(id-number|dp|sms|misc)/[^/]+$')
          .hasMatch(key.trim());

  /// Public catalog media prefixes served from GCloud (2026-12-13
  /// raat): the backend /cdn route serves these GCS-first and mirrors
  /// on miss, so gift/custom/banner media never loads direct from
  /// Cloudflare. Permanent data stays on R2 (final design).
  static const List<String> cdnFilePrefixes = <String>[
    'gifts/',
    'custom-gifts/',
    'custom-assets/',
    'banners/',
    'room-themes/',
  ];

  static bool isCdnFileKey(String key) {
    final String trimmed = key.trim();
    return cdnFilePrefixes.any(trimmed.startsWith);
  }

  /// URL for any file key. Private user-info keys (a DP in the private
  /// bucket, an ID document, ...) go through the authenticated
  /// /api/user-files route; public catalog media (gifts, custom
  /// gifts/assets, banners, room themes) goes through the GCloud
  /// /cdn route; everything else (user avatars, room covers, message
  /// images — privacy/auth rules live server-side) keeps using
  /// /api/files on the GCloud backend origin. All avatar displays
  /// call this one method, so a DP that moved to the private bucket
  /// keeps showing everywhere without touching the 29 display sites.
  String fileUrl(String key) {
    if (isPrivateUserFileKey(key)) return userFileUrl(key);
    final String trimmed = key.trim();
    if (isCdnFileKey(trimmed)) return '$origin/cdn/$trimmed';
    return '$origin/api/files?key=${Uri.encodeQueryComponent(key)}';
  }

  /// Public asset bucket base (GCloud, 2026-12-13): catalog art
  /// lives here under the same keys as the permanent store.
  static String get assetBase => decodeHidden(kHiddenAssetBaseFragments);

  /// Small tile thumbnail for a gift image (2026-12-14): the catalog
  /// art is a ~2MB PNG, so a first gift-box open stayed blank for
  /// about a minute while ten tiles downloaded. Tiles load the
  /// 256px WebP thumb (~30KB) straight from the public asset
  /// bucket instead of through the backend proxy (the proxy made
  /// every tile wait on one backend instance, so a fresh gift box
  /// stayed blank for over a minute on the emulator check);
  /// callers fall back to the full-size fileUrl when no thumb
  /// exists (new uploads). No auth header may go to the bucket:
  /// the media cache strips it for that host.
  String giftThumbUrl(String assetKey) {
    final key = assetKey.trim();
    final lower = key.toLowerCase();
    final isImage = lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp');
    if (!key.startsWith('gifts/') || key.startsWith('gifts/thumb/') || !isImage) {
      return fileUrl(key);
    }
    final dot = key.lastIndexOf('.');
    return '$assetBase/gifts/thumb/${key.substring(6, dot)}.webp';
  }

  /// URL of a private user-ID file (bucket "darkvibex-id-info"). The
  /// file is served ONLY through the Worker with the user's session —
  /// there is no public R2 URL for it. [key] must be the user's own
  /// user-info key (users/<userId>/<id-number|dp|sms|misc>/<file>).
  String userFileUrl(String key) => '$origin/api/user-files?key=${Uri.encodeQueryComponent(key)}';

  /// Uploads one user-info file (ID number document, ID DP, SMS file,
  /// or anything else) to the PRIVATE bucket. Mirrors [uploadImage]
  /// but targets /api/user-files; the Worker only accepts the caller's
  /// own users/<userId>/<category>/<file> keys. Returns the stored key
  /// or null on failure.
  Future<String?> uploadUserFile({required String key, required Uint8List bytes, required String contentType}) async {
    final maxBytes = contentType == 'video/mp4' ? 20 * 1024 * 1024 : 5 * 1024 * 1024;
    if (!configured || sessionToken == null || bytes.isEmpty || bytes.length > maxBytes) return null;
    final client = _client;
    try {
      final request = await client.putUrl(Uri.parse('$origin/api/user-files'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${sessionToken!.trim()}');
      final device = deviceKey?.trim() ?? '';
      if (device.isNotEmpty) request.headers.set('x-device-id', device);
      request.headers.set('x-app-id', appId);
      request.headers.set('x-file-key', key);
      request.headers.contentType = ContentType.parse(contentType);
      request.add(bytes);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final value = jsonDecode(text);
      return value is Map<String, dynamic> ? value['key']?.toString() : null;
    } catch (_) { return null; }
  }

  Future<String?> uploadImage({required String key, required Uint8List bytes, required String contentType}) async {
    final maxBytes = contentType == 'video/mp4' ? 20 * 1024 * 1024 : 5 * 1024 * 1024;
    if (!configured || sessionToken == null || bytes.isEmpty || bytes.length > maxBytes) return null;
    final client = _client;
    try {
      final request = await client.putUrl(Uri.parse('$origin/api/files'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${sessionToken!.trim()}');
      final device = deviceKey?.trim() ?? '';
      if (device.isNotEmpty) request.headers.set('x-device-id', device);
      request.headers.set('x-app-id', appId);
      request.headers.set('x-file-key', key);
      request.headers.contentType = ContentType.parse(contentType);
      request.add(bytes);
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final value = jsonDecode(text);
      return value is Map<String, dynamic> ? value['key']?.toString() : null;
    } catch (_) { return null; }
  }

  Future<Map<String, dynamic>?> saveUserProfile({
    required String userId,
    required String displayName,
    required String dateOfBirth,
    String countryCode = '',
    String countryName = '',
    String flagEmoji = '',
    String gender = '',
    String bio = '',
    String language = '',
  }) =>
      _json(
        'POST',
        '/api/users/profile',
        body: <String, dynamic>{
          'user_id': userId,
          'display_name': displayName,
          'date_of_birth': dateOfBirth,
          if (countryCode.trim().isNotEmpty) 'country_code': countryCode.trim(),
          if (countryName.trim().isNotEmpty) 'country_name': countryName.trim(),
          if (flagEmoji.trim().isNotEmpty) 'flag_emoji': flagEmoji.trim(),
          if (gender.trim().isNotEmpty) 'gender': gender.trim(),
          'bio': bio.trim(),
          if (language.trim().isNotEmpty) 'language': language.trim(),
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> setUserLanguage({
    required String userId,
    required String language,
  }) =>
      _json(
        'POST',
        '/api/users/language',
        body: <String, dynamic>{
          'user_id': userId,
          'language': language,
        },
        returnErrorBody: true,
      );

  Future<bool> setUserAvatar({required String userId, required String avatarKey}) async {
    final value = await _json('POST', '/api/users/avatar', body: {'user_id': userId, 'avatar_key': avatarKey});
    return value?['ok'] == true;
  }

  Future<bool> setRoomAvatar({required String roomId, required String userId, required String avatarKey}) async {
    final value = await _json('POST', '/api/rooms/${Uri.encodeComponent(roomId)}/avatar', body: {'user_id': userId, 'avatar_key': avatarKey});
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> health() =>
      _json('GET', '/health');

  /// Returns the GCloud bucket URL of an H5 page (the backend
  /// /api/h5-sign route answers with the bucket URL since
  /// 2026-12-13 raat; H5 pages load from the bucket directly, so
  /// the app itself no longer calls this — kept for the store H5
  /// asset-base shape). Returns the URL, or null on failure.
  Future<String?> signH5Page({required String key}) async {
    final value = await _json(
      'GET',
      '/api/h5-sign?key=${Uri.encodeQueryComponent(key)}',
    );
    final url = value?['url']?.toString().trim() ?? '';
    return url.isEmpty ? null : url;
  }

  Future<Map<String, dynamic>?> googleAuthConfig() =>
      _json('GET', '/api/auth/config');

  Future<Map<String, dynamic>?> userProfile({
    required String userId,
    bool recordVisit = true,
  }) =>
      _json(
        'GET',
        '/api/users/${Uri.encodeComponent(userId)}${recordVisit ? '' : '?record_visit=0'}',
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> profileVisitors({required String userId}) async {
    final summary = await profileVisitorsSummary(userId: userId);
    return summary['visitors'] as List<Map<String, dynamic>>;
  }

  /// Visitors list (last 50) plus the ever-increasing total visits counter
  /// (Mr. Wrong, 2026-12-05): the tile count keeps growing forever.
  Future<Map<String, dynamic>> profileVisitorsSummary({required String userId}) async {
    final value = await _json('GET', '/api/users/${Uri.encodeComponent(userId)}/visitors');
    final rows = value?['visitors'];
    final visitors = rows is List
        ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
        : const <Map<String, dynamic>>[];
    final total = value?['total'] is num ? (value!['total'] as num).toInt() : 0;
    return <String, dynamic>{'visitors': visitors, 'total': total};
  }

  Future<List<Map<String, dynamic>>> vipSupportTickets({required String userId}) async {
    final value = await _json('GET', '/api/vip/${Uri.encodeComponent(userId)}/support-tickets');
    final rows = value?['tickets'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<String?> createVipSupportTicket({required String userId, required String subject, required String message}) async {
    final value = await _json('POST', '/api/vip/${Uri.encodeComponent(userId)}/support-tickets', body: {'subject': subject, 'message': message});
    return value?['ticket_id']?.toString();
  }

  Future<Map<String, dynamic>?> vipSupportTicket({required String userId, required String ticketId}) =>
      _json('GET', '/api/vip/${Uri.encodeComponent(userId)}/support-tickets/${Uri.encodeComponent(ticketId)}');

  Future<bool> replyVipSupportTicket({required String userId, required String ticketId, required String message}) async {
    final value = await _json('POST', '/api/vip/${Uri.encodeComponent(userId)}/support-tickets/${Uri.encodeComponent(ticketId)}/reply', body: {'message': message});
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> refreshSession({required String token}) =>
      _json(
        'POST',
        '/api/session/refresh',
        authToken: token,
        body: const <String, dynamic>{},
        returnErrorBody: true,
        // Speed (2026-12-15): background verify hai, 15s latka nahi.
        timeout: const Duration(seconds: 8),
      );

  Future<Map<String, dynamic>?> startGoogleSession({
    required String idToken,
  }) =>
      _json(
        'POST',
        '/api/session/google',
        body: <String, dynamic>{
          'id_token': idToken,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> bindGoogleIdentity({
    required String idToken,
  }) =>
      _json(
        'POST',
        '/api/account/bind-google',
        body: <String, dynamic>{'id_token': idToken},
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> roomLuckyPouch({required String roomId}) =>
      _json('GET', '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-pouch');

  Future<Map<String, dynamic>?> createRoomLuckyPouch({
    required String roomId,
    required String userId,
    required int totalCoins,
    required int slots,
    required String requestId,
  }) =>
      _json('POST', '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-pouch', body: {
        'user_id': userId, 'total_coins': totalCoins, 'slots': slots, 'request_id': requestId,
      });

  Future<Map<String, dynamic>?> claimRoomLuckyPouch({
    required String roomId,
    required String userId,
  }) =>
      _json('POST', '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-pouch/claim', body: {
        'user_id': userId,
      });

  // Room BGM broadcast (VybeD, 2026-12-04). The Worker only shares the
  // "now playing" metadata; songs stay LOCAL on each phone (never
  // uploaded, never in R2). Broadcast a song (seat users only), get
  // the room's now-playing state, stop the broadcast.
  Future<Map<String, dynamic>?> getRoomBgm({required String roomId}) =>
      _json('GET', '/api/rooms/${Uri.encodeComponent(roomId)}/bgm');

  Future<Map<String, dynamic>?> broadcastRoomBgm({
    required String roomId,
    required String songTitle,
    required String singer,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/bgm',
        body: <String, dynamic>{'song_title': songTitle, 'singer': singer},
      );

  Future<Map<String, dynamic>?> stopRoomBgm({required String roomId}) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/bgm/stop',
      );

  // Lucky Number MULTIPLAYER game (VybeD design, 2026-12-04).
  // Create (owner/admin), get current game, join a seat, cancel,
  // start (wallet re-check + cut coins), draw your number.
  Future<Map<String, dynamic>?> createLuckyGame({
    required String roomId,
    required int price,
    required String range,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-game',
        body: <String, dynamic>{'price': price, 'range': range},
      );

  Future<Map<String, dynamic>?> getLuckyGame({required String roomId}) =>
      _json('GET', '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-game');

  Future<Map<String, dynamic>?> joinLuckyGame({
    required String roomId,
    required String gameId,
    required int seatIndex,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-game/${Uri.encodeComponent(gameId)}/join',
        body: <String, dynamic>{'seat_index': seatIndex},
      );

  Future<Map<String, dynamic>?> cancelLuckyGame({
    required String roomId,
    required String gameId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-game/${Uri.encodeComponent(gameId)}/cancel',
      );

  Future<Map<String, dynamic>?> startLuckyGame({
    required String roomId,
    required String gameId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-game/${Uri.encodeComponent(gameId)}/start',
      );

  Future<Map<String, dynamic>?> drawLuckyGame({
    required String roomId,
    required String gameId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-game/${Uri.encodeComponent(gameId)}/draw',
      );

  Future<Map<String, dynamic>?> drawRoomLuckyNumber({
    required String roomId,
    int price = 0,
    String range = '10-99',
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lucky-number',
        body: <String, dynamic>{'price': price, 'range': range},
      );

  Future<List<Map<String, dynamic>>> activeBanners() async {
    final value = await _json('GET', '/api/banners');
    final rows = value?['banners'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> roomThemes({
    required String roomId,
  }) =>
      _json(
        'GET',
        '/api/rooms/${Uri.encodeComponent(roomId)}/themes',
      );

  Future<Map<String, dynamic>?> createRoomTheme({
    required String roomId,
    required String name,
    required String assetKey,
    bool policyConfirmed = true,
    int durationDays = 7,
    bool permanent = false,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/themes',
        returnErrorBody: true,
        body: <String, dynamic>{
          'name': name,
          'asset_key': assetKey,
          'policy_confirmed': policyConfirmed,
          'duration_days': durationDays,
          'permanent': permanent,
        },
      );

  Future<Map<String, dynamic>?> roomSettings({required String roomId}) =>
      _json('GET', '/api/rooms/${Uri.encodeComponent(roomId)}/settings');

  Future<Map<String, dynamic>?> roomControls({required String roomId}) =>
      _json('GET', '/api/rooms/${Uri.encodeComponent(roomId)}/controls');

  Future<Map<String, dynamic>?> setRoomControl({
    required String roomId,
    required String userId,
    required String action,
    int? seatIndex,
    String? targetUserId,
    bool? enabled,
    bool? locked,
    bool? muted,
    bool? banned,
    bool? accepted,
    String? micMode,
    int? vipOnly,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/controls',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'action': action,
          if (seatIndex != null) 'seat_index': seatIndex,
          if (targetUserId != null) 'target_user_id': targetUserId,
          if (enabled != null) 'enabled': enabled,
          if (locked != null) 'locked': locked,
          if (muted != null) 'muted': muted,
          if (banned != null) 'banned': banned,
          if (accepted != null) 'accepted': accepted,
          if (micMode != null) 'mic_mode': micMode,
          if (vipOnly != null) 'vip_only': vipOnly,
        },
      );

  Future<Map<String, dynamic>?> requestRoomSeat({
    required String roomId,
    required String userId,
    required int seatIndex,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/seat-request',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'seat_index': seatIndex,
        },
      );

  Future<Map<String, dynamic>?> resolveRoomSeatRequest({
    required String roomId,
    required String userId,
    required String targetUserId,
    required bool approved,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/seat-request/resolve',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'target_user_id': targetUserId,
          'approved': approved,
        },
      );

  Future<Map<String, dynamic>?> saveRoomSettingsResult({
    required String roomId,
    required String userId,
    required String name,
    required int seatCount,
    required bool locked,
    required String announcement,
    String themeId = 'official',
    bool groupPkEnabled = false,
    String welcomeImageKey = '',
    String partyMode = 'Friends-making Party',
    String roomMode = 'voice',
    String seatThemeId = 'royal-gold',
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/settings',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'name': name,
          'seat_count': seatCount,
          'locked': locked,
          'announcement': announcement,
          'theme_id': themeId,
          'group_pk_enabled': groupPkEnabled,
          'welcome_image_key': welcomeImageKey,
          'party_mode': partyMode,
          'room_mode': roomMode,
          'seat_theme_id': seatThemeId,
        },
      );

  Future<bool> saveRoomSettings({
    required String roomId,
    required String userId,
    required String name,
    required int seatCount,
    required bool locked,
    required String announcement,
    String themeId = 'official',
    bool groupPkEnabled = false,
    String welcomeImageKey = '',
    String partyMode = 'Friends-making Party',
    String roomMode = 'voice',
    String seatThemeId = 'royal-gold',
  }) async {
    final value = await saveRoomSettingsResult(
      roomId: roomId,
      userId: userId,
      name: name,
      seatCount: seatCount,
      locked: locked,
      announcement: announcement,
      themeId: themeId,
      groupPkEnabled: groupPkEnabled,
      welcomeImageKey: welcomeImageKey,
      partyMode: partyMode,
      roomMode: roomMode,
      seatThemeId: seatThemeId,
    );
    return value?['ok'] == true;
  }

  Future<bool> legalConsentAccepted({required String version}) async {
    final value = await _json(
      'GET',
      '/api/legal/consent?version=${Uri.encodeQueryComponent(version)}',
      // Room entry waits on this: bound it tight (2026-12-14).
      timeout: const Duration(seconds: 4),
    );
    return value?['accepted'] == true;
  }

  Future<bool> acceptLegalConsent({required String version}) async {
    final value = await _json(
      'POST',
      '/api/legal/consent',
      body: {'version': version},
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>?> listRooms() async {
    // Bounded (2026-12-14): a stalled list must fail fast and keep
    // the cached rooms, never hold room entry for the full 15s.
    final value = await _json(
      'GET',
      '/api/rooms',
      timeout: const Duration(seconds: 8),
    );
    // A failed request or malformed response is not an empty room list.
    // Return null so AppState can retain the last known rooms instead of
    // clearing Mine while the API is temporarily unavailable.
    if (value?['ok'] != true) return null;
    final rows = value?['rooms'];
    if (rows is! List) return null;
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<Map<String, dynamic>?> createRoomResult({
    required String ownerUserId,
    required String ownerName,
    required String name,
    required int seatCount,
    String partyMode = 'Friends-making Party',
    String roomMode = 'voice',
    int vipOnly = 0,
  }) =>
      _json(
        'POST',
        '/api/rooms',
        returnErrorBody: true,
        body: <String, dynamic>{
          'owner_user_id': ownerUserId,
          'owner_name': ownerName,
          'name': name,
          'seat_count': seatCount,
          'party_mode': partyMode,
          'room_mode': roomMode,
          'vip_only': vipOnly,
        },
      );

  Future<String?> createRoom({
    required String ownerUserId,
    required String ownerName,
    required String name,
    required int seatCount,
    String partyMode = 'Friends-making Party',
    String roomMode = 'voice',
  }) async {
    final value = await createRoomResult(
      ownerUserId: ownerUserId,
      ownerName: ownerName,
      name: name,
      seatCount: seatCount,
      partyMode: partyMode,
      roomMode: roomMode,
    );
    return value?['room_id']?.toString();
  }

  Future<Map<String, dynamic>?> joinRoomResult({
    required String roomId,
    required String userId,
    required String displayName,
    String? password,
  }) =>
      _json(
        'POST',
        '/api/rooms/$roomId/join',
        returnErrorBody: true,
        // Room entry waits on the join: bound it (2026-12-14) so a
        // stalled join retries instead of hanging the room shell.
        timeout: const Duration(seconds: 6),
        body: <String, dynamic>{
          'user_id': userId,
          'display_name': displayName,
          if (password != null) 'password': password,
        },
      );

  Future<bool> joinRoom({
    required String roomId,
    required String userId,
    required String displayName,
    String? password,
  }) async {
    final value = await joinRoomResult(
      roomId: roomId,
      userId: userId,
      displayName: displayName,
      password: password,
    );
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> setSeatResult({
    required String roomId,
    required String userId,
    required int? seatIndex,
    required bool micMuted,
  }) =>
      _json(
        'POST',
        '/api/rooms/$roomId/seat',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'seat_index': seatIndex,
          'mic_muted': micMuted,
        },
      );

  Future<bool> setSeat({
    required String roomId,
    required String userId,
    required int? seatIndex,
    required bool micMuted,
  }) async {
    final value = await setSeatResult(
      roomId: roomId,
      userId: userId,
      seatIndex: seatIndex,
      micMuted: micMuted,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> globalRanking({
    required String kind,
    required String period,
  }) async {
    final value = await _json(
      'GET',
      '/api/rankings?kind=${Uri.encodeQueryComponent(kind)}'
      '&period=${Uri.encodeQueryComponent(period)}',
    );
    final rows = value?['ranking'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> roomGiftRanking({
    required String roomId,
    String? period,
  }) =>
      _json(
        'GET',
        '/api/rooms/${Uri.encodeComponent(roomId)}/gift-ranking'
        '${period == null ? '' : '?period=${Uri.encodeQueryComponent(period)}'}',
      );

  Future<Map<String, dynamic>?> roomRocketRewardStatus({
    required String roomId,
    required int rocketLevel,
  }) =>
      _json(
        'GET',
        '/api/rooms/${Uri.encodeComponent(roomId)}/rocket-reward?level=$rocketLevel',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> claimRoomRocketReward({
    required String roomId,
    required int rocketLevel,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/rocket-reward/claim',
        body: <String, dynamic>{'rocket_level': rocketLevel},
        returnErrorBody: true,
      );

  /// Room messages + the clear timestamps, so the room can notice a
  /// fresh owner/admin clear and wipe its local cache too (Mr. Wrong,
  /// 2026-12-05). Returns {messages, owner_cleared_at, admin_cleared_at}.
  Future<Map<String, dynamic>> roomMessagesState({required String roomId}) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/messages',
    );
    final rows = value?['messages'];
    return <String, dynamic>{
      'messages': rows is List
          ? rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : const <Map<String, dynamic>>[],
      'owner_cleared_at': int.tryParse(value?['owner_cleared_at']?.toString() ?? '') ?? 0,
      'admin_cleared_at': int.tryParse(value?['admin_cleared_at']?.toString() ?? '') ?? 0,
    };
  }

  Future<List<Map<String, dynamic>>> roomMessages({required String roomId}) async {
    final state = await roomMessagesState(roomId: roomId);
    final rows = state['messages'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<bool> clearRoomChat({
    required String roomId,
    required String userId,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/messages/clear',
      body: <String, dynamic>{'user_id': userId},
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> roomGiftEvents({
    required String roomId,
    required int after,
    String afterId = '',
    String eventId = '',
  }) async {
    final eventQuery = eventId.isEmpty ? '' : '&event_id=${Uri.encodeQueryComponent(eventId)}';
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/gift-events?after=$after&after_id=${Uri.encodeQueryComponent(afterId)}$eventQuery',
      returnErrorBody: true,
    );
    final rows = value?['events'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<bool> leaveRoom({required String roomId, required String userId}) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/leave',
      body: {'user_id': userId},
    );
    return value?['ok'] == true;
  }

  Future<bool> setRoomAdmin({
    required String roomId,
    required String actorUserId,
    required String targetUserId,
    required bool admin,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/members',
      body: {
        'user_id': actorUserId,
        'target_user_id': targetUserId,
        'action': admin ? 'set_admin' : 'remove_admin',
      },
    );
    return value?['ok'] == true;
  }

  Future<bool> removeRoomMember({
    required String roomId,
    required String actorUserId,
    required String targetUserId,
    bool ban = false,
    int? banDurationHours,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/members',
      body: {
        'user_id': actorUserId,
        'target_user_id': targetUserId,
        'ban': ban,
        if (banDurationHours != null) 'ban_duration_hours': banDurationHours,
      },
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> roomBlacklist({
    required String roomId,
  }) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/blacklist',
    );
    final rows = value?['blacklist'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<bool> unblockRoomMember({
    required String roomId,
    required String targetUserId,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/blacklist',
      body: <String, dynamic>{'target_user_id': targetUserId},
    );
    return value?['ok'] == true;
  }

  /// Room join mode (Membership Center): 'direct' (users join
  /// directly), 'approval' (join needs owner/admin approval) or
  /// 'prohibit' (nobody new can join).
  Future<String> roomJoinMode({required String roomId}) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/join-mode',
    );
    return value?['join_mode']?.toString() ?? 'direct';
  }

  Future<bool> setRoomJoinMode({
    required String roomId,
    required String joinMode,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/join-mode',
      body: <String, dynamic>{'join_mode': joinMode},
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> roomJoinRequests({
    required String roomId,
  }) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/join-requests',
    );
    final rows = value?['requests'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<bool> resolveJoinRequest({
    required String roomId,
    required String targetUserId,
    required String action,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/join-requests/${Uri.encodeComponent(targetUserId)}/resolve',
      body: <String, dynamic>{'action': action},
    );
    return value?['ok'] == true;
  }

  /// Room onboarding reward claim (): 'room_name' (+10800
  /// coins, once) or 'announcement' (+16200 coins, once, announcement
  /// must be >= 20 words). Owner only.
  Future<Map<String, dynamic>?> claimRoomReward({
    required String roomId,
    required String type,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/claim-reward',
        body: <String, dynamic>{'type': type},
      );

  Future<bool> reportRoom({
    required String roomId,
    required String userId,
    required String reason,
    required String details,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/report',
      body: {'user_id': userId, 'reason': reason, 'details': details},
    );
    return value?['ok'] == true;
  }

  /// Sends a room message and returns the raw server map, INCLUDING the
  /// error body when the send is rejected (e.g. `error:
  /// 'content_blocked' when the text trips the content filter). Null
  /// only means no response reached the app (offline / transport).
  /// Callers must check `result['ok'] == true` before reading
  /// `result['message']`.
  Future<Map<String, dynamic>?> sendRoomMessageResult({
    required String roomId,
    required String userId,
    String text = '',
    String? imageKey,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/$roomId/messages',
      body: <String, dynamic>{
        'user_id': userId,
        'text': text,
        if (imageKey != null) 'image_key': imageKey,
      },
      returnErrorBody: true,
    );
    if (value == null) return null;
    return Map<String, dynamic>.from(value);
  }

  Future<bool> sendRoomMessage({
    required String roomId,
    required String userId,
    String text = '',
    String? imageKey,
  }) async {
    final value = await sendRoomMessageResult(
      roomId: roomId,
      userId: userId,
      text: text,
      imageKey: imageKey,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> rechargeProviders() async {
    final value = await _json(
      'GET',
      '/api/recharge-providers',
      returnErrorBody: true,
    );
    final rows = value?['providers'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  /// Google Play Billing packs + the first-recharge flag for this
  /// user (worker: GET /api/play/packs). Null when the server cannot
  /// be reached; the Recharge screen then falls back to the static
  /// pack list and hides the first-recharge badge.
  Future<Map<String, dynamic>?> playPacks() =>
      _json('GET', '/api/play/packs');

  /// Verifies a Google Play purchase server-side and credits the
  /// coins (worker: POST /api/play/verify). The server verifies the
  /// purchase token with Google before crediting anything, so the
  /// caller must only complete (consume) the purchase when this
  /// returns ok. Null on transport failure.
  Future<Map<String, dynamic>?> verifyPlayPurchase({
    required String productId,
    required String purchaseToken,
  }) =>
      _json('POST', '/api/play/verify', body: {
        'productId': productId,
        'purchaseToken': purchaseToken,
      });

  Future<List<Map<String, dynamic>>> inbox({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/messages/inbox?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['inbox'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<List<Map<String, dynamic>>> messageThread({
    required String userId,
    required String otherUserId,
  }) async {
    final value = await _json(
      'GET',
      '/api/messages/thread?user_id=${Uri.encodeQueryComponent(userId)}&other_user_id=${Uri.encodeQueryComponent(otherUserId)}',
    );
    final rows = value?['messages'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// Sends a direct message and returns the raw server map, INCLUDING
  /// the error body when the send is rejected (e.g. `error:
  /// 'content_blocked' when the text trips the content filter). Null
  /// only means no response reached the app (offline / transport).
  /// Callers must check `result['ok'] == true`.
  Future<Map<String, dynamic>?> sendDirectMessageResult({
    required String senderUserId,
    required String receiverUserId,
    required String text,
    String? imageKey,
  }) async {
    final value = await _json(
      'POST',
      '/api/messages/send',
      body: <String, dynamic>{
        'sender_user_id': senderUserId,
        'receiver_user_id': receiverUserId,
        'text': text,
        if (imageKey != null) 'image_key': imageKey,
      },
      returnErrorBody: true,
    );
    if (value == null) return null;
    return Map<String, dynamic>.from(value);
  }

  Future<bool> sendDirectMessage({
    required String senderUserId,
    required String receiverUserId,
    required String text,
    String? imageKey,
  }) async {
    final value = await sendDirectMessageResult(
      senderUserId: senderUserId,
      receiverUserId: receiverUserId,
      text: text,
      imageKey: imageKey,
    );
    return value?['ok'] == true;
  }

  Future<bool> registerPushDevice({
    required String userId,
    required String token,
    required bool enabled,
  }) async {
    final value = await _json(
      'POST',
      '/api/push/device',
      body: <String, dynamic>{
        'user_id': userId,
        'token': token,
        'platform': 'android',
        if ((deviceKey?.trim() ?? '').isNotEmpty) 'device_key': deviceKey!.trim(),
        'enabled': enabled,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<bool> setMessagePushEnabled({
    required String userId,
    required bool enabled,
  }) async {
    final value = await _json(
      'POST',
      '/api/push/preferences',
      body: <String, dynamic>{
        'user_id': userId,
        'message_enabled': enabled,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> inboxRedEnvelopes({required String userId, required String otherUserId}) async {
    final value = await _json('GET', '/api/messages/red-envelopes?user_id=${Uri.encodeQueryComponent(userId)}&other_user_id=${Uri.encodeQueryComponent(otherUserId)}');
    final rows = value?['envelopes'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>?> sendInboxRedEnvelope({required String senderUserId, required String receiverUserId, required int amount}) =>
      _json('POST', '/api/messages/red-envelope', body: {'sender_user_id': senderUserId, 'receiver_user_id': receiverUserId, 'amount': amount});

  Future<Map<String, dynamic>?> claimInboxRedEnvelope({required String userId, required String envelopeId}) =>
      _json('POST', '/api/messages/red-envelope/${Uri.encodeComponent(envelopeId)}/claim', body: {'user_id': userId});

  Future<Map<String, dynamic>?> coinsHistory({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/wallet/coins/history?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> diamondsHistory({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/wallet/diamonds/history?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> convertDiamonds({
    required String userId,
    required int diamonds,
  }) =>
      _json(
        'POST',
        '/api/wallet/diamonds/convert',
        body: <String, dynamic>{
          'user_id': userId,
          'diamonds': diamonds,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> roleWalletDetail({
    required String userId,
    required String walletType,
  }) =>
      _json(
        'GET',
        '/api/wallet/role-detail?user_id=${Uri.encodeQueryComponent(userId)}'
        '&wallet_type=${Uri.encodeQueryComponent(walletType)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> setRoleWalletCredential({
    required String userId,
    required String walletType,
    required String credential,
    String? oldCredential,
  }) =>
      _json(
        'POST',
        '/api/wallet/role-credential',
        body: <String, dynamic>{
          'user_id': userId,
          'wallet_type': walletType,
          'credential': credential,
          if (oldCredential != null) 'old_credential': oldCredential,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> roleWalletCoinTransfer({
    required String userId,
    required String walletType,
    required String receiverUserId,
    String? receiverWalletType,
    required int coins,
    required String credential,
  }) =>
      _json(
        'POST',
        '/api/wallet/role-coins/transfer',
        body: <String, dynamic>{
          'user_id': userId,
          'wallet_type': walletType,
          'receiver_user_id': receiverUserId,
          if (receiverWalletType != null)
            'receiver_wallet_type': receiverWalletType,
          'coins': coins,
          'credential': credential,
          'idempotency_key': idempotencyKey(),
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> weeklySignInStatus({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/rewards/weekly-signin?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> claimWeeklySignIn({
    required String userId,
  }) =>
      _json(
        'POST',
        '/api/rewards/weekly-signin',
        body: <String, dynamic>{'user_id': userId},
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> wallet({
    required String userId,
  }) =>
      _json('GET', '/api/wallet/$userId');

  Future<List<Map<String, dynamic>>> gameRooms({required String userId}) async {
    final value = await _json('GET', '/api/game-rooms?user_id=${Uri.encodeQueryComponent(userId)}');
    final rows = value?['rooms'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>?> createGameRoom({required String userId, required String name}) =>
      _json('POST', '/api/game-rooms', body: {'user_id': userId, 'name': name}, returnErrorBody: true);

  Future<Map<String, dynamic>?> gameRoom({required String roomId, required String userId}) =>
      _json('GET', '/api/game-rooms/${Uri.encodeComponent(roomId)}?user_id=${Uri.encodeQueryComponent(userId)}');

  Future<Map<String, dynamic>?> joinGameRoom({required String roomId, required String userId}) =>
      _json('POST', '/api/game-rooms/${Uri.encodeComponent(roomId)}/join', body: {'user_id': userId}, returnErrorBody: true);

  Future<Map<String, dynamic>?> tapGameRoom({required String roomId, required String userId}) =>
      _json('POST', '/api/game-rooms/${Uri.encodeComponent(roomId)}/tap', body: {'user_id': userId}, returnErrorBody: true);

  Future<bool> leaveGameRoom({
    required String roomId,
    required String userId,
  }) async {
    final value = await _json(
      'POST',
      '/api/game-rooms/${Uri.encodeComponent(roomId)}/leave',
      body: <String, dynamic>{'user_id': userId},
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> gameRoomMessages({
    required String roomId,
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/game-rooms/${Uri.encodeComponent(roomId)}/messages?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    final rows = value?['messages'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  /// Sends a game-room message and returns the raw server map,
  /// INCLUDING the error body when the send is rejected (e.g. `error:
  /// 'content_blocked' when the text trips the content filter). Null
  /// only means no response reached the app (offline / transport).
  /// Callers must check `result['ok'] == true`.
  Future<Map<String, dynamic>?> sendGameRoomMessageResult({
    required String roomId,
    required String userId,
    required String text,
  }) async {
    final value = await _json(
      'POST',
      '/api/game-rooms/${Uri.encodeComponent(roomId)}/messages',
      body: <String, dynamic>{
        'user_id': userId,
        'text': text,
      },
      returnErrorBody: true,
    );
    if (value == null) return null;
    return Map<String, dynamic>.from(value);
  }

  Future<bool> sendGameRoomMessage({
    required String roomId,
    required String userId,
    required String text,
  }) async {
    final value = await sendGameRoomMessageResult(
      roomId: roomId,
      userId: userId,
      text: text,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> friends({required String userId}) async {
    final value = await _json('GET', '/api/friends?user_id=${Uri.encodeQueryComponent(userId)}');
    final rows = value?['friends'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>?> addFriend({required String userId, required String friendUserId}) =>
      _json('POST', '/api/friends/add', body: {'user_id': userId, 'friend_user_id': friendUserId}, returnErrorBody: true);

  Future<bool> removeFriend({required String userId, required String friendUserId}) async {
    final value = await _json('POST', '/api/friends/remove', body: {'user_id': userId, 'friend_user_id': friendUserId});
    return value?['ok'] == true;
  }

  /// Gift catalog meta (disk cache, 2026-12-07): hash + count + last
  /// change, so the app can tell whether its disk catalog is still
  /// current without downloading the whole catalog again. Null when the
  /// server cannot be reached.
  Future<Map<String, dynamic>?> catalogMeta({required String userId}) async {
    final value = await _json(
      'GET',
      '/api/gifts/catalog-meta?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    if (value == null || value['ok'] != true) return null;
    return value;
  }

  /// Disk keys for the saved gift catalog (2026-12-07, Mr. Wrong: "Jo
  /// ek baar download ho jaye, wo SAVE ho jayega aur DUBARA download
  /// NAHI hoga"). The JSON + hash are stored per user; another user's
  /// login never reads this user's catalog.
  static const String _diskCatalogJsonKey = 'gift_catalog_json';
  static const String _diskCatalogHashKey = 'gift_catalog_hash';
  static const String _diskCatalogUserKey = 'gift_catalog_user';

  Future<List<Map<String, dynamic>>> _readDiskCatalog(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_diskCatalogUserKey) != DisplayCache.scopeFor(userId)) return const <Map<String, dynamic>>[];
      final raw = prefs.getString(_diskCatalogJsonKey);
      if (raw == null || raw.isEmpty) return const <Map<String, dynamic>>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <Map<String, dynamic>>[];
      return decoded
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList(growable: false);
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<String?> _readDiskCatalogHash(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_diskCatalogUserKey) != DisplayCache.scopeFor(userId)) return null;
      return prefs.getString(_diskCatalogHashKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveDiskCatalog(
    String userId,
    List<Map<String, dynamic>> gifts,
    String? hash,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_diskCatalogUserKey, DisplayCache.scopeFor(userId));
      await prefs.setString(_diskCatalogJsonKey, jsonEncode(gifts));
      if (hash != null && hash.isNotEmpty) {
        await prefs.setString(_diskCatalogHashKey, hash);
      } else {
        await prefs.remove(_diskCatalogHashKey);
      }
    } catch (_) {
      // Disk save failing must never break the gift box: the fetched
      // list is still returned to the caller.
    }
  }

  Future<List<Map<String, dynamic>>> _fetchAndSaveCatalog(String userId) async {
    final value = await _json(
      'GET',
      '/api/gifts/catalog?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    final rows = value?['gifts'];
    if (rows is! List) {
      // Fetch failed: record the server's error string so the gift box
      // can show it + Retry instead of a bare "No gifts available",
      // then the in-memory last-good server list, when this session
      // already fetched once (its disk save may have failed);
      // otherwise empty — never the deleted hardcoded list.
      lastCatalogError =
          (value?['error']?.toString().trim() ?? '').isNotEmpty
              ? value!['error'].toString()
              : 'Could not load gifts. Tap refresh to retry.';
      return _lastGoodCatalog;
    }
    lastCatalogError = null;
    final serverGifts = rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
    // B1 (2026-12-09): an empty server list must NEVER overwrite a good
    // disk catalog. An empty fetch means the server catalog is missing
    // or the fetch was cut short — not that the user owns zero gifts.
    // Keep the last-good list in memory and leave the disk copy alone,
    // so the gift box still shows the saved catalog.
    if (serverGifts.isEmpty) {
      if (_lastGoodCatalog.isEmpty) {
        lastCatalogError = 'Could not load gifts. Tap refresh to retry.';
      }
      return _lastGoodCatalog;
    }
    lastCatalogError = null;
    _lastGoodCatalog = serverGifts;
    await _saveDiskCatalog(
      userId,
      serverGifts,
      value?['catalog_version']?.toString(),
    );
    return serverGifts;
  }

  /// Background refresh for a disk catalog that is already on screen:
  /// checks the cheap meta endpoint, and only re-downloads the full
  /// catalog when the hash or the count changed. A failed meta check
  /// keeps the disk catalog untouched.
  Future<void> _refreshGiftCatalogIfChanged({
    required String userId,
    required String? diskHash,
    required int diskCount,
  }) async {
    try {
      final meta = await catalogMeta(userId: userId);
      if (meta == null) return;
      final serverHash = meta['hash']?.toString();
      final serverCount = int.tryParse(meta['count']?.toString() ?? '');
      // B1 (2026-12-09): a server count of 0 while the disk holds gifts
      // is a missing catalog, not a deleted one — do not even fetch,
      // or the empty fetch would wipe the good disk catalog.
      if (serverCount == 0 && diskCount > 0) return;
      if ((serverHash != null &&
              diskHash != null &&
              serverHash == diskHash) &&
          (serverCount == null || serverCount == diskCount)) {
        return;
      }
      await _fetchAndSaveCatalog(userId);
    } catch (_) {
      // Keep the disk catalog: a failed background check is not a reason
      // to hide gifts that are already showing.
    }
  }

  Future<List<Map<String, dynamic>>> giftCatalog({required String userId}) async {
    // Disk cache first (2026-12-07): a catalog saved on disk returns
    // instantly — the gift box never waits on the network and never
    // re-downloads. A background meta check refreshes it only when the
    // server catalog actually changed (new gift or catalog change).
    final diskCatalog = await _readDiskCatalog(userId);
    if (diskCatalog.isNotEmpty) {
      unawaited(_refreshGiftCatalogIfChanged(
        userId: userId,
        diskHash: await _readDiskCatalogHash(userId),
        diskCount: diskCatalog.length,
      ));
      return diskCatalog;
    }

    // No disk catalog: fetch live. On failure the list is empty (unless
    // this session already fetched once — see _fetchAndSaveCatalog). The
    // hardcoded featured list was permanently removed (PR-B, 2026-12-07)
    // and must never come back, not even as a fallback.
    try {
      return await _fetchAndSaveCatalog(userId);
    } catch (_) {
      return _lastGoodCatalog;
    }
  }

  Future<List<Map<String, dynamic>>> customGifts({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/custom-gifts?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    final rows = value?['gifts'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  // DM gift (Vinay, 2026-11-21): roomId is optional — a gift sent from
  // the 1-to-1 DM chat has no room, so the key is left out entirely and
  // the server records it as a DM gift (room_id null).
  Future<Map<String, dynamic>?> sendGift({
    String? roomId,
    required String senderUserId,
    required String receiverUserId,
    required String giftId,
    required int coinCost,
    int count = 1,
  }) async {
    // One idempotency key for this attempt (2026-12-14): a transport
    // failure after the server committed used to read as "Gift was
    // not sent" while the coins were already cut. Retrying once with
    // the SAME key returns the original result, never a second debit.
    final attemptKey = idempotencyKey();
    Future<Map<String, dynamic>?> attempt() => _json(
          'POST',
          '/api/gifts/send',
          // Return server rejection codes so the room can show the actual reason.
          returnErrorBody: true,
          timeout: const Duration(seconds: 30),
          body: <String, dynamic>{
            if (roomId != null && roomId.isNotEmpty) 'room_id': roomId,
            'sender_user_id': senderUserId,
            'receiver_user_id': receiverUserId,
            'gift_id': giftId,
            'coin_cost': coinCost,
            'count': count,
            'idempotency_key': attemptKey,
          },
        );
    final startedAt = DateTime.now();
    var result = await attempt();
    if (result == null) {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      result = await attempt();
    }
    final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
    // Ghost2: gift sach me ruka ho tabhi report — coins kam jaisi
    // aam server manaahi problem nahi hai.
    if (result == null || elapsed >= 10000) {
      onProblem?.call(
        type: 'gift_stuck',
        route: '/api/gifts/send',
        durationMs: elapsed,
        errorCode: result == null ? 'no_response' : 'slow',
        giftId: giftId,
        roomId: roomId ?? '',
      );
    }
    return normalizeGiftSendResult(result, receiverUserId);
  }

  /// The GCloud gift-send route answers {ok, events, sender:{coins},
  /// receivers:[{diamonds}], total_cost, sender_win}; the room code
  /// was written for the Worker shape {sender_coin_balance,
  /// receiver_diamond_balance, gift_total_cost, lucky_win_coins,
  /// event_id}. Map the GCloud shape onto the Worker fields here, in
  /// one place, so a committed send is never read as a failure
  /// (2026-12-14: coins cut, room said "Gift was not sent").
  static Map<String, dynamic>? normalizeGiftSendResult(
    Map<String, dynamic>? result,
    String receiverUserId,
  ) {
    if (result == null || result['ok'] != true) return result;
    final out = Map<String, dynamic>.from(result);
    final sender = out['sender'];
    if (out['sender_coin_balance'] == null && sender is Map) {
      out['sender_coin_balance'] = sender['coins'];
    }
    out['gift_total_cost'] ??= out['total_cost'];
    out['lucky_win_coins'] ??= out['sender_win'];
    final events = out['events'];
    if (events is List && events.isNotEmpty && events.first is Map) {
      final event = events.first as Map;
      out['event_id'] ??= event['id'];
      out['gift_count'] ??= event['count'];
      out['lucky_multiplier'] ??= event['lucky_multiplier'];
    }
    if (out['receiver_diamond_balance'] == null) {
      final receivers = out['receivers'];
      if (receivers is List) {
        for (final row in receivers) {
          if (row is Map && row['user_id']?.toString() == receiverUserId) {
            out['receiver_diamond_balance'] = row['diamonds'];
            break;
          }
        }
      }
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> uniqueIdCatalog({
    required String userId,
  }) async {
    final value = await _json('GET', '/api/unique-ids/catalog');
    final rows = value?['unique_ids'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> purchaseUniqueId({
    required String userId,
    required String publicId,
  }) =>
      _json(
        'POST',
        '/api/unique-ids/purchase',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'public_id': publicId,
        },
      );

  Future<Map<String, dynamic>?> cosmetics({required String userId}) =>
      _json(
        'GET',
        '/api/cosmetics/${Uri.encodeComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> purchaseCosmetic({required String userId, required String itemId, String? recipientUserId}) =>
      _json('POST', '/api/cosmetics/purchase', returnErrorBody: true, body: {
        'user_id': userId,
        'item_id': itemId,
        if (recipientUserId != null) 'recipient_user_id': recipientUserId,
      });

  Future<Map<String, dynamic>?> equipCosmetic({required String userId, required String itemId}) =>
      _json('POST', '/api/cosmetics/equip', returnErrorBody: true, body: {'user_id': userId, 'item_id': itemId});

  Future<Map<String, dynamic>?> unequipCosmetic({required String userId, required String itemId}) =>
      _json('POST', '/api/cosmetics/unequip', returnErrorBody: true, body: {'user_id': userId, 'item_id': itemId});

  Future<Map<String, dynamic>?> idLevelStatus({required String userId}) =>
      _json('GET', '/api/id-level?user_id=${Uri.encodeQueryComponent(userId)}');

  Future<Map<String, dynamic>?> shareRoomForIdLevel({
    required String userId,
    required String roomId,
  }) =>
      _json('POST', '/api/id-level/room-share', body: {
        'user_id': userId,
        'room_id': roomId,
      }, returnErrorBody: true);

  Future<Map<String, dynamic>?> claimIdLevelReward({
    required String userId,
    required int level,
  }) =>
      _json('POST', '/api/id-level/rewards/claim', body: {
        'user_id': userId,
        'level': level,
      }, returnErrorBody: true);

  Future<Map<String, dynamic>?> vipStatus({
    required String userId,
  }) =>
      _json('GET', '/api/vip/${Uri.encodeComponent(userId)}');

  Future<Map<String, dynamic>?> vipDailyRewardStatus({
    required String userId,
  }) =>
      _json('GET', '/api/vip/${Uri.encodeComponent(userId)}/daily-reward');

  Future<Map<String, dynamic>?> claimVipDailyReward({
    required String userId,
  }) =>
      _json(
        'POST',
        '/api/vip/${Uri.encodeComponent(userId)}/daily-reward',
        body: <String, dynamic>{},
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> updateVipPreference({
    required String userId,
    required String key,
    required bool enabled,
  }) =>
      _json(
        'POST',
        '/api/vip/${Uri.encodeComponent(userId)}/preferences',
        body: <String, dynamic>{
          'key': key,
          'enabled': enabled,
        },
      );

  Future<Map<String, dynamic>?> changeVipUniqueId({
    required String userId,
    required String customId,
  }) =>
      _json(
        'POST',
        '/api/vip/${Uri.encodeComponent(userId)}/unique-id',
        body: <String, dynamic>{
          'custom_id': customId,
        },
      );

  Future<Map<String, dynamic>?> sendVipSayHi({
    required String userId,
    required String receiverUserId,
    required String message,
  }) =>
      _json(
        'POST',
        '/api/vip/${Uri.encodeComponent(userId)}/say-hi',
        body: <String, dynamic>{
          'receiver_user_id': receiverUserId,
          'message': message,
        },
      );

  Future<Map<String, dynamic>?> coinSellerTransfer({
    required String sellerUserId,
    required String receiverUserId,
    required int coins,
    required String pin,
  }) =>
      _json(
        'POST',
        '/api/wallet/coin-seller-transfer',
        returnErrorBody: true,
        body: <String, dynamic>{
          'seller_user_id': sellerUserId,
          'receiver_user_id': receiverUserId,
          'coins': coins,
          'pin': pin,
          'idempotency_key': idempotencyKey(),
        },
      );

  Future<Map<String, dynamic>?> ludoState({
    required String roomId,
    int? playerCount,
    String? colorPair,
  }) {
    // First joiner sets the table mode: ?player_count=2&color_pair=
    // red-yellow (or blue-green). 4-player sends no color_pair.
    final query = <String, String>{};
    if (playerCount != null) query['player_count'] = '$playerCount';
    if (colorPair != null && colorPair.isNotEmpty) {
      query['color_pair'] = colorPair;
    }
    final queryString = query.entries
        .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    return _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/ludo'
          '${queryString.isEmpty ? '' : '?$queryString'}',
      returnErrorBody: true,
    );
  }

  Future<Map<String, dynamic>?> ludoRoll({
    required String roomId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/ludo/roll',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> ludoMove({
    required String roomId,
    required int tokenIndex,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/ludo/move',
        returnErrorBody: true,
        body: <String, dynamic>{'token_index': tokenIndex},
      );

  Future<Map<String, dynamic>?> ludoLeave({
    required String roomId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/ludo/leave',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> ludoReset({
    required String roomId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/ludo/reset',
        returnErrorBody: true,
      );

  /// Girls Party, separate calls (no combined game-state any more): the
  /// screen polls [fruitPartyRound] every 3s for the live round + timer +
  /// config; [fruitPartyMyBets] for its own bets + today's winnings and
  /// [fruitPartyHistory] for the last 7 results. The 250ms local clock
  /// keeps the countdown ticking between syncs and a poll only corrects
  /// it to server time. The wallet balance comes from refreshWallet.
  Future<Map<String, dynamic>?> fruitPartyRound() =>
      _json(
        'GET',
        '/api/games/fruit-party/round',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> fruitPartyMyBets() =>
      _json(
        'GET',
        '/api/games/fruit-party/my-bets',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> fruitPartyHistory() =>
      _json(
        'GET',
        '/api/games/fruit-party/history',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> fruitPartyBet({
    required String userId,
    required String fruitKey,
    required int amount,
    required String requestId,
  }) =>
      _json(
        'POST',
        '/api/games/fruit-party/bet',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'fruit_key': fruitKey,
          'amount': amount,
          'request_id': requestId,
        },
      );

  /// Greedy Girl, separate calls (no combined game-state any more): the
  /// screen polls [greedyGirlRound] every 3s for the live round + timer +
  /// config; [greedyGirlMyBets] for its own bets + today's winnings and
  /// [greedyGirlHistory] for the last 7 results. The 250ms local clock
  /// keeps the countdown ticking between syncs and a poll only corrects
  /// it to server time. The wallet balance comes from refreshWallet.
  Future<Map<String, dynamic>?> greedyGirlRound() =>
      _json(
        'GET',
        '/api/games/greedy-girl/round',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> greedyGirlMyBets() =>
      _json(
        'GET',
        '/api/games/greedy-girl/my-bets',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> greedyGirlHistory() =>
      _json(
        'GET',
        '/api/games/greedy-girl/history',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> greedyGirlBet({
    required String userId,
    required String foodKey,
    required int amount,
    required String requestId,
  }) =>
      _json(
        'POST',
        '/api/games/greedy-girl/bet',
        returnErrorBody: true,
        body: <String, dynamic>{
          'user_id': userId,
          'food_key': foodKey,
          'amount': amount,
          'request_id': requestId,
          'compact_response': true,
        },
      );

  /// Aviator (crash game, Mr. Wrong 2026-12-13): separate calls like
  /// Greedy Girl — the H5 page polls [aviatorRound] for the live round
  /// + multiplier + config (bet amounts come from the server config,
  /// starting 5,000 coins), [aviatorMyBets] for its own bets and
  /// [aviatorHistory] for recent results. Bets are in coins;
  /// [aviatorBet] carries the optional auto-cashout multiplier and
  /// [aviatorCashout] cashes the live bet out. Both carry the page's
  /// request_id so a retry never moves money twice.
  Future<Map<String, dynamic>?> aviatorRound() =>
      _json(
        'GET',
        '/api/games/aviator/round',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> aviatorMyBets() =>
      _json(
        'GET',
        '/api/games/aviator/my-bets',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> aviatorHistory() =>
      _json(
        'GET',
        '/api/games/aviator/history',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> aviatorBet({
    required int amount,
    required String requestId,
    num? autoCashout,
  }) =>
      _json(
        'POST',
        '/api/games/aviator/bet',
        returnErrorBody: true,
        body: <String, dynamic>{
          'amount': amount,
          'request_id': requestId,
          'auto_cashout': autoCashout,
        },
      );

  Future<Map<String, dynamic>?> aviatorCashout({
    required String requestId,
  }) =>
      _json(
        'POST',
        '/api/games/aviator/cashout',
        returnErrorBody: true,
        body: <String, dynamic>{
          'request_id': requestId,
        },
      );

  /// Lucky 777 (slot game, Mr. Wrong 2026-12-14): same separate-call
  /// pattern as Aviator — the H5 page asks [lucky777State] for the
  /// game config/state, [lucky777MySpins] for its own spins, and
  /// [lucky777Spin] spins for coins. The spin carries the page's
  /// request_id so a retry never moves money twice. Replies go to
  /// the page as-is.
  Future<Map<String, dynamic>?> lucky777State() =>
      _json(
        'GET',
        '/api/games/lucky777/state',
        returnErrorBody: true,
        // Slow state page ke balance ko rok deta tha (~20 sec);
        // 6 sec me na aaye to page apne default amounts se chalega
        // aur balance turant maang lega.
        timeout: const Duration(seconds: 6),
      );

  Future<Map<String, dynamic>?> lucky777MySpins() =>
      _json(
        'GET',
        '/api/games/lucky777/my-spins',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> lucky777Spin({
    required int amount,
    required String requestId,
  }) =>
      _json(
        'POST',
        '/api/games/lucky777/spin',
        returnErrorBody: true,
        body: <String, dynamic>{
          'amount': amount,
          'request_id': requestId,
        },
      );

  /// Mega Wheel (wheel game, Mr. Wrong 2026-12-14): same separate-
  /// call pattern as Lucky 777 — the H5 page asks [megawheelState]
  /// for the game config/state, [megawheelMySpins] for its own spins,
  /// and [megawheelSpin] spins for coins. The spin carries the
  /// page's request_id so a retry never moves money twice. Replies
  /// go to the page as-is.
  Future<Map<String, dynamic>?> megawheelState() =>
      _json(
        'GET',
        '/api/games/megawheel/state',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> megawheelMySpins() =>
      _json(
        'GET',
        '/api/games/megawheel/my-spins',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> megawheelSpin({
    required int amount,
    required String requestId,
  }) =>
      _json(
        'POST',
        '/api/games/megawheel/spin',
        returnErrorBody: true,
        body: <String, dynamic>{
          'amount': amount,
          'request_id': requestId,
        },
      );

  /// Dragon Tiger (card game, Mr. Wrong 2026-12-14): same separate-
  /// call pattern as Mega Wheel — the H5 page asks [dragontigerState]
  /// for the game config/state, [dragontigerMyDeals] for its own
  /// deals, and [dragontigerDeal] deals for coins (bet from 5,000,
  /// choice dragon/tiger/tie). The deal carries the page's
  /// request_id so a retry never moves money twice. Replies go to
  /// the page as-is.
  Future<Map<String, dynamic>?> dragontigerState() =>
      _json(
        'GET',
        '/api/games/dragontiger/state',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> dragontigerMyDeals() =>
      _json(
        'GET',
        '/api/games/dragontiger/my-deals',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> dragontigerDeal({
    required int amount,
    required String choice,
    required String requestId,
  }) =>
      _json(
        'POST',
        '/api/games/dragontiger/deal',
        returnErrorBody: true,
        body: <String, dynamic>{
          'amount': amount,
          'choice': choice,
          'request_id': requestId,
        },
      );

  Future<List<Map<String, dynamic>>> roomMembers({
    required String roomId,
  }) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/members',
    );
    final rows = value?['members'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// Members list, or null when the request failed. The worker answers
  /// 403 `room_membership_required` when the caller's own membership row
  /// is gone (kicked), so null here is the kick signal — unlike an empty
  /// list, which also happens when a 200-member room cuts the caller off
  /// (the worker caps the list at 200 rows). Used only by the room
  /// screen's self-kick detection; other callers keep [roomMembers].
  Future<List<Map<String, dynamic>>?> roomMembersOrNull({
    required String roomId,
  }) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/members',
    );
    if (value == null) return null;
    final rows = value['members'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// Top-of-room banner feed (Vinay, 2026-11-22): the cross-room
  /// banners every room's 2-line top banner shows — recent Rocket
  /// launches, big gifts and Lucky wins from any room. Returns null
  /// when the check itself fails (network/server error); the caller
  /// keeps the current banner queue.
  Future<List<Map<String, dynamic>>?> globalBanners() async {
    try {
      final value = await _json('GET', '/api/banners/global');
      if (value == null) return null;
      final items = value['items'];
      if (items is! List) return <Map<String, dynamic>>[];
      return items
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    } catch (_) {
      return null;
    }
  }

  /// Whether the server recorded a kick marker for this user in this room.
  /// Returns null when the check itself fails (network/server error).
  /// (Room audit 2026-11-20 — distinguishes a real kick from a
  /// presence-timeout prune after the app was backgrounded >30s.)
  Future<bool?> roomKickStatus({
    required String roomId,
    required String userId,
  }) async {
    try {
      final value = await _json(
        'GET',
        '/api/rooms/${Uri.encodeComponent(roomId)}/kick-status'
        '?user_id=${Uri.encodeQueryComponent(userId)}',
      );
      if (value == null) return null;
      final kicked = value['kicked'];
      if (kicked is bool) return kicked;
      return kicked?.toString() == '1';
    } catch (_) {
      // A network drop is not a kick — the caller keeps the existing
      // poll behaviour instead of acting on an unknown state.
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> followedRooms({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/rooms/following?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['rooms'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<bool> roomFollowStatus({
    required String roomId,
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/rooms/${Uri.encodeComponent(roomId)}/follow?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    return value?['following'] == true;
  }

  Future<bool> setRoomFollow({
    required String roomId,
    required String userId,
    required bool follow,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/follow',
      body: <String, dynamic>{
        'user_id': userId,
        'follow': follow,
      },
    );
    return value?['following'] == follow;
  }

  Future<Map<String, dynamic>?> aladdinLampStatus({
    required String roomId,
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lamp?user_id=${Uri.encodeQueryComponent(userId)}',
      );

  Future<Map<String, dynamic>?> claimAladdinLampTask({
    required String roomId,
    required String userId,
    required String taskId,
  }) =>
      _json(
        'POST',
        '/api/rooms/${Uri.encodeComponent(roomId)}/lamp/claim',
        body: <String, dynamic>{
          'user_id': userId,
          'task_id': taskId,
        },
      );

  Future<bool> recordAladdinShare({
    required String roomId,
    required String userId,
    required String platform,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/lamp/share',
      body: <String, dynamic>{
        'user_id': userId,
        'platform': platform,
      },
    );
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> startDirectCall({
    required String userId,
    required String receiverUserId,
  }) =>
      _json(
        'POST',
        '/api/calls/start',
        body: <String, dynamic>{
          'user_id': userId,
          'receiver_user_id': receiverUserId,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> incomingDirectCall({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/calls/incoming?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> respondDirectCall({
    required String userId,
    required String callId,
    required bool accept,
  }) =>
      _json(
        'POST',
        '/api/calls/respond',
        body: <String, dynamic>{
          'user_id': userId,
          'call_id': callId,
          'accept': accept,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> directCallStatus({
    required String userId,
    required String callId,
  }) =>
      _json(
        'GET',
        '/api/calls/status?user_id=${Uri.encodeQueryComponent(userId)}'
        '&call_id=${Uri.encodeQueryComponent(callId)}',
        returnErrorBody: true,
      );

  Future<bool> endDirectCall({
    required String userId,
    required String callId,
  }) async {
    final value = await _json(
      'POST',
      '/api/calls/end',
      body: <String, dynamic>{
        'user_id': userId,
        'call_id': callId,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  /// Call mute + ringtone (Vinay, 2026-11-21): mute all incoming
  /// calls, mute calls from selected persons, pick the caller tune.
  /// Stored server-side so the setting survives reinstall.
  Future<Map<String, dynamic>?> callMuteSettings({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/calls/mute-settings?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> setCallMuteSettings({
    required String userId,
    bool? muteAll,
    String? ringtone,
  }) =>
      _json(
        'POST',
        '/api/calls/mute-settings',
        body: <String, dynamic>{
          'user_id': userId,
          if (muteAll != null) 'mute_all': muteAll,
          if (ringtone != null) 'ringtone': ringtone,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> muteCallUser({
    required String userId,
    required String mutedUserId,
  }) =>
      _json(
        'POST',
        '/api/calls/mute-user',
        body: <String, dynamic>{
          'user_id': userId,
          'muted_user_id': mutedUserId,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> unmuteCallUser({
    required String userId,
    required String mutedUserId,
  }) =>
      _json(
        'POST',
        '/api/calls/unmute-user',
        body: <String, dynamic>{
          'user_id': userId,
          'muted_user_id': mutedUserId,
        },
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> mutedCallUsers({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/calls/muted-users?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    final rows = value?['users'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// Inbox message mute + delete (Vinay, 2026-11-21): mute messages
  /// from selected persons from the inbox long-press menu, and delete
  /// a whole conversation. Stored server-side so the setting survives
  /// reinstall — mirrors the call-mute methods above.
  Future<Map<String, dynamic>?> muteMessageUser({
    required String userId,
    required String mutedUserId,
  }) =>
      _json(
        'POST',
        '/api/messages/mute-user',
        body: <String, dynamic>{
          'user_id': userId,
          'muted_user_id': mutedUserId,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> unmuteMessageUser({
    required String userId,
    required String mutedUserId,
  }) =>
      _json(
        'POST',
        '/api/messages/unmute-user',
        body: <String, dynamic>{
          'user_id': userId,
          'muted_user_id': mutedUserId,
        },
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> mutedMessageUsers({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/messages/muted-users?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    final rows = value?['users'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<Map<String, dynamic>?> deleteConversation({
    required String userId,
    required String otherUserId,
  }) =>
      _json(
        'POST',
        '/api/messages/conversation/delete',
        body: <String, dynamic>{
          'user_id': userId,
          'other_user_id': otherUserId,
        },
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> officialMessages() async {
    final value = await _json('GET', '/api/messages/official');
    final rows = value?['notices'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<List<Map<String, dynamic>>> activityMessages({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/messages/activity?user_id=${Uri.encodeQueryComponent(userId)}',
      returnErrorBody: true,
    );
    final rows = value?['activity'];
    if (rows is! List) {
      // 2026-12-09: a failed fetch used to return [] with the server
      // error thrown away, so the Activity tab showed "No activity
      // yet" even when the welcome pack + wins existed on the server.
      lastActivityError =
          (value?['error']?.toString().trim() ?? '').isNotEmpty
              ? value!['error'].toString()
              : 'Could not load activity. Tap refresh to retry.';
      return const <Map<String, dynamic>>[];
    }
    lastActivityError = null;
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<bool> markActivityMessagesRead({
    required String userId,
    required List<String> itemIds,
  }) async {
    if (itemIds.isEmpty) return true;
    final value = await _json(
      'POST',
      '/api/messages/activity/read',
      body: <String, dynamic>{
        'user_id': userId,
        'item_ids': itemIds,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<Map<String, String?>> profileMedia({
    String? userId,
  }) async {
    final suffix = userId == null || userId.trim().isEmpty
        ? ''
        : '?user_id=${Uri.encodeQueryComponent(userId.trim())}';
    final value = await _json(
      'GET',
      '/api/profile-media$suffix',
      returnErrorBody: true,
    );
    final raw = value?['media'];
    if (raw is! Map) return const <String, String?>{};
    return raw.map(
      (key, item) => MapEntry(key.toString(), item?.toString()),
    );
  }

  Future<bool> saveProfileMedia({
    required String slot,
    required String assetKey,
  }) async {
    final value = await _json(
      'POST',
      '/api/profile-media',
      returnErrorBody: true,
      body: <String, dynamic>{
        'slot': slot,
        'asset_key': assetKey,
      },
    );
    return value?['ok'] == true;
  }

  Future<bool> deleteProfileMedia({
    required String slot,
  }) async {
    final value = await _json(
      'DELETE',
      '/api/profile-media',
      returnErrorBody: true,
      body: <String, dynamic>{
        'slot': slot,
        'confirm_remove': true,
      },
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> profileTrends({
    required String userId,
    int limit = 40,
  }) async {
    final value = await _json(
      'GET',
      '/api/profile/trends?user_id=${Uri.encodeQueryComponent(userId)}&limit=$limit',
      returnErrorBody: true,
    );
    final rows = value?['trends'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> addProfileTrend({
    required String userId,
    required String text,
  }) =>
      _json(
        'POST',
        '/api/profile/trends',
        body: <String, dynamic>{
          'user_id': userId,
          'text': text,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> socialStats({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/social/stats?user_id=${Uri.encodeQueryComponent(userId)}',
      );

  Future<bool> followStatus({
    required String userId,
    required String targetUserId,
  }) async {
    final value = await _json(
      'GET',
      '/api/social/follow?user_id=${Uri.encodeQueryComponent(userId)}'
      '&target_user_id=${Uri.encodeQueryComponent(targetUserId)}',
    );
    return value?['following'] == true;
  }

  Future<bool> setUserFollow({
    required String userId,
    required String targetUserId,
    required bool follow,
  }) async {
    final value = await _json(
      'POST',
      '/api/social/follow',
      body: <String, dynamic>{
        'user_id': userId,
        'target_user_id': targetUserId,
        'follow': follow,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true && value?['following'] == follow;
  }

  Future<List<Map<String, dynamic>>> blockedUsers({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/social/blocked?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['blocked'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<bool> setUserBlocked({
    required String userId,
    required String targetUserId,
    required bool blocked,
  }) async {
    final value = await _json(
      'POST',
      '/api/social/block',
      body: <String, dynamic>{
        'user_id': userId,
        'target_user_id': targetUserId,
        'blocked': blocked,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true && value?['blocked'] == blocked;
  }

  /// Look a user up by the public ID shown on their profile, for Block by ID.
  /// Returns null when no (visible) user has that ID.
  Future<Map<String, dynamic>?> userByPublicId(String publicId) async {
    final value = await _json(
      'GET',
      '/api/users/by-public-id?public_id=${Uri.encodeQueryComponent(publicId)}',
    );
    if (value?['ok'] != true) return null;
    final user = value?['user'];
    return user is Map ? Map<String, dynamic>.from(user) : null;
  }

  Future<List<Map<String, dynamic>>> followers({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/social/followers?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['followers'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<List<Map<String, dynamic>>> following({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/social/following?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['following'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<List<Map<String, dynamic>>> mineTasks({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/tasks?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['tasks'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  /// Global search: rooms by name/ID + users by name/public ID, from the
  /// server (not just the rooms already loaded on this device).
  Future<Map<String, List<Map<String, dynamic>>>> search({
    required String query,
  }) async {
    final value = await _json(
      'GET',
      '/api/search?q=${Uri.encodeQueryComponent(query)}',
    );
    List<Map<String, dynamic>> rows(dynamic raw) {
      if (raw is! List) return const <Map<String, dynamic>>[];
      return raw
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
    }
    return <String, List<Map<String, dynamic>>>{
      'rooms': rows(value?['rooms']),
      'users': rows(value?['users']),
    };
  }

  Future<Map<String, dynamic>?> claimMineTask({
    required String userId,
    required String taskId,
  }) =>
      _json(
        'POST',
        '/api/tasks/claim',
        body: <String, dynamic>{
          'user_id': userId,
          'task_id': taskId,
        },
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> feedbackHistory({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/feedback?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['feedback'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<bool> submitFeedback({
    required String userId,
    required String category,
    required String message,
    String? deviceInfo,
    String? screenshotKey,
  }) async {
    final value = await _json(
      'POST',
      '/api/feedback',
      body: <String, dynamic>{
        'user_id': userId,
        'category': category,
        'message': message,
        if (deviceInfo != null && deviceInfo.isNotEmpty)
          'device_info': deviceInfo,
        if (screenshotKey != null && screenshotKey.isNotEmpty)
          'screenshot_key': screenshotKey,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  /// Sends one automatic crash report. Never throws: a failed send must
  /// never crash the app a second time.
  Future<bool> submitCrashReport({
    required String userId,
    required String error,
    String stack = '',
    String route = '',
    String deviceInfo = '',
    String appVersion = '',
  }) async {
    try {
      final value = await _json(
        'POST',
        '/api/crash-report',
        body: <String, dynamic>{
          'user_id': userId,
          'error': error,
          'stack': stack,
          'route': route,
          'device_info': deviceInfo,
          'app_version': appVersion,
        },
        returnErrorBody: true,
      );
      return value?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Ghost2 app-problem report (2026-12-19), sirf apne GCloud
  /// backend par. Never throws.
  Future<bool> submitProblemReport({
    required String userId,
    required String type,
    String route = '',
    int? durationMs,
    String errorCode = '',
    String giftId = '',
    String roomId = '',
    String message = '',
    String deviceInfo = '',
    String appVersion = '',
  }) async {
    try {
      final value = await _json(
        'POST',
        '/api/ghost2/problem-report',
        body: <String, dynamic>{
          'user_id': userId,
          'type': type,
          'route': route,
          if (durationMs != null) 'duration_ms': durationMs,
          'error_code': errorCode,
          'gift_id': giftId,
          'room_id': roomId,
          'message': message,
          'device_info': deviceInfo,
          'app_version': appVersion,
        },
        returnErrorBody: true,
      );
      return value?['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> medals({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/medals?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['medals'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<List<Map<String, dynamic>>> familyList({String? country}) async {
    // Local scope (Top Families page, 2026-11-24): when a country is
    // given, the worker lists only families whose leader is there.
    final query = country != null && country.trim().isNotEmpty
        ? '/api/family/list?limit=100&country=${Uri.encodeQueryComponent(country.trim())}'
        : '/api/family/list?limit=100';
    final value = await _json('GET', query);
    final rows = value?['families'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<Map<String, dynamic>?> familyState({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/family?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> createFamily({
    required String userId,
    required String name,
    required String tag,
    bool approvalRequired = true,
    String? logoKey,
  }) =>
      _json(
        'POST',
        '/api/family/create',
        body: <String, dynamic>{
          'user_id': userId,
          'name': name,
          'tag': tag,
          'approval_required': approvalRequired,
          if (logoKey != null && logoKey.isNotEmpty) 'logo_key': logoKey,
        },
        returnErrorBody: true,
      );

  /// Sends a join request (approval family) or joins directly (open
  /// family). Returns both flags: [ok] means the server accepted the
  /// call, [joined] means the user is a member right now (Mr. Wrong,
  /// 2026-11-24: "Join button per touch kar ke family me id join bhi
  /// nhi ho rahi" — the old bool-only return hid the direct-join case,
  /// so both pages said "request sent" even when the user had joined).
  Future<({bool ok, bool joined})> requestFamilyJoin({
    required String userId,
    required String familyId,
  }) async {
    final value = await _json(
      'POST',
      '/api/family/join-request',
      body: <String, dynamic>{
        'user_id': userId,
        'family_id': familyId,
      },
      returnErrorBody: true,
    );
    return (
      ok: value?['ok'] == true,
      joined: value?['joined'] == true,
    );
  }

  Future<bool> resolveFamilyJoin({
    required String userId,
    required String targetUserId,
    required bool approve,
  }) async {
    final value = await _json(
      'POST',
      '/api/family/join-request/resolve',
      body: <String, dynamic>{
        'user_id': userId,
        'target_user_id': targetUserId,
        'approve': approve,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<bool> setFamilyAdmin({
    required String userId,
    required String targetUserId,
    required bool admin,
  }) async {
    final value = await _json(
      'POST',
      '/api/family/admin',
      body: <String, dynamic>{
        'user_id': userId,
        'target_user_id': targetUserId,
        'admin': admin,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<bool> removeFamilyMember({
    required String userId,
    required String targetUserId,
  }) async {
    final value = await _json(
      'POST',
      '/api/family/member/remove',
      body: <String, dynamic>{
        'user_id': userId,
        'target_user_id': targetUserId,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<bool> leaveFamily({
    required String userId,
  }) async {
    final value = await _json(
      'POST',
      '/api/family/leave',
      body: <String, dynamic>{'user_id': userId},
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> updateFamilyNameTag({
    required String userId,
    String? name,
    String? tag,
  }) =>
      _json(
        'POST',
        '/api/family/update',
        body: <String, dynamic>{
          'user_id': userId,
          if (name != null) 'name': name,
          if (tag != null) 'tag': tag,
        },
        returnErrorBody: true,
      );

  Future<bool> updateFamilyNotice({
    required String userId,
    required String notice,
  }) async {
    final value = await _json(
      'POST',
      '/api/family/notice',
      body: <String, dynamic>{
        'user_id': userId,
        'notice': notice,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> familyWalletTransfers({
    int limit = 100,
  }) async {
    final value = await _json(
      'GET',
      '/api/family/wallet/transfers?limit=$limit',
      returnErrorBody: true,
    );
    final rows = value?['transfers'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> sendFamilyCoins({
    required String receiverUserId,
    required int coins,
  }) =>
      _json(
        'POST',
        '/api/family/wallet/send',
        returnErrorBody: true,
        body: <String, dynamic>{
          'receiver_user_id': receiverUserId,
          'coins': coins,
        },
      );

  Future<Map<String, dynamic>?> familyCheckIn({
    required String userId,
  }) =>
      _json(
        'POST',
        '/api/family/check-in',
        body: <String, dynamic>{'user_id': userId},
        returnErrorBody: true,
      );

  /// Family detail page (Mr. Wrong, 2026-11-24): HOME tab — EXP card,
  /// rank, announcement, top members, member list, family room.
  Future<Map<String, dynamic>?> familyDetail({
    required String familyId,
  }) =>
      _json(
        'GET',
        '/api/family/detail?family_id=${Uri.encodeQueryComponent(familyId)}',
        returnErrorBody: true,
      );

  /// Ranking of the Month (Mr. Wrong, 2026-11-24): Charm / Wealth /
  /// Active Star tabs inside one family.
  Future<Map<String, dynamic>?> familyMonthlyRanking({
    required String familyId,
    required String kind,
  }) =>
      _json(
        'GET',
        '/api/family/monthly-ranking?family_id=${Uri.encodeQueryComponent(familyId)}&kind=${Uri.encodeQueryComponent(kind)}',
        returnErrorBody: true,
      );

  /// Family daily tasks (Mr. Wrong, 2026-11-24): sign-in / stay / mic.
  Future<Map<String, dynamic>?> familyTasks() => _json(
        'GET',
        '/api/family/tasks',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> familyTaskProgress({
    required String userId,
    required String kind,
    required int minutes,
  }) =>
      _json(
        'POST',
        '/api/family/task/progress',
        body: <String, dynamic>{
          'user_id': userId,
          'kind': kind,
          'minutes': minutes,
        },
        returnErrorBody: true,
      );

  /// Family vault reward history (level-up + monthly top-10).
  Future<List<Map<String, dynamic>>> familyVault({
    required String familyId,
    int limit = 50,
  }) async {
    final value = await _json(
      'GET',
      '/api/family/vault?family_id=${Uri.encodeQueryComponent(familyId)}&limit=$limit',
      returnErrorBody: true,
    );
    final rows = value?['history'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  /// Family Trends feed (Mr. Wrong, 2026-11-24).
  Future<List<Map<String, dynamic>>> familyTrends({
    required String familyId,
    int limit = 50,
  }) async {
    final value = await _json(
      'GET',
      '/api/family/trends?family_id=${Uri.encodeQueryComponent(familyId)}&limit=$limit',
      returnErrorBody: true,
    );
    final rows = value?['posts'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> createFamilyTrendPost({
    required String userId,
    required String text,
  }) =>
      _json(
        'POST',
        '/api/family/trends/post',
        body: <String, dynamic>{'user_id': userId, 'text': text},
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> likeFamilyTrendPost({
    required String userId,
    required String postId,
  }) =>
      _json(
        'POST',
        '/api/family/trends/like',
        body: <String, dynamic>{'user_id': userId, 'post_id': postId},
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> commentFamilyTrendPost({
    required String userId,
    required String postId,
    required String text,
  }) =>
      _json(
        'POST',
        '/api/family/trends/comment',
        body: <String, dynamic>{
          'user_id': userId,
          'post_id': postId,
          'text': text,
        },
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> familyTrendComments({
    required String postId,
  }) async {
    final value = await _json(
      'GET',
      '/api/family/trends/comments?post_id=${Uri.encodeQueryComponent(postId)}',
      returnErrorBody: true,
    );
    final rows = value?['comments'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  /// Family Weekly Rewards (Mr. Wrong, 2026-11-24): this week's
  /// gifting, tiers, and the This/Last period member rankings.
  Future<Map<String, dynamic>?> familyWeekly({
    required String familyId,
  }) =>
      _json(
        'GET',
        '/api/family/weekly?family_id=${Uri.encodeQueryComponent(familyId)}',
        returnErrorBody: true,
      );

  /// Daily Lucky Wheel SPIN (Mr. Wrong, 2026-11-24): the EVENT hold is
  /// LIFTED — one spin per user per day, family draws by rank.
  Future<Map<String, dynamic>?> familyLuckyWheelSpin({
    required String userId,
    required String familyId,
  }) =>
      _json(
        'POST',
        '/api/family/lucky-wheel/spin',
        body: <String, dynamic>{
          'user_id': userId,
          'family_id': familyId,
        },
        returnErrorBody: true,
      );

  /// Today's Family Lucky Draw Records (Mr. Wrong, 2026-11-24). The
  /// wheel SPIN is on HOLD (event) — empty until the event is built.
  Future<List<Map<String, dynamic>>> familyLuckyDrawRecords({
    required String familyId,
    int limit = 100,
  }) async {
    final value = await _json(
      'GET',
      '/api/family/lucky-draw-records?family_id=${Uri.encodeQueryComponent(familyId)}&limit=$limit',
      returnErrorBody: true,
    );
    final rows = value?['records'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> cpState({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/cp?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );


  Future<Map<String, dynamic>?> cpRequest({
    required String userId,
    required String targetUserId,
  }) =>
      _json(
        'POST',
        '/api/cp/request',
        body: <String, dynamic>{
          'user_id': userId,
          'target_user_id': targetUserId,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> cpRespond({
    required String userId,
    required bool accept,
  }) =>
      _json(
        'POST',
        '/api/cp/respond',
        body: <String, dynamic>{
          'user_id': userId,
          'accept': accept,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> cpDisconnectRequest({
    required String userId,
  }) =>
      _json(
        'POST',
        '/api/cp/disconnect/request',
        body: <String, dynamic>{'user_id': userId},
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> cpDisconnectRespond({
    required String userId,
    required bool accept,
  }) =>
      _json(
        'POST',
        '/api/cp/disconnect/respond',
        body: <String, dynamic>{
          'user_id': userId,
          'accept': accept,
        },
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> cpHeartbeat({
    required String userId,
    required String action,
    String? choice,
  }) =>
      _json(
        'POST',
        '/api/cp/heartbeat',
        body: <String, dynamic>{
          'user_id': userId,
          'action': action,
          if (choice != null) 'choice': choice,
        },
        returnErrorBody: true,
      );

  Future<bool> cpDisconnect({
    required String userId,
  }) async {
    final value = await _json(
      'POST',
      '/api/cp/disconnect',
      body: <String, dynamic>{'user_id': userId},
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> cpSetRing({
    required String userId,
    String? ringId,
  }) =>
      _json(
        'POST',
        '/api/cp/ring',
        body: <String, dynamic>{
          'user_id': userId,
          'ring_id': ringId ?? '',
        },
        returnErrorBody: true,
      );

  Future<List<Map<String, dynamic>>> cpMemories({
    required String userId,
  }) async {
    final value = await _json(
      'GET',
      '/api/cp/memories?user_id=${Uri.encodeQueryComponent(userId)}',
    );
    final rows = value?['memories'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<bool> addCpMemory({
    required String userId,
    required String text,
  }) async {
    final value = await _json(
      'POST',
      '/api/cp/memories',
      body: <String, dynamic>{
        'user_id': userId,
        'text': text,
      },
      returnErrorBody: true,
    );
    return value?['ok'] == true;
  }

  Future<List<Map<String, dynamic>>> cpRanking() async {
    final value = await _json('GET', '/api/cp/ranking?limit=100');
    final rows = value?['ranking'];
    if (rows is! List) return const <Map<String, dynamic>>[];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  Future<bool> inviteAladdinMic({
    required String roomId,
    required String hostUserId,
    required String inviteeUserId,
  }) async {
    final value = await _json(
      'POST',
      '/api/rooms/${Uri.encodeComponent(roomId)}/lamp/invite',
      body: <String, dynamic>{
        'host_user_id': hostUserId,
        'invitee_user_id': inviteeUserId,
      },
    );
    return value?['ok'] == true;
  }

  Future<Map<String, dynamic>?> inviteSummary({
    required String userId,
  }) =>
      _json(
        'GET',
        '/api/invite/summary?user_id=${Uri.encodeQueryComponent(userId)}',
        returnErrorBody: true,
      );

  Future<Map<String, dynamic>?> bindInvitationCode({
    required String userId,
    required String invitationCode,
  }) =>
      _json(
        'POST',
        '/api/invite/bind',
        body: <String, dynamic>{
          'user_id': userId,
          'invitation_code': invitationCode,
          // One device, one ID uses an invite code (Vinay, 2026-11-23):
          // the server rejects a second account binding from this device.
          if ((deviceKey?.trim() ?? '').isNotEmpty)
            'device_key': deviceKey!.trim(),
        },
        returnErrorBody: true,
      );

  /// Withdraw referral dollars to a coin seller / merchant (worker:
  /// POST /api/invite/withdraw). One fresh idempotency key per attempt
  /// so a retry of the same attempt returns the original withdrawal
  /// instead of paying twice.
  Future<Map<String, dynamic>?> withdrawInviteDollars({
    required String userId,
    required String providerUserId,
    required int amountUsdCents,
  }) =>
      _json(
        'POST',
        '/api/invite/withdraw',
        body: <String, dynamic>{
          'user_id': userId,
          'provider_user_id': providerUserId,
          'amount_usd_cents': amountUsdCents,
          'idempotency_key': idempotencyKey(),
        },
        returnErrorBody: true,
      );


}
