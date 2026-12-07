import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../utils/nav_guard.dart';
import '../utils/public_user_id.dart';
import 'profile_screen.dart';
import 'room_screen.dart';

/// Global search: rooms by name/ID + users by name/public ID, from the
/// server (not just the rooms already loaded on this device).
class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({super.key, required this.state});

  final AppState state;

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  AppState get state => widget.state;

  final TextEditingController _queryController = TextEditingController();
  Timer? _debounce;
  bool _searching = false;
  bool _searched = false;
  List<RoomSummary> _rooms = const [];
  List<Map<String, dynamic>> _users = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.length < 2) {
      setState(() {
        _rooms = const [];
        _users = const [];
        _searching = false;
        _searched = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _runSearch(query));
  }

  Future<void> _runSearch(String query) async {
    setState(() => _searching = true);
    final result = await state.backend.search(query: query);
    if (!mounted) return;
    setState(() {
      _rooms = result['rooms']!
          .map(
            (row) => RoomSummary(
              id: row['id']?.toString() ?? '',
              displayId: row['display_id']?.toString(),
              name: row['name']?.toString() ?? 'Room',
              ownerName: row['owner_name']?.toString() ?? '',
              ownerUserId: row['owner_user_id']?.toString() ?? '',
              online: int.tryParse(row['online']?.toString() ?? '') ?? 0,
              seatCount: int.tryParse(row['seat_count']?.toString() ?? '') ?? 12,
              avatarKey: row['avatar_key']?.toString(),
              partyMode: row['party_mode']?.toString() ?? 'Friends-making Party',
              roomMode: row['room_mode']?.toString() ?? 'voice',
              vipOnlyLevel: int.tryParse(row['vip_only']?.toString() ?? '') ?? 0,
            ),
          )
          .where((room) => room.id.isNotEmpty)
          .toList();
      _users = result['users']!;
      _searching = false;
      _searched = true;
    });
  }

  void _openRoom(RoomSummary room) {
    NavGuard.push(context, 
      MaterialPageRoute<void>(
        builder: (_) => RoomScreen(state: state, room: room),
      ),
    );
  }

  void _openUser(String userId) {
    if (userId.isEmpty) return;
    NavGuard.push(context, 
      MaterialPageRoute<void>(
        builder: (_) => PublicProfileScreen(state: state, userId: userId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _queryController.text.trim();
    final empty = _searched && _rooms.isEmpty && _users.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _queryController,
              autofocus: true,
              onChanged: _onQueryChanged,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'Search room, ID or user',
                prefixIcon: Icon(Icons.search_rounded),
                filled: true,
                border: OutlineInputBorder(),
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
          ),
          if (_searching)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: CircularProgressIndicator(),
            )
          else if (!_searched)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text('Type at least 2 characters to search'),
            )
          else if (empty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text('No results for "$query"'),
            )
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                children: [
                  if (_rooms.isNotEmpty) ...[
                    const Text(
                      'Rooms',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._rooms.map(
                      (room) => ListTile(
                        leading: CircleAvatar(
                          backgroundImage: room.avatarKey == null ||
                                  room.avatarKey!.isEmpty
                              ? null
                              : NetworkImage(
                                  state.backend.fileUrl(room.avatarKey!),
                                  headers: state.backend.fileHeaders,
                                ),
                          child: room.avatarKey == null ||
                                  room.avatarKey!.isEmpty
                              ? const Icon(Icons.meeting_room_rounded)
                              : null,
                        ),
                        title: Text(room.name),
                        subtitle: Text(
                          'ID ${room.roomNumber} · ${room.online} online',
                        ),
                        trailing: room.vipOnlyLevel > 0
                            ? const Icon(Icons.lock_rounded, size: 18)
                            : null,
                        onTap: () => _openRoom(room),
                      ),
                    ),
                  ],
                  if (_users.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Users',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._users.map((user) {
                      final id = user['id']?.toString() ?? '';
                      final avatarKey = user['avatar_key']?.toString() ?? '';
                      final name =
                          user['display_name']?.toString() ?? 'User';
                      final vip =
                          int.tryParse(user['vip_level']?.toString() ?? '') ??
                              0;
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundImage: avatarKey.isEmpty
                              ? null
                              : NetworkImage(
                                  state.backend.fileUrl(avatarKey),
                                  headers: state.backend.fileHeaders,
                                ),
                          child: avatarKey.isEmpty
                              ? const Icon(Icons.person_rounded)
                              : null,
                        ),
                        title: Text(name),
                        subtitle: Text(
                          'ID ${formatPublicUserId(user['public_id'])}'
                          '${vip > 0 ? ' · VIP$vip' : ''}',
                        ),
                        onTap: () => _openUser(id),
                      );
                    }),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
