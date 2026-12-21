import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('minimized room uses global draggable DP bubble', () {
    final app = File('lib/app/vybed_app.dart').readAsStringSync();
    final home = File('lib/screens/home_shell.dart').readAsStringSync();
    final room = File('lib/screens/room_screen.dart').readAsStringSync();

    expect(app, contains('MinimizedRoomBubble('));
    expect(home, contains("Key('mini-room-bubble')"));
    expect(home, contains('onPanUpdate:'));
    expect(home, contains("fileUrl(room.avatarKey!)"));
    expect(room, contains('widget.state.showMinimizedRoom('));
    expect(room, contains('navigator.popUntil((route) => route == roomRoute)'));
  });

  test('entering another room exits the minimized room fully', () {
    final appState = File('lib/app/app_state.dart').readAsStringSync();
    final room = File('lib/screens/room_screen.dart').readAsStringSync();

    // Join safal hone par hi purana room exit hota hai.
    expect(appState, contains('exitOtherRoomAfterJoin'));
    expect(appState, contains('armRoomExitOnNextJoin'));
    expect(room, contains('exitOtherRoomAfterJoin(widget.room.id)'));
    // Silent exit: poll band, bubble clear, server leave, voice
    // disconnect, sirf apna route remove — popUntil/pop nahi.
    expect(room, contains('_exitRoomSilently'));
    expect(room, contains('navigator.removeRoute(roomRoute)'));
    expect(room, contains('onExit: () => _exitRoomSilently'));
    // Wahi minimized room dobara tap = resume, dusri copy nahi.
    expect(room, contains('widget.state.minimizedRoom?.id == widget.room.id'));
    // Approval pending par voice join nahi.
    expect(room, contains("voiceStatus = 'Waiting for approval'"));
    // Banner: pehle leave nahi, exit arm karke target push.
    expect(room, contains('_openOtherRoom(roomId)'));
    expect(room, contains('armRoomExitOnNextJoin('));
  });

  test('public profile Room badge opens the active room', () {
    final profile = File('lib/screens/profile_screen.dart').readAsStringSync();

    expect(profile, contains("Key('public-profile-room-online')"));
    expect(profile, contains('onTap: _openCurrentRoom'));
    expect(profile, contains('Future<void> _openCurrentRoom()'));
    expect(profile, contains('builder: (_) => RoomScreen('));
  });
}
