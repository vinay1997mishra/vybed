import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../h5/h5_page.dart';
import '../ui/tinni_style.dart';
import 'fruit_party_screen.dart';
import 'greedy_girl_screen.dart';
import 'local_ludo_screen.dart';
import '../utils/nav_guard.dart';

/// Room id from a Ludo board banner tap (DvxBanners channel): the H5
/// popup already took the user's Confirm, so the message is exactly
/// `{action:'open', target:'room', roomId}`. Anything else (bad JSON,
/// another action/target, empty id) is not a room open — null.
String? bannerRoomIdFromMessage(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  if ((decoded['action'] ?? '').toString() != 'open') return null;
  if ((decoded['target'] ?? '').toString() != 'room') return null;
  final String roomId = (decoded['roomId'] ?? '').toString().trim();
  return roomId.isEmpty ? null : roomId;
}

class GamesScreen extends StatefulWidget {
  const GamesScreen({
    super.key,
    required this.state,
    this.roomId,
    this.onFruitParty,
    this.onGreedyGirl,
    this.onAviator,
    this.onLucky777,
    this.onMegaWheel,
    this.onDragonTiger,
    this.roomOwnerUserId,
    this.onGameRoom,
    this.onToggleMic,
    this.micOn,
    this.hasMicSeat,
    this.onOpenRoom,
  });

  final AppState state;
  final String? roomId;
  final VoidCallback? onFruitParty;
  final VoidCallback? onGreedyGirl;
  final VoidCallback? onAviator;
  final VoidCallback? onLucky777;
  final VoidCallback? onMegaWheel;
  final VoidCallback? onDragonTiger;
  final String? roomOwnerUserId;
  final VoidCallback? onGameRoom;
  final Future<void> Function()? onToggleMic;
  final bool Function()? micOn;
  final bool Function()? hasMicSeat;

  /// Ludo board banner Confirm for another room: the Ludo route is
  /// already popped when this fires — the caller (room screen) closes
  /// this sheet and leaves its room for [roomId]. No second dialog:
  /// the H5 popup already confirmed.
  final ValueChanged<String>? onOpenRoom;

  @override
  State<GamesScreen> createState() => _GamesScreenState();
}

class _GamesScreenState extends State<GamesScreen> {
  @override
  void initState() {
    super.initState();
    // Warm the WebView engine while the game list shows, so the
    // first game page opens fast (2026-12-13 perf).
    H5WebViewState.warmUp();
  }

  /// One banner room-open per Ludo board: a repeated DvxBanners
  /// message must not pop another route off the stack.
  bool _bannerRoomOpening = false;

  void _handleLudoBannersMessage(String raw) {
    if (_bannerRoomOpening || !mounted) return;
    final String? roomId = bannerRoomIdFromMessage(raw);
    if (roomId == null) return;
    _bannerRoomOpening = true;
    // Close the Ludo board first, then hand the room to the caller.
    // A banner for the room the user is already in just closes the
    // board — they are already there, no leave/re-enter churn.
    Navigator.of(context).pop();
    if (roomId != (widget.roomId?.trim() ?? '')) {
      widget.onOpenRoom?.call(roomId);
    }
  }

  /// Room key for a GCloud game table. In a room it is the real room
  /// id (everyone in the room joins the same table); outside a room
  /// (Discover) it is the player's own table — the Chess/Ludo boards
  /// need a room and show "Room se kholo" without one, never a fake
  /// game — and an invitee joins with the same key.
  String _tableRoom(String game) {
    final roomId = widget.roomId?.trim() ?? '';
    if (roomId.isNotEmpty) return roomId;
    return '$game-${widget.state.userId.trim()}';
  }

