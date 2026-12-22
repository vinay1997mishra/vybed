import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final room = File('lib/screens/room_screen.dart').readAsStringSync();
  final jeevant = File('lib/screens/gift_jeevant.dart').readAsStringSync();

  test('jeevant gift bada, gold border nahi, fallback hai', () {
    expect(room, contains('isGoldenTeaCup'));
    expect(room, contains('(isLuckyGift ? .25 : .62)'));
    expect(room, contains('(isLuckyGift ? .25 : .55)'));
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

  test('combo touch turant, server count-batch, 120 gift 30 sec', () {
    // Mr. Wrong, 2026-12-20: touch par gift/counting turant, server
    // par queue ke touch count-batch me (max 20) — Select All me
    // har touch ke 12 alag send gir jate the, hisab exact nahi tha.
    expect(room, contains('if (take > 20) take = 20;'));
    expect(room, contains('pressCount: take,'));
    expect(room, contains('final effectiveCount = _giftComboCount * pressCount;'));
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

  test('Lucky gift niche se turant seat DP, 1/4 size, parda nahi', () {
    // Mr. Wrong final 2026-12-19: Lucky send karte hi turant niche
    // se seat DP ki taraf, beech me rukna nahi (hold 0), chaudai
    // karib 1/4 (62% bada nahi), peeche background/yellow parda
    // bilkul nahi, permanent remove.
    expect(room, contains('final holdEnd = isGoldenTeaCup'));
    expect(room, contains('? 0.86'));
    expect(room, contains('MediaQuery.sizeOf(context).height * .30'));
    expect(room, contains('_goldenTeaCupShowMs'));
    expect(room, isNot(contains('0x66FFD45A')));
    expect(jeevant, isNot(contains('0x88FF8FC7')));
  });

  test('Golden Tea Cup x1 bada centre, pura animation, combo fast', () {
    expect(room, contains("static const String _goldenTeaCupGiftId = 'golden-tea-cup';"));
    expect(room, contains('static const int _goldenTeaCupShowMs = 5800;'));
    expect(room, contains('!_isGoldenTeaCupSingle(gift)'));
    expect(room, contains('? .86'));
    expect(room, contains('? 0.86'));
  });

  test('banner win badi to aur luxury, 100 se 5000 tak', () {
    final banner =
        File('lib/widgets/top_room_banner.dart').readAsStringSync();
    expect(banner, contains('luckyLuxuryTier'));
    expect(banner, contains('< 200 => 1'));
    expect(banner, contains('< 2500 => 4'));
  });
}
