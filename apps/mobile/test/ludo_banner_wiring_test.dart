import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/screens/games_screen.dart';

void main() {
  group('bannerRoomIdFromMessage', () {
    test('accepts the H5 banner Confirm message', () {
      expect(
        bannerRoomIdFromMessage(
          '{"action":"open","target":"room","roomId":"room-9"}',
        ),
        'room-9',
      );
      expect(
        bannerRoomIdFromMessage(
          '{"action":"open","target":"room","roomId":"  room-9  "}',
        ),
        'room-9',
      );
    });

    test('rejects anything that is not a room open', () {
      expect(bannerRoomIdFromMessage('not json'), isNull);
      expect(bannerRoomIdFromMessage('[]'), isNull);
      expect(
        bannerRoomIdFromMessage(
          '{"action":"openUrl","url":"https://example.invalid"}',
        ),
        isNull,
      );
      expect(
        bannerRoomIdFromMessage(
          '{"action":"open","target":"rankings","roomId":"room-9"}',
        ),
        isNull,
      );
      expect(
        bannerRoomIdFromMessage(
          '{"action":"open","target":"room","roomId":""}',
        ),
        isNull,
      );
      expect(
        bannerRoomIdFromMessage('{"action":"open","target":"room"}'),
        isNull,
      );
    });
  });

  test('Ludo banner wiring: channel, passthrough, sheet selection, '
      'teardown without a second dialog', () {
    final h5Source = File('lib/h5/h5_page.dart').readAsStringSync();
    final gamesSource = File('lib/screens/games_screen.dart')
        .readAsStringSync();
    final roomSource = File('lib/screens/room_screen.dart').readAsStringSync();

    // DvxBanners registers on the Ludo board as well as party banners.
    expect(
      h5Source,
      contains(
        'widget.page == H5Page.partyBanners ||\n'
        '        widget.page == H5Page.ludo',
      ),
    );
    expect(h5Source, contains("'DvxBanners'"));
    // H5WebViewScreen passes the callback through to H5WebView.
    expect(h5Source, contains('onBannersMessage: widget.onBannersMessage'));

    // GamesScreen handles the message on the online Ludo route and
    // hands the room to its caller after popping the board.
    expect(
      gamesSource,
      contains('onBannersMessage: _handleLudoBannersMessage'),
    );
    expect(gamesSource, contains('final ValueChanged<String>? onOpenRoom;'));
    expect(gamesSource, contains('widget.onOpenRoom?.call(roomId)'));

    // Room screen: sheet closes with the banner-room selection, then
    // the target room opens on top with this room's exit armed —
    // it runs only after the target join succeeds (Mr. Wrong,
    // 2026-12-21). No leave-first teardown, no second Confirm.
    expect(roomSource, contains("'banner-room:\$roomId'"));
    final bannerBranch = roomSource.substring(
      roomSource.indexOf("selection.startsWith('banner-room:')"),
    );
    final branchEnd = bannerBranch.indexOf("selection == 'greedy-girl'");
    final branch = bannerBranch.substring(0, branchEnd);
    expect(branch, contains('_openOtherRoom(targetRoomId)'));
    expect(branch, isNot(contains('_leaveServerMembership()')));
    expect(branch, isNot(contains('Navigator.of(context).pop(targetRoomId)')));
    expect(branch, isNot(contains('showDialog')));
  });
}
