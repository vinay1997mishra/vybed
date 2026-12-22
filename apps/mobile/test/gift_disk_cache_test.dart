import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Gift / lamp / game disk cache (2026-12-07, Mr. Wrong): "Jo ek baar
// download ho jaye, wo SAVE ho jayega aur DUBARA download NAHI hoga."
// The catalog lives in SharedPreferences, tile PNGs in
// getApplicationDocumentsDirectory()/gift_media/, SVGA in the built-in
// SVGACache (1 year, 200 MB), lamp page media in lamp_media/, game art
// in game_media/. The hardcoded featured list stays deleted.
void main() {
  test('gift catalog reads the disk cache first, meta-checks in background', () {
    final api = File('lib/infra/backend_api.dart').readAsStringSync();
    expect(api, contains('gift_catalog_json'));
    expect(api, contains('gift_catalog_hash'));
    expect(api, contains('gift_catalog_user'));
    expect(api, contains("'/api/gifts/catalog-meta?user_id="));
    expect(api, contains('catalogMeta('));
    expect(api, contains('_readDiskCatalog'));
    expect(api, contains('_refreshGiftCatalogIfChanged'));
    expect(api, isNot(contains('_featuredRoomGifts')));
  });

  test('worker serves the catalog-meta endpoint behind a session', () {
    final worker = File('../worker/src/index.js').readAsStringSync();
    expect(worker, contains('"/api/gifts/catalog-meta"'));
    expect(worker, contains('giftCatalogVersion(db)'));
    expect(worker, contains('giftCatalogUpdatedAt(db)'));
  });

  test('gift tiles render from the disk cache, never a spinner', () {
    final preview =
        File('lib/widgets/gift_media_preview.dart').readAsStringSync();
    expect(preview, contains('MediaDiskCache.download'));
    expect(preview, contains('MediaCacheArea.gift'));
    expect(preview, contains('Image.file'));
    // Instant thumb while the disk copy downloads (2026-12-14): the
    // gift box must show photos at once, never sit blank.
    expect(preview, contains('Image.network'));
    expect(preview, contains('giftThumbUrl'));
    expect(preview, isNot(contains('CircularProgressIndicator')));

    // Thumb comes straight from the public asset bucket, and a
    // committed GCloud gift send maps onto the fields the room
    // reads, so coins-cut is never shown as "not sent".
    final api = File('lib/infra/backend_api.dart').readAsStringSync();
    expect(api, contains('assetBase'));
    expect(api, contains('/gifts/thumb/'));
    expect(api, contains('normalizeGiftSendResult'));
    expect(api, contains('sender_coin_balance'));

    final cache = File('lib/infra/gift_media_cache.dart').readAsStringSync();
    expect(cache, contains("gift('gift_media')"));
    expect(cache, contains("lamp('lamp_media')"));
    expect(cache, contains("game('game_media')"));
    expect(cache, contains('getApplicationDocumentsDirectory'));
    expect(cache, contains('pruneRemoved'));
    expect(cache, contains('syncGiftTiles'));
    // Tile thumbs win the network; effect videos trickle behind.
    expect(cache, contains('Thumbs FIRST'));
    expect(cache, contains('concurrency: 2'));
    expect(cache, contains('precacheLampPageMedia'));
  });

  test('sent gift shows saaf, never pure transparent (2026-12-14 raat)', () {
    final preview =
        File('lib/widgets/gift_media_preview.dart').readAsStringSync();
    // First frame hi photo: synchronous disk peek, gapless swap,
    // and no thumb -> full-size swap mid-effect (that blanked the
    // sent gift while the big PNG decoded).
    expect(preview, contains('_peekTile()'));
    expect(preview, contains('peekCached'));
    expect(preview, contains('gaplessPlayback: true'));
    expect(preview, contains('Never swap thumb -> full-size'));
    expect(preview, contains('_networkThumb(assetKey)'));

    final room = File('lib/screens/room_screen.dart').readAsStringSync();
    // Full opacity, sirf aakhir me halka fade, bada size, lamba
    // hold, aur continuous combo par har press restart.
    expect(room, contains('transparent bilkul nahi'));
    expect(room, contains('1.0 - 0.65'));
    // Jeevant: bada gift screen width se (62%), photo na ho to
    // designed fallback (55%). Lucky final 2026-12-19: chaudai
    // karib 1/4, niche se turant seat DP, hold nahi, peeche
    // yellow parda permanent gaya.
    expect(room, contains('(isLuckyGift ? .25 : .62)'));
    expect(room, contains('JeevantGiftFallback('));
    expect(room, contains('(isLuckyGift ? .25 : .55)'));
    expect(room, contains('milliseconds: isGoldenTeaCup'));
    expect(room, contains('? _goldenTeaCupShowMs'));
    expect(room, isNot(contains('0x66FFD45A')));
    expect(room, contains('continuous sending'));
    // SVGA dialog: photo peeche + band hone ka timer, transparent
    // dialog kabhi atka nahi rehta.
    expect(room, contains('svgaCloseTimer'));
    expect(room, contains('svgaAssetKey'));
  });

  test('gift-box open prefetches only missing tile PNGs, never SVGA', () {
    final gifts = File('lib/screens/gifts_screen.dart').readAsStringSync();
    expect(gifts, contains('MediaDiskCache.syncGiftTiles'));
    expect(gifts, isNot(contains('precacheLampPageMedia')));
  });

  test('SVGA cache keeps a downloaded gift for a year (200 MB cap)', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('SVGACache.shared.setMaxAge'));
    expect(main, contains('Duration(days: 365)'));
    expect(main, contains('setMaxCacheSize(200 * 1024 * 1024)'));
  });

  test('lamp open warms the lamp media cache, game art uses the game cache', () {
    final room = File('lib/screens/room_screen.dart').readAsStringSync();
    expect(room, contains('MediaDiskCache.precacheLampPageMedia'));

    final greedy =
        File('lib/screens/greedy_girl_screen.dart').readAsStringSync();
    expect(greedy, contains('DiskCachedImage'));
    expect(greedy, contains('MediaCacheArea.game'));

    final party =
        File('lib/screens/fruit_party_screen.dart').readAsStringSync();
    expect(party, contains('DiskCachedImage'));
    expect(party, contains('MediaCacheArea.game'));
  });
}
