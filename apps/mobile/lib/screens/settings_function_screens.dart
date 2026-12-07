import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_state.dart';
import '../h5/h5_page.dart';
import '../i18n/vybed_localization.dart';
import '../utils/nav_guard.dart';
import '../utils/public_user_id.dart';
import '../ui/tinni_style.dart';
import 'profile_screen.dart';

String _settingsText(AppState state, String key) =>
    darkVibeXText(state.languagePreference.value, key);

class MessageNotificationScreen extends StatefulWidget {
  const MessageNotificationScreen({super.key, required this.state});
  final AppState state;

  @override
  State<MessageNotificationScreen> createState() =>
      _MessageNotificationScreenState();
}

class _MessageNotificationScreenState extends State<MessageNotificationScreen> {
  bool roomNotifications = true;
  bool messageNotifications = true;
  bool voice = true;
  bool vibration = true;
  bool floatingRoomOnly = false;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      roomNotifications =
          prefs.getBool('dvx.notifications.rooms') ?? true;
      messageNotifications =
          prefs.getBool('dvx.notifications.messages') ?? true;
      voice = prefs.getBool('dvx.notifications.voice') ?? true;
      vibration = prefs.getBool('dvx.notifications.vibration') ?? true;
      floatingRoomOnly =
          prefs.getBool('dvx.notifications.floating_room_only') ?? false;
      loading = false;
    });
  }

  Future<void> _set(String key, bool value, VoidCallback apply) async {
    apply();
    await (await SharedPreferences.getInstance()).setBool(key, value);
    if (key == 'dvx.notifications.messages') {
      await widget.state.setMessagePushNotificationsEnabled(value);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: Text(_settingsText(widget.state, 'message_title'))),
        body: TinniBackground(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  children: [
                    TinniPanel(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          SwitchListTile(
                            title: Text(_settingsText(widget.state, 'message_title')),
                            subtitle:
                                Text(_settingsText(widget.state, 'private_chat_alerts')),
                            value: messageNotifications,
                            onChanged: (value) => _set(
                              'dvx.notifications.messages',
                              value,
                              () => setState(
                                () => messageNotifications = value,
                              ),
                            ),
                          ),
                          SwitchListTile(
                            title: Text(_settingsText(widget.state, 'room_notifications')),
                            subtitle:
                                Text(_settingsText(widget.state, 'room_activity')),
                            value: roomNotifications,
                            onChanged: (value) => _set(
                              'dvx.notifications.rooms',
                              value,
                              () => setState(() => roomNotifications = value),
                            ),
                          ),
                          SwitchListTile(
                            title: Text(_settingsText(widget.state, 'voice')),
                            subtitle: Text(_settingsText(widget.state, 'notification_sound')),
                            value: voice,
                            onChanged: (value) => _set(
                              'dvx.notifications.voice',
                              value,
                              () => setState(() => voice = value),
                            ),
                          ),
                          SwitchListTile(
                            title: Text(_settingsText(widget.state, 'vibration')),
                            value: vibration,
                            onChanged: (value) => _set(
                              'dvx.notifications.vibration',
                              value,
                              () => setState(() => vibration = value),
                            ),
                          ),
                          SwitchListTile(
                            title: Text(_settingsText(widget.state, 'floating_room')),
                            value: floatingRoomOnly,
                            onChanged: (value) => _set(
                              'dvx.notifications.floating_room_only',
                              value,
                              () => setState(() => floatingRoomOnly = value),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      );
}

class BindAccountScreen extends StatefulWidget {
  const BindAccountScreen({super.key, required this.state});
  final AppState state;

  @override
  State<BindAccountScreen> createState() => _BindAccountScreenState();
}

class _BindAccountScreenState extends State<BindAccountScreen> {
  bool busy = false;

  Future<void> _bindGoogle() async {
    if (busy) return;
    setState(() => busy = true);
    final ok = await widget.state.bindGoogleAccount();
    if (!mounted) return;
    setState(() => busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Google account linked to ID ${formatPublicUserId(widget.state.publicId)}'
              : widget.state.authError ?? _settingsText(widget.state, 'google_bind_failed'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: Text(_settingsText(widget.state, 'google_bind_title'))),
        body: TinniBackground(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              TinniPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'VybeD ID',
                      style: TextStyle(color: TinniPalette.muted),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.state.userId,
                      style: const TextStyle(
                        color: TinniPalette.gold,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      widget.state.authProvider == 'google'
                          ? _settingsText(widget.state, 'google_linked')
                          : 'Email account',
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _settingsText(widget.state, 'binding_note'),
                      style: TextStyle(
                        color: TinniPalette.muted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: widget.state.authProvider == 'google' || busy
                    ? null
                    : _bindGoogle,
                icon: busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.account_circle_rounded),
                label: Text(
                  widget.state.authProvider == 'google'
                      ? _settingsText(widget.state, 'google_linked_short')
                      : _settingsText(widget.state, 'bind_google'),
                ),
              ),
            ],
          ),
        ),
      );
}

class LanguageSettingsScreen extends StatefulWidget {
  const LanguageSettingsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<LanguageSettingsScreen> createState() => _LanguageSettingsScreenState();
}

class _LanguageSettingsScreenState extends State<LanguageSettingsScreen> {
  late String selected;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    selected = widget.state.languagePreference.value;
    if (!darkVibeXIsSupportedLanguage(selected)) selected = 'English';
  }

  Future<void> _select(String value) async {
    if (saving || value == selected) return;
    setState(() {
      selected = value;
      saving = true;
    });

    // The app state changes language immediately; account sync continues in background.
    final sync = widget.state.saveLanguagePreference(value);
    if (mounted) setState(() => saving = false);
    final ok = await sync;
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? _settingsText(widget.state, 'language_saved').replaceAll('{value}', value)
              : (widget.state.authError ??
                  _settingsText(widget.state, 'language_save_failed')),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: Text(_settingsText(widget.state, 'language_title'))),
        body: TinniBackground(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              for (final value in darkVibeXSupportedLanguages)
                Card(
                  color: const Color(0xE60A0804),
                  child: RadioListTile<String>(
                    key: Key('language-' + value.toLowerCase()),
                    value: value,
                    groupValue: selected,
                    title: Text(
                      value,
                      style: TextStyle(
                        color: selected == value
                            ? TinniPalette.gold
                            : TinniPalette.cream,
                        fontWeight: selected == value
                            ? FontWeight.w900
                            : FontWeight.w600,
                      ),
                    ),
                    secondary: saving && selected == value
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                    onChanged: saving
                        ? null
                        : (next) {
                            if (next != null) _select(next);
                          },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  _settingsText(widget.state, 'language_note'),
                  style: TextStyle(
                    color: TinniPalette.muted,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
}

class AboutVybeDScreen extends StatelessWidget {
  const AboutVybeDScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: state.languagePreference,
        builder: (context, language, _) => Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            title: Text(darkVibeXText(language, 'about_title')),
          ),
          body: TinniBackground(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                TinniPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'VybeD',
                        style: TextStyle(
                          color: TinniPalette.gold,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(darkVibeXText(language, 'about_description')),
                      const SizedBox(height: 12),
                      Text(
                        darkVibeXText(language, 'modules_note'),
                        style: const TextStyle(
                          color: TinniPalette.muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class BlocklistScreen extends StatefulWidget {
  const BlocklistScreen({super.key, required this.state});
  final AppState state;

  @override
  State<BlocklistScreen> createState() => _BlocklistScreenState();
}

class _BlocklistScreenState extends State<BlocklistScreen> {
  bool loading = true;
  List<Map<String, dynamic>> rows = const [];
  final Set<String> busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final values =
        await widget.state.backend.blockedUsers(userId: widget.state.userId);
    if (!mounted) return;
    setState(() {
      rows = values;
      loading = false;
    });
  }

  Future<void> _unblock(String userId) async {
    if (busy.contains(userId)) return;
    setState(() => busy.add(userId));
    final ok = await widget.state.backend.setUserBlocked(
      userId: widget.state.userId,
      targetUserId: userId,
      blocked: false,
    );
    if (!mounted) return;
    setState(() => busy.remove(userId));
    if (ok) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(_settingsText(widget.state, 'blocklist_title')),
          actions: [
            IconButton(
              onPressed: loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: TinniBackground(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : rows.isEmpty
                  ? Center(child: Text(_settingsText(widget.state, 'no_blocked_users')))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final id = row['user_id']?.toString() ?? '';
                        final avatar = row['avatar_key']?.toString() ?? '';
                        return Card(
                          color: const Color(0xE60A0804),
                          child: ListTile(
                            onTap: id.isEmpty
                                ? null
                                : () => NavGuard.push(context, 
                                      MaterialPageRoute<void>(
                                        builder: (_) => PublicProfileScreen(
                                          state: widget.state,
                                          userId: id,
                                        ),
                                      ),
                                    ),
                            leading: CircleAvatar(
                              backgroundImage: avatar.isEmpty
                                  ? null
                                  : NetworkImage(
                                      widget.state.backend.fileUrl(avatar),
                                      headers:
                                          widget.state.backend.fileHeaders,
                                    ),
                              child: avatar.isEmpty
                                  ? const Icon(Icons.person_rounded)
                                  : null,
                            ),
                            title: Text(
                              row['display_name']?.toString() ?? _settingsText(widget.state, 'user'),
                            ),
                            subtitle: Text('ID ${formatPublicUserId(row['public_id'])}'),
                            trailing: TextButton(
                              onPressed: id.isEmpty || busy.contains(id)
                                  ? null
                                  : () => _unblock(id),
                              child: Text(_settingsText(widget.state, 'unblock')),
                            ),
                          ),
                        );
                      },
                    ),
        ),
      );
}

class PropsScreen extends StatefulWidget {
  const PropsScreen({super.key, required this.state});
  final AppState state;

  @override
  State<PropsScreen> createState() => _PropsScreenState();
}

class _PropsScreenState extends State<PropsScreen> {
  bool loading = true;
  List<Map<String, dynamic>> items = const [];
  List<Map<String, dynamic>> owned = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final result =
        await widget.state.backend.cosmetics(userId: widget.state.userId);
    if (!mounted) return;
    setState(() {
      items = (result?['items'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      owned = (result?['owned'] as List? ?? const [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .toList();
      loading = false;
    });
  }

  Map<String, dynamic>? _item(String id) {
    for (final row in items) {
      if (row['id']?.toString() == id) return row;
    }
    return null;
  }

  Future<void> _equip(String id) async {
    final result = await widget.state.backend.equipCosmetic(
      userId: widget.state.userId,
      itemId: id,
    );
    if (result?['ok'] == true) {
      await widget.state.refreshCosmetics();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text(_settingsText(widget.state, 'props_title')),
          actions: [
            IconButton(
              onPressed: () => Navigator.of(context)
                  .push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          H5WebViewScreen(page: H5Page.store, state: widget.state),
                    ),
                  )
                  .then((_) => _load()),
              icon: const Icon(Icons.storefront_rounded),
              tooltip: _settingsText(widget.state, 'shop_title'),
            ),
          ],
        ),
        body: TinniBackground(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : owned.isEmpty
                  ? Center(child: Text(_settingsText(widget.state, 'no_props')))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                      itemCount: owned.length,
                      itemBuilder: (context, index) {
                        final row = owned[index];
                        final id = row['item_id']?.toString() ?? '';
                        final item = _item(id);
                        final active = row['active'] == true ||
                            row['active']?.toString() == '1';
                        return Card(
                          color: const Color(0xE60A0804),
                          child: ListTile(
                            leading: const TinniGlowIcon(
                              icon: Icons.auto_awesome_rounded,
                              size: 19,
                              boxSize: 36,
                            ),
                            title: Text(item?['name']?.toString() ?? id),
                            subtitle: Text(
                              '${row['kind'] ?? item?['kind'] ?? _settingsText(widget.state, 'prop')}'
                              '${row['expires_at'] == null ? '' : ' • ${_settingsText(widget.state, 'owned')}'}',
                            ),
                            trailing: active
                                ? Chip(label: Text(_settingsText(widget.state, 'using')))
                                : TextButton(
                                    onPressed: id.isEmpty
                                        ? null
                                        : () => _equip(id),
                                    child: Text(_settingsText(widget.state, 'use')),
                                  ),
                          ),
                        );
                      },
                    ),
        ),
      );
}
