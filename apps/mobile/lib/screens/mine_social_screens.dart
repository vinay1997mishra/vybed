import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../app/app_state.dart';
import '../infra/backend_api.dart';
import '../infra/device_info.dart';
import '../infra/family_rules.dart';
import '../ui/tinni_style.dart';
import '../utils/nav_guard.dart';
import '../utils/public_user_id.dart';
import '../widgets/cosmetic_store_previews.dart';
import 'family_detail_screen.dart';
import 'family_wallet_screen.dart';
import 'global_search_screen.dart';
import 'invite_share_screen.dart';

class TrendsScreen extends StatefulWidget {
  const TrendsScreen({super.key, required this.state});

  final AppState state;

  @override
  State<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends State<TrendsScreen> {
  bool loading = true;
  bool posting = false;
  List<Map<String, dynamic>> trends = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await widget.state.backend.profileTrends(
      userId: widget.state.userId,
    );
    if (!mounted) return;
    setState(() {
      trends = rows;
      loading = false;
    });
  }

  String _time(dynamic raw) {
    final value = int.tryParse(raw?.toString() ?? '') ?? 0;
    if (value <= 0) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(value).toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} '
        '${two(date.hour)}:${two(date.minute)}';
  }

  Future<void> _post() async {
    if (posting) return;
    final controller = TextEditingController();
    final text = await NavGuard.showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('New Trend'),
        content: TextField(
          key: const Key('profile-trend-text'),
          controller: controller,
          maxLength: 500,
          maxLines: 5,
          decoration: const InputDecoration(
            hintText: 'Share something on your profile…',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(dialogContext, value);
            },
            child: const Text('Post'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    setState(() => posting = true);
    try {
      final result = await widget.state.backend.addProfileTrend(
        userId: widget.state.userId,
        text: text,
      );
      final row = result?['trend'];
      if (!mounted) return;
      if (result?['ok'] == true && row is Map) {
        setState(() {
          trends = <Map<String, dynamic>>[
            Map<String, dynamic>.from(row),
            ...trends,
          ];
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              cleanErrorMessage(
                result?['error']?.toString().replaceAll('_', ' '),
                fallback: 'Trend could not be posted.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => posting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text(
            'Trends',
            style: TextStyle(
              color: TinniPalette.gold,
              fontWeight: FontWeight.w900,
            ),
          ),
          actions: [
            IconButton(
              tooltip: 'New Trend',
              onPressed: posting ? null : _post,
              icon: const Icon(Icons.add_rounded),
            ),
          ],
        ),
        body: TinniBackground(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
                    children: [
                      TinniPanel(
                        onTap: posting ? null : _post,
                        child: const Row(
                          children: [
                            TinniGlowIcon(
                              icon: Icons.auto_awesome_rounded,
                              size: 22,
                              boxSize: 42,
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Share something on your profile…',
                                style: TextStyle(
                                  color: TinniPalette.muted,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.edit_rounded,
                              color: TinniPalette.gold,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (trends.isEmpty)
                        const TinniPanel(
                          child: Text(
                            'No Trends yet.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: TinniPalette.muted),
                          ),
                        )
                      else
                        for (final row in trends)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: TinniPanel(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row['text']?.toString() ?? '',
                                    style: const TextStyle(
                                      color: TinniPalette.cream,
                                      fontSize: 14,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _time(row['created_at']),
                                    style: const TextStyle(
                                      color: TinniPalette.muted,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
        ),
      );
}

class WealthLevelScreen extends StatefulWidget {
  const WealthLevelScreen({super.key, required this.state});
  final AppState state;

  @override
  State<WealthLevelScreen> createState() => _WealthLevelScreenState();
}

class _WealthLevelScreenState extends State<WealthLevelScreen> {
  bool loading = true;
  Map<String, dynamic> stats = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await widget.state.backend.socialStats(userId: widget.state.userId);
    if (!mounted) return;
    setState(() {
      stats = value?['stats'] is Map
          ? Map<String, dynamic>.from(value!['stats'] as Map)
          : const {};
      loading = false;
    });
  }

  String _compact(int value) {
    if (value >= 1000000000) return '${(value / 1000000000).toStringAsFixed(1)}B';
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return value.toString();
  }

  String _dollars(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final wealth = stats['wealth'] is Map
        ? Map<String, dynamic>.from(stats['wealth'] as Map)
        : const <String, dynamic>{};
    final level = int.tryParse(wealth['level']?.toString() ?? '') ?? 0;
    final sent = int.tryParse(stats['lifetime_sent_coins']?.toString() ?? '') ?? 0;
    final next = int.tryParse(wealth['next_threshold']?.toString() ?? '');
    final dollar = stats['dollar_level'] is Map
        ? Map<String, dynamic>.from(stats['dollar_level'] as Map)
        : const <String, dynamic>{};
    final dollarLevel = int.tryParse(dollar['level']?.toString() ?? '') ?? 0;
    final rechargedCents =
        int.tryParse(stats['total_recharged_usd_cents']?.toString() ?? '') ?? 0;
    final nextDollar =
        int.tryParse(dollar['next_threshold']?.toString() ?? '');

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(title: const Text('Wealth level')),
      body: TinniBackground(
        child: RefreshIndicator(
          onRefresh: _load,
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(14),
                  children: [
                    TinniPanel(
                      child: Row(
                        children: [
                          const TinniGlowIcon(
                            icon: Icons.diamond_rounded,
                            size: 30,
                            boxSize: 58,
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'LV.$level',
                                  style: const TextStyle(
                                    color: TinniPalette.gold,
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  'Lifetime sending: ${_compact(sent)} coins',
                                  style: const TextStyle(
                                    color: TinniPalette.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    TinniPanel(
                      child: ListTile(
                        title: const Text('Next level'),
                        subtitle: Text(
                          next == null
                              ? 'Highest configured level reached'
                              : '${_compact(next)} lifetime sending coins required',
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TinniPanel(
                      child: Row(
                        children: [
                          const TinniGlowIcon(
                            icon: Icons.attach_money_rounded,
                            size: 30,
                            boxSize: 58,
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'LV.$dollarLevel',
                                  style: const TextStyle(
                                    color: TinniPalette.gold,
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                Text(
                                  'Lifetime recharge: ${_dollars(rechargedCents)}',
                                  style: const TextStyle(
                                    color: TinniPalette.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    TinniPanel(
                      child: ListTile(
                        title: const Text('Next dollar level'),
                        subtitle: Text(
                          nextDollar == null
                              ? 'Highest configured level reached'
                              : '${_dollars(nextDollar)} total recharge required',
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class MedalOfHonorScreen extends StatefulWidget {
  const MedalOfHonorScreen({super.key, required this.state});
  final AppState state;

  @override
  State<MedalOfHonorScreen> createState() => _MedalOfHonorScreenState();
}

class _MedalOfHonorScreenState extends State<MedalOfHonorScreen> {
  bool loading = true;
  List<Map<String, dynamic>> medals = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final values = await widget.state.backend.medals(userId: widget.state.userId);
    if (!mounted) return;
    setState(() {
      medals = values;
      loading = false;
    });
  }

  Color _color(String? value) {
    final hex = (value ?? '').replaceFirst('#', '');
    final parsed = int.tryParse(hex.length == 6 ? 'FF$hex' : hex, radix: 16);
    return parsed == null ? TinniPalette.gold : Color(parsed);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Medal of Honor')),
        body: TinniBackground(
          child: RefreshIndicator(
            onRefresh: _load,
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(14),
                    children: [
                      if (medals.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 80),
                          child: Center(
                            child: Text(
                              'No medals yet',
                              style: TextStyle(color: TinniPalette.muted),
                            ),
                          ),
                        ),
                      for (final medal in medals)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TinniPanel(
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: _color(medal['color']?.toString()),
                                child: const Icon(
                                  Icons.workspace_premium_rounded,
                                  color: Colors.white,
                                ),
                              ),
                              title: Text(
                                medal['name']?.toString() ?? 'Medal',
                                style: const TextStyle(
                                  color: TinniPalette.cream,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      );
}

class TaskScreen extends StatefulWidget {
  const TaskScreen({super.key, required this.state});
  final AppState state;

  @override
  State<TaskScreen> createState() => _TaskScreenState();
}

class _TaskScreenState extends State<TaskScreen> {
  bool loading = true;
  String? claiming;
  List<Map<String, dynamic>> tasks = const [];
  // Last good list: a slow/failed reload never blanks the screen —
  // the cached list stays until a fresh one arrives.
  static List<Map<String, dynamic>> _lastGoodTasks = const [];

  @override
  void initState() {
    super.initState();
    if (_lastGoodTasks.isNotEmpty) {
      tasks = _lastGoodTasks;
      loading = false;
    }
    _load();
  }

  Future<void> _load() async {
    final stopwatch = Stopwatch()..start();
    List<Map<String, dynamic>> values;
    try {
      values = await widget.state.backend.mineTasks(
        userId: widget.state.userId,
      );
    } catch (error) {
      debugPrint(
        '[TaskScreen] mineTasks failed after '
        '${stopwatch.elapsedMilliseconds}ms: $error',
      );
      if (!mounted) return;
      // Keep the cached list; only stop the spinner.
      setState(() => loading = false);
      return;
    }
    debugPrint(
      '[TaskScreen] mineTasks took ${stopwatch.elapsedMilliseconds}ms, '
      '${values.length} tasks',
    );
    if (values.isNotEmpty) _lastGoodTasks = values;
    if (!mounted) return;
    setState(() {
      // An empty server answer keeps the cached list instead of
      // blanking the page.
      tasks = values.isEmpty && _lastGoodTasks.isNotEmpty
          ? _lastGoodTasks
          : values;
      loading = false;
    });
  }

  Future<void> _claim(Map<String, dynamic> task) async {
    if (claiming != null) return;
    final id = task['id']?.toString() ?? '';
    if (id.isEmpty) return;
    setState(() => claiming = id);
    final result = await widget.state.backend.claimMineTask(
      userId: widget.state.userId,
      taskId: id,
    );
    if (!mounted) return;
    final balance = int.tryParse(result?['coin_balance']?.toString() ?? '');
    if (balance != null) widget.state.setCoinBalance(balance);
    final rows = result?['tasks'];
    setState(() {
      if (rows is List) {
        tasks = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      }
      claiming = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result?['ok'] == true
              ? 'Task reward claimed'
              : (result?['error']?.toString() ?? 'Task reward could not be claimed'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Task')),
        body: TinniBackground(
          child: RefreshIndicator(
            onRefresh: _load,
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(12),
                    children: [
                      if (tasks.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 72),
                          child: Column(
                            children: [
                              TinniGlowIcon(
                                icon: Icons.task_alt_rounded,
                                size: 34,
                                boxSize: 66,
                              ),
                              SizedBox(height: 12),
                              Text(
                                'No tasks yet',
                                style: TextStyle(
                                  color: TinniPalette.gold,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'New tasks will appear here. Pull down to refresh.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: TinniPalette.muted),
                              ),
                            ],
                          ),
                        )
                      else
                        for (final task in tasks)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: TinniPanel(
                            child: ListTile(
                              leading: TinniGlowIcon(
                                icon: task['completed'] == true
                                    ? Icons.task_alt_rounded
                                    : Icons.bolt_rounded,
                                size: 18,
                                boxSize: 36,
                              ),
                              title: Text(
                                task['title']?.toString() ?? 'Task',
                                style: const TextStyle(
                                  color: TinniPalette.cream,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              subtitle: Text(
                                'Reward: ${task['reward_coins'] ?? 0} coins',
                              ),
                              trailing: task['claimed'] == true
                                  ? const Text(
                                      'Claimed',
                                      style: TextStyle(
                                        color: TinniPalette.gold,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    )
                                  : FilledButton(
                                      onPressed: task['completed'] == true &&
                                              claiming == null
                                          ? () => _claim(task)
                                          : null,
                                      child: Text(
                                        claiming == task['id']
                                            ? '…'
                                            : 'Claim',
                                      ),
                                    ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      );
}

class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, required this.state, this.backend});
  final AppState state;

  /// Test seam: a fake backend. Defaults to [AppState.backend].
  final BackendApi? backend;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  BackendApi get _backend => widget.backend ?? widget.state.backend;

  final controller = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  String category = 'General';
  bool sending = false;
  bool loading = true;
  bool uploadingScreenshot = false;
  Uint8List? screenshotBytes;
  String? screenshotKey;
  List<Map<String, dynamic>> history = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final values = await _backend.feedbackHistory(
      userId: widget.state.userId,
    );
    if (!mounted) return;
    setState(() {
      history = values;
      loading = false;
    });
  }

  Future<void> _pickScreenshot() async {
    if (uploadingScreenshot || sending) return;
    final file = await _picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 84,
      maxWidth: 1280,
      maxHeight: 1280,
    );
    if (file == null) return;
    final ext = file.name.split('.').last.toLowerCase();
    final normalized = ext == 'jpeg' ? 'jpg' : ext;
    final contentType = switch (normalized) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'jpg' => 'image/jpeg',
      _ => null,
    };
    if (contentType == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a JPG, PNG or WebP photo')),
      );
      return;
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > 5 * 1024 * 1024) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a photo smaller than 5 MB')),
      );
      return;
    }
    setState(() => uploadingScreenshot = true);
    // Private bucket, own misc folder only (the Worker rejects anything
    // else for this key shape) — nobody else can open it.
    final key =
        'users/${widget.state.userId}/misc/feedback-${DateTime.now().millisecondsSinceEpoch}.$normalized';
    final stored = await _backend.uploadUserFile(
      key: key,
      bytes: bytes,
      contentType: contentType,
    );
    if (!mounted) return;
    setState(() {
      uploadingScreenshot = false;
      if (stored != null) {
        screenshotBytes = bytes;
        screenshotKey = stored;
      }
    });
    if (stored == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Screenshot could not be uploaded')),
      );
    }
  }

  Future<void> _submit() async {
    final message = controller.text.trim();
    if (message.length < 3 || sending) return;
    setState(() => sending = true);
    final info = await collectDeviceInfo();
    final ok = await _backend.submitFeedback(
      userId: widget.state.userId,
      category: category,
      message: message,
      deviceInfo: deviceInfoSummary(info),
      screenshotKey: screenshotKey,
    );
    if (!mounted) return;
    if (ok) {
      controller.clear();
      setState(() {
        screenshotBytes = null;
        screenshotKey = null;
      });
      await _load();
    }
    if (!mounted) return;
    setState(() => sending = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(ok ? 'Feedback submitted' : 'Feedback could not be submitted')),
    );
  }

  String _date(dynamic raw) {
    final ms = int.tryParse(raw?.toString() ?? '');
    if (ms == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    return '${d.day}/${d.month}/${d.year}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Feedback')),
        body: TinniBackground(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              DropdownButtonFormField<String>(
                initialValue: category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: const [
                  DropdownMenuItem(value: 'General', child: Text('General')),
                  DropdownMenuItem(value: 'Bug', child: Text('Bug')),
                  DropdownMenuItem(value: 'Account', child: Text('Account')),
                  DropdownMenuItem(value: 'Room', child: Text('Room')),
                  DropdownMenuItem(value: 'Payment', child: Text('Payment')),
                  DropdownMenuItem(value: 'Safety', child: Text('Safety')),
                ],
                onChanged: sending
                    ? null
                    : (value) => setState(() => category = value ?? 'General'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: controller,
                maxLines: 5,
                maxLength: 2000,
                decoration: const InputDecoration(
                  labelText: 'Tell us what happened',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    key: const Key('feedback-attach-screenshot'),
                    onPressed:
                        (sending || uploadingScreenshot) ? null : _pickScreenshot,
                    icon: const Icon(Icons.image_rounded),
                    label: Text(
                      uploadingScreenshot
                          ? 'Uploading…'
                          : screenshotKey == null
                              ? 'Attach screenshot'
                              : 'Change screenshot',
                    ),
                  ),
                  if (screenshotBytes != null) ...[
                    const SizedBox(width: 10),
                    Stack(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.memory(
                            screenshotBytes!,
                            width: 56,
                            height: 56,
                            fit: BoxFit.cover,
                          ),
                        ),
                        Positioned(
                          right: 0,
                          top: 0,
                          child: GestureDetector(
                            key: const Key('feedback-remove-screenshot'),
                            onTap: () => setState(() {
                              screenshotBytes = null;
                              screenshotKey = null;
                            }),
                            child: const CircleAvatar(
                              radius: 10,
                              child: Icon(Icons.close_rounded, size: 14),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: sending ? null : _submit,
                icon: const Icon(Icons.send_rounded),
                label: Text(sending ? 'Submitting…' : 'Submit'),
              ),
              const SizedBox(height: 18),
              const Text(
                'My feedback',
                style: TextStyle(
                  color: TinniPalette.gold,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
              if (loading) const LinearProgressIndicator(),
              for (final row in history)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TinniPanel(
                    child: ListTile(
                      title: Text(row['category']?.toString() ?? 'General'),
                      subtitle: Text(
                        '${row['message'] ?? ''}\n${_date(row['created_at'])}',
                      ),
                      isThreeLine: true,
                      leading:
                          (row['screenshot_key']?.toString() ?? '').isEmpty
                              ? null
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(
                                    _backend.userFileUrl(
                                      row['screenshot_key'].toString(),
                                    ),
                                    headers: BackendApi.sessionToken == null
                                        ? null
                                        : {
                                            'Authorization':
                                                'Bearer ${BackendApi.sessionToken!}',
                                          },
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.broken_image_rounded,
                                    ),
                                  ),
                                ),
                      trailing: Text(
                        row['status']?.toString() ?? 'submitted',
                        style: const TextStyle(
                          color: TinniPalette.gold,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}

class FamilyScreen extends StatefulWidget {
  const FamilyScreen({super.key, required this.state, this.backend});
  final AppState state;

  /// Test seam: a fake backend. Defaults to [AppState.backend].
  final BackendApi? backend;

  @override
  State<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends State<FamilyScreen> {
  BackendApi get _backend => widget.backend ?? widget.state.backend;
  bool loading = true;
  Map<String, dynamic>? family;
  List<Map<String, dynamic>> members = const [];
  List<Map<String, dynamic>> requests = const [];
  List<Map<String, dynamic>> available = const [];

  int _asInt(dynamic value) => int.tryParse(value?.toString() ?? '') ?? 0;

  // Management page (Mr. Wrong, 2026-11-24): members show their last
  // login like the other app — "Today", "1 day ago", "Never".
  String _lastLoginText(int lastSeenAt) {
    if (lastSeenAt <= 0) return 'Never logged in';
    final days =
        DateTime.now().difference(
          DateTime.fromMillisecondsSinceEpoch(lastSeenAt),
        ).inDays;
    if (days <= 0) return 'Today';
    if (days == 1) return '1 day ago';
    return '$days days ago';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final value = await _backend.familyState(
      userId: widget.state.userId,
    );
    final rawFamily = value?['family'];
    final rawMembers = value?['members'];
    final rawRequests = value?['join_requests'];
    final rawAvailable = value?['available_families'];
    if (!mounted) return;
    setState(() {
      family = rawFamily is Map ? Map<String, dynamic>.from(rawFamily) : null;
      members = rawMembers is List
          ? rawMembers.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : const [];
      requests = rawRequests is List
          ? rawRequests.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : const [];
      available = rawAvailable is List
          ? rawAvailable.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : const [];
      loading = false;
    });
    if (family == null && available.isEmpty) {
      final list = await _backend.familyList();
      if (mounted) setState(() => available = list);
    }
  }

  Future<void> _create() async {
    final name = TextEditingController();
    final tag = TextEditingController();
    final result = await NavGuard.showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Create Family'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: name, decoration: const InputDecoration(labelText: 'Family name')),
            const SizedBox(height: 8),
            TextField(controller: tag, maxLength: 12, decoration: const InputDecoration(labelText: 'Family tag')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              (name.text.trim(), tag.text.trim()),
            ),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    name.dispose();
    tag.dispose();
    if (result == null || result.$1.length < 2 || result.$2.length < 2) return;
    final value = await _backend.createFamily(
      userId: widget.state.userId,
      name: result.$1,
      tag: result.$2,
    );
    if (!mounted) return;
    if (value?['ok'] == true) await _load();
  }

  Future<void> _join(String familyId) async {
    final result = await _backend.requestFamilyJoin(
      userId: widget.state.userId,
      familyId: familyId,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.joined
              ? 'Joined the family!'
              : result.ok
                  ? 'Join request sent'
                  : 'Could not send request',
        ),
      ),
    );
  }

  Future<void> _notice() async {
    final controller = TextEditingController(text: family?['notice']?.toString() ?? '');
    final text = await NavGuard.showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Family notice'),
        content: TextField(controller: controller, maxLength: 300, maxLines: 4),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    controller.dispose();
    if (text == null) return;
    if (await _backend.updateFamilyNotice(userId: widget.state.userId, notice: text)) {
      await _load();
    }
  }

  // Rename (Mr. Wrong, 2026-11-24): the family name and tag can each
  // only be changed once a month (30 days). Only the leader sees this.
  // The server enforces the rule; the dialog shows the next-change date
  // from the last-change timestamps the server returns.
  String _nextChangeText(int changedAt) {
    if (changedAt <= 0) return 'You can change it now';
    final next = DateTime.fromMillisecondsSinceEpoch(
      changedAt + 30 * 24 * 60 * 60 * 1000,
    );
    if (DateTime.now().isAfter(next)) return 'You can change it now';
    return 'You can change it again on ${next.day}/${next.month}/${next.year}';
  }

  Future<void> _rename() async {
    final currentName = family?['name']?.toString() ?? '';
    final currentTag = family?['tag']?.toString() ?? '';
    final nameChangedAt =
        int.tryParse(family?['name_changed_at']?.toString() ?? '') ?? 0;
    final tagChangedAt =
        int.tryParse(family?['tag_changed_at']?.toString() ?? '') ?? 0;
    final result = await NavGuard.showDialog<(String, String)?>(
      context: context,
      builder: (dialogContext) => _RenameFamilyDialog(
        initialName: currentName,
        initialTag: currentTag,
        nameHint: _nextChangeText(nameChangedAt),
        tagHint: _nextChangeText(tagChangedAt),
      ),
    );
    if (result == null) return;
    final newName = result.$1;
    final newTag = result.$2.toUpperCase();
    if (newName.length < 2 || newTag.length < 2) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Family name and tag must be at least 2 characters'),
        ),
      );
      return;
    }
    // Only send the fields that actually changed — the server charges
    // the once-a-month rule per field.
    final value = await _backend.updateFamilyNameTag(
      userId: widget.state.userId,
      name: newName == currentName ? null : newName,
      tag: newTag == currentTag ? null : newTag,
    );
    if (!mounted) return;
    if (value?['ok'] == true) {
      await _load();
      return;
    }
    final error = value?['error']?.toString() ?? '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(switch (error) {
          'family_name_change_too_soon' =>
            'Family name can only be changed once a month',
          'family_tag_change_too_soon' =>
            'Family tag can only be changed once a month',
          'family_name_or_tag_in_use' =>
            'That family name or tag is already in use',
          'content_blocked' =>
            'Family name or tag has a word that is not allowed',
          'family_leader_required' => 'Only the family leader can rename',
          'nothing_to_update' => 'Nothing changed',
          _ => 'Could not update family name or tag',
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Family')),
        body: TinniBackground(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: family == null ? _noFamily() : _familyHome(),
                ),
        ),
      );

  Widget _noFamily() => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        children: [
          TinniPanel(
            onTap: _create,
            child: const Row(
              children: [
                TinniGlowIcon(icon: Icons.add_home_work_rounded, size: 26, boxSize: 50),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Create Family',
                    style: TextStyle(
                      color: TinniPalette.cream,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: TinniPalette.gold),
              ],
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Family Ranking',
            style: TextStyle(
              color: TinniPalette.gold,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          for (var index = 0; index < available.length; index++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TinniPanel(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: TinniPalette.panel2,
                    child: Text('${index + 1}'),
                  ),
                  title: Text(available[index]['name']?.toString() ?? 'Family'),
                  subtitle: Text(
                    '${available[index]['tag'] ?? ''} • ${available[index]['member_count'] ?? 0} members',
                  ),
                  trailing: FilledButton(
                    onPressed: () => _join(available[index]['id'].toString()),
                    child: const Text('Join'),
                  ),
                ),
              ),
            ),
        ],
      );

  Widget _familyHome() {
    final role = family?['my_role']?.toString() ?? 'member';
    final canManage = role == 'leader' || role == 'admin';
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(14),
      children: [
        TinniPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                family?['name']?.toString() ?? 'Family',
                style: const TextStyle(
                  color: TinniPalette.gold,
                  fontSize: 23,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                '${family?['tag'] ?? ''} • LV.${family?['level'] ?? 1} • ${members.length} members',
                style: const TextStyle(color: TinniPalette.muted),
              ),
              const SizedBox(height: 9),
              Text(family?['notice']?.toString() ?? ''),
              if (canManage)
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    children: [
                      if (role == 'leader')
                        TextButton.icon(
                          key: const Key('family-rename-open'),
                          onPressed: _rename,
                          icon: const Icon(Icons.edit_rounded),
                          label: const Text('Edit name & tag'),
                        ),
                      TextButton.icon(
                        onPressed: _notice,
                        icon: const Icon(Icons.edit_rounded),
                        label: const Text('Edit notice'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () async {
                  final value = await _backend.familyCheckIn(
                    userId: widget.state.userId,
                  );
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        value?['already_checked_in'] == true
                            ? 'Already checked in today'
                            : '+${value?['exp_awarded'] ?? 0} Family EXP',
                      ),
                    ),
                  );
                  await _load();
                },
                icon: const Icon(Icons.task_alt_rounded),
                label: const Text('Daily check-in'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                key: const Key('family-wallet-open'),
                onPressed: () => NavGuard.push<void>(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => FamilyWalletScreen(
                      state: widget.state,
                      familyName: family?['name']?.toString() ?? 'Family',
                    ),
                  ),
                ).then((_) => _load()),
                icon: const Icon(Icons.account_balance_wallet_rounded),
                label: const Text('Family Wallet'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const Key('family-detail-open'),
          onPressed: () => NavGuard.push<void>(
            context,
            MaterialPageRoute<void>(
              builder: (_) => FamilyDetailScreen(
                state: widget.state,
                familyId: family?['id']?.toString() ?? '',
                backend: widget.backend,
              ),
            ),
          ).then((_) => _load()),
          icon: const Icon(Icons.home_rounded),
          label: const Text('Family Detail'),
        ),
        if (requests.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text(
            'Join requests',
            style: TextStyle(color: TinniPalette.gold, fontWeight: FontWeight.w900),
          ),
          for (final row in requests)
            ListTile(
              title: Text(row['display_name']?.toString() ?? row['user_id'].toString()),
              trailing: Wrap(
                children: [
                  IconButton(
                    onPressed: () async {
                      await _backend.resolveFamilyJoin(
                        userId: widget.state.userId,
                        targetUserId: row['user_id'].toString(),
                        approve: true,
                      );
                      await _load();
                    },
                    icon: const Icon(Icons.check_rounded),
                  ),
                  IconButton(
                    onPressed: () async {
                      await _backend.resolveFamilyJoin(
                        userId: widget.state.userId,
                        targetUserId: row['user_id'].toString(),
                        approve: false,
                      );
                      await _load();
                    },
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 14),
        const Text(
          'Members',
          style: TextStyle(color: TinniPalette.gold, fontWeight: FontWeight.w900),
        ),
        for (final member in members)
          TinniPanel(
            child: Material(
              color: Colors.transparent,
              child: ListTile(
                leading: CircleAvatar(
                backgroundImage: member['avatar_key']?.toString().isNotEmpty == true
                    ? NetworkImage(
                        _backend.fileUrl(member['avatar_key'].toString()),
                        headers: _backend.fileHeaders,
                      )
                    : null,
                child: member['avatar_key']?.toString().isNotEmpty == true
                    ? null
                    : const Icon(Icons.person_rounded),
              ),
              title: Text(member['display_name']?.toString() ?? 'User'),
              subtitle: Text(
                [
                  member['role']?.toString() ?? 'member',
                  'Coins: ${formatFamilyCoins(_asInt(member['received_coins']))}',
                  _lastLoginText(_asInt(member['last_seen_at'])),
                ].join(' • '),
              ),
              trailing: canManage &&
                      member['user_id']?.toString() != widget.state.userId &&
                      member['role']?.toString() != 'leader'
                  ? PopupMenuButton<String>(
                      onSelected: (action) async {
                        if (action == 'admin') {
                          await _backend.setFamilyAdmin(
                            userId: widget.state.userId,
                            targetUserId: member['user_id'].toString(),
                            admin: member['role'] != 'admin',
                          );
                        } else if (action == 'remove') {
                          await _backend.removeFamilyMember(
                            userId: widget.state.userId,
                            targetUserId: member['user_id'].toString(),
                          );
                        }
                        await _load();
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'admin',
                          child: Text(member['role'] == 'admin' ? 'Remove admin' : 'Make admin'),
                        ),
                        const PopupMenuItem(value: 'remove', child: Text('Remove member')),
                      ],
                    )
                  : null,
              ),
            ),
          ),
        if (role != 'leader') ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () async {
              if (await _backend.leaveFamily(userId: widget.state.userId)) {
                await _load();
              }
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Leave Family'),
          ),
        ],
      ],
    );
  }
}

/// The rename dialog owns its TextEditingControllers: disposing them in
/// the caller while the dialog animates out throws "controller used
/// after being disposed".
class _RenameFamilyDialog extends StatefulWidget {
  const _RenameFamilyDialog({
    required this.initialName,
    required this.initialTag,
    required this.nameHint,
    required this.tagHint,
  });

  final String initialName;
  final String initialTag;
  final String nameHint;
  final String tagHint;

  @override
  State<_RenameFamilyDialog> createState() => _RenameFamilyDialogState();
}

class _RenameFamilyDialogState extends State<_RenameFamilyDialog> {
  late final TextEditingController _name =
      TextEditingController(text: widget.initialName);
  late final TextEditingController _tag =
      TextEditingController(text: widget.initialTag);

  @override
  void dispose() {
    _name.dispose();
    _tag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Edit name & tag'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              maxLength: 20,
              decoration: const InputDecoration(labelText: 'Family name'),
            ),
            Text(widget.nameHint, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            TextField(
              controller: _tag,
              maxLength: 10,
              decoration: const InputDecoration(labelText: 'Family tag'),
            ),
            Text(widget.tagHint, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            const Text(
              'Family names and tags can only be changed once a month.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('family-rename-save'),
            onPressed: () => Navigator.pop(
              context,
              (_name.text.trim(), _tag.text.trim()),
            ),
            child: const Text('Save'),
          ),
        ],
      );
}

class CpScreen extends StatefulWidget {
  const CpScreen({super.key, required this.state});
  final AppState state;

  @override
  State<CpScreen> createState() => _CpScreenState();
}

class _CpScreenState extends State<CpScreen> {
  String _cpCompact(int value) {
    if (value >= 1000000000) {
      return '${(value / 1000000000).toStringAsFixed(value % 1000000000 == 0 ? 0 : 1)}B';
    }
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(value % 1000000 == 0 ? 0 : 1)}M';
    }
    if (value >= 1000) {
      return '${(value / 1000).toStringAsFixed(value % 1000 == 0 ? 0 : 1)}K';
    }
    return value.toString();
  }

  bool loading = true;
  bool busy = false;
  Map<String, dynamic>? cp;
  List<Map<String, dynamic>> memories = const <Map<String, dynamic>>[];
  List<Map<String, dynamic>> friends = const <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _notice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text.replaceAll('_', ' '))),
    );
  }

  Future<void> _load() async {
    final value = await widget.state.backend.cpState(
      userId: widget.state.userId,
    );
    final raw = value?['cp'];
    final next = raw is Map ? Map<String, dynamic>.from(raw) : null;
    final values = await Future.wait<dynamic>([
      widget.state.backend.friends(userId: widget.state.userId),
      next == null
          ? Future.value(const <Map<String, dynamic>>[])
          : widget.state.backend.cpMemories(userId: widget.state.userId),
    ]);
    if (!mounted) return;
    setState(() {
      cp = next;
      friends = values[0] is List
          ? (values[0] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
          : const <Map<String, dynamic>>[];
      memories = values[1] is List
          ? (values[1] as List)
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList(growable: false)
          : const <Map<String, dynamic>>[];
      loading = false;
    });
  }

  String _partnerPublicId() {
    if (cp == null) return '—';
    final raw = cp!['user_a']?.toString() == widget.state.userId
        ? cp!['user_b_public_id']
        : cp!['user_a_public_id'];
    return formatPublicUserId(raw);
  }

  String _partnerName() {
    if (cp == null) return '';
    return cp!['user_a']?.toString() == widget.state.userId
        ? cp!['user_b_name']?.toString() ?? 'User'
        : cp!['user_a_name']?.toString() ?? 'User';
  }

  String? _partnerAvatarKey() {
    if (cp == null) return null;
    return cp!['user_a']?.toString() == widget.state.userId
        ? cp!['user_b_avatar_key']?.toString()
        : cp!['user_a_avatar_key']?.toString();
  }

  Future<void> _requestTo(String id) async {
    if (busy || id.isEmpty) return;
    final confirmed = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('CP Invite'),
        content: const Text(
          'Send a confession invitation to this mutual friend? '
          'CP Invite costs 20,000,000 VybeD coins. The coins are '
          'not refunded if your friend rejects.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Invite'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      final result = await widget.state.backend.cpRequest(
        userId: widget.state.userId,
        targetUserId: id,
      );
      if (!mounted) return;
      if (result?['ok'] == true) {
        final balance =
            int.tryParse(result?['coin_balance']?.toString() ?? '');
        if (balance != null) widget.state.setCoinBalance(balance);
        _notice('CP invitation sent.');
      } else {
        _notice(result?['error']?.toString() ?? 'CP invitation failed');
      }
      await _load();
    } catch (_) {
      // A failed request used to throw with no feedback (full-app
      // audit 2026-11-20): busy reset in finally, but the user saw
      // nothing. _json already turns transport failures into null,
      // so this only catches the rest.
      _notice('Could not reach the server. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _respond(bool accept) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.state.backend.cpRespond(
        userId: widget.state.userId,
        accept: accept,
      );
      if (!mounted) return;
      if (result?['ok'] != true) {
        _notice(result?['error']?.toString() ?? 'CP response failed');
      }
      await _load();
    } catch (_) {
      _notice('Could not reach the server. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _disconnect() async {
    if (busy) return;
    final confirmed = await NavGuard.showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Disconnect CP'),
        content: const Text(
          'Send a CP disconnect request? Disconnecting costs 20,000,000 '
          'coins, paid by you now. Your partner must accept it. '
          'If nobody responds, the request times out after 24 hours.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Send request'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      final result = await widget.state.backend.cpDisconnectRequest(
        userId: widget.state.userId,
      );
      if (!mounted) return;
      if (result?['ok'] == true && result?['cp'] is Map) {
        setState(() => cp = Map<String, dynamic>.from(result!['cp'] as Map));
      } else {
        _notice(result?['error']?.toString() ?? 'CP disconnect request failed');
      }
    } catch (_) {
      _notice('Could not reach the server. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _respondDisconnect(bool accept) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.state.backend.cpDisconnectRespond(
        userId: widget.state.userId,
        accept: accept,
      );
      if (!mounted) return;
      if (result?['ok'] == true) {
        final raw = result?['cp'];
        setState(() {
          cp = raw is Map ? Map<String, dynamic>.from(raw) : null;
        });
        if (accept) {
          memories = const <Map<String, dynamic>>[];
        }
      } else {
        _notice(result?['error']?.toString() ?? 'CP disconnect response failed');
      }
    } catch (_) {
      _notice('Could not reach the server. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _heartbeatCp(String action, {String? choice}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await widget.state.backend.cpHeartbeat(
        userId: widget.state.userId,
        action: action,
        choice: choice,
      );
      if (!mounted) return;
      if (result?['ok'] == true && result?['cp'] is Map) {
        setState(() => cp = Map<String, dynamic>.from(result!['cp'] as Map));
      } else {
        _notice(result?['error']?.toString() ?? 'Heartbeat could not be updated');
      }
    } catch (_) {
      _notice('Could not reach the server. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _addMemory() async {
    final controller = TextEditingController();
    final text = await NavGuard.showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add CP memory'),
        content: TextField(
          controller: controller,
          maxLength: 500,
          maxLines: 4,
          decoration: const InputDecoration(
            hintText: 'Write a CP memory',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
              dialogContext,
              controller.text.trim(),
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    final ok = await widget.state.backend.addCpMemory(
      userId: widget.state.userId,
      text: text,
    );
    if (!ok) {
      _notice('CP memory could not be saved.');
      return;
    }
    await _load();
  }

  Future<void> _showMemories() async {
    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
          children: [
            ListTile(
              title: const Text(
                'CP Memories',
                style: TextStyle(
                  color: TinniPalette.gold,
                  fontWeight: FontWeight.w900,
                ),
              ),
              trailing: FilledButton.icon(
                onPressed: () {
                  Navigator.pop(sheetContext);
                  _addMemory();
                },
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add'),
              ),
            ),
            if (memories.isEmpty)
              const Padding(
                padding: EdgeInsets.all(22),
                child: Text(
                  'No CP memories yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: TinniPalette.muted),
                ),
              )
            else
              for (final memory in memories)
                ListTile(
                  leading: const Icon(
                    Icons.favorite_rounded,
                    color: TinniPalette.gold,
                  ),
                  title: Text(memory['body']?.toString() ?? ''),
                ),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _showRingCabinet() async {
    final value = await widget.state.backend.cosmetics(
      userId: widget.state.userId,
    );
    if (!mounted) return;
    final rawItems = value?['items'];
    final rawOwned = value?['owned'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((row) => row['kind']?.toString() == 'ring')
            .toList(growable: false)
        : const <Map<String, dynamic>>[];
    final ownedIds = rawOwned is List
        ? rawOwned
            .whereType<Map>()
            .where((row) => row['kind']?.toString() == 'ring')
            .map((row) => row['item_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
        : <String>{};
    final rings = items
        .where((item) => ownedIds.contains(item['id']?.toString()))
        .toList(growable: false);
    final selected = cp?['ring_id']?.toString();

    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
          children: [
            const ListTile(
              title: Text(
                'Ring Cabinet',
                style: TextStyle(
                  color: TinniPalette.gold,
                  fontWeight: FontWeight.w900,
                ),
              ),
              subtitle: Text('Choose an owned CP ring.'),
            ),
            if (rings.isEmpty)
              const Padding(
                padding: EdgeInsets.all(22),
                child: Text(
                  'No owned rings yet. Buy a ring from Shop first.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: TinniPalette.muted),
                ),
              )
            else
              for (final ring in rings)
                ListTile(
                  leading: JewelryRingPreview(
                    styleId: ring['id']?.toString() ?? '',
                    size: 48,
                    imageProvider:
                        ring['asset_key']?.toString().isNotEmpty == true
                            ? NetworkImage(
                                widget.state.backend.fileUrl(
                                  ring['asset_key'].toString(),
                                ),
                                headers: widget.state.backend.fileHeaders,
                              )
                            : null,
                  ),
                  title: Text(
                    ring['name']?.toString() ??
                        ring['id']?.toString() ??
                        'Ring',
                  ),
                  subtitle: Text(ring['id']?.toString() ?? ''),
                  trailing: selected == ring['id']?.toString()
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: TinniPalette.gold,
                        )
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: selected == ring['id']?.toString()
                      ? null
                      : () async {
                          final result =
                              await widget.state.backend.cpSetRing(
                            userId: widget.state.userId,
                            ringId: ring['id']?.toString(),
                          );
                          if (!sheetContext.mounted) return;
                          if (result?['ok'] == true) {
                            Navigator.pop(sheetContext);
                            await _load();
                          } else {
                            _notice(
                              result?['error']?.toString() ??
                                  'Ring could not be selected',
                            );
                          }
                        },
                ),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _showRules() async {
    await NavGuard.showSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
        child: FractionallySizedBox(
          heightFactor: .78,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 22),
            children: const [
              Text(
                'CP Rules',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: TinniPalette.gold,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                ),
              ),
              SizedBox(height: 14),
              ListTile(
                leading: Icon(
                  Icons.favorite_rounded,
                  color: TinniPalette.gold,
                ),
                title: Text('Become CP'),
                subtitle: Text(
                  'Invite a mutual friend. The CP invitation costs 20,000,000 coins.',
                ),
              ),
              ListTile(
                leading: Icon(
                  Icons.card_giftcard_rounded,
                  color: TinniPalette.gold,
                ),
                title: Text('Partner-only level progress'),
                subtitle: Text(
                  'Only gifts sent directly between the two active CP partners count. Gifts from any third user do not increase CP level.',
                ),
              ),
              ListTile(
                leading: Icon(
                  Icons.layers_rounded,
                  color: TinniPalette.gold,
                ),
                title: Text('Sending + receiving required'),
                subtitle: Text(
                  'Both partners must complete the current level target in both directions. Lv.1→2 needs 150M sent and 150M received; Lv.2→3 needs 250M each; every next level adds 100M. After level-up both counters reset to 0.',
                ),
              ),
              ListTile(
                leading: Icon(
                  Icons.diamond_rounded,
                  color: TinniPalette.gold,
                ),
                title: Text('Ring Cabinet'),
                subtitle: Text(
                  'An owned ring can be selected for the active CP relationship.',
                ),
              ),
              ListTile(
                leading: Icon(
                  Icons.auto_stories_rounded,
                  color: TinniPalette.gold,
                ),
                title: Text('Memories'),
                subtitle: Text(
                  'Active CP users can save relationship memories inside CP Nest.',
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final relationState = cp?['state']?.toString();
    final pendingForMe = relationState == 'pending' &&
        cp?['requested_by']?.toString() != widget.state.userId;
    final intimacy = int.tryParse(cp?['intimacy']?.toString() ?? '') ?? 0;
    final levelSending =
        int.tryParse(cp?['level_sending']?.toString() ?? '') ?? 0;
    final levelReceiving =
        int.tryParse(cp?['level_receiving']?.toString() ?? '') ?? 0;
    final next = int.tryParse(cp?['next_level_target']?.toString() ?? '') ??
        150000000;
    final sendingProgress =
        next <= 0 ? 0.0 : (levelSending / next).clamp(0.0, 1.0);
    final receivingProgress =
        next <= 0 ? 0.0 : (levelReceiving / next).clamp(0.0, 1.0);
    final loveDays = int.tryParse(cp?['love_days']?.toString() ?? '') ?? 0;
    final disconnectState = cp?['disconnect_state']?.toString() ?? 'none';
    final disconnectIncoming = disconnectState == 'requested' &&
        cp?['disconnect_requested_by']?.toString() != widget.state.userId;
    final disconnectOutgoing = disconnectState == 'requested' &&
        cp?['disconnect_requested_by']?.toString() == widget.state.userId;
    final heartbeatState = cp?['heartbeat_state']?.toString() ?? 'idle';
    final heartbeatChoice = cp?['heartbeat_choice']?.toString() ?? '';
    final partnerHeartbeatChoice =
        cp?['partner_heartbeat_choice']?.toString() ?? '';
    final partnerAvatar = _partnerAvatarKey();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('My CP'),
        actions: [
          IconButton(
            tooltip: 'CP Rules',
            onPressed: _showRules,
            icon: const Icon(Icons.info_outline_rounded),
          ),
          IconButton(
            tooltip: 'CP Ranking',
            onPressed: () => NavGuard.push(context, 
              MaterialPageRoute<void>(
                builder: (_) => CpRankingScreen(state: widget.state),
              ),
            ),
            icon: const Icon(Icons.leaderboard_rounded),
          ),
        ],
      ),
      body: TinniBackground(
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(14),
                  children: [
                    if (cp == null) ...[
                      const TinniPanel(
                        child: Column(
                          children: [
                            TinniGlowIcon(
                              icon: Icons.favorite_rounded,
                              size: 34,
                              boxSize: 66,
                            ),
                            SizedBox(height: 10),
                            Text(
                              'Choose a friend for CP',
                              style: TextStyle(
                                color: TinniPalette.gold,
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'CP invitations can only be sent to mutual friends.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: TinniPalette.muted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (friends.isEmpty)
                        TinniPanel(
                          child: Column(
                            children: [
                              const Text(
                                'No mutual friends available yet.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: TinniPalette.muted),
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed: () => NavGuard.push<void>(
                                        context,
                                        MaterialPageRoute<void>(
                                          builder: (_) => InviteShareScreen(
                                            state: widget.state,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.person_add_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('Invite friends'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () => NavGuard.push<void>(
                                        context,
                                        MaterialPageRoute<void>(
                                          builder: (_) => GlobalSearchScreen(
                                            state: widget.state,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(
                                        Icons.search_rounded,
                                        size: 18,
                                      ),
                                      label: const Text('Find friends'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      else
                        for (final friend in friends)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: TinniPanel(
                              onTap: busy
                                  ? null
                                  : () => _requestTo(
                                        friend['id']?.toString() ?? '',
                                      ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: TinniPalette.panel2,
                                    backgroundImage:
                                        friend['avatar_key']
                                                    ?.toString()
                                                    .isNotEmpty ==
                                                true
                                            ? NetworkImage(
                                                widget.state.backend.fileUrl(
                                                  friend['avatar_key']
                                                      .toString(),
                                                ),
                                                headers: widget.state.backend
                                                    .fileHeaders,
                                              )
                                            : null,
                                    child: friend['avatar_key']
                                                ?.toString()
                                                .isNotEmpty ==
                                            true
                                        ? null
                                        : const Icon(
                                            Icons.person_rounded,
                                          ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          friend['display_name']?.toString() ??
                                              'Friend',
                                          style: const TextStyle(
                                            color: TinniPalette.cream,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        Text(
                                          'ID ${formatPublicUserId(friend['public_id'])}',
                                          style: const TextStyle(
                                            color: TinniPalette.muted,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Text(
                                    'Invite',
                                    style: TextStyle(
                                      color: TinniPalette.gold,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    ] else ...[
                      TinniPanel(
                        child: Column(
                          children: [
                            if (relationState == 'active')
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      children: [
                                        CircleAvatar(
                                          radius: 34,
                                          backgroundColor: TinniPalette.panel2,
                                          backgroundImage: widget.state.avatarKey
                                                      ?.isNotEmpty ==
                                                  true
                                              ? NetworkImage(
                                                  widget.state.backend.fileUrl(
                                                    widget.state.avatarKey!,
                                                  ),
                                                  headers: widget.state.backend
                                                      .fileHeaders,
                                                )
                                              : null,
                                          child: widget.state.avatarKey
                                                      ?.isNotEmpty ==
                                                  true
                                              ? null
                                              : const Icon(
                                                  Icons.person_rounded,
                                                  color: TinniPalette.gold,
                                                ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          widget.state.displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: TinniPalette.cream,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        Text(
                                          'ID ${formatPublicUserId(widget.state.publicId)}',
                                          style: const TextStyle(
                                            color: TinniPalette.muted,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(
                                    width: 92,
                                    height: 92,
                                    child: cp?['ring_id']
                                                ?.toString()
                                                .isNotEmpty ==
                                            true
                                        ? JewelryRingPreview(
                                            styleId:
                                                cp!['ring_id'].toString(),
                                            size: 92,
                                            imageProvider: cp![
                                                            'ring_asset_key']
                                                        ?.toString()
                                                        .isNotEmpty ==
                                                    true
                                                ? NetworkImage(
                                                    widget.state.backend.fileUrl(
                                                      cp!['ring_asset_key']
                                                          .toString(),
                                                    ),
                                                    headers: widget.state
                                                        .backend.fileHeaders,
                                                  )
                                                : null,
                                          )
                                        : const Icon(
                                            Icons.favorite_rounded,
                                            color: Color(0xFFFF5A9F),
                                            size: 42,
                                          ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      children: [
                                        CircleAvatar(
                                          radius: 34,
                                          backgroundColor: TinniPalette.panel2,
                                          backgroundImage:
                                              partnerAvatar?.isNotEmpty == true
                                                  ? NetworkImage(
                                                      widget.state.backend
                                                          .fileUrl(
                                                        partnerAvatar!,
                                                      ),
                                                      headers: widget.state
                                                          .backend.fileHeaders,
                                                    )
                                                  : null,
                                          child: partnerAvatar?.isNotEmpty ==
                                                  true
                                              ? null
                                              : const Icon(
                                                  Icons.person_rounded,
                                                  color: TinniPalette.gold,
                                                ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          _partnerName(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: TinniPalette.cream,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                        Text(
                                          'ID ${_partnerPublicId()}',
                                          style: const TextStyle(
                                            color: TinniPalette.muted,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            else ...[
                              CircleAvatar(
                                radius: 38,
                                backgroundColor: TinniPalette.panel2,
                                backgroundImage:
                                    partnerAvatar?.isNotEmpty == true
                                        ? NetworkImage(
                                            widget.state.backend.fileUrl(
                                              partnerAvatar!,
                                            ),
                                            headers:
                                                widget.state.backend.fileHeaders,
                                          )
                                        : null,
                                child: partnerAvatar?.isNotEmpty == true
                                    ? null
                                    : const Icon(
                                        Icons.favorite_rounded,
                                        color: TinniPalette.gold,
                                        size: 36,
                                      ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _partnerName(),
                                style: const TextStyle(
                                  color: TinniPalette.gold,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                'ID ${_partnerPublicId()} • ${relationState ?? ''}',
                                style: const TextStyle(
                                  color: TinniPalette.muted,
                                ),
                              ),
                            ],
                            if (relationState == 'active') ...[
                              const SizedBox(height: 9),
                              Text(
                                'CP Lv.${cp?['level'] ?? 1} • Intimacy $intimacy',
                                style: const TextStyle(
                                  color: TinniPalette.cream,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Love Days $loveDays',
                                style: const TextStyle(
                                  color: TinniPalette.muted,
                                  fontSize: 11,
                                ),
                              ),
                              const SizedBox(height: 9),
                              Row(
                                children: [
                                  const SizedBox(
                                    width: 66,
                                    child: Text(
                                      'Sending',
                                      style: TextStyle(
                                        color: TinniPalette.muted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: LinearProgressIndicator(
                                      value: sendingProgress,
                                      minHeight: 7,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    '${_cpCompact(levelSending)} / ${_cpCompact(next)}',
                                    style: const TextStyle(
                                      color: TinniPalette.muted,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 7),
                              Row(
                                children: [
                                  const SizedBox(
                                    width: 66,
                                    child: Text(
                                      'Receiving',
                                      style: TextStyle(
                                        color: TinniPalette.muted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: LinearProgressIndicator(
                                      value: receivingProgress,
                                      minHeight: 7,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Text(
                                    '${_cpCompact(levelReceiving)} / ${_cpCompact(next)}',
                                    style: const TextStyle(
                                      color: TinniPalette.muted,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 7),
                              Text(
                                'Both must reach ${_cpCompact(next)} • next level resets both to 0',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: TinniPalette.muted,
                                  fontSize: 10,
                                ),
                              ),

                            ],
                          ],
                        ),
                      ),
                      if (pendingForMe) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton(
                                onPressed:
                                    busy ? null : () => _respond(true),
                                child: const Text('Accept CP'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton(
                                onPressed:
                                    busy ? null : () => _respond(false),
                                child: const Text('Reject'),
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (relationState == 'pending' && !pendingForMe) ...[
                        const SizedBox(height: 10),
                        const TinniPanel(
                          child: Text(
                            'CP invitation sent. Waiting for your friend to accept.',
                            style: TextStyle(color: TinniPalette.muted),
                          ),
                        ),
                      ],
                      if (relationState == 'active') ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TinniPanel(
                                onTap: _showRingCabinet,
                                child: const Column(
                                  children: [
                                    TinniGlowIcon(
                                      icon: Icons.diamond_rounded,
                                      size: 22,
                                      boxSize: 42,
                                    ),
                                    SizedBox(height: 5),
                                    Text(
                                      'Ring Cabinet',
                                      style: TextStyle(
                                        color: TinniPalette.gold,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TinniPanel(
                                onTap: _showMemories,
                                child: const Column(
                                  children: [
                                    TinniGlowIcon(
                                      icon: Icons.auto_stories_rounded,
                                      size: 22,
                                      boxSize: 42,
                                    ),
                                    SizedBox(height: 5),
                                    Text(
                                      'Memories',
                                      style: TextStyle(
                                        color: TinniPalette.gold,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TinniPanel(
                                onTap: heartbeatState == 'idle'
                                    ? (busy ? null : () => _heartbeatCp('start'))
                                    : null,
                                child: Column(
                                  children: [
                                    const TinniGlowIcon(
                                      icon: Icons.monitor_heart_rounded,
                                      size: 22,
                                      boxSize: 42,
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      heartbeatState == 'idle'
                                          ? 'Heartbeat'
                                          : 'Heartbeat: $heartbeatState',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: TinniPalette.gold,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (heartbeatState != 'idle') ...[
                          const SizedBox(height: 8),
                          TinniPanel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  heartbeatState == 'selecting'
                                      ? 'Choose heartbeat'
                                      : heartbeatState == 'matched'
                                          ? 'Heartbeat matched ❤️'
                                          : 'Heartbeat did not match',
                                  style: const TextStyle(
                                    color: TinniPalette.gold,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'You: ${heartbeatChoice.isEmpty ? 'waiting' : heartbeatChoice} • '
                                  'Partner: ${partnerHeartbeatChoice.isEmpty ? 'waiting' : partnerHeartbeatChoice}',
                                  style: const TextStyle(
                                    color: TinniPalette.muted,
                                    fontSize: 11,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (heartbeatState == 'selecting')
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton(
                                          onPressed: busy
                                              ? null
                                              : () => _heartbeatCp(
                                                    'choose',
                                                    choice: 'A',
                                                  ),
                                          child: const Text('❤️ A'),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: OutlinedButton(
                                          onPressed: busy
                                              ? null
                                              : () => _heartbeatCp(
                                                    'choose',
                                                    choice: 'B',
                                                  ),
                                          child: const Text('❤️ B'),
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  SizedBox(
                                    width: double.infinity,
                                    child: OutlinedButton(
                                      onPressed: busy
                                          ? null
                                          : () => _heartbeatCp('close'),
                                      child: const Text('Close Heartbeat'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                        if (disconnectIncoming)
                          TinniPanel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'CP disconnect request received',
                                  style: TextStyle(
                                    color: Colors.redAccent,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton(
                                        onPressed: busy
                                            ? null
                                            : () => _respondDisconnect(false),
                                        child: const Text('Keep CP'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: FilledButton(
                                        onPressed: busy
                                            ? null
                                            : () => _respondDisconnect(true),
                                        child: const Text('Accept disconnect'),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          )
                        else if (disconnectOutgoing)
                          const TinniPanel(
                            child: Text(
                              'Disconnect request sent. Waiting for partner response.',
                              style: TextStyle(color: TinniPalette.muted),
                            ),
                          )
                        else ...[
                          if (disconnectState == 'refused' ||
                              disconnectState == 'timedOut')
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: Text(
                                disconnectState == 'refused'
                                    ? 'Last disconnect request was refused.'
                                    : 'Last disconnect request timed out.',
                                style: const TextStyle(
                                  color: TinniPalette.muted,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          OutlinedButton.icon(
                            onPressed: busy ? null : _disconnect,
                            icon: const Icon(Icons.link_off_rounded),
                            label: const Text('Request Disconnect'),
                          ),
                        ],
                      ],
                    ],
                  ],
                ),
              ),
      ),
    );
  }
}


class CpRankingScreen extends StatefulWidget {
  const CpRankingScreen({super.key, required this.state});
  final AppState state;

  @override
  State<CpRankingScreen> createState() => _CpRankingScreenState();
}

class _CpRankingScreenState extends State<CpRankingScreen> {
  bool loading = true;
  int tab = 0;
  List<Map<String, dynamic>> rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final values = await widget.state.backend.cpRanking();
    if (!mounted) return;
    setState(() {
      rows = values;
      loading = false;
    });
  }

  Widget _tabs() => Row(
        children: [
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor:
                    tab == 0 ? TinniPalette.gold : TinniPalette.panel2,
                foregroundColor:
                    tab == 0 ? Colors.black : TinniPalette.cream,
              ),
              onPressed: () => setState(() => tab = 0),
              child: const Text('CP Ranking'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor:
                    tab == 1 ? TinniPalette.gold : TinniPalette.panel2,
                foregroundColor:
                    tab == 1 ? Colors.black : TinniPalette.cream,
              ),
              onPressed: () => setState(() => tab = 1),
              child: const Text('CP Square'),
            ),
          ),
        ],
      );

  Widget _emptyState(String text) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 72, 12, 24),
        children: [
          Column(
            children: [
              const TinniGlowIcon(
                icon: Icons.favorite_rounded,
                size: 34,
                boxSize: 66,
              ),
              const SizedBox(height: 12),
              Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: TinniPalette.gold,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'No CP pairs to show right now. Pull down to refresh.',
                textAlign: TextAlign.center,
                style: TextStyle(color: TinniPalette.muted),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Retry'),
              ),
            ],
          ),
        ],
      );

  Widget _rankingList() {
    if (rows.isEmpty) return _emptyState('No CP rankings yet');
    return ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TinniPanel(
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: TinniPalette.gold,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(color: Colors.black),
                  ),
                ),
                title: Text(
                  '${row['user_a_name'] ?? row['user_a']} ❤️ '
                  '${row['user_b_name'] ?? row['user_b']}',
                ),
                subtitle: Text(
                  'Lv.${row['level'] ?? 1} • '
                  'Intimacy ${row['intimacy'] ?? 0}',
                ),
              ),
            ),
          );
        },
      );
  }

  Widget _square() {
    if (rows.isEmpty) return _emptyState('No CP pairs yet');
    return ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          final a = row['user_a_name'] ?? row['user_a'] ?? 'User';
          final b = row['user_b_name'] ?? row['user_b'] ?? 'User';
          final createdAt =
              int.tryParse(row['activated_at']?.toString() ?? '') ??
                  int.tryParse(row['created_at']?.toString() ?? '') ??
                  0;
          final loveDays = createdAt <= 0
              ? 0
              : (DateTime.now()
                          .difference(
                            DateTime.fromMillisecondsSinceEpoch(createdAt),
                          )
                          .inDays +
                      1)
                  .clamp(1, 999999);
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TinniPanel(
              child: Column(
                children: [
                  const TinniGlowIcon(
                    icon: Icons.favorite_rounded,
                    size: 24,
                    boxSize: 46,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    '$a  ❤️  $b',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: TinniPalette.gold,
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'CP Lv.${row['level'] ?? 1} • Love Days $loveDays',
                    style: const TextStyle(
                      color: TinniPalette.muted,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Total intimacy ${row['intimacy'] ?? 0}',
                    style: const TextStyle(
                      color: TinniPalette.cream,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('CP')),
        body: TinniBackground(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                        child: _tabs(),
                      ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: tab == 0 ? _rankingList() : _square(),
                      ),
                    ],
                  ),
                ),
        ),
      );
}
