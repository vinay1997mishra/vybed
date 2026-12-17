import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final room = File('lib/screens/room_screen.dart').readAsStringSync();

  test('calculator heart seat name ke niche default show hota hai', () {
    expect(room, contains('bool charmCounterEnabled = true;'));
    expect(room, contains('if (member == null && !mine)'));
    expect(
      room,
      contains('charmCounterEnabled &&\n                              (member != null || mine)'),
    );
    expect(room, contains('Icons.favorite_rounded'));
    expect(
      room,
      contains('charmCountsByUserId[seatUserId] ?? 0'),
    );
  });

  test('calculation har gift path par exactly once hoti hai', () {
    // Poll, LiveKit live packet aur own send: teeno path.
    expect('_recordCharmForGiftEvent('.allMatches(room).length, 4);
    expect(room, contains('_recordCharmForGiftEvent(event);'));
    expect(room, contains('_recordCharmForGiftEvent(verified);'));
    expect(room, contains('if (_seenGiftEventIds.add(committedEventId) && !charmCounted)'));
  });

  test('niche black patti notification nahi hai', () {
    expect(room, isNot(contains('Charm counter active')));
    expect(room, isNot(contains("' sent • '")));
    expect(room, contains('// No black strip under the name.'));
  });

  test('purple patti nahi, blue counting upar sirf number 3 sec', () {
    expect(room, isNot(contains('room-gift-effect')));
    expect(room, contains('// Counting blue par.'));
    expect(room, contains('top: 90,'));
    expect(room, contains('_liveSendCountTimer = Timer(const Duration(seconds: 4)'));
    expect(room, contains('_showCountBubble(newTotal);'));
    expect(room, contains('room-live-count-bubble'));
    expect(room, contains('shape: BoxShape.circle'));
  });

  test('coin_cost total hai, count se dobara multiply nahi', () {
    expect(room, isNot(contains('charmCoinCost * charmCount')));
    expect(room, contains('isLucky ? total ~/ 5 : total'));
  });
}
