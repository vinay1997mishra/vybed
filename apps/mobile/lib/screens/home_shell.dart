import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/app_state.dart';
import '../i18n/vybed_localization.dart';
import '../utils/nav_guard.dart';
import '../utils/public_user_id.dart';
import '../ui/tinni_style.dart';
import 'family_common.dart';
import '../h5/h5_page.dart';
import '../vip/vip_policy.dart';
import '../widgets/top_front_pill.dart';
import 'messages_screen.dart';
import 'mine_social_screens.dart';
import 'top_families_screen.dart';
import 'profile_screen.dart';
import 'ranking_screen.dart';
import 'global_search_screen.dart';
import 'room_screen.dart';
import 'weekly_sign_in_dialog.dart';
import 'vip_daily_reward_dialog.dart';
import 'welcome_pack_dialog.dart';

/// Slide pages ka state zinda rakho (Mr. Wrong, 2026-12-15): page
/// slide karke door jaane par bhi dobara build/reload nahi hoga —
/// seat/DP/list server se baar-baar nahi mangegi, turant dikhegi.
class _KeepAlivePage extends StatefulWidget {
  const _KeepAlivePage({required this.child});

  final Widget child;

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.state,
    this.minimizedRoom,
    this.onResumeRoom,
    this.onCloseMinimizedRoom,
  });

  final AppState state;
  final RoomSummary? minimizedRoom;
  final VoidCallback? onResumeRoom;
  final Future<void> Function()? onCloseMinimizedRoom;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int index = 0;
  int _refreshToken = 0;
  // Main tabs swipe (Mr. Wrong, 2026-12-06): PageView se Party /
  // Discover / Message / Mine left-right slide karke badalte hain —
  // neeche button dabana jaruri nahi hai.
  final PageController _mainPageController = PageController();
  bool _weeklyDialogScheduled = false;
  bool _dailyRewardDialogScheduled = false;
  bool _welcomePackDialogScheduled = false;
  bool _inviteCodePromptScheduled = false;
  // Crash probe round 2 (log-only): first-build marker.
  bool _probeFirstBuildLogged = false;
  Timer? _cpInvitePollTimer;
  bool _cpInviteChecking = false;
  /// True while any HomeShell dialog is open (CP invite, weekly
  /// sign-in, VIP daily reward). All three are scheduled on post-frame
  /// / timers, so without this they stack on top of each other
  /// (full-app audit 2026-11-20). A dialog that finds one open waits
  /// for the next poll / retry instead of opening on top.
  bool _anyDialogOpen = false;
  final Set<String> _cpInvitesSeen = <String>{};

  @override
  void initState() {
    super.initState();
    debugPrint('[CRASH-PROBE2] HomeShell initState start');
    widget.state.addListener(_weeklyStateChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint('[CRASH-PROBE] HomeShell mounted');
      _scheduleWeeklySignIn();
      _scheduleVipDailyReward();
      _scheduleWelcomePack();
      unawaited(_scheduleInviteCodePrompt());
      unawaited(_checkCpInvite());
      // 2026-12-09: cold-start Party showed "0 rooms" until Discover
      // was visited — refresh the room list when the shell mounts so
      // the list is live from the start.
      unawaited(widget.state.refreshRooms());
      debugPrint('[CRASH-PROBE2] HomeShell post-frame callback done');
    });
    // CP invite pop-up (Vinay, 2026-11-20): shows the moment an invite
    // arrives while the user is online, and on coming online when the
    // invite was sent while they were away.
    _cpInvitePollTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_checkCpInvite()),
    );
    debugPrint('[CRASH-PROBE2] HomeShell initState end');
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkCpInvite());
    }
  }

  @override
  void didUpdateWidget(covariant HomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state == widget.state) return;
    oldWidget.state.removeListener(_weeklyStateChanged);
    widget.state.addListener(_weeklyStateChanged);
    _weeklyDialogScheduled = false;
    _dailyRewardDialogScheduled = false;
    _welcomePackDialogScheduled = false;
    _scheduleWeeklySignIn();
    _scheduleVipDailyReward();
    _scheduleWelcomePack();
  }

  @override
  void dispose() {
    _mainPageController.dispose();
    _cpInvitePollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.state.removeListener(_weeklyStateChanged);
    super.dispose();
  }

  Future<void> _refreshMainTab(int tab) async {
    if (!widget.state.backendConnected) return;
    try {
      switch (tab) {
        case 0:
        case 1:
          await widget.state.refreshRooms();
          break;
        case 2:
          await widget.state.refreshInbox();
          break;
        case 3:
          await Future.wait<void>([
            widget.state.refreshWallet(),
            widget.state.refreshVip(),
            widget.state.refreshIdLevel(),
            widget.state.refreshCosmetics(),
          ]);
          break;
      }
    } catch (error) {
      debugPrint('VybeD tab refresh failed ($tab): $error');
    }
  }

  void _selectMainTab(int value) {
    if (value == index) return;
    setState(() {
      index = value;
      _refreshToken++;
    });
    // Bottom nav tap se aaya hai to PageView ko us page par slide
    // karo; swipe se aaya hai to PageView pehle se hi us page par hai.
    if (_mainPageController.hasClients &&
        _mainPageController.page?.round() != value) {
      _mainPageController.animateToPage(
        value,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
    unawaited(_refreshMainTab(value));
  }

  void _weeklyStateChanged() {
    if (!mounted) return;
    _scheduleWeeklySignIn();
    _scheduleVipDailyReward();
    _scheduleWelcomePack();
  }

  void _scheduleWeeklySignIn() {
    debugPrint('[CRASH-PROBE2] weekly gate mounted=$mounted scheduled=$_weeklyDialogScheduled ready=${widget.state.weeklySignInReady} claimedToday=${widget.state.weeklySignInClaimedToday}');
    if (!mounted ||
        _weeklyDialogScheduled ||
        !widget.state.weeklySignInReady ||
        widget.state.weeklySignInClaimedToday) {
      return;
    }
    _weeklyDialogScheduled = true;
    debugPrint('[CRASH-PROBE] weekly dialog gate passed, scheduling dialog');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_anyDialogOpen) {
        // A CP invite is up — do not stack on it. Retry shortly so
        // the dialog still appears once the invite is answered.
        _weeklyDialogScheduled = false;
        Future.delayed(const Duration(seconds: 5), () {
          if (mounted) _scheduleWeeklySignIn();
        });
        return;
      }
      unawaited(_showWeeklySignInDialog());
    });
  }

  Future<void> _showWeeklySignInDialog() async {
    if (_anyDialogOpen || !mounted) return;
    _anyDialogOpen = true;
    try {
      debugPrint('[CRASH-PROBE] showing native weekly dialog (no WebView)');
      // Auto-open must never create a WebView (PlatformView) on its own:
      // on SwiftShader/ANGLE emulator hosts the WebView's SurfaceTexture
      // kills qemu with SIGSEGV (see VYBED-CRASH-INVESTIGATION-2026-12-09).
      // Show the native Flutter dialog instead. The H5 weekly page stays
      // deployed; it must only ever open from a user tap, never auto-open.
      await showWeeklySignInDialog(context, state: widget.state);
    } finally {
      _anyDialogOpen = false;
    }

    // The native dialog claims through AppState — refresh wallet/weekly
    // state when it closes so claimed coins show immediately.
    if (mounted) {
      await widget.state.refreshWeeklySignIn();
      await widget.state.refreshWallet();
    }
  }

  // Invite-code prompt (Vinay, 2026-11-23): an invite link tapped
  // inside WhatsApp often never reaches the app, and an APK install
  // has no Play Install Referrer, so the code is lost and the inviter
  // never gets the reward. Once per install, a user with no inviter
  // bound is asked for the code right after login. Skipping (or
  // joining) records the flag, so it never nags again; the code can
  // still be entered later on the Share screen.
  static const String _invitePromptFlag =
      'vybed.invite_code_prompt_shown';

  Future<void> _scheduleInviteCodePrompt() async {
    debugPrint('[CRASH-PROBE2] invite prompt entry');
    if (!mounted || _inviteCodePromptScheduled) return;
    if (!widget.state.isAuthenticated || !widget.state.backendConnected) {
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    debugPrint('[CRASH-PROBE2] invite prompt prefs read done=${prefs.getBool(_invitePromptFlag) == true}');
    if (prefs.getBool(_invitePromptFlag) == true) return;
    _inviteCodePromptScheduled = true;
    final summary =
        await widget.state.backend.inviteSummary(userId: widget.state.userId);
    debugPrint('[CRASH-PROBE2] invite summary bound=${summary?['bound_to'] != null} windowOpen=${summary?['invite_window_open']}');
    if (!mounted) return;
    if (summary == null) {
      // Server unreachable right now — retry on the next app open.
      _inviteCodePromptScheduled = false;
      return;
    }
    if (summary['bound_to'] != null) {
      await prefs.setBool(_invitePromptFlag, true);
      return;
    }
    // The enter-code option closes 48 hours after the ID is created
    // (Vinay, 2026-11-23): never prompt once the window has closed.
    if (summary['invite_window_open'] == false) {
      await prefs.setBool(_invitePromptFlag, true);
      return;
    }
    if (_anyDialogOpen) {
      _inviteCodePromptScheduled = false;
      Future.delayed(const Duration(seconds: 5), () {
        if (mounted) unawaited(_scheduleInviteCodePrompt());
      });
      return;
    }
    _anyDialogOpen = true;
    try {
      await _showInviteCodePrompt(prefs);
    } finally {
      _anyDialogOpen = false;
    }
  }

  Future<void> _showInviteCodePrompt(SharedPreferences prefs) async {
    final controller = TextEditingController();
    String? error;
    bool joining = false;
    final joined = await NavGuard.showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Got an invitation code?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'If a friend invited you to VybeD, enter their 7-digit invitation code. They earn 800,000 coins when you join.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                maxLength: 7,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Invitation code',
                  hintText: '7-digit user ID',
                  counterText: '',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Skip'),
            ),
            FilledButton(
              onPressed: joining
                  ? null
                  : () async {
                      final code = controller.text.trim();
                      if (!RegExp(r'^\d{7}$').hasMatch(code)) {
                        setDialogState(
                          () => error = 'Enter a valid 7-digit code.',
                        );
                        return;
                      }
                      setDialogState(() {
                        joining = true;
                        error = null;
                      });
                      final result =
                          await widget.state.backend.bindInvitationCode(
                        userId: widget.state.userId,
                        invitationCode: code,
                      );
                      if (!context.mounted) return;
                      setDialogState(() => joining = false);
                      if (result?['ok'] == true) {
                        Navigator.of(dialogContext).pop(true);
                        return;
                      }
                      final code_error = result?['error']?.toString() ??
                          'Unable to join invitation code.';
                      setDialogState(
                        () => error = code_error == 'cannot_invite_self'
                            ? 'You cannot use your own invitation code.'
                            : code_error == 'invite_window_expired'
                                ? 'Invite codes can only be entered within 48 hours of creating your ID.'
                                : code_error == 'device_already_used_invite'
                                    ? 'This device has already used an invite code.'
                                    : code_error.replaceAll('_', ' '),
                      );
                    },
              child: Text(joining ? 'Joining...' : 'Join'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    await prefs.setBool(_invitePromptFlag, true);
    if (!mounted) return;
    if (joined == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invitation code joined successfully.')),
      );
    }
  }

  // Daily reward pop-up (Vinay, 2026-11-20): when the app opens, a
  // VIP5+ user who has not claimed today sees the claim dialog. Once
  // per shell lifetime; if the user picks Later, it shows again on the
  // next app open while the day is still unclaimed.
  void _scheduleVipDailyReward() {
    debugPrint('[CRASH-PROBE2] vip reward gate mounted=$mounted scheduled=$_dailyRewardDialogScheduled ready=${widget.state.dailyRewardReady} eligible=${widget.state.dailyRewardEligible} claimedToday=${widget.state.dailyRewardClaimedToday}');
    if (!mounted ||
        _dailyRewardDialogScheduled ||
        !widget.state.dailyRewardReady ||
        !widget.state.dailyRewardEligible ||
        widget.state.dailyRewardClaimedToday) {
      return;
    }
    _dailyRewardDialogScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_anyDialogOpen) {
        // A CP invite is up — do not stack on it. Retry shortly so
        // the dialog still appears once the invite is answered.
        _dailyRewardDialogScheduled = false;
        Future.delayed(const Duration(seconds: 5), () {
          if (mounted) _scheduleVipDailyReward();
        });
        return;
      }
      unawaited(_showVipDailyRewardDialog());
    });
  }

  Future<void> _showVipDailyRewardDialog() async {
    if (_anyDialogOpen || !mounted) return;
    _anyDialogOpen = true;
    try {
      await showVipDailyRewardDialog(context, state: widget.state);
    } finally {
      _anyDialogOpen = false;
    }
  }

  // Welcome pack (Vinay, 2026-11-24): a new user's 500,000 coins +
  // VIP1 trial for 15 days, announced once. Same scheduling as the
  // daily reward — post-frame + on state change, never stacked on
  // another dialog, retried after 5s if one is open.
  void _scheduleWelcomePack() {
    debugPrint('[CRASH-PROBE2] welcome gate mounted=$mounted scheduled=$_welcomePackDialogScheduled ready=${widget.state.welcomePackReady} fresh=${widget.state.welcomePackFresh} seen=${widget.state.welcomePackSeen}');
    // Retest fix, 2026-12-10: only a FRESH grant shows the dialog.
    // An old grant (days after signup) must never claim "+500,000
    // coins added" again — the coins were the starting balance, and
    // the local "seen" flag does not survive an app-data wipe.
    if (!mounted ||
        _welcomePackDialogScheduled ||
        !widget.state.welcomePackReady ||
        !widget.state.welcomePackFresh ||
        widget.state.welcomePackSeen) {
      return;
    }
    _welcomePackDialogScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_anyDialogOpen) {
        // Another dialog is up — do not stack on it. Retry shortly so
        // the pack still appears once the other dialog is answered.
        _welcomePackDialogScheduled = false;
        Future.delayed(const Duration(seconds: 5), () {
          if (mounted) _scheduleWelcomePack();
        });
        return;
      }
      unawaited(_showWelcomePackDialog());
    });
  }

  Future<void> _showWelcomePackDialog() async {
    if (_anyDialogOpen || !mounted) return;
    _anyDialogOpen = true;
    try {
      await showWelcomePackDialog(context, state: widget.state);
    } finally {
      _anyDialogOpen = false;
    }
  }

  // CP invite pop-up (Vinay, 2026-11-20): when a CP invite arrives, the
  // receiver sees a pop-up on screen with Accept and Reject — at once
  // while online, or on coming online when it was sent while they were
  // away. Each invite pops up only once; choosing is also once per
  // invite — dismissing the pop-up leaves the choice in the DM chat,
  // where the invite message stays permanently.
  Future<void> _checkCpInvite() async {
    debugPrint('[CRASH-PROBE2] cp invite entry');
    if (!mounted ||
        _cpInviteChecking ||
        _anyDialogOpen ||
        !widget.state.backendConnected ||
        !widget.state.isAuthenticated) {
      return;
    }
    _cpInviteChecking = true;
    try {
      final value = await widget.state.backend.cpState(
        userId: widget.state.userId,
      );
      debugPrint('[CRASH-PROBE2] cp state returned cpIsMap=${value?['cp'] is Map}');
      if (!mounted) return;
      final cp = value?['cp'];
      if (cp is! Map) return;
      final pendingForMe = cp['state']?.toString() == 'pending' &&
          cp['requested_by']?.toString() != widget.state.userId;
      if (!pendingForMe) return;
      final key =
          '${cp['user_a']}|${cp['user_b']}|${cp['created_at']}';
      if (_cpInvitesSeen.contains(key)) return;
      _cpInvitesSeen.add(key);
      final partnerName = ((cp['user_a']?.toString() ?? '') ==
                  widget.state.userId
              ? cp['user_b_name']
              : cp['user_a_name'])
          ?.toString()
          .trim();
      final name = (partnerName == null || partnerName.isEmpty)
          ? 'Someone'
          : partnerName;
      _anyDialogOpen = true;
      bool? accept;
      try {
        accept = await NavGuard.showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.favorite_rounded, color: Color(0xFFFF5C8A)),
              SizedBox(width: 8),
              Text('CP invite'),
            ],
          ),
          content: Text('$name wants to be your CP'),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Reject'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Accept'),
            ),
          ],
        ),
      );
      } finally {
        _anyDialogOpen = false;
      }
      if (!mounted || accept == null) return;
      final result = await widget.state.backend.cpRespond(
        userId: widget.state.userId,
        accept: accept,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result?['ok'] == true
                ? (accept ? 'You are CP now ❤️' : 'CP invite rejected')
                : (result?['error']?.toString() ?? 'Could not respond to the invite'),
          ),
        ),
      );
    } catch (error) {
      debugPrint('VybeD CP invite check failed ($error)');
    } finally {
      _cpInviteChecking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_probeFirstBuildLogged) {
      _probeFirstBuildLogged = true;
      debugPrint('[CRASH-PROBE2] HomeShell first build start');
    }
    final pages = <Widget>[
      _KeepAlivePage(
        child: _RoomsHome(
          state: widget.state,
          onSelect: _selectMainTab,
        ),
      ),
      _KeepAlivePage(child: _DiscoverHome(state: widget.state)),
      _KeepAlivePage(
        child: MessagesScreen(
          state: widget.state,
          refreshToken: _refreshToken,
          isActive: index == 2,
        ),
      ),
      _KeepAlivePage(
        child: RefreshIndicator(
          onRefresh: () => _refreshMainTab(3),
          child: ProfileScreen(state: widget.state),
        ),
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: PageView(
                controller: _mainPageController,
                onPageChanged: _selectMainTab,
                children: pages,
              ),
            ),
            if (widget.minimizedRoom != null)
              Positioned.fill(
                child: MinimizedRoomBubble(
                  state: widget.state,
                  room: widget.minimizedRoom!,
                  onResume: widget.onResumeRoom,
                  onClose: widget.onCloseMinimizedRoom,
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          // Colourful bottom nav (Mr. Wrong, 2026-12-15): rich
          // purple-gold gradient, gold kinari — halka/dull nahi.
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF6D28D9),
              Color(0xFF4A148C),
              Color(0xFF7C2D12),
            ],
            stops: [0, .55, 1],
          ),
          border: Border(
            top: BorderSide(color: Color(0xFFFFD54A), width: 1.4),
          ),
          boxShadow: [
            BoxShadow(
              color: Color(0x66F59E0B),
              blurRadius: 18,
              offset: Offset(0, -5),
            ),
          ],
        ),
        child: ValueListenableBuilder<String>(
          valueListenable: widget.state.languagePreference,
          builder: (context, language, _) => NavigationBarTheme(
            data: NavigationBarThemeData(
              labelTextStyle: WidgetStateProperty.resolveWith(
                (states) => TextStyle(
                  fontSize: 12,
                  fontWeight: states.contains(WidgetState.selected)
                      ? FontWeight.w900
                      : FontWeight.w600,
                  color: states.contains(WidgetState.selected)
                      ? const Color(0xFFFFD54A)
                      : const Color(0xE6FFF7E0),
                ),
              ),
            ),
            child: NavigationBar(
            selectedIndex: index,
            backgroundColor: Colors.transparent,
            indicatorColor: const Color(0x59FFD54A),
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: _selectMainTab,
            destinations: [
              NavigationDestination(
                icon: const Icon(
                  Icons.groups_rounded,
                  color: VybeDIconPalette.cyan,
                ),
                selectedIcon: const TinniGlowIcon(
                  icon: Icons.groups_rounded,
                  accentColor: VybeDIconPalette.cyan,
                  secondaryColor: VybeDIconPalette.electricBlue,
                ),
                label: darkVibeXText(language, 'party'),
              ),
              NavigationDestination(
                icon: const Icon(
                  Icons.explore_rounded,
                  color: VybeDIconPalette.violet,
                ),
                selectedIcon: const TinniGlowIcon(
                  icon: Icons.explore_rounded,
                  accentColor: VybeDIconPalette.violet,
                  secondaryColor: VybeDIconPalette.lavender,
                ),
                label: darkVibeXText(language, 'discover'),
              ),
              NavigationDestination(
                icon: const Icon(
                  Icons.mail_rounded,
                  color: VybeDIconPalette.electricBlue,
                ),
                selectedIcon: const TinniGlowIcon(
                  icon: Icons.mail_rounded,
                  accentColor: VybeDIconPalette.electricBlue,
                  secondaryColor: VybeDIconPalette.cyan,
                ),
                label: darkVibeXText(language, 'message'),
              ),
              NavigationDestination(
                icon: const Icon(
                  Icons.person_rounded,
                  color: VybeDIconPalette.pink,
                ),
                selectedIcon: const TinniGlowIcon(
                  icon: Icons.person_rounded,
                  accentColor: VybeDIconPalette.pink,
                  secondaryColor: VybeDIconPalette.violet,
                ),
                label: darkVibeXText(language, 'mine'),
              ),
            ],
            ),
          ),
        ),
      ),
    );
  }
}

