import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('cold start: saved session opens first, verify in background', () {
    final state = File('lib/app/app_state.dart').readAsStringSync();
    expect(state, contains('unawaited(_verifyRestoredSession'));
    final restore = state.substring(
      state.indexOf('Future<bool> _restorePersistedSession'),
      state.indexOf('Future<void> _verifyRestoredSession'),
    );
    expect(restore, isNot(contains('await backend.refreshSession')));
    expect(restore, contains('isAuthenticated = true;'));
  });
  test('party list phone cache saved and loaded', () {
    final state = File('lib/app/app_state.dart').readAsStringSync();
    expect(state, contains('_loadCachedRooms()'));
    expect(state, contains('unawaited(_saveCachedRooms())'));
    expect(state, contains("'vybed.rooms_cache'"));
  });
  test('room voice mic permission parallel, settings not blocking', () {
    final room = File('lib/screens/room_screen.dart').readAsStringSync();
    expect(room, contains('final voicePermissionFuture ='));
    expect(room, contains('await voicePermissionFuture'));
    expect(room, contains('unawaited(_loadRoomSettings())'));
  });
  test('party tab refresh parallel', () {
    final home = File('lib/screens/home_shell.dart').readAsStringSync();
    final tab = home.substring(home.indexOf('Future<void> _refreshPartyTab'));
    expect(tab.substring(0, 500), contains('Future.wait'));
  });
  test('session refresh timeout 8s', () {
    final api = File('lib/infra/backend_api.dart').readAsStringSync();
    final refresh = api.substring(api.indexOf('refreshSession'));
    expect(refresh.substring(0, 400), contains('Duration(seconds: 8)'));
  });
}
