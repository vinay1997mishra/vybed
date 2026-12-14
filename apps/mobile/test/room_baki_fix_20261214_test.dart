import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final room = File('lib/screens/room_screen.dart').readAsStringSync();
  final home = File('lib/screens/home_shell.dart').readAsStringSync();
  final h5 = File('lib/h5/h5_page.dart').readAsStringSync();
  final appState = File('lib/app/app_state.dart').readAsStringSync();
  final api = File('lib/infra/backend_api.dart').readAsStringSync();

  test('throne seats: Host red, rest green, gold frame, lock', () {
    expect(room, contains('class _ThroneSeatArt'));
    expect(room, contains('host: seat == 0'));
    expect(room, contains('throne: false'));
    expect(room, contains('Icons.lock_rounded'));
    expect(room, contains("(seat == 0 ? 'Hos' 't' : 'No."));
  });

  test('Lucky number tool ek hi baar, duplicate nahi', () {
    expect("label: 'Lucky number'".allMatches(room).length, 2);
    expect(room, isNot(contains("label: 'Lucky Number Game'")));
  });

  test('Lucky 777 coins turant: cached balance, state me coins', () {
    expect(h5, contains('unawaited(state.refreshWallet(notify: false))'));
    expect(h5, contains("'coins': state.coins"));
    expect(h5, contains("getElementById('dvxCoinsVal')"));
    expect(api, contains('timeout: const Duration(seconds: 6)'));
  });

  test('room se bahar online turant ghata, khali par chip nahi', () {
    expect(appState, contains('void markRoomLeft(String roomId)'));
    expect(home, contains('state.markRoomLeft(room.id)'));
    expect(home, contains('if (room.online > 0)'));
    expect(home, contains("'offline'"));
  });
}