  Future<void> _openOnlineLudo({
    required int playerCount,
    String? colorPair,
  }) async {
    // Ludo board (room ke andar sirf board, Mr. Wrong 2026-12-11):
    // the shared-H5 board on the live GCloud API — room + players
    // wired in now (they used to be picked and then dropped).
    _bannerRoomOpening = false;
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.ludo,
          state: widget.state,
          onBannersMessage: _handleLudoBannersMessage,
          queryParams: <String, String>{
            'room': _tableRoom('ludo'),
            'player_count': '$playerCount',
            if (colorPair != null && colorPair.isNotEmpty)
              'color_pair': colorPair,
          },
        ),
      ),
    );
  }

  /// Chess lobby (Game Center / room): the lobby forwards room + user
  /// to the board on the live GCloud API. Points come from the API —
  /// the lobby fetches the real total, so 0 here is only the first
  /// paint, never a fake value.
  Future<void> _openChess() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.chessLobby,
          state: widget.state,
          queryParams: <String, String>{
            'room': _tableRoom('chess'),
            'points': '0',
          },
        ),
      ),
    );
  }

  /// Aviator (crash game): shared-H5 page, bets in coins from the
  /// server config (starting 5,000). In a room the caller opens it as
  /// the half-screen overlay instead (onAviator).
  Future<void> _openAviator() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.aviator,
          state: widget.state,
        ),
      ),
    );
  }

  /// Lucky 777 (slot game): shared-H5 page, spins in coins. In a
  /// room the caller opens it as the half-screen overlay instead
  /// (onLucky777), same as Aviator.
  Future<void> _openLucky777() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.lucky777,
          state: widget.state,
        ),
      ),
    );
  }

  /// Mega Wheel (wheel game): shared-H5 page, spins in coins. In a
  /// room the caller opens it as the half-screen overlay instead
  /// (onMegaWheel), same as Lucky 777.
  Future<void> _openMegaWheel() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.megawheel,
          state: widget.state,
        ),
      ),
    );
  }

  /// Dragon Tiger (card game): shared-H5 page, deals in coins from
  /// 5,000. In a room the caller opens it as the half-screen overlay
  /// instead (onDragonTiger), same as Mega Wheel.
  Future<void> _openDragonTiger() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.dragontiger,
          state: widget.state,
        ),
      ),
    );
  }

  /// Uno lobby: the lobby creates/joins a table by code and opens the
  /// board on the live GCloud API (user + name come from state).
  Future<void> _openUno() async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: H5Page.unoLobby,
          state: widget.state,
        ),
      ),
    );
  }

  Future<void> _openLocalLudo(int playerCount) async {
    await NavGuard.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => LocalLudoScreen(playerCount: playerCount),
      ),
    );
  }

  /// 2-player cross-pair choice: Red vs Yellow or Blue vs Green.
  Future<void> _pickOnlinePair() async {
    final pair = await NavGuard.showSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('ludo-pair-red-yellow'),
              leading: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(radius: 10, backgroundColor: Color(0xFFE5484D)),
                  SizedBox(width: 4),
                  CircleAvatar(radius: 10, backgroundColor: Color(0xFFF2C94C)),
                ],
              ),
              title: const Text('Red vs Yellow'),
              subtitle: const Text('Cross — top-left vs bottom-right'),
              onTap: () => Navigator.pop(sheetContext, 'red-yellow'),
            ),
            ListTile(
              key: const Key('ludo-pair-blue-green'),
              leading: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(radius: 10, backgroundColor: Color(0xFF3C82F6)),
                  SizedBox(width: 4),
                  CircleAvatar(radius: 10, backgroundColor: Color(0xFF31B46C)),
                ],
              ),
              title: const Text('Blue vs Green'),
              subtitle: const Text('Cross — bottom-left vs top-right'),
              onTap: () => Navigator.pop(sheetContext, 'blue-green'),
            ),
          ],
        ),
      ),
    );
    if (pair == null || !mounted) return;
    await _openOnlineLudo(playerCount: 2, colorPair: pair);
  }

  Future<void> _openLudo() async {
    final roomId = widget.roomId?.trim() ?? '';
    // No room: play on this phone (local Ludo, 2 or 4 players).
    if (roomId.isEmpty) {
      final count = await NavGuard.showSheet<int>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text('Play on this phone'),
                subtitle: Text('No room needed — pass the phone around'),
              ),
              ListTile(
                key: const Key('ludo-local-2p'),
                leading: const Text('👥', style: TextStyle(fontSize: 28)),
                title: const Text('2 Players'),
                subtitle: const Text('Red vs Yellow'),
                onTap: () => Navigator.pop(sheetContext, 2),
              ),
              ListTile(
                key: const Key('ludo-local-4p'),
                leading: const Text('👥👥', style: TextStyle(fontSize: 28)),
                title: const Text('4 Players'),
                subtitle: const Text('Red, Green, Yellow, Blue'),
                onTap: () => Navigator.pop(sheetContext, 4),
              ),
            ],
          ),
        ),
      );
      if (count == null || !mounted) return;
      await _openLocalLudo(count);
      return;
    }
    // In a room: online Ludo, pick 2 or 4 players first.
    final count = await NavGuard.showSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('ludo-online-2p'),
              leading: const Text('👥', style: TextStyle(fontSize: 28)),
              title: const Text('2 Players'),
              subtitle: const Text('Cross pair — pick Red-Yellow or Blue-Green'),
              onTap: () => Navigator.pop(sheetContext, 2),
            ),
            ListTile(
              key: const Key('ludo-online-4p'),
              leading: const Text('👥👥', style: TextStyle(fontSize: 28)),
              title: const Text('4 Players'),
              subtitle: const Text('Red, Green, Yellow, Blue'),
              onTap: () => Navigator.pop(sheetContext, 4),
            ),
          ],
        ),
      ),
    );
    if (count == null || !mounted) return;
    if (count == 2) {
      await _pickOnlinePair();
      return;
    }
    await _openOnlineLudo(playerCount: 4);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.state,
    builder: (context, _) => TinniBackground(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Games',
            style: TextStyle(
              color: TinniPalette.gold,
              fontSize: 27,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 18),
          Card(
            child: ListTile(
              key: const Key('open-fruit-party'),
              leading: const Text('🍒', style: TextStyle(fontSize: 34)),
              title: const Text(
                'GIRLS PARTY',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                '21s rounds • Silver & Gold Lucky • last 7 results',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap:
                  widget.onFruitParty ??
                  () => showFruitParty(context, widget.state),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-greedy-girl'),
              leading: const Text('👩🏻‍🎤', style: TextStyle(fontSize: 32)),
              title: const Text(
                'GREEDY GIRL',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                '30s rounds • food multipliers • server-settled results',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap:
                  widget.onGreedyGirl ??
                  () => showGreedyGirl(context, widget.state),
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-aviator'),
              leading: const Text('✈️', style: TextStyle(fontSize: 32)),
              title: const Text(
                'AVIATOR',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                'Crash game • bet from 5,000 coins • cash out anytime',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onAviator ?? _openAviator,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-lucky777'),
              leading: const Text('🎰', style: TextStyle(fontSize: 32)),
              title: const Text(
                'LUCKY 777',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                'Slot game • spin with coins • win big',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onLucky777 ?? _openLucky777,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-megawheel'),
              leading: const Text('🎡', style: TextStyle(fontSize: 32)),
              title: const Text(
                'MEGA WHEEL',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                'Wheel game • spin with coins • win up to 100x',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onMegaWheel ?? _openMegaWheel,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-dragontiger'),
              leading: const Text('🐉', style: TextStyle(fontSize: 32)),
              title: const Text(
                'DRAGON TIGER',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
              subtitle: const Text(
                'Card game • bet from 5,000 coins • Tie wins 20x',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onDragonTiger ?? _openDragonTiger,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('convert-current-room-to-game'),
              leading: const Icon(
                Icons.sports_esports_rounded,
                size: 32,
                color: TinniPalette.brightGold,
              ),
              title: const Text('Use this room as Game Room'),
              subtitle: const Text(
                'Convert this room in place — no second room is created.',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: widget.onGameRoom,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              leading: const Text('🎲', style: TextStyle(fontSize: 32)),
              title: const Text('Ludo'),
              subtitle: const Text(
                'Free 2 or 4-player game • room mic stays active',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _openLudo,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-chess'),
              leading: const Text('♟️', style: TextStyle(fontSize: 32)),
              title: const Text('Chess'),
              subtitle: const Text(
                'Classical, Blitz, Rapid + 6 variants • live server game',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _openChess,
            ),
          ),
          const SizedBox(height: 10),
          Card(
            child: ListTile(
              key: const Key('open-uno'),
              leading: const Text('🃏', style: TextStyle(fontSize: 32)),
              title: const Text('Uno'),
              subtitle: const Text(
                'Create, random match or join by code • 3D cards',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _openUno,
            ),
          ),
        ],
      ),
    ),
  );
}