class MinimizedRoomBubble extends StatefulWidget {
  const MinimizedRoomBubble({
    required this.state,
    required this.room,
    this.onResume,
    this.onClose,
  });

  final AppState state;
  final RoomSummary room;
  final VoidCallback? onResume;
  final Future<void> Function()? onClose;

  @override
  State<MinimizedRoomBubble> createState() => MinimizedRoomBubbleState();
}

class MinimizedRoomBubbleState extends State<MinimizedRoomBubble> {
  static const double _bubbleExtent = 82;
  Offset? position;
  bool closing = false;

  Offset _clampPosition(Offset value, BoxConstraints constraints) {
    final maxX = (constraints.maxWidth - _bubbleExtent).clamp(4.0, double.infinity);
    final maxY = (constraints.maxHeight - _bubbleExtent).clamp(4.0, double.infinity);
    return Offset(
      value.dx.clamp(4.0, maxX).toDouble(),
      value.dy.clamp(4.0, maxY).toDouble(),
    );
  }

  Future<void> _closeRoom() async {
    if (closing) return;
    setState(() => closing = true);
    try {
      await widget.onClose?.call();
    } finally {
      if (mounted) setState(() => closing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    return LayoutBuilder(
      builder: (context, constraints) {
        final defaultPosition = Offset(
          (constraints.maxWidth - _bubbleExtent - 8)
              .clamp(4.0, double.infinity)
              .toDouble(),
          (constraints.maxHeight * .42)
              .clamp(
                4.0,
                (constraints.maxHeight - _bubbleExtent)
                    .clamp(4.0, double.infinity)
                    .toDouble(),
              )
              .toDouble(),
        );
        final bubblePosition =
            _clampPosition(position ?? defaultPosition, constraints);

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: bubblePosition.dx,
              top: bubblePosition.dy,
              width: _bubbleExtent,
              height: _bubbleExtent,
              child: GestureDetector(
                key: const Key('mini-room-bubble'),
                behavior: HitTestBehavior.opaque,
                onTap: closing ? null : widget.onResume,
                onPanUpdate: closing
                    ? null
                    : (details) {
                        setState(() {
                          position = _clampPosition(
                            bubblePosition + details.delta,
                            constraints,
                          );
                        });
                      },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: TinniPalette.brightGold,
                            width: 3,
                          ),
                          boxShadow: const <BoxShadow>[
                            BoxShadow(
                              color: Color(0x55000000),
                              blurRadius: 12,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: room.avatarKey == null
                              ? Container(
                                  color: TinniPalette.panel2,
                                  alignment: Alignment.center,
                                  child: const Icon(
                                    Icons.mic_external_on_rounded,
                                    size: 34,
                                    color: TinniPalette.gold,
                                  ),
                                )
                              : Image.network(
                                  widget.state.backend.fileUrl(room.avatarKey!),
                                  headers: widget.state.backend.fileHeaders,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(
                                    color: TinniPalette.panel2,
                                    alignment: Alignment.center,
                                    child: const Icon(
                                      Icons.mic_external_on_rounded,
                                      size: 34,
                                      color: TinniPalette.gold,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: -3,
                      top: -3,
                      child: Material(
                        color: const Color(0xE6F4B400),
                        shape: const CircleBorder(),
                        child: InkWell(
                          key: const Key('mini-room-bubble-close'),
                          customBorder: const CircleBorder(),
                          onTap: closing ? null : _closeRoom,
                          child: SizedBox(
                            width: 27,
                            height: 27,
                            child: Center(
                              child: closing
                                  ? const SizedBox.square(
                                      dimension: 13,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.close_rounded,
                                      size: 19,
                                      color: Colors.white,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RoomsHome extends StatefulWidget {
  const _RoomsHome({required this.state, required this.onSelect});

  final AppState state;
  final ValueChanged<int> onSelect;

  @override
  State<_RoomsHome> createState() => _RoomsHomeState();
}

class _RoomsHomeState extends State<_RoomsHome> {
  AppState get state => widget.state;
  bool popular = true;
  // Mine/Party/Events slide (Mr. Wrong, 2026-12-15): upar wale tab
  // bhi swipe se badlenge, tap par smooth slide — IndexedStack ka
  // achanak badalna hata diya.
  final PageController _topPageController = PageController(initialPage: 1);
  double _topEdgeOverscroll = 0;
  DateTime? _topEdgeHandoffAt;
  final PageController _bannerPageController = PageController();
  Timer? _bannerAutoSlideTimer;
  int _currentBannerPage = 0;

  // Party banners H5 (Mr. Wrong, 2026-12-10): the banner carousel is
  // an H5 page now. The native carousel below stays as the fallback
  // and shows only if the H5 page fails to load.
  bool _partyBannersH5Failed = false;

  // Top Family pill avatars: the leaders of the top families, loaded once
  // with the party tab (Vinay, 2026-11-23).
  // True while the create-room flow is opening (2026-12-14): rapid
  // taps must open exactly one sheet, never stack flows.
  bool _createRoomOpening = false;

  List<Map<String, dynamic>> _topFamilies = const [];

  // Crash probe round 2 (log-only): first-build marker.
  bool _probeFirstBuildLogged = false;

  static const int _promoBannerCount = 3;

  bool get _hasConfiguredWelcomeBanner => ownerBanners.any((banner) {
        final id = banner['id']?.toString().trim().toLowerCase() ?? '';
        final link = banner['link']?.toString().trim().toLowerCase() ?? '';
        return id == 'welcome-banner' ||
            link == 'welcome' ||
            link == 'welcome-info';
      });

  bool get _hasConfiguredOfficialBanner => ownerBanners.any((banner) {
        final id = banner['id']?.toString().trim().toLowerCase() ?? '';
        final link = banner['link']?.toString().trim().toLowerCase() ?? '';
        return id == 'official-banner' ||
            link == 'officials' ||
            link == 'official' ||
            link == 'official-info';
      });

  int get _bannerSlideCount =>
      (_hasConfiguredWelcomeBanner ? 0 : 1) +
      (_hasConfiguredOfficialBanner ? 0 : 1) +
      ownerBanners.length +
      _promoBannerCount;

  @override
  void initState() {
    super.initState();
    debugPrint('[CRASH-PROBE] RoomsHome mounted, loading banners');
    _loadBanners();
    _loadTopFamilies();
    _bannerAutoSlideTimer =
        Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_bannerPageController.hasClients) return;
      final count = _bannerSlideCount;
      if (count < 2) return;
      final nextPage = (_currentBannerPage + 1) % count;
      _bannerPageController.animateToPage(
        nextPage,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeInOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _bannerAutoSlideTimer?.cancel();
    _bannerPageController.dispose();
    _topPageController.dispose();
    super.dispose();
  }

  void _selectTopPage(int value) {
    if (value == topPage) return;
    setState(() => topPage = value);
    // Tap se aaya hai to slide karo; swipe se aaya hai to page
    // pehle se wahi hai.
    if (_topPageController.hasClients &&
        _topPageController.page?.round() != value) {
      _topPageController.animateToPage(
        value,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeInOutCubic,
      );
    }
    unawaited(_refreshPartyTab(value));
  }

  /// Events (aakhri top tab) se aur left slide karo to main
  /// Discover page slide hoke aa jaye — slide kahin rukta nahi.
  bool _onTopPageScroll(ScrollNotification notification) {
    if (notification is OverscrollNotification &&
        notification.dragDetails != null &&
        topPage == 2 &&
        notification.overscroll > 0) {
      _topEdgeOverscroll += notification.overscroll;
      final now = DateTime.now();
      final cooled = _topEdgeHandoffAt == null ||
          now.difference(_topEdgeHandoffAt!) >
              const Duration(milliseconds: 800);
      if (_topEdgeOverscroll > 56 && cooled) {
        _topEdgeOverscroll = 0;
        _topEdgeHandoffAt = now;
        widget.onSelect(1);
      }
    } else if (notification is ScrollEndNotification) {
      _topEdgeOverscroll = 0;
    }
    return false;
  }

  Future<void> _refreshPartyTab(int tab) async {
    if (!state.backendConnected) return;
    try {
      if (tab == 0) {
        // Speed (2026-12-15): dono parallel, serial wait nahi.
        await Future.wait<void>([
          state.refreshRooms(),
          _loadFollowedRooms(),
        ]);
      } else if (tab == 1) {
        await Future.wait<void>([
          state.refreshRooms(),
          _loadBanners(),
          _loadFollowedRooms(),
          _loadTopFamilies(),
        ]);
      } else {
        await Future.wait<void>([
          state.refreshVip(),
          state.refreshCosmetics(),
        ]);
      }
    } catch (error) {
      debugPrint('VybeD Party tab refresh failed ($tab): $error');
    }
  }

  // Top Family pill: the top families by EXP (familyList is already ordered
  // by experience DESC). Only the first 3 leaders' DPs show on the pill
  // (Vinay, 2026-11-23). Best-effort: a failed load leaves the last list.
  Future<void> _loadTopFamilies() async {
    debugPrint('[CRASH-PROBE2] top families load start');
    if (!state.backendConnected) return;
    try {
      final rows = await state.backend.familyList();
      debugPrint('[CRASH-PROBE2] top families fetch end count=${rows.length}');
      if (!mounted) return;
      setState(() => _topFamilies = rows);
      debugPrint('[CRASH-PROBE2] top families setState done');
    } catch (error) {
      debugPrint('VybeD top families refresh failed: $error');
    }
  }

  // Top Rooms pill: the top 3 live rooms by online members, same order as
  // the room list below (online DESC, then id DESC).
  List<String> get _topRoomAvatarKeys {
    final rooms = state.rooms.where((room) => room.online > 0).toList()
      ..sort((a, b) {
        final byOnline = b.online.compareTo(a.online);
        return byOnline != 0 ? byOnline : b.id.compareTo(a.id);
      });
    return rooms
        .take(3)
        .map((room) => room.avatarKey)
        .whereType<String>()
        .where((key) => key.isNotEmpty)
        .toList(growable: false);
  }

  // Top Family pill: the leaders' DPs of the top 3 families.
  List<String> get _topFamilyAvatarKeys => _topFamilies
      .take(3)
      .map((family) => family['leader_avatar_key']?.toString())
      .whereType<String>()
      .where((key) => key.isNotEmpty)
      .toList(growable: false);

  Future<void> _loadFollowedRooms() async {
    if (!state.backendConnected) return;
    try {
      final rows = await state.backend.followedRooms(userId: state.userId);
      final values = rows.map((row) {
        return RoomSummary(
          id: row['id']?.toString() ?? '',
          displayId: row['display_id']?.toString(),
          name: row['name']?.toString() ?? 'Room',
          ownerName: row['owner_name']?.toString() ?? 'Owner',
          ownerUserId: row['owner_user_id']?.toString() ?? '',
          online: int.tryParse(row['online']?.toString() ?? '') ?? 0,
          seatCount: int.tryParse(row['seat_count']?.toString() ?? '') ?? 12,
          avatarKey: row['avatar_key']?.toString().isNotEmpty == true
              ? row['avatar_key']?.toString()
              : null,
          partyMode:
              row['party_mode']?.toString() ?? 'Friends-making Party',
          roomMode: row['room_mode']?.toString() ?? 'voice',
          vipOnlyLevel: int.tryParse(row['vip_only']?.toString() ?? '') ?? 0,
          pinPosition: int.tryParse(row['pin_position']?.toString() ?? ''),
          giftToday: int.tryParse(row['gift_today']?.toString() ?? '') ?? 0,
        );
      }).where((room) => room.id.isNotEmpty).toList(growable: false);
      if (!mounted) return;
      setState(() => followedRooms = values);
    } catch (error) {
      // Keep the last successful list visible if the followings endpoint is
      // temporarily unavailable; an empty/error response must not crash Mine.
      debugPrint('VybeD followed rooms refresh failed: $error');
    }
  }
  int topPage = 1;
  List<RoomSummary> followedRooms = const <RoomSummary>[];
  List<Map<String, dynamic>> ownerBanners = const <Map<String, dynamic>>[];

  Future<void> _loadBanners() async {
    debugPrint('[CRASH-PROBE2] banners load start');
    if (!state.backendConnected) return;
    List<Map<String, dynamic>> rows;
    try {
      rows = await state.backend.activeBanners();
      debugPrint('[CRASH-PROBE2] banners fetch end count=${rows.length}');
    } catch (_) {
      debugPrint('[CRASH-PROBE2] banners fetch failed');
      // Transient failure: banners stay as-is; the next load retries.
      return;
    }
    if (!mounted) return;
    setState(() => ownerBanners = rows);
    debugPrint('[CRASH-PROBE2] banners setState done count=${rows.length}');
  }

  void _openWelcomePage() {
    NavGuard.push(context, 
      MaterialPageRoute<void>(
        builder: (_) => const _WelcomeInfoPage(),
      ),
    );
  }

  void _openOfficialInfoPage() {
    NavGuard.push(context, 
      MaterialPageRoute<void>(
        builder: (_) => const _OfficialInfoPage(),
      ),
    );
  }

  void _openOwnerBanner(Map<String, dynamic> banner) {
    final rawLink = banner['link']?.toString().trim() ?? '';
    final link = rawLink.toLowerCase();
    if (link == 'welcome' || link == 'welcome-info') {
      _openWelcomePage();
      return;
    }
    if (link == 'officials' || link == 'official' || link == 'official-info') {
      _openOfficialInfoPage();
      return;
    }
    final roomId = rawLink.startsWith('room:')
        ? rawLink.substring(5).trim()
        : '';
    if (roomId.isNotEmpty) {
      for (final room in state.rooms) {
        if (room.id == roomId ||
            formatPublicUserId(room.roomNumber) == formatPublicUserId(roomId)) {
          _openRoom(room);
          return;
        }
      }
    }
    if (link == 'rankings' || link == 'ranking') {
      _openRankings(context);
      return;
    }
    if (link == 'discover') {
      widget.onSelect(1);
      return;
    }
    final uri = Uri.tryParse(rawLink);
    if (uri != null &&
        uri.scheme.toLowerCase() == 'https' &&
        uri.host.isNotEmpty) {
      unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
    }
  }

  /// Party banners H5 message (DvxBanners JS channel, Mr. Wrong,
  /// 2026-12-10): the H5 carousel sends {action:'open', target:...} /
  /// {action:'openUrl', url} — route into the SAME native pages the
  /// old carousel opened (_openWelcomePage / _openOfficialInfoPage /
  /// _openRankings / Discover / room / external URL).
  void _handleBannersMessage(String raw) {
    late final Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final String action = (msg['action'] ?? '').toString();
    if (action == 'openUrl') {
      final String url = (msg['url'] ?? '').toString().trim();
      final Uri? uri = Uri.tryParse(url);
      if (uri != null &&
          uri.scheme.toLowerCase() == 'https' &&
          uri.host.isNotEmpty) {
        unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
      }
      return;
    }
    if (action != 'open') return;
    final String target = (msg['target'] ?? '').toString();
    switch (target) {
      case 'welcome':
        _openWelcomePage();
      case 'official':
        _openOfficialInfoPage();
      case 'rankings':
        final int initialTab = msg['initialTab'] is int
            ? msg['initialTab'] as int
            : int.tryParse((msg['initialTab'] ?? '').toString()) ?? 1;
        unawaited(_openRankings(context, initialTab: initialTab));
      case 'discover':
        widget.onSelect(1);
      case 'room':
        final String roomId = (msg['roomId'] ?? '').toString().trim();
        if (roomId.isEmpty) return;
        for (final room in state.rooms) {
          if (room.id == roomId ||
              formatPublicUserId(room.roomNumber) ==
                  formatPublicUserId(roomId)) {
            _openRoom(room);
            return;
          }
        }
      default:
        // Unknown target — ignore.
        break;
    }
  }

  // The followed-rooms endpoint is the source of truth for this section.
  // Do not intersect it with the live room list: that list intentionally omits
  // offline rooms, which previously made followed rooms disappear from Mine.
  List<RoomSummary> get visibleFollowedRooms => followedRooms;

  Future<void> _openRankings(
    BuildContext context, {
    int initialTab = 1,
  }) async {
    final room = await NavGuard.push<RoomSummary>(context, 
      MaterialPageRoute<RoomSummary>(
        builder: (_) => RankingScreen(
          state: state,
          initialTab: initialTab,
        ),
      ),
    );
    if (!mounted || room == null) return;
    _openRoom(room);
  }

  Future<void> _createRoom(BuildContext context) async {
    // Permanent room-open fix (2026-12-14): the tap must respond at
    // once. This used to await a full room-list refresh before showing
    // anything -- a slow list (13-17s seen) made Create look dead and
    // the room "not open". Now the cached own room opens instantly,
    // the sheet opens instantly, and the refresh runs behind the
    // sheet. The owned-room recheck still happens before the create
    // POST (bounded wait below), so no duplicate room is offered.
    if (_createRoomOpening) return;
    _createRoomOpening = true;
    try {
      await _createRoomInner(context);
    } finally {
      _createRoomOpening = false;
    }
  }

  Future<void> _createRoomInner(BuildContext context) async {
    // My room is permanent: tapping create again should reopen it, not create
    // another setup flow or a duplicate local entry.
    for (final room in state.rooms) {
      if (room.id.isNotEmpty && room.ownerUserId == state.userId) {
        _openRoom(room);
        return;
      }
    }
    // Refresh behind the sheet: by the time the draft is filled this
    // has normally finished, so the recheck below costs nothing.
    final refresh = () async {
      try {
        await state.refreshRooms(notify: false);
      } catch (_) {
        // Keep the local cache; server create stays idempotent.
      }
    }();
    final draft = await NavGuard.showSheet<_CreateRoomDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (_) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: _CreateRoomSheet(
        maxSeats: VipPolicy.maxRoomSeats(state.vipLevel),
        canMakeVipOnly: state.vipIsActive && state.vipLevel >= 10,
      ),
      ),
    );
    if (draft == null || !context.mounted) return;

    // Owned-room recheck before creating (bounded: a stalled refresh
    // must never hold the create hostage; server create is idempotent
    // for an owner who already has a room).
    await refresh.timeout(const Duration(seconds: 2), onTimeout: () {});
    if (!context.mounted) return;
    for (final room in state.rooms) {
      if (room.id.isNotEmpty && room.ownerUserId == state.userId) {
        _openRoom(room);
        return;
      }
    }

    try {
      final created = await state.createRoom(
        draft.title,
        seatCount: draft.seatCount,
        partyMode: draft.partyMode,
        roomMode: draft.roomMode,
        vipOnly: draft.vipOnlyLevel,
      );

      RoomSummary room = created;
      if (draft.avatarBytes != null && draft.avatarBytes!.isNotEmpty) {
        final key = await state.backend.uploadImage(
          key: 'rooms/${created.id}/avatar-${DateTime.now().microsecondsSinceEpoch}.${draft.avatarExtension}',
          bytes: draft.avatarBytes!,
          contentType: draft.avatarContentType,
        );
        final avatarSaved = key != null &&
            await state.backend.setRoomAvatar(
              roomId: created.id,
              userId: state.userId,
              avatarKey: key,
            );
        if (avatarSaved) {
          state.setRoomAvatarKey(created.id, key);
          room = RoomSummary(
            id: created.id,
            displayId: created.displayId,
            name: created.name,
            ownerName: created.ownerName,
            ownerUserId: created.ownerUserId,
            online: created.online,
            seatCount: created.seatCount,
            avatarKey: key,
            partyMode: created.partyMode,
            roomMode: created.roomMode,
            vipOnlyLevel: created.vipOnlyLevel,
          );
        } else if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Room created, but the room photo could not be saved.'),
            ),
          );
        }
      }

      if (!context.mounted) return;
      await NavGuard.push(
        context,
        MaterialPageRoute(
          builder: (_) => RoomScreen(state: state, room: room),
        ),
      );
      // Naya room bana kar bahar aaye to bhi online turant 0/offline,
      // refresh peeche server ka asal count le aayega.
      state.markRoomLeft(room.id);
      unawaited(state.refreshRooms());
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Room could not be created: ${error.toString().replaceFirst('Bad state: ', '')}',
          ),
        ),
      );
    }
  }

  void _openRoom(RoomSummary room) {
    // Wahi minimized room dobara tap = resume, dusri copy nahi
    // (Mr. Wrong, 2026-12-21).
    if (state.minimizedRoom?.id == room.id) {
      state.minimizedRoomResume?.call();
      return;
    }
    // Retest fix, 2026-12-10: record the visit on the shared AppState
    // list (persisted) — every tab records into the same list, so a
    // Discover visit shows in Mine/Recents too.
    unawaited(state.recordRecentRoom(room.id));
    NavGuard.push(
      context,
      MaterialPageRoute(
        builder: (_) => RoomScreen(state: state, room: room),
      ),
    ).then((result) async {
      // Bahar aate hi online turant ghatao, refresh peeche chalega.
      state.markRoomLeft(room.id);
      try {
        await state.refreshRooms();
        await _loadFollowedRooms();
      } catch (_) {
        // Best-effort refresh after returning from a room.
      }
      // Top-of-room banner tap (Vinay, 2026-11-22): the room screen
      // pops with the target room id when the user taps a Rocket /
      // big-gift banner for another room — open that room now.
      if (result is String && result.isNotEmpty && context.mounted) {
        final targets =
            state.rooms.where((r) => r.id == result).toList();
        if (targets.isNotEmpty) _openRoom(targets.first);
      }
    });
  }

  Widget _buildPartyPage(BuildContext context) {
    // B3 (2026-12-09): no online>0 filter — the server lists a room as
    // long as it has any member, and a room whose members are between
    // polls briefly reads 0 online. Filtering here hid every room.
    final publicRooms = state.rooms.toList(growable: false);
    return AnimatedBuilder(
      animation: state,
      // No background wrapper here: the outer Party tab already paints
      // the light glass FamilyBackground (Mr. Wrong, 2026-11-24).
      builder: (context, _) => RefreshIndicator(
        onRefresh: () => _refreshPartyTab(1),
        child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                child: Column(
                  children: [
                    // Party banners H5 (Mr. Wrong, 2026-12-10): the
                    // banner area is an H5 page now; the native
                    // carousel below is the fallback and shows only
                    // if the H5 page fails to load.
                    if (_partyBannersH5Failed) ...[
                      SizedBox(
                        // Banner = 15% of the screen height (Mr. Wrong,
                        // 2026-11-24: "Screen ka 15% banner ke liye"),
                        // never below 160: on a short screen 15% would
                        // squeeze the banner cards' content (their icon
                        // alone is 90) and overflow (Mine page tests at
                        // 800x600 caught this).
                        height: math.max(
                          160,
                          MediaQuery.sizeOf(context).height * 0.15,
                        ),
                        child: PageView(
                          controller: _bannerPageController,
                          onPageChanged: (page) {
                            if (!mounted) return;
                            setState(() => _currentBannerPage = page);
                          },
                          children: [
                            if (!_hasConfiguredWelcomeBanner)
                              _BuiltInBannerCard(
                                badge: 'WELCOME',
                                title: 'WELCOME TO VYBED',
                                subtitle: 'Voice • Chat • Vibe — your community starts here',
                                icon: Icons.waving_hand_rounded,
                                accent: const Color(0xFF70E8FF),
                                onTap: _openWelcomePage,
                              ),
                            if (!_hasConfiguredOfficialBanner)
                              _BuiltInBannerCard(
                                badge: 'OFFICIAL',
                                title: 'VYBED OFFICIALS',
                                subtitle: 'Verified official information',
                                icon: Icons.verified_rounded,
                                accent: const Color(0xFFB1A6FF),
                                onTap: _openOfficialInfoPage,
                              ),
                            for (final banner in ownerBanners)
                              _OwnerBannerCard(
                                state: state,
                                banner: banner,
                                onTap: () => _openOwnerBanner(banner),
                              ),
                            _PromoCard(
                              title: 'ROYAL PARTY',
                              subtitle: 'Live rooms, rankings and royal rewards',
                              icon: Icons.workspace_premium_rounded,
                              onTap: () => _openRankings(context, initialTab: 0),
                            ),
                            _PromoCard(
                              title: 'WEEKLY STAR',
                              subtitle: 'Weekly rankings and royal rewards',
                              icon: Icons.emoji_events_rounded,
                              onTap: () => _openRankings(context, initialTab: 1),
                            ),
                            _PromoCard(
                              title: 'THE GREAT NAVIGATOR',
                              subtitle: 'Featured rooms and discovery',
                              icon: Icons.explore_rounded,
                              onTap: () => widget.onSelect(1),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List<Widget>.generate(_bannerSlideCount, (page) {
                          final selected = page == _currentBannerPage;
                          return Semantics(
                            button: true,
                            label: 'Show banner ${page + 1}',
                            selected: selected,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (!_bannerPageController.hasClients) return;
                                _bannerPageController.animateToPage(
                                  page,
                                  duration: const Duration(milliseconds: 300),
                                  curve: Curves.easeInOutCubic,
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 220),
                                  curve: Curves.easeOut,
                                  width: selected ? 16 : 6,
                                  height: 6,
                                  margin: const EdgeInsets.symmetric(horizontal: 3),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? const Color(0xFFD09A0A)
                                        : const Color(0x66B8A6D9),
                                    borderRadius: BorderRadius.circular(99),
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ] else
                      SizedBox(
                        // Party banners H5 — same height as the native
                        // carousel (banner + 8 gap + 18 dots row).
                        height: math.max(
                              160,
                              MediaQuery.sizeOf(context).height * 0.15,
                            ) +
                            26,
                        child: H5WebView(
                          key: const Key('party-banners-h5'),
                          page: H5Page.partyBanners,
                          state: state,
                          queryParams: const <String, String>{'app': 'vybed'},
                          onLoadError: () {
                            if (!mounted || _partyBannersH5Failed) return;
                            setState(() => _partyBannersH5Failed = true);
                          },
                          onBannersMessage: _handleBannersMessage,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            // Top fronts (Vinay, 2026-11-23): only Top Rooms (gold) and Top
            // Family (purple) pills, like the other apps' pill tabs. The old
            // Room / CP Ranking / Family card row is permanently removed.
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TopFrontPill(
                        key: const Key('party-top-rooms-pill'),
                        label: 'Top Rooms',
                        gradientColors: const [
                          Color(0xFFFFE9A8),
                          Color(0xFFD09A0A),
                        ],
                        textColor: const Color(0xFF3A2A00),
                        avatarUrls: _topRoomAvatarKeys
                            .map(state.backend.fileUrl)
                            .toList(growable: false),
                        avatarHeaders: state.backend.fileHeaders,
                        fallbackIcon: Icons.emoji_events_rounded,
                        onTap: () => _openRankings(context, initialTab: 0),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TopFrontPill(
                        key: const Key('party-top-family-pill'),
                        label: 'Top Family',
                        gradientColors: const [
                          Color(0xFF8B5CF6),
                          Color(0xFF6D28D9),
                        ],
                        textColor: Colors.white,
                        avatarUrls: _topFamilyAvatarKeys
                            .map(state.backend.fileUrl)
                            .toList(growable: false),
                        avatarHeaders: state.backend.fileHeaders,
                        fallbackIcon: Icons.groups_rounded,
                        onTap: () => NavGuard.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => TopFamiliesScreen(state: state),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('🔥 Popular'),
                      selected: popular,
                      selectedColor: const Color(0xFFFFD54A),
                      backgroundColor: const Color(0xF2FFFFFF),
                      side: const BorderSide(color: Color(0xFFE8C96A)),
                      labelStyle: const TextStyle(
                        color: Color(0xFF2A2140),
                        fontWeight: FontWeight.w700,
                      ),
                      onSelected: (_) => setState(() => popular = true),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('✨ New'),
                      selected: !popular,
                      selectedColor: const Color(0xFFFFD54A),
                      backgroundColor: const Color(0xF2FFFFFF),
                      side: const BorderSide(color: Color(0xFFE8C96A)),
                      labelStyle: const TextStyle(
                        color: Color(0xFF2A2140),
                        fontWeight: FontWeight.w700,
                      ),
                      onSelected: (_) => setState(() => popular = false),
                    ),
                    const Spacer(),
                    Text(
                      '${publicRooms.length} rooms',
                      style: const TextStyle(
                        color: Color(0xFF2A2140),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 16,
                  childAspectRatio: .82,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, roomIndex) {
                    // Pin slots + gifting/online order; empty rooms
                    // hidden (Mr. Wrong, 2026-12-12). The "new" tab
                    // keeps its id order for unpinned rooms.
                    final rooms = orderRoomsForDisplay(
                      publicRooms,
                      baseCompare: popular
                          ? null
                          : (a, b) => b.id.compareTo(a.id),
                    );
                    final room = rooms[roomIndex];
                    return _RoomCard(
                      state: state,
                      room: room,
                      onTap: () => _openRoom(room),
                    );
                  },
                  childCount: orderRoomsForDisplay(publicRooms).length,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showHomeNotifications() async {
    await NavGuard.showSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .62,
          child: Column(
            children: [
              const ListTile(
                leading: Icon(
                  Icons.notifications_rounded,
                  color: TinniPalette.gold,
                ),
                title: Text(
                  'Notifications',
                  style: TextStyle(
                    color: TinniPalette.gold,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Expanded(
                child: state.messages.isEmpty
                    ? const Center(child: Text('No notifications yet'))
                    : ListView.builder(
                        itemCount: state.messages.length,
                        itemBuilder: (context, index) {
                          final item = state.messages[index];
                          return ListTile(
                            leading: const Icon(Icons.mail_rounded),
                            title: Text(item.name),
                            subtitle: Text(
                              item.preview,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: item.unread > 0
                                ? Badge(label: Text(item.unread.toString()))
                                : null,
                            onTap: () {
                              Navigator.pop(sheetContext);
                              widget.onSelect(2);
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _topTabs() {
    const labels = <String>['Mine', 'Party', 'Events'];
    // Colourful header (Mr. Wrong, 2026-12-15): rich purple-gold
    // gradient patti, chuna hua tab sunehra pill — halka/plain nahi.
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 2),
      padding: const EdgeInsets.fromLTRB(8, 4, 2, 4),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Color(0xFF4A148C),
            Color(0xFF7B1FA2),
            Color(0xFFB45309),
          ],
          stops: [0, .6, 1],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFFFD54A), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x4D7B1FA2),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeInOut,
                        decoration: BoxDecoration(
                          gradient: topPage == i
                              ? const LinearGradient(
                                  colors: [
                                    Color(0xFFFFE082),
                                    Color(0xFFF59E0B),
                                  ],
                                )
                              : null,
                          color: topPage == i
                              ? null
                              : const Color(0x2EFFFFFF),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: topPage == i
                                ? const Color(0xFFFFF3C4)
                                : const Color(0x4DFFFFFF),
                          ),
                        ),
                        child: TextButton(
                          onPressed: () => _selectTopPage(i),
                          style: TextButton.styleFrom(
                            foregroundColor: topPage == i
                                ? const Color(0xFF3A1C00)
                                : const Color(0xFFFFF7E0),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            labels[i],
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: topPage == i
                                  ? FontWeight.w900
                                  : FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Rankings',
            onPressed: () => _openRankings(context),
            icon: const TinniGlowIcon(
              icon: Icons.leaderboard_rounded,
              size: 18,
              boxSize: 34,
            ),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: _showHomeNotifications,
            icon: const TinniGlowIcon(
              icon: Icons.notifications_rounded,
              size: 18,
              boxSize: 34,
            ),
          ),
          IconButton(
            tooltip: 'Search',
            onPressed: () => widget.onSelect(1),
            icon: const TinniGlowIcon(
              icon: Icons.search_rounded,
              size: 18,
              boxSize: 34,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHomeMinePage() {
    final owned = state.rooms
        .where((room) => room.ownerUserId == state.userId)
        .toList(growable: false);
    final recent = state.recentRoomIds
        .map((id) {
          for (final room in state.rooms) {
            // (Audit fix, 2026-12-09: Recents stayed empty after room
            // visits because the old `room.online > 0` filter hid a
            // room the moment its online count hit 0 — which is exactly
            // what happens right after you leave it. A recent room is
            // recent because you visited it, not because someone is
            // online in it now.)
            if (room.id == id) return room;
          }
          return null;
        })
        .whereType<RoomSummary>()
        .toList(growable: false);

    return RefreshIndicator(
      onRefresh: () => _refreshPartyTab(0),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
        const Text(
          'My room',
          style: TextStyle(
            color: Color(0xFF2A2140),
            fontSize: 17,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 10),
        if (owned.isEmpty)
          TinniPanel(
            onTap: () => _createRoom(context),
            child: const Row(
              children: [
                TinniGlowIcon(
                  icon: Icons.add_home_rounded,
                  size: 28,
                  boxSize: 54,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Create my room',
                        style: TextStyle(
                          color: TinniPalette.cream,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        'Your own room will appear here.',
                        style: TextStyle(
                          color: TinniPalette.muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: TinniPalette.gold,
                ),
              ],
            ),
          )
        else
          SizedBox(
            height: 190,
            child: _RoomCard(
              state: state,
              room: owned.first,
              onTap: () => _openRoom(owned.first),
            ),
          ),
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Recents',
                style: TextStyle(
                  color: Color(0xFF2A2140),
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            if (recent.isNotEmpty)
              IconButton(
                tooltip: 'Clear recents',
                onPressed: () => unawaited(state.clearRecentRooms()),
                icon: const Icon(
                  Icons.delete_sweep_rounded,
                  color: Color(0xFF2A2140),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (recent.isEmpty)
          TinniPanel(
            onTap: () => setState(() => topPage = 1),
            child: const Text(
              'No recent rooms yet. Tap to open Party.',
              style: TextStyle(color: TinniPalette.cream),
            ),
          )
        else
          SizedBox(
            height: 120,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: recent.length,
              separatorBuilder: (_, _) => const SizedBox(width: 9),
              itemBuilder: (context, index) {
                final room = recent[index];
                return SizedBox(
                  width: 156,
                  child: _TopRoomCard(
                    state: state,
                    room: room,
                    rank: index + 1,
                    onTap: () => _openRoom(room),
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 20),
        const Text(
          'My followings',
          style: TextStyle(
            color: Color(0xFF2A2140),
            fontSize: 17,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 10),
        if (visibleFollowedRooms.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 42),
            child: Column(
              children: [
                TinniGlowIcon(
                  icon: Icons.inventory_2_outlined,
                  size: 36,
                  boxSize: 62,
                ),
                SizedBox(height: 10),
                Text(
                  'No following rooms yet',
                  style: TextStyle(color: Color(0xFF6B7194)),
                ),
              ],
            ),
          )
        else
          for (final room in visibleFollowedRooms)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: SizedBox(
                height: 190,
                child: _RoomCard(
                  state: state,
                  room: room,
                  onTap: () => _openRoom(room),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEventsPage() {
    final events = <(String, String, IconData, VoidCallback)>[
      (
        'Weekly CP',
        'Couple ranking, intimacy and heartbeat activities',
        Icons.favorite_rounded,
        () => NavGuard.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => CpRankingScreen(state: state),
          ),
        ),
      ),
      (
        'VIP Celebration',
        'VIP privileges, entry status and royal rewards',
        Icons.workspace_premium_rounded,
        () => NavGuard.push(
          context,
          MaterialPageRoute<void>(
            // B6 fix: the VIP page resolves the logged-in user from the
            // userId query param and calls GET /api/vip/{userId}; without
            // it the page stays on its baked-in VIP 8 showcase.
            builder: (_) => H5WebViewScreen(
              page: H5Page.vip,
              queryParams: <String, String>{
                if (state.userId.trim().isNotEmpty) 'userId': state.userId,
              },
            ),
          ),
        ),
      ),
      (
        'Family Party',
        'Family sign-in, contribution and group activities',
        Icons.groups_rounded,
        () => NavGuard.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => TopFamiliesScreen(state: state),
          ),
        ),
      ),
    ];
    return RefreshIndicator(
      onRefresh: () => _refreshPartyTab(2),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
        children: [
        const TinniPanel(
          child: Row(
            children: [
              TinniGlowIcon(
                icon: Icons.celebration_rounded,
                size: 30,
                boxSize: 56,
              ),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Royal Events',
                      style: TextStyle(
                        color: TinniPalette.gold,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'VybeD events and social activities.',
                      style: TextStyle(color: TinniPalette.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final item in events)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TinniPanel(
              onTap: item.$4,
              child: Row(
                children: [
                  TinniGlowIcon(
                    icon: item.$3,
                    size: 26,
                    boxSize: 50,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.$1,
                          style: const TextStyle(
                            color: TinniPalette.cream,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        Text(
                          item.$2,
                          style: const TextStyle(
                            color: TinniPalette.muted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: TinniPalette.gold,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

    @override
  Widget build(BuildContext context) {
    if (!_probeFirstBuildLogged) {
      _probeFirstBuildLogged = true;
      debugPrint('[CRASH-PROBE2] RoomsHome first build start');
    }
    return AnimatedBuilder(
      animation: state,
      // Light glass purple+gold background (Mr. Wrong, 2026-11-24):
      // the whole Party tab uses the same background as the Family
      // pages and Discover (family_bg_light.png), not the dark Tinni
      // background. vivid: true — the pale glass alone reads almost
      // white here, so the purple+gold wash must show clearly.
      // Titles + chips go dark so they read on the light
      // glass; the dark banner/room cards stay as dark tiles on it.
      builder: (context, _) => FamilyBackground(
        vivid: true,
        child: Column(
          children: [
            _topTabs(),
            const SizedBox(height: 6),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onTopPageScroll,
                child: PageView(
                  controller: _topPageController,
                  onPageChanged: _selectTopPage,
                  children: [
                    _KeepAlivePage(child: _buildHomeMinePage()),
                    _KeepAlivePage(child: _buildPartyPage(context)),
                    _KeepAlivePage(child: _buildEventsPage()),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

}
class _DiscoverHome extends StatefulWidget {
  const _DiscoverHome({required this.state});
  final AppState state;

  @override
  State<_DiscoverHome> createState() => _DiscoverHomeState();
}

class _DiscoverHomeState extends State<_DiscoverHome> {
  String query = '';

  // Retest fix, 2026-12-10: Discover cards used to push RoomScreen
  // directly, so the visit was never recorded in Recents. Record it
  // on the shared AppState list (same list the Mine tab reads), then
  // open the room.
  void _openRoom(RoomSummary room) {
    // Wahi minimized room dobara tap = resume, dusri copy nahi
    // (Mr. Wrong, 2026-12-21).
    if (widget.state.minimizedRoom?.id == room.id) {
      widget.state.minimizedRoomResume?.call();
      return;
    }
    unawaited(widget.state.recordRecentRoom(room.id));
    NavGuard.push(
      context,
      MaterialPageRoute(
        builder: (_) => RoomScreen(state: widget.state, room: room),
      ),
    );
  }

  /// GCloud game lobby (Mr. Wrong, 2026-12-11): Discover opens the
  /// shared-H5 lobby on the live GCloud API. The Chess/Ludo boards
  /// need a room and show "Room se kholo" without one, so Discover
  /// (no room) uses the player's own table key — an invitee joins
  /// with the same key. Uno needs no room (tables open by code).
  void _openGameLobby(H5Page page, String game) {
    final Map<String, String> params = <String, String>{
      if (page != H5Page.unoLobby)
        'room': '$game-${widget.state.userId.trim()}',
      if (page == H5Page.chessLobby) 'points': '0',
    };
    NavGuard.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => H5WebViewScreen(
          page: page,
          state: widget.state,
          queryParams: params,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    // B4 (2026-12-09): no online>0 filter on Discover search — a room
    // whose members are between polls briefly reads 0 online, and the
    // filter hid it from search results too.
    // Pin slots + gifting/online order; empty rooms hidden
    // (Mr. Wrong, 2026-12-12).
    final rooms = orderRoomsForDisplay(widget.state.rooms.where(
      (room) =>
          q.isEmpty ||
          room.name.toLowerCase().contains(q) ||
          formatPublicUserId(room.roomNumber).toLowerCase().contains(q) ||
          room.ownerName.toLowerCase().contains(q),
    ));
    // Trending now: the 5 liveliest rooms, as a horizontal strip.
    // Hidden while searching, so a search shows only its matches.
    final trending = q.isEmpty
        ? (List<RoomSummary>.from(rooms)
          ..sort((a, b) => b.online.compareTo(a.online))).take(5).toList()
        : const <RoomSummary>[];

    // Light glass purple+gold background (Mr. Wrong, 2026-11-24):
    // same as the Family pages (family_bg_light.png, light with glow),
    // not the dark Tinni background. Titles + search go dark so they
    // read on the light glass.
    return FamilyBackground(
      child: RefreshIndicator(
        onRefresh: widget.state.refreshRooms,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
        children: [
          Row(
            children: [
              ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  colors: [
                    Color(0xFF7B1FA2),
                    Color(0xFFD81B60),
                    Color(0xFFF59E0B),
                  ],
                ).createShader(bounds),
                child: const Text(
                  'Discover',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 27,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Search',
                icon: const Icon(Icons.search_rounded),
                onPressed: () => NavGuard.push(context, 
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        GlobalSearchScreen(state: widget.state),
                  ),
                ),
              ),
              const TinniGlowIcon(icon: Icons.explore_rounded),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            onChanged: (value) => setState(() => query = value),
            decoration: const InputDecoration(
              hintText: 'Search room, ID or user',
              prefixIcon: Icon(Icons.search_rounded),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(),
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
          ),
          // Games (Mr. Wrong, 2026-12-11): the shared-H5 lobbies on
          // the live GCloud API — Ludo, Chess and Uno, straight from
          // Discover. The board opens from the lobby; in a room the
          // board opens directly from Game Center instead.
          const SizedBox(height: 16),
          const Text(
            'Games',
            style: TextStyle(
              color: Color(0xFF2A2140),
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _DiscoverGameCard(
                  key: const Key('discover-game-ludo'),
                  icon: '🎲',
                  label: 'Ludo',
                  onTap: () => _openGameLobby(H5Page.ludoLobby, 'ludo'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _DiscoverGameCard(
                  key: const Key('discover-game-chess'),
                  icon: '♟️',
                  label: 'Chess',
                  onTap: () => _openGameLobby(H5Page.chessLobby, 'chess'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _DiscoverGameCard(
                  key: const Key('discover-game-uno'),
                  icon: '🃏',
                  label: 'Uno',
                  onTap: () => _openGameLobby(H5Page.unoLobby, 'uno'),
                ),
              ),
            ],
          ),
          if (trending.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              'Trending now',
              style: TextStyle(
                color: Color(0xFF2A2140),
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 158,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: trending.length,
                separatorBuilder: (_, __) => const SizedBox(width: 9),
                itemBuilder: (context, index) {
                  final room = trending[index];
                  return SizedBox(
                    width: 150,
                    child: _RoomCard(
                      state: widget.state,
                      room: room,
                      // Retest fix, 2026-12-10: this used to push
                      // RoomScreen directly, bypassing _openRoom — so
                      // the visit was never recorded in Recents.
                      onTap: () => _openRoom(room),
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 14),
          const Text(
            'Rooms for you',
            style: TextStyle(
              color: Color(0xFF2A2140),
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          for (final room in rooms)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              // _RoomCard uses Expanded inside, so it needs a bounded
              // height (same 190 as the Mine tab's room cards). Without
              // this the Discover list threw an unbounded-height layout
              // error.
              child: SizedBox(
                height: 190,
                child: _RoomCard(
                  state: widget.state,
                  room: room,
                  // Retest fix, 2026-12-10: this used to push RoomScreen
                  // directly, bypassing _openRoom — so the visit was
                  // never recorded in Recents.
                  onTap: () => _openRoom(room),
                ),
              ),
            ),
        ],
        ),
      ),
    );
  }
}

/// One game tile on Discover (light glass theme like the rest of the
/// tab): a white card with the game icon + name. Tapping opens the
/// shared-H5 lobby on the live GCloud API.
class _DiscoverGameCard extends StatelessWidget {
  const _DiscoverGameCard({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(icon, style: const TextStyle(fontSize: 30)),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xFF2A2140),
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PartyPanel extends StatelessWidget {
  const _PartyPanel({
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(12),
    this.radius = 14,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final body = Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xE61D2452),
            Color(0xE6121836),
            Color(0xDD171638),
          ],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: const Color(0x664F59AD)),
        boxShadow: const [
          BoxShadow(color: Color(0x332F36FF), blurRadius: 13),
          BoxShadow(color: Color(0x2225C6F7), blurRadius: 16),
        ],
      ),
      child: child,
    );
    if (onTap == null) return body;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        child: body,
      ),
    );
  }
}

class _PartyGlowIcon extends StatelessWidget {
  const _PartyGlowIcon({
    required this.icon,
    this.size = 20,
    this.boxSize = 36,
  });

  final IconData icon;
  final double size;
  final double boxSize;

  @override
  Widget build(BuildContext context) {
    final semantic = VybeDIconPalette.forIcon(icon);
    final primary = semantic.primary;
    final secondary = semantic.secondary;

    return Container(
      width: boxSize,
      height: boxSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: primary.withValues(alpha: .72)),
        boxShadow: [
          BoxShadow(color: primary.withValues(alpha: .20), blurRadius: 12),
          BoxShadow(color: secondary.withValues(alpha: .10), blurRadius: 14),
        ],
        gradient: RadialGradient(
          colors: [
            primary.withValues(alpha: .25),
            secondary.withValues(alpha: .12),
            const Color(0x00101835),
          ],
          stops: const [0, .62, 1],
        ),
      ),
      child: Icon(icon, color: primary, size: size),
    );
  }
}

class _TopRoomCard extends StatelessWidget {
  const _TopRoomCard({
    required this.state,
    required this.room,
    required this.rank,
    required this.onTap,
  });

  final AppState state;
  final RoomSummary room;
  final int rank;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _PartyPanel(
        onTap: onTap,
        padding: const EdgeInsets.fromLTRB(7, 8, 7, 9),
        radius: 15,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: [
                        Color(0xFF9B8CFF),
                        Color(0xFF4D91FF),
                        Color(0xFF70E8FF),
                      ],
                    ),
                  ),
                  child: CircleAvatar(
                    radius: 27,
                    backgroundColor: const Color(0xFF171E3D),
                    backgroundImage: room.avatarKey == null
                        ? null
                        : NetworkImage(
                            state.backend.fileUrl(room.avatarKey!),
                            headers: state.backend.fileHeaders,
                          ),
                    child: room.avatarKey == null
                        ? const Icon(
                            Icons.mic_rounded,
                            color: Color(0xFF9B91FF),
                          )
                        : null,
                  ),
                ),
                Positioned(
                  right: -4,
                  top: -5,
                  child: Container(
                    width: 23,
                    height: 23,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: rank == 1
                            ? const [Color(0xFF70E8FF), Color(0xFF4D91FF)]
                            : rank == 2
                                ? const [Color(0xFFB9B0FF), Color(0xFF7567E8)]
                                : const [Color(0xFF718BFF), Color(0xFF5148C8)],
                      ),
                      border: Border.all(
                        color: const Color(0xFF111831),
                        width: 2,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      rank.toString(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            Text(
              room.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFF1F4FF),
                fontSize: 11,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              room.online > 0 ? '${room.online} online' : 'offline',
              style: const TextStyle(
                color: Color(0xFF8ECFFF),
                fontSize: 9,
              ),
            ),
          ],
        ),
      );
}


class _BuiltInBannerCard extends StatelessWidget {
  const _BuiltInBannerCard({
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  final String badge;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: _PartyPanel(
          onTap: onTap,
          padding: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF101A45),
                    Color(0xFF30236D),
                    Color(0xFF06465A),
                  ],
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    right: -12,
                    top: -28,
                    child: Container(
                      width: 118,
                      height: 118,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: accent.withValues(alpha: .20),
                          width: 18,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 90,
                          height: 90,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: accent.withValues(alpha: .9),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: .20),
                                blurRadius: 14,
                              ),
                            ],
                          ),
                          child: ClipOval(
                            child: Image.asset(
                              'assets/branding/darkvibex_launcher.webp',
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: const Color(0xFF111A42),
                                alignment: Alignment.center,
                                child: Icon(icon, color: accent, size: 46),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                badge,
                                style: TextStyle(
                                  color: accent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 24,
                                  height: 1.05,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: .2,
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFFD3DCFF),
                                  fontSize: 14,
                                  height: 1.15,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: accent,
                          size: 32,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _WelcomeInfoPage extends StatelessWidget {
  const _WelcomeInfoPage();

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF070B24),
        appBar: AppBar(
          title: const Text('Welcome to VybeD'),
          backgroundColor: const Color(0xD90A0D24),
          foregroundColor: Colors.white,
        ),
        body: VybeDGlobalBackground(
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              children: [
                const Center(child: _VybeDLogo(size: 88)),
                const SizedBox(height: 16),
                const Center(
                  child: Text(
                    'WELCOME TO VYBED',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFF70E8FF),
                      fontSize: 23,
                      fontWeight: FontWeight.w900,
                      letterSpacing: .6,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Center(
                  child: Text(
                    'Voice • Chat • Vibe',
                    style: TextStyle(
                      color: Color(0xFFD3DCFF),
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 22),
                TinniPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const [
                      Text(
                        'Your community starts here',
                        style: TextStyle(
                          color: Color(0xFFB1A6FF),
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      SizedBox(height: 8),
                      Text(
                        'Join live voice rooms, chat with people, and discover new communities on VybeD.',
                        style: TextStyle(
                          color: Color(0xFFD3DCFF),
                          fontSize: 14,
                          height: 1.45,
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

class _OfficialInfoPage extends StatelessWidget {
  const _OfficialInfoPage();

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF070B24),
        appBar: AppBar(
          title: const Text('Official Information'),
          backgroundColor: const Color(0xD90A0D24),
          foregroundColor: Colors.white,
        ),
        body: VybeDGlobalBackground(
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              children: [
                const Center(child: _VybeDLogo(size: 80)),
                const SizedBox(height: 16),
                const Center(
                  child: Text(
                    'VYBED OFFICIALS',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFFB1A6FF),
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Center(
                  child: Text(
                    'Verified official information from VybeD.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Color(0xFFD3DCFF),
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class _VybeDLogo extends StatelessWidget {
  const _VybeDLogo({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF70E8FF), width: 1.5),
          boxShadow: const [
            BoxShadow(color: Color(0x334FD8FF), blurRadius: 16),
          ],
        ),
        child: ClipOval(
          child: Image.asset(
            'assets/branding/darkvibex_launcher.webp',
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const ColoredBox(
              color: Color(0xFF111A42),
              child: Icon(
                Icons.graphic_eq_rounded,
                color: Color(0xFF70E8FF),
              ),
            ),
          ),
        ),
      );
}

class _OwnerBannerCard extends StatelessWidget {
  const _OwnerBannerCard({
    required this.state,
    required this.banner,
    required this.onTap,
  });

  final AppState state;
  final Map<String, dynamic> banner;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final title = banner['name']?.toString().trim() ?? 'VybeD';
    final asset = banner['asset_key']?.toString().trim() ?? '';
    final link = banner['link']?.toString().trim() ?? '';
    final imageUrl = asset.isEmpty
        ? ''
        : (asset.startsWith('http://') || asset.startsWith('https://')
            ? asset
            : state.backend.fileUrl(asset));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: _PartyPanel(
        onTap: onTap,
        padding: EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (imageUrl.isNotEmpty)
                Image.network(
                  imageUrl,
                  headers: asset.startsWith('http') ? null : state.backend.fileHeaders,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [
                      Color(0xEE0B1028),
                      Color(0xAA241B58),
                      Color(0x662D3D92),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    if (imageUrl.isEmpty) ...[
                      const _VybeDLogo(size: 84),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFB1A6FF),
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          if (link.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            const Text(
                              'Tap to open',
                              style: TextStyle(color: Colors.white70, fontSize: 14),
                            ),
                          ],
                        ],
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
}

class _PromoCard extends StatelessWidget {
  const _PromoCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: _PartyPanel(
          onTap: onTap,
          child: Row(
            children: [
              _PartyGlowIcon(
                icon: icon,
                size: 42,
                boxSize: 84,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: const Color(0xFFB1A6FF),
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        letterSpacing: .4,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: const Color(0xFFA9B5DD),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: const Color(0xFF70E8FF),
                size: 30,
              ),
            ],
          ),
        ),
      );
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.state,
    required this.room,
    required this.onTap,
  });

  final AppState state;
  final RoomSummary room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Material(
            color: const Color(0xFF171E3D),
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (room.avatarKey != null)
                    Image.network(
                      state.backend.fileUrl(room.avatarKey!),
                      headers: state.backend.fileHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _roomFallback(),
                    )
                  else
                    _roomFallback(),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color(0x00000000),
                          Color(0x22070B1B),
                          Color(0xE6070B1B),
                        ],
                        stops: [0.42, 0.68, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 9,
                    right: 9,
                    bottom: 9,
                    child: Text(
                      room.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        shadows: [Shadow(color: Colors.black87, blurRadius: 5)],
                      ),
                    ),
                  ),
                  // Khali room par online chip nahi dikhega.
                  if (room.online > 0)
                  Positioned(
                    top: 9,
                    right: 9,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xD9162440),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: const Color(0x6670E8FF)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(0xFF55F0B5),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            room.online.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (room.vipOnlyLevel > 0)
                    Positioned(
                      top: 9,
                      left: 9,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xD9162440),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: TinniPalette.gold),
                        ),
                        child: Text(
                          'VIP ${room.vipOnlyLevel}+',
                          style: const TextStyle(
                            color: TinniPalette.gold,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          room.ownerName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Color(0xFF8ECFFF),
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _roomFallback() {
    return Container(
      color: const Color(0xFF202A52),
      alignment: Alignment.center,
      child: Text(
        room.name.isEmpty ? '?' : room.name.substring(0, 1).toUpperCase(),
        style: const TextStyle(
          color: Color(0xFFB1A6FF),
          fontSize: 38,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _CreateRoomDraft {
  const _CreateRoomDraft({
    required this.title,
    required this.seatCount,
    required this.partyMode,
    required this.roomMode,
    this.avatarBytes,
    this.avatarExtension = 'jpg',
    this.avatarContentType = 'image/jpeg',
    this.vipOnlyLevel = 0,
  });

  final String title;
  final int seatCount;
  final String partyMode;
  final String roomMode;
  final Uint8List? avatarBytes;
  final String avatarExtension;
  final String avatarContentType;

  /// VIP-only entry threshold: 0 = everyone, 1 = VIP1+, 5 = VIP5+.
  final int vipOnlyLevel;
}

class _CreateRoomSheet extends StatefulWidget {
  const _CreateRoomSheet({required this.maxSeats, required this.canMakeVipOnly});
  final int maxSeats;

  /// Only a VIP10+ member can mark a room VIP-only.
  final bool canMakeVipOnly;

  @override
  State<_CreateRoomSheet> createState() => _CreateRoomSheetState();
}

class _CreateRoomSheetState extends State<_CreateRoomSheet> {
  final TextEditingController _title = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  int _seatCount = 12;
  String _partyMode = 'Friends-making Party';
  String _roomMode = 'voice';
  int _vipOnlyLevel = 0;
  Uint8List? _avatarBytes;
  String _avatarExtension = 'jpg';
  String _avatarContentType = 'image/jpeg';

  @override
  void initState() {
    super.initState();
    if (_seatCount > widget.maxSeats) {
      _seatCount = widget.maxSeats.clamp(8, 42);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final source = await NavGuard.showSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      showDragHandle: true,
      builder: (sheetContext) => Container(
        decoration: TinniPalette.sheetDecoration,
        child: SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const TinniGlowIcon(icon: Icons.photo_library_rounded),
              title: const Text('Gallery'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
            ListTile(
              leading: const TinniGlowIcon(icon: Icons.photo_camera_rounded),
              title: const Text('Camera'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
          ],
        ),
      ),
      ),
    );
    if (source == null) return;
    final file = await _picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 768,
      maxHeight: 768,
    );
    if (file == null) return;
    final ext = file.name.split('.').last.toLowerCase();
    final type = switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'jpg' || 'jpeg' => 'image/jpeg',
      _ => null,
    };
    if (type == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a JPG, PNG or WebP room photo')),
        );
      }
      return;
    }
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _avatarBytes = bytes;
      _avatarExtension = ext == 'jpeg' ? 'jpg' : ext;
      _avatarContentType = type;
    });
  }

  void _submit() {
    final name = _title.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Room name is required')),
      );
      return;
    }
    Navigator.pop(
      context,
      _CreateRoomDraft(
        title: name,
        seatCount: _seatCount,
        partyMode: _partyMode,
        roomMode: _roomMode,
        avatarBytes: _avatarBytes,
        avatarExtension: _avatarExtension,
        avatarContentType: _avatarContentType,
        vipOnlyLevel: _vipOnlyLevel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allowedSeats = <int>[
      for (var value = 8; value <= widget.maxSeats.clamp(8, 42); value++)
        value,
    ];
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      padding: EdgeInsets.fromLTRB(16, 4, 16, bottom + 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Create room',
                    style: TextStyle(
                      color: TinniPalette.gold,
                      fontSize: 23,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                // (Audit fix, 2026-12-09: the sheet had no on-screen
                // close — only Android Back dismissed it.)
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                  color: TinniPalette.cream,
                  tooltip: 'Close',
                ),
              ],
            ),
            const SizedBox(height: 14),
            Center(
              child: InkWell(
                onTap: _pickPhoto,
                borderRadius: BorderRadius.circular(22),
                child: Column(
                  children: [
                    Container(
                      width: 96,
                      height: 96,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: TinniPalette.black,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: TinniPalette.gold, width: 1.5),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: _avatarBytes == null
                            ? const Center(
                                child: TinniGlowIcon(
                                  icon: Icons.add_a_photo_rounded,
                                  size: 30,
                                  boxSize: 62,
                                ),
                              )
                            : Image.memory(_avatarBytes!, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      _avatarBytes == null ? 'Add room photo' : 'Change room DP',
                      style: const TextStyle(
                        color: TinniPalette.cream,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text(
                      'Gallery or Camera',
                      style: TextStyle(color: TinniPalette.muted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Room type',
              style: TextStyle(
                color: TinniPalette.cream,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final mode in const ['voice', 'game', 'live'])
                  ChoiceChip(
                    avatar: Icon(
                      switch (mode) {
                        'game' => Icons.sports_esports_rounded,
                        'live' => Icons.videocam_rounded,
                        _ => Icons.mic_rounded,
                      },
                      size: 18,
                    ),
                    label: Text(
                      switch (mode) {
                        'game' => 'Game Room',
                        'live' => 'Live Room',
                        _ => 'Voice Room',
                      },
                    ),
                    selected: _roomMode == mode,
                    onSelected: (_) => setState(() => _roomMode = mode),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text(
              'Choose party mode',
              style: TextStyle(
                color: TinniPalette.cream,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (final mode in const [
                  'Friends-making Party',
                  'Event hosting mode',
                ])
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(
                          mode == 'Friends-making Party'
                              ? 'Friends Party'
                              : 'Event Mode',
                        ),
                        selected: _partyMode == mode,
                        onSelected: (_) => setState(() => _partyMode = mode),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(labelText: 'Room name'),
            ),
            const SizedBox(height: 14),
            const Text(
              'Number of mics',
              style: TextStyle(
                color: TinniPalette.cream,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final count in allowedSeats)
                  ChoiceChip(
                    label: Text(count.toString()),
                    selected: _seatCount == count,
                    onSelected: (_) => setState(() => _seatCount = count),
                  ),
              ],
            ),
            if (widget.canMakeVipOnly) ...[
              const SizedBox(height: 16),
              const Text(
                'VIP-only room',
                style: TextStyle(
                  color: TinniPalette.cream,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (level, label) in const [
                    (0, 'Everyone'),
                    (1, 'VIP 1+'),
                    (5, 'VIP 5+'),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: _vipOnlyLevel == level,
                      onSelected: (_) => setState(() => _vipOnlyLevel = level),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.add_circle_rounded),
                label: const Text('Create room'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
