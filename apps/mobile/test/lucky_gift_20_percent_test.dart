// Lucky 20% rule (Mr. Wrong, 2026-12-09).
//
// - A Lucky gift counts only 20% toward the seat-heart charm counter
//   (the 💓 count under a seat name): 100 coins of Lucky gift = 20 charm.
// - A normal gift still counts 100%.
// - The server sends is_lucky on every gift event, so the room screen
//   never has to guess the gift category from the catalog.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('seat-heart charm counter counts only 20% for a Lucky gift', () {
    final source = File('lib/screens/room_screen.dart').readAsStringSync();
    expect(source, contains("event['is_lucky'] == true"));
    expect(source, contains('isLuckyCharmGift ? charmTotal ~/ 5 : charmTotal'));
    expect(
      source,
      contains(
        '_recordCharm(\n        charmReceiverId,\n        isLuckyCharmGift ? charmTotal ~/ 5 : charmTotal,\n      )',
      ),
    );
  });

  test('gift-events feed carries is_lucky for the charm counter', () {
    final worker = File('../worker/src/index.js').readAsStringSync();
    expect(worker, contains('is_lucky:Number(row.is_lucky ?? 0) === 1,'));
    expect(
      worker,
      contains(
        'const receiverDiamonds = isLuckyGift ? Math.floor(comboTotal / 5) : comboTotal;',
      ),
    );
  });
}
