// Phone display cache (Mr. Wrong, 2026-12-12): DP, naam, settings aur
// gift media phone par PERMANENT — "download rahe jab tak wo app delete
// na kare". NO TTL, no expiry, no auto-clear, no eviction, logout par
// delete nahi (sirf access band). Coins/diamond/ID ka asal record
// server par hi hai; is cache me raw ID, coins, diamond ya token kabhi
// persist nahi hota — scope ek one-way hash hai, ID wapas nahi nikalta.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DisplayCache {
  DisplayCache({this.app = appId});

  /// Build constant — server/user se kabhi nahi aata. Ek app ka cache
  /// dusre app me kabhi nahi dikhega (alag namespace + alag storage).
  static const String appId = 'vybed';
  final String app;

  String? _scope;

  static const Set<String> _forbidden = <String>{
    'coins', 'coin', 'diamonds', 'diamond', 'balance', 'wallet', 'id',
    'uid', 'userId', 'user_id', 'public_id', 'token', 'accessToken',
    'refreshToken', 'password', 'seed', 'secret', 'session', 'auth',
  };
  static const List<String> _profileFields = <String>[
    'displayName', 'dpUrl', 'dpMediaKey', 'frameRef', 'bio',
  ];
  static const List<String> _accountSettings = <String>[
    'theme', 'language', 'notifications', 'display',
  ];
  static const List<String> _localPrefs = <String>[
    'localVolume', 'bannerSeen', 'haptics', 'reduceMotion',
  ];

  /// One-way per-user scope. The live user key itself is never stored.
  static String scopeFor(String liveUserKey, {String app = appId}) =>
      sha256
          .convert(utf8.encode('$app:$liveUserKey'))
          .toString()
          .substring(0, 32);

  void bindSession(String liveUserKey) => _scope = scopeFor(liveUserKey, app: app);

  /// Logout: data phone par rehta hai, sirf access band ho jata hai.
  /// Wahi user wapas login kare to saved data turant milta hai; dusra
  /// user purana data dekh/access nahi sakta.
  void unbindSession() => _scope = null;

  bool get isBound => _scope != null;
  String get _s => _scope ?? (throw StateError('no live session bound'));
  String _key(String kind) => 'dc:v1:$app:$_s:$kind';

  Map<String, dynamic> _pick(Map<dynamic, dynamic>? src, List<String> fields) =>
      <String, dynamic>{
        for (final String f in fields)
          if (src != null && src[f] != null && !_forbidden.contains(f))
            f: _strip(src[f]),
      };

  dynamic _strip(dynamic v) {
    if (v is Map) {
      return <String, dynamic>{
        for (final MapEntry<dynamic, dynamic> e in v.entries)
          if (!_forbidden.contains(e.key)) e.key.toString(): _strip(e.value),
      };
    }
    if (v is List) return v.map(_strip).toList();
    return v;
  }

  Future<Map<String, dynamic>?> read(String kind) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(_key(kind));
    if (raw == null) return null;
    try {
      final dynamic decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null; // corrupt = miss; server fresh overwrite karega
    }
  }

  Future<void> _write(String kind, Map<String, dynamic> value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key(kind), jsonEncode(_strip(value)));
  }

  /// Server fresh hamesha jeet-ta hai. updatedAt sirf jaankari hai —
  /// expiry kabhi nahi, kitna bhi purana cache render hota hai.
  /// Coins/diamond/ID/token payload me hon to bhi strip ho jate hain.
  Future<Map<String, dynamic>> saveFromServer(
    Map<String, dynamic> payload, {
    String? etag,
    int? serverVersion,
  }) async {
    final Map<String, dynamic> profile = <String, dynamic>{
      ..._pick(payload, _profileFields),
      'settings': _pick(
        payload['settings'] is Map
            ? payload['settings'] as Map<dynamic, dynamic>
            : null,
        _accountSettings,
      ),
      'etag': etag,
      'serverVersion': serverVersion,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    };
    await _write('profile', profile);
    return profile;
  }

  Future<Map<String, dynamic>> saveLocalPrefs(
    Map<String, dynamic> prefs,
  ) async {
    final Map<String, dynamic> merged = <String, dynamic>{
      ...?await read('localPrefs'),
      ..._pick(prefs, _localPrefs),
    };
    await _write('localPrefs', merged);
    return merged;
  }

  /// App open: pehle cache turant render, peeche server fresh.
  /// Offline/304/fail par cache jaisa hai waisa — kabhi clear nahi.
  Future<void> openAndRevalidate({
    required void Function(Map<String, dynamic> profile, String source) render,
    required Future<({Map<String, dynamic>? payload, String? etag})> Function(
      String? etag,
    ) fetchFresh,
  }) async {
    final Map<String, dynamic>? cached = await read('profile');
    if (cached != null) render(cached, 'cache');
    try {
      final ({Map<String, dynamic>? payload, String? etag}) fresh =
          await fetchFresh(cached?['etag'] as String?);
      if (fresh.payload == null) return; // 304: cache hi final
      final Map<String, dynamic> profile =
          await saveFromServer(fresh.payload!, etag: fresh.etag);
      render(profile, 'server');
    } catch (_) {
      // Offline: cached render hi final hai, kuch delete nahi hota.
    }
  }

  /// Media permanent + content-addressed dedupe. DP per-user scope me,
  /// gift media per-app. App-private documents dir — app delete par hi
  /// OS saaf karta hai, usse pehle kabhi nahi.
  Future<File> ensureMedia({
    required String kind, // 'dp' | 'gift'
    required String contentHash,
    required String ext,
    required Future<List<int>> Function() download,
    Directory? baseDir,
  }) async {
    final Directory docs = baseDir ?? await getApplicationDocumentsDirectory();
    final String rel = kind == 'dp'
        ? 'display-cache/users/$_s/dp/$contentHash.$ext'
        : 'display-cache/gift-media/$app/$contentHash.$ext';
    final File file = File('${docs.path}/$rel');
    if (await file.exists()) return file; // permanent hit, re-download nahi
    await file.parent.create(recursive: true);
    final File tmp = File('${file.path}.part');
    await tmp.writeAsBytes(await download(), flush: true);
    return tmp.rename(file.path); // aadhi file kabhi final nahi banti
  }
  // NOTE: expire/evict/clearAll jaan-boojh kar NAHI hai.
}
