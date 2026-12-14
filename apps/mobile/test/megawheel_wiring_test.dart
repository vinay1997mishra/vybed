import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/h5/h5_page.dart';

void main() {
  test('Mega Wheel H5 page resolves to megawheel.html?app=vybed', () {
    expect(H5Urls.keyFor(H5Page.megawheel), 'megawheel.html');
    expect(H5Urls.titleFor(H5Page.megawheel), 'Mega Wheel');
    expect(
      H5Urls.urlFor(H5Page.megawheel),
      startsWith(
        'https://storage.googleapis.com/darkvibex-h5/megawheel.html?app=vybed&v=',
      ),
    );
  });

  test('Mega Wheel wiring: API, bridge actions, entries in games + room', () {
    final apiSource = File('lib/infra/backend_api.dart').readAsStringSync();
    final h5Source = File('lib/h5/h5_page.dart').readAsStringSync();
    final gamesSource = File('lib/screens/games_screen.dart')
        .readAsStringSync();
    final roomSource = File('lib/screens/room_screen.dart').readAsStringSync();
    final gameRoomSource = File('lib/screens/game_room_screen.dart')
        .readAsStringSync();

    // Backend API contract.
    expect(apiSource, contains("'/api/games/megawheel/state'"));
    expect(apiSource, contains("'/api/games/megawheel/spin'"));
    expect(apiSource, contains("'/api/games/megawheel/my-spins'"));
    expect(apiSource, contains("'amount': amount"));
    expect(apiSource, contains("'request_id': requestId"));

    // H5 bridge: same window.a channel + __dvxGameResult reply as the
    // other coin games, with state/spin/my_spins/balance/open_recharge.
    expect(h5Source, contains('widget.page == H5Page.megawheel'));
    expect(h5Source, contains("case 'state':"));
    expect(h5Source, contains('state.backend.megawheelState()'));
    expect(h5Source, contains("case 'spin':"));
    expect(h5Source, contains('state.backend.megawheelSpin('));
    expect(h5Source, contains("case 'my_spins':"));
    expect(h5Source, contains('state.backend.megawheelMySpins()'));
    expect(h5Source, contains("case 'balance':"));
    expect(h5Source, contains("case 'open_recharge':"));

    // open_recharge: recharge page DIRECTLY as a bottom sheet — no
    // full-page push, no dialog/confirm in between.
    expect(h5Source, contains('NavGuard.showSheet<void>('));
    expect(h5Source, contains('RechargeScreen(state: state)'));
    expect(h5Source, contains('_openRechargeSheet(state)'));

    // Entry after Aviator (and Lucky 777) on the games screen.
    expect(gamesSource, contains("key: const Key('open-megawheel')"));
    expect(gamesSource, contains('page: H5Page.megawheel'));
    expect(
      gamesSource.indexOf("Key('open-aviator')"),
      lessThan(gamesSource.indexOf("Key('open-megawheel')")),
    );
    expect(
      gamesSource.indexOf("Key('open-lucky777')"),
      lessThan(gamesSource.indexOf("Key('open-megawheel')")),
    );

    // Room game list opens the half-screen overlay.
    expect(
      roomSource,
      contains("onMegaWheel: () => Navigator.pop(context, 'megawheel')"),
    );
    expect(roomSource, contains('_overlayGamePage = H5Page.megawheel'));

    // Game Room list entry after Aviator / Lucky 777.
    expect(
      gameRoomSource,
      contains("key: const Key('game-room-play-megawheel')"),
    );
    expect(gameRoomSource, contains('page: H5Page.megawheel'));
    expect(
      gameRoomSource.indexOf("Key('game-room-play-aviator')"),
      lessThan(gameRoomSource.indexOf("Key('game-room-play-megawheel')")),
    );
  });
}
