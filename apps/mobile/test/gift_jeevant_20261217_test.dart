import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final room = File('lib/screens/room_screen.dart').readAsStringSync();
  final jeevant = File('lib/screens/gift_jeevant.dart').readAsStringSync();

  test('jeevant gift bada, gold border nahi, fallback hai', () {
    expect(room, contains('size.width * .62'));
    expect(room, contains('size.width * .55'));
    expect(room, contains('JeevantGiftFallback'));
    expect(room, contains('final fullAnimation = svgaKey.isNotEmpty;'));
    expect(room, isNot(contains('seatDiameter * (isBigGift')));
    expect(jeevant, contains('JeevantRain'));
    expect(jeevant, contains('JeevantCountingStrip'));
    expect(jeevant, contains('JeevantChatWinCard'));
  });

  test('gola + blue strip gaya, counting strip milestone ke saath', () {
    expect(room, isNot(contains('_showCountBubble')));
    expect(room, isNot(contains('_luckySendStrip')));
    expect(room, isNot(contains("'receive'")));
    expect(jeevant, contains('milestones'));
    expect(jeevant, contains(r"'+$coins'"));
    expect(room, contains('_registerJeevantEffect'));
    expect(room, contains('_rollbackJeevantEffect'));
  });

  test('win orb sirf 5x upar, parallel gift, lucky 20 percent', () {
    expect(room, contains('multiplier <= 5'));
    expect(room, isNot(contains('_giftPlaybackQueue')));
    expect(room, contains('while (_jeevantEffects.length > 4)'));
    expect(room, contains('(jeevantCost * 20) ~/ 100'));
    expect(room, contains('_jeevantChatGiftCard'));
  });

  test('bada gift screen overlay me, seat tile me band nahi', () {
    // Emulator 2026-12-18: seat ke andar Positioned.fill ne 62% gift
    // ko seat size par clamp kar diya tha, gift chhota dikha.
    expect(room, contains('_giftEffects'));
    expect(room, contains('while (_giftEffects.length > 4)'));
    expect(room, contains('_giftFlightTargetOffset'));
    expect(room, isNot(contains('activeGiftEffect')));
    expect(room, isNot(contains('showGiftImpact')));
  });

  test('100x win banner global, 100x se neeche bada banner nahi', () {
    // Mr. Wrong, 2026-12-18: kisi bhi room me 100x+ jeet ho to
    // banner sabhi rooms me; 100x se neeche bada banner nahi.
    expect(room, contains('final passesBannerGate = multiplier >= 100 && multiplier <= 5000;'));
    expect(room, contains('if (multiplier < 100 || multiplier > 5000) continue;'));
    expect(room, contains('if (multiplier < 100 || multiplier > 5000) return;'));
    expect(room, isNot(contains('totalCost < 400000')));
  });

  test('combo press parallel, 100 gift 30 sec ke liye queue nahi rukti', () {
    // Mr. Wrong, 2026-12-18: 30 sec me 100 gift, har gift show.
    expect(room, contains('inFlight.length < 6'));
    expect(room, contains('pressWinBox'));
  });

  test('Lucky gift app me bundled, bade Normal server se', () {
    // Mr. Wrong, 2026-12-18: Lucky turant dikhe, server wait nahi.
    final preview =
        File('lib/widgets/gift_media_preview.dart').readAsStringSync();
    expect(preview, contains('bundledLuckyGiftIds'));
    expect(preview, contains("'glass-balloon'"));
    expect(preview, contains('bundledLuckyAssetForKey'));
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('assets/gifts/lucky/'));
  });

  test('banner win badi to aur luxury, 100 se 5000 tak', () {
    final banner =
        File('lib/widgets/top_room_banner.dart').readAsStringSync();
    expect(banner, contains('luckyLuxuryTier'));
    expect(banner, contains('< 200 => 1'));
    expect(banner, contains('< 2500 => 4'));
  });
}
