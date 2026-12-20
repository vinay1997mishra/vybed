import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final room = File('lib/screens/room_screen.dart').readAsStringSync();

  test('music panel hidden by default, not shown continuously', () {
    expect(room, contains('bool _musicPanelVisible = false;'));
    expect(
      room,
      contains('final musicPanelShown = _musicPanelVisible &&'),
    );
  });

  test('BGM touch shows small panel when a song is current', () {
    final show = room.substring(
      room.indexOf('Future<void> _showRoomMusic()'),
      room.indexOf('Future<void> _openBgmPlaylist()'),
    );
    expect(show, contains('if (roomMusic.current != null)'));
    expect(show, contains('setState(() => _musicPanelVisible = true);'));
    expect(show, contains('await _openBgmPlaylist();'));
  });

  test('back hides panel first, song keeps playing', () {
    final pop = room.substring(room.indexOf('onPopInvokedWithResult'));
    expect(pop.substring(0, 600), contains('if (_musicPanelVisible)'));
    expect(
      pop.substring(0, 600),
      contains('setState(() => _musicPanelVisible = false);'),
    );
    expect(pop.substring(0, 600), contains('_minimizeRoom()'));
  });

  test('stop/off button stops song fully and panel disappears', () {
    expect(room, contains("Text(\n                      'Off',"));
    expect(room, contains("playing ? 'Pause' : 'Play'"));
    expect(room, contains('await _music.stopRoomPlayback();'));
    expect(room, contains("label: const Text('Stop song')"));
    // Panel auto-hides once there is no current song.
    expect(room, contains('if (roomMusic.current == null)'));
  });

  test('touch outside panel hides it, song keeps playing', () {
    expect(room, contains('HitTestBehavior.opaque'));
    // Combo button bhi Listener opaque hai (2026-12-20) — music
    // overlay wali jagah se slice lo, pehle opaque se nahi.
    final overlay = room.substring(
        room.indexOf('if (musicPanelShown)\n            Positioned.fill'));
    expect(overlay.substring(0, 400),
        contains('setState(() => _musicPanelVisible = false)'));
  });

  test('LP pouch under events, center Open popup, auto wallet', () {
    expect(room, contains("key: const Key('room-lp-pouch')"));
    expect(room, contains('child: const _LpPouch()'));
    expect(room, contains("key: const Key('room-lp-open-button')"));
    expect(room, contains("'Open'"));
    expect(room, contains('claimRoomLuckyPouch('));
    expect(room, contains('widget.state.setCoinBalance(balance)'));
    expect(room, contains('unawaited(_refreshLpPouch())'));
  });

  test('pause stays in panel, playlist opens from panel', () {
    expect(room, contains('await _music.togglePlayPause();'));
    expect(room, contains('onOpenPlaylist: _openBgmPlaylist'));
    expect(room, contains("tooltip: 'Hide panel'"));
  });
}
