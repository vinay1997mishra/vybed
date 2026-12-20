import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/utils/chat_ban_message.dart';

void main() {
  group('chatBanMessage', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1700000000000);

    test('fresh 2 hour ban names the ban and the time left', () {
      final until = now.millisecondsSinceEpoch + 2 * 60 * 60 * 1000;
      expect(
        chatBanMessage(
          <String, dynamic>{'error': 'chat_banned', 'banned_until': until},
          now: now,
        ),
        'Your chat is banned for 2 hours. '
        'You can chat again in about 2 hr.',
      );
    });

    test('part-way through the ban shows hours and minutes left', () {
      final until =
          now.millisecondsSinceEpoch + (65 * 60 + 20) * 1000;
      expect(
        chatBanMessage(
          <String, dynamic>{'error': 'chat_banned', 'banned_until': until},
          now: now,
        ),
        'Your chat is banned for 2 hours. '
        'You can chat again in about 1 hr 6 min.',
      );
    });

    test('under an hour left shows minutes only', () {
      final until = now.millisecondsSinceEpoch + 30 * 60 * 1000;
      expect(
        chatBanMessage(
          <String, dynamic>{'error': 'chat_banned', 'banned_until': until},
          now: now,
        ),
        'Your chat is banned for 2 hours. '
        'You can chat again in about 30 min.',
      );
    });

    test('missing banned_until still names the 2 hour ban', () {
      expect(
        chatBanMessage(
          <String, dynamic>{'error': 'chat_banned'},
          now: now,
        ),
        'Your chat is banned for 2 hours. Please try again later.',
      );
    });

    test('first abusive message (201 chat_banned) toasts at once', () {
      final until = now.millisecondsSinceEpoch + 2 * 60 * 60 * 1000;
      expect(
        chatBanMessage(
          <String, dynamic>{
            'ok': true,
            'chat_banned': true,
            'masked': true,
            'banned_until': until,
          },
          now: now,
        ),
        'Your chat is banned for 2 hours. '
        'You can chat again in about 2 hr.',
      );
    });

    test('other errors and null return null', () {
      expect(chatBanMessage(null, now: now), isNull);
      expect(
        chatBanMessage(
          <String, dynamic>{'error': 'content_blocked'},
          now: now,
        ),
        isNull,
      );
      expect(
        chatBanMessage(<String, dynamic>{'ok': true}, now: now),
        isNull,
      );
    });
  });
}
