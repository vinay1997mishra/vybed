import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vybed/infra/backend_api.dart';
import 'package:vybed/infra/display_cache.dart';

// Phone display cache (2026-12-12): DP/naam/settings permanent, app
// delete tak. Coins/diamond/ID/token kabhi persist nahi.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('server profile saves display fields, strips money/id/token', () async {
    final DisplayCache cache = DisplayCache()..bindSession('91000001');
    await cache.saveFromServer(<String, dynamic>{
      'displayName': 'Asha',
      'dpMediaKey': 'users/x/dp/1.jpg',
      'bio': 'hi',
      'coins': 5000000,
      'diamonds': 99,
      'id': '91000001',
      'user_id': '91000001',
      'token': 'secret-token',
      'settings': <String, dynamic>{
        'language': 'Hindi',
        'coins': 1,
        'nested': <String, dynamic>{'token': 'x'},
      },
    });
    final Map<String, dynamic>? profile = await cache.read('profile');
    expect(profile?['displayName'], 'Asha');
    expect(profile?['dpMediaKey'], 'users/x/dp/1.jpg');
    final String raw = jsonEncode(profile);
    expect(raw, isNot(contains('5000000')));
    expect(raw, isNot(contains('91000001')));
    expect(raw, isNot(contains('secret-token')));
    expect((profile?['settings'] as Map)['language'], 'Hindi');
  });

  test('per-user isolation; logout keeps data, blocks access', () async {
    final DisplayCache cache = DisplayCache()..bindSession('user-a');
    await cache.saveFromServer(
        <String, dynamic>{'displayName': 'A', 'dpMediaKey': 'a.jpg'});
    cache.unbindSession();
    // Dusra user purana data nahi dekh sakta.
    cache.bindSession('user-b');
    expect(await cache.read('profile'), isNull);
    await cache.saveFromServer(<String, dynamic>{'displayName': 'B'});
    // Wahi pehla user wapas: saved data turant, delete nahi hua tha.
    cache.bindSession('user-a');
    expect((await cache.read('profile'))?['displayName'], 'A');
  });

  test('scope is one-way hash, raw id never in keys', () async {
    final String scope = DisplayCache.scopeFor('91000001');
    expect(scope.length, 32);
    expect(scope, isNot(contains('91000001')));
    final DisplayCache cache = DisplayCache()..bindSession('91000001');
    await cache.saveFromServer(<String, dynamic>{'displayName': 'A'});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    for (final String key in prefs.getKeys()) {
      expect(key, isNot(contains('91000001')));
      expect(key, startsWith('dc:v1:vybed:'));
    }
  });

  test('no expiry: ancient cache still renders, offline keeps cache',
      () async {
    final DisplayCache cache = DisplayCache()..bindSession('user-a');
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'dc:v1:vybed:${DisplayCache.scopeFor('user-a')}:profile',
      jsonEncode(<String, dynamic>{
        'displayName': 'Old',
        'updatedAt': 0, // 1970 — phir bhi render, expiry nahi hai
      }),
    );
    final List<String> renders = <String>[];
    await cache.openAndRevalidate(
      render: (Map<String, dynamic> p, String source) =>
          renders.add('${p['displayName']}:$source'),
      fetchFresh: (String? etag) async => throw const SocketException('off'),
    );
    expect(renders, <String>['Old:cache']);
    expect((await cache.read('profile'))?['displayName'], 'Old');
  });

  test('server fresh wins over cache in revalidate', () async {
    final DisplayCache cache = DisplayCache()..bindSession('user-a');
    await cache.saveFromServer(<String, dynamic>{'displayName': 'Old'});
    final List<String> renders = <String>[];
    await cache.openAndRevalidate(
      render: (Map<String, dynamic> p, String source) =>
          renders.add('${p['displayName']}:$source'),
      fetchFresh: (String? etag) async => (
        payload: <String, dynamic>{'displayName': 'New', 'coins': 5},
        etag: 'e2',
      ),
    );
    expect(renders, <String>['Old:cache', 'New:server']);
  });

  test('media permanent + dedupe: second ensure does not download',
      () async {
    final Directory tmp =
        await Directory.systemTemp.createTemp('display_cache_test');
    addTearDown(() => tmp.delete(recursive: true));
    final DisplayCache cache = DisplayCache()..bindSession('user-a');
    int downloads = 0;
    Future<List<int>> download() async {
      downloads++;
      return <int>[1, 2, 3];
    }

    final File first = await cache.ensureMedia(
      kind: 'gift',
      contentHash: 'abc',
      ext: 'png',
      download: download,
      baseDir: tmp,
    );
    final File second = await cache.ensureMedia(
      kind: 'gift',
      contentHash: 'abc',
      ext: 'png',
      download: download,
      baseDir: tmp,
    );
    expect(first.path, second.path);
    expect(downloads, 1);
    expect(await second.readAsBytes(), <int>[1, 2, 3]);
  });

  test('every backend request carries x-app-id; money gets idempotency',
      () {
    expect(const BackendApi().fileHeaders['x-app-id'], 'vybed');
    final String api = File('lib/infra/backend_api.dart').readAsStringSync();
    expect(api, contains("request.headers.set('x-app-id', appId)"));
    expect(api, contains('_moneyPath'));
    expect(api, contains("'idempotency_key': idempotencyKeyOverride"));
    final String ws = File('lib/infra/live_socket.dart').readAsStringSync();
    expect(ws, contains('?app=\${BackendApi.appId}'));
    final String h5 = File('lib/h5/h5_page.dart').readAsStringSync();
    expect(h5, contains("'app': BackendApi.appId"));
    expect(h5, contains('DvxOffer'));
    expect(h5, contains('window.VybeD'));
    final String billing =
        File('lib/infra/play_billing.dart').readAsStringSync();
    expect(billing, contains('buyNonConsumable'));
    expect(billing, contains('ludo_one_time_offer'));
  });
}
