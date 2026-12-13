import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/h5/h5_page.dart';

void main() {
  test('Aviator H5 page resolves to aviator.html with title Aviator', () {
    expect(H5Urls.keyFor(H5Page.aviator), 'aviator.html');
    expect(H5Urls.titleFor(H5Page.aviator), 'Aviator');
    expect(
      H5Urls.urlFor(H5Page.aviator),
      startsWith('https://storage.googleapis.com/darkvibex-h5/aviator.html'),
    );
  });

  test('Aviator wiring: API, bridge actions, entries in games + room', () {
    final apiSource = File('lib/infra/backend_api.dart').readAsStringSync();
    final h5Source = File('lib/h5/h5_page.dart').readAsStringSync();
    final gamesSource = File('lib/screens/games_screen.dart')
        .readAsStringSync();
    final roomSource = File('lib/screens/room_screen.dart').readAsStringSync();
    final gameRoomSource = File('lib/screens/game_room_screen.dart')
        .readAsStringSync();

    // Backend API contract.
    expect(apiSource, contains("'/api/games/aviator/round'"));
    expect(apiSource, contains("'/api/games/aviator/my-bets'"));
    expect(apiSource, contains("'/api/games/aviator/history'"));
    expect(apiSource, contains("'/api/games/aviator/bet'"));
    expect(apiSource, contains("'/api/games/aviator/cashout'"));
    expect(apiSource, contains("'auto_cashout': autoCashout"));

    // H5 bridge: same window.a channel + __dvxGameResult reply as the
    // other coin games, with bet/cashout actions.
    expect(h5Source, contains('widget.page == H5Page.aviator'));
    expect(h5Source, contains('state.backend.aviatorRound()'));
    expect(h5Source, contains('state.backend.aviatorMyBets()'));
    expect(h5Source, contains('state.backend.aviatorHistory()'));
    expect(h5Source, contains('state.backend.aviatorBet('));
    expect(h5Source, contains("case 'cashout':"));
    expect(h5Source, contains('state.backend.aviatorCashout('));

    // Entry next to Greedy Girl on the games screen.
    expect(gamesSource, contains("key: const Key('open-aviator')"));
    expect(gamesSource, contains('page: H5Page.aviator'));

    // Room game list opens the half-screen overlay + live channel.
    expect(
      roomSource,
      contains("onAviator: () => Navigator.pop(context, 'aviator')"),
    );
    expect(roomSource, contains('_overlayGamePage = H5Page.aviator'));
    expect(roomSource, contains("_connectGameLive('aviator')"));
    expect(roomSource, contains("disconnect('game:aviator')"));

    // Game Room list entry next to Greedy Girl.
    expect(
      gameRoomSource,
      contains("key: const Key('game-room-play-aviator')"),
    );
    expect(gameRoomSource, contains('page: H5Page.aviator'));
  });
}
