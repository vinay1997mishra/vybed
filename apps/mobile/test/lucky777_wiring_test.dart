import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/h5/h5_page.dart';

void main() {
  test('Lucky 777 H5 page resolves to lucky777.html?app=vybed', () {
    expect(H5Urls.keyFor(H5Page.lucky777), 'lucky777.html');
    expect(H5Urls.titleFor(H5Page.lucky777), 'Lucky 777');
    expect(
      H5Urls.urlFor(H5Page.lucky777),
      startsWith(
        'https://storage.googleapis.com/darkvibex-h5/lucky777.html?app=vybed&v=',
      ),
    );
  });

  test('Lucky 777 wiring: API, bridge actions, entries in games + room', () {
    final apiSource = File('lib/infra/backend_api.dart').readAsStringSync();
    final h5Source = File('lib/h5/h5_page.dart').readAsStringSync();
    final gamesSource = File('lib/screens/games_screen.dart')
        .readAsStringSync();
    final roomSource = File('lib/screens/room_screen.dart').readAsStringSync();
    final gameRoomSource = File('lib/screens/game_room_screen.dart')
        .readAsStringSync();

    // Backend API contract.
    expect(apiSource, contains("'/api/games/lucky777/state'"));
    expect(apiSource, contains("'/api/games/lucky777/spin'"));
    expect(apiSource, contains("'/api/games/lucky777/my-spins'"));
    expect(apiSource, contains("'amount': amount"));
    expect(apiSource, contains("'request_id': requestId"));

    // H5 bridge: same window.a channel + __dvxGameResult reply as the
    // other coin games, with state/spin/my_spins/balance/open_recharge.
    expect(h5Source, contains('widget.page == H5Page.lucky777'));
    expect(h5Source, contains("case 'state':"));
    expect(h5Source, contains('state.backend.lucky777State()'));
    expect(h5Source, contains("case 'spin':"));
    expect(h5Source, contains('state.backend.lucky777Spin('));
    expect(h5Source, contains("case 'my_spins':"));
    expect(h5Source, contains('state.backend.lucky777MySpins()'));
    expect(h5Source, contains("case 'balance':"));
    expect(h5Source, contains("case 'open_recharge':"));

    // open_recharge: recharge page DIRECTLY as a bottom sheet — no
    // full-page push, no dialog/confirm in between.
    expect(h5Source, contains('NavGuard.showSheet<void>('));
    expect(h5Source, contains('RechargeScreen(state: state)'));
    expect(h5Source, contains('_openRechargeSheet(state)'));

    // Entry after Aviator on the games screen.
    expect(gamesSource, contains("key: const Key('open-lucky777')"));
    expect(gamesSource, contains('page: H5Page.lucky777'));
    expect(
      gamesSource.indexOf("Key('open-aviator')"),
      lessThan(gamesSource.indexOf("Key('open-lucky777')")),
    );

    // Room game list opens the half-screen overlay.
    expect(
      roomSource,
      contains("onLucky777: () => Navigator.pop(context, 'lucky777')"),
    );
    expect(roomSource, contains('_overlayGamePage = H5Page.lucky777'));

    // Game Room list entry after Aviator.
    expect(
      gameRoomSource,
      contains("key: const Key('game-room-play-lucky777')"),
    );
    expect(gameRoomSource, contains('page: H5Page.lucky777'));
  });
}
