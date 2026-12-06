import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Dollar level (Vinay, 2026-11-23): a level based on the user's total
// recharge in dollars (L1 $2 ... L10 $250, L100 $11,000, L200 $25,000).
// It shows on the ID (profile) where the Wealth level card is, and inside
// the Wealth level screen.
// Level row (Mr. Wrong, 2026-12-06): the Mine page now shows Level as a
// menu row (not a Dollar Level half card) — it opens the separate ID Level
// page. The Dollar Level half card was removed per the FINAL Mine design.
void main() {
  test('profile shows a Level menu row that opens the ID Level page', () {
    final screen =
        File('lib/screens/profile_screen.dart').readAsStringSync();
    expect(screen, contains("title: 'Level',"));
    expect(screen, contains("subtitle: 'LV.\${state.idLevel}',"));
    // It opens the separate ID Level page.
    expect(
      screen,
      contains('builder: (_) => IdLevelScreen(state: state)'),
    );
  });

  test('wealth level screen shows the dollar level and lifetime recharge',
      () {
    final screen =
        File('lib/screens/mine_social_screens.dart').readAsStringSync();
    expect(screen, contains("stats['dollar_level']"));
    expect(screen, contains("stats['total_recharged_usd_cents']"));
    expect(screen, contains('Lifetime recharge: '));
    expect(screen, contains("title: const Text('Next dollar level')"));
    expect(screen, contains('total recharge required'));
  });
}
