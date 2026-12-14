import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/h5/h5_page.dart';

void main() {
  test('Dragon Tiger H5 page resolves to dragontiger.html?app=vybed', () {
    expect(H5Urls.keyFor(H5Page.dragontiger), 'dragontiger.html');
    expect(H5Urls.titleFor(H5Page.dragontiger), 'Dragon Tiger');
    expect(
      H5Urls.urlFor(H5Page.dragontiger),
      startsWith(
        'https://storage.googleapis.com/darkvibex-h5/dragontiger.html?app=vybed&v=',
      ),
    );
  });

  test('Dragon Tiger wiring: API, bridge actions, entries in games + room', () {
    final apiSource = File('lib/infra/backend_api.dart').readAsStringSync();
    final h5Source = File('lib/h5/h5_page.dart').readAsStringSync();
    final gamesSource = File('lib/screens/games_screen.dart')
        .readAsStringSync();
    final roomSource = File('lib/screens/room_screen.dart').readAsStringSync();
    final gameRoomSource = File('lib/screens/game_room_screen.dart')
        .readAsStringSync();

    // Backend API contract.
    expect(apiSource, contains("'/api/games/dragontiger/state'"));
    expect(apiSource, contains("'/api/games/dragontiger/deal'"));
    expect(apiSource, contains("'/api/games/dragontiger/my-deals'"));
    expect(apiSource, contains("'amount': amount"));
    expect(apiSource, contains("'choice': choice"));
    expect(apiSource, contains("'request_id': requestId"));

    // H5 bridge: same window.a channel + __dvxGameResult reply as the
    // other coin games, with state/my_deals/deal/balance/open_recharge.
    expect(h5Source, contains('widget.page == H5Page.dragontiger'));
    expect(h5Source, contains("case 'state':"));
    expect(h5Source, contains('state.backend.dragontigerState()'));
    expect(h5Source, contains("case 'my_deals':"));
    expect(h5Source, contains('state.backend.dragontigerMyDeals()'));
    expect(h5Source, contains("case 'deal':"));
    expect(h5Source, contains('state.backend.dragontigerDeal('));
    expect(h5Source, contains("'dragon'"));
    expect(h5Source, contains("'tiger'"));
    expect(h5Source, contains("'tie'"));
    expect(h5Source, contains("case 'balance':"));
    expect(h5Source, contains("case 'open_recharge':"));

    // open_recharge: recharge page DIRECTLY as a bottom sheet — no
    // full-page push, no dialog/confirm in between.
    expect(h5Source, contains('NavGuard.showSheet<void>('));
    expect(h5Source, contains('RechargeScreen(state: state)'));
    expect(h5Source, contains('_openRechargeSheet(state)'));

    // Entry after Mega Wheel on the games screen.
    expect(gamesSource, contains("key: const Key('open-dragontiger')"));
    expect(gamesSource, contains('page: H5Page.dragontiger'));
    expect(
      gamesSource.indexOf("Key('open-megawheel')"),
      lessThan(gamesSource.indexOf("Key('open-dragontiger')")),
    );

    // Room game list opens the half-screen overlay.
    expect(
      roomSource,
      contains("onDragonTiger: () => Navigator.pop(context, 'dragontiger')"),
    );
    expect(roomSource, contains('_overlayGamePage = H5Page.dragontiger'));

    // Game Room list entry after Mega Wheel.
    expect(
      gameRoomSource,
      contains("key: const Key('game-room-play-dragontiger')"),
    );
    expect(gameRoomSource, contains('page: H5Page.dragontiger'));
    expect(
      gameRoomSource.indexOf("Key('game-room-play-megawheel')"),
      lessThan(gameRoomSource.indexOf("Key('game-room-play-dragontiger')")),
    );
  });
}
