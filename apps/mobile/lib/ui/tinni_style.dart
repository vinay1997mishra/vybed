import 'package:material_ui/material_ui.dart';

abstract final class TinniPalette {
  static const black = Color(0xFF030518);
  static const nearBlack = Color(0xE60A0D24);
  // Dark cards → Mine purple-gold (Mr. Wrong, 2026-12-06): panel/panel2
  // were dark navy; now Mine palette purples (same 0xE6 alpha as before).
  static const panel = Color(0xE61E0B33);
  static const panel2 = Color(0xE637275C);

  /// Mine purple-gold background (Mr. Wrong, 2026-12-06): every dark
  /// surface uses this gradient, same as the Mine page.
  static const pageGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color(0xFF1E0B33),
      Color(0xFF37275C),
      Color(0xFF8B5D82),
    ],
    stops: [0, .5, 1],
  );

  /// Bottom-sheet background: Mine gradient in a container (the sheet
  /// itself stays transparent). Same pattern as Mine _showFriends.
  static const sheetDecoration = BoxDecoration(
    gradient: pageGradient,
    borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
  );
  static const gold = Color(0xFF8B7CFF);
  static const brightGold = Color(0xFF50D8FF);
  static const deepGold = Color(0xFF5146A8);
  static const bronze = Color(0xFF37376F);
  static const cream = Color(0xFFF0F2FF);
  static const muted = Color(0xFFA5B0D8);
  static const danger = Color(0xFFB95E5B);

  /// Family level colours (Mr. Wrong, 2026-11-23): every family level
  /// has its own colour — sampled from the family medal art on R2
  /// (medals/family-lv01..lv10.png). Index = level - 1.
  static const familyLevelColors = [
    Color(0xFF8D5D32), // L1 bronze
    Color(0xFFC3C1B8), // L2 silver
    Color(0xFFCEB055), // L3 gold
    Color(0xFFA057C3), // L4 purple
    Color(0xFFC35151), // L5 red
    Color(0xFF588AC3), // L6 blue
    Color(0xFF58C369), // L7 green
    Color(0xFFCE5692), // L8 pink
    Color(0xFFCE7F44), // L9 orange
    Color(0xFF58BAC3), // L10 cyan
  ];

  static Color familyLevelColor(int level) {
    if (level < 1) return familyLevelColors[0];
    if (level > familyLevelColors.length) return familyLevelColors.last;
    return familyLevelColors[level - 1];
  }
}


/// Semantic, non-yellow accent colours used for VybeD feature logos.
abstract final class VybeDIconPalette {
  static const cyan = Color(0xFF53D9FF);
  static const electricBlue = Color(0xFF4BA8FF);
  static const violet = Color(0xFF8B7CFF);
  static const lavender = Color(0xFFBFA7FF);
  static const pink = Color(0xFFFF83D8);
  static const mint = Color(0xFF62FFD1);
  static const coral = Color(0xFFFF6F91);

  static VybeDIconAccent forIcon(IconData icon) {
    if (icon == Icons.groups_rounded ||
        icon == Icons.group_rounded ||
        icon == Icons.mic_rounded ||
        icon == Icons.mic_external_on_rounded ||
        icon == Icons.headset_mic_rounded ||
        icon == Icons.meeting_room_rounded) {
      return const VybeDIconAccent(cyan, electricBlue);
    }
    if (icon == Icons.explore_rounded ||
        icon == Icons.search_rounded ||
        icon == Icons.navigation_rounded ||
        icon == Icons.auto_awesome_rounded) {
      return const VybeDIconAccent(violet, lavender);
    }
    if (icon == Icons.mail_rounded ||
        icon == Icons.chat_rounded ||
        icon == Icons.chat_bubble_rounded ||
        icon == Icons.forum_rounded ||
        icon == Icons.send_rounded ||
        icon == Icons.sms_rounded) {
      return const VybeDIconAccent(electricBlue, cyan);
    }
    if (icon == Icons.call_rounded ||
        icon == Icons.call_end_rounded ||
        icon == Icons.call_made_rounded ||
        icon == Icons.call_received_rounded) {
      return const VybeDIconAccent(mint, cyan);
    }
    if (icon == Icons.person_rounded ||
        icon == Icons.face_rounded ||
        icon == Icons.account_circle_rounded ||
        icon == Icons.badge_rounded) {
      return const VybeDIconAccent(pink, violet);
    }
    if (icon == Icons.favorite_rounded ||
        icon == Icons.card_giftcard_rounded ||
        icon == Icons.redeem_rounded ||
        icon == Icons.favorite_border_rounded) {
      return const VybeDIconAccent(pink, coral);
    }
    if (icon == Icons.diamond_rounded ||
        icon == Icons.workspace_premium_rounded ||
        icon == Icons.military_tech_rounded ||
        icon == Icons.emoji_events_rounded ||
        icon == Icons.rocket_launch_rounded ||
        icon == Icons.stars_rounded) {
      return const VybeDIconAccent(violet, cyan);
    }
    if (icon == Icons.account_balance_wallet_rounded ||
        icon == Icons.currency_exchange_rounded ||
        icon == Icons.monetization_on_rounded ||
        icon == Icons.payments_rounded) {
      return const VybeDIconAccent(cyan, electricBlue);
    }
    if (icon == Icons.notifications_rounded ||
        icon == Icons.notifications_active_rounded ||
        icon == Icons.notifications_none_rounded) {
      return const VybeDIconAccent(lavender, electricBlue);
    }
    if (icon == Icons.settings_rounded ||
        icon == Icons.tune_rounded ||
        icon == Icons.build_rounded) {
      return const VybeDIconAccent(electricBlue, violet);
    }
    return const VybeDIconAccent(violet, cyan);
  }
}

class VybeDIconAccent {
  const VybeDIconAccent(this.primary, this.secondary);

  final Color primary;
  final Color secondary;
}

ThemeData buildTinniStyleTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: TinniPalette.gold,
    brightness: Brightness.dark,
    primary: TinniPalette.gold,
    secondary: TinniPalette.brightGold,
    surface: TinniPalette.panel,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.transparent,
    appBarTheme: const AppBarTheme(
      // 50% transparent bars (Mr. Wrong, 2026-12-06): the purple-gold
      // background shows through every bar.
      backgroundColor: Color(0x80080B20),
      foregroundColor: TinniPalette.cream,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 70,
      backgroundColor: const Color(0x800A0D24),
      indicatorColor: TinniPalette.gold.withValues(alpha: .14),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected)
              ? TinniPalette.gold
              : TinniPalette.muted,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w800
              : FontWeight.w500,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? TinniPalette.gold
              : TinniPalette.muted,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: TinniPalette.panel,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: TinniPalette.bronze),
        borderRadius: BorderRadius.circular(14),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF37275C),
      labelStyle: const TextStyle(color: TinniPalette.gold),
      // The floating label sits on the field fill, not straddling the
      // border: same fill behind the text, so it never overlaps the
      // border or the field content on light or dark pages.
      floatingLabelStyle: const TextStyle(
        color: TinniPalette.gold,
        backgroundColor: Color(0xFF37275C),
      ),
      hintStyle: const TextStyle(color: TinniPalette.muted),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: TinniPalette.bronze),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: TinniPalette.gold, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: TinniPalette.gold,
        foregroundColor: Colors.white,
        textStyle: const TextStyle(fontWeight: FontWeight.w900),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: TinniPalette.gold,
        side: const BorderSide(color: TinniPalette.deepGold),
      ),
    ),
    dividerColor: TinniPalette.bronze,
    // All toasts are semi-transparent (Mr. Wrong, 2026-12-05): every
    // SnackBar in the app uses this theme, so no toast is ever opaque.
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Colors.black.withValues(alpha: 0.75),
      contentTextStyle: const TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
    ),
  );
}

/// Shows only the reason, never the backend name or URL.
/// (Mr. Wrong, 2026-12-05): the backend name must not show anywhere in
/// the app — only the reason. Strips any URL, host or backend/service
/// name from an error string before it is shown to the user.
String cleanErrorMessage(
  String? raw, {
  String fallback = 'Something went wrong. Try again.',
}) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return fallback;
  var clean = text.replaceAll(RegExp(r'https?://\S+'), '');
  clean = clean.replaceAll(
    RegExp(r'\b[\w-]+(\.workers\.dev|\.r2\.dev|\.com|\.dev|\.app)\b'),
    '',
  );
  for (final name in <String>[
    'darkvibex-api',
    'darkvibex-files',
    'darkvibex-db',
    'svc-core',
    'svc-data',
    'svc-assets',
  ]) {
    clean = clean.replaceAll(name, '');
  }
  clean = clean.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.isEmpty) return fallback;
  return clean;
}

class TinniGlowIcon extends StatelessWidget {
  const TinniGlowIcon({
    super.key,
    required this.icon,
    this.size = 20,
    this.boxSize = 36,
    this.accentColor,
    this.secondaryColor,
  });

  final IconData icon;
  final double size;
  final double boxSize;
  final Color? accentColor;
  final Color? secondaryColor;

  @override
  Widget build(BuildContext context) {
    final semantic = VybeDIconPalette.forIcon(icon);
    final primary = accentColor ?? semantic.primary;
    final secondary = secondaryColor ?? semantic.secondary;

    return Container(
      width: boxSize,
      height: boxSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: primary.withValues(alpha: .68)),
        boxShadow: [
          BoxShadow(
            color: primary.withValues(alpha: .22),
            blurRadius: 12,
          ),
          BoxShadow(
            color: secondary.withValues(alpha: .10),
            blurRadius: 16,
          ),
        ],
        gradient: RadialGradient(
          colors: [
            primary.withValues(alpha: .24),
            secondary.withValues(alpha: .15),
            Colors.transparent,
          ],
          stops: const [0, .58, 1],
        ),
      ),
      child: Icon(icon, color: primary, size: size),
    );
  }
}

class TinniPanel extends StatelessWidget {
  const TinniPanel({
    super.key,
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
          colors: [Color(0xE6161740), Color(0xD90A0D28)],
        ),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: TinniPalette.bronze),
        boxShadow: const [
          BoxShadow(color: Color(0x442F36FF), blurRadius: 10),
          BoxShadow(color: Color(0x332A0B54), blurRadius: 16),
        ],
      ),
      child: child,
    );
    if (onTap == null) return body;
    return InkWell(
      borderRadius: BorderRadius.circular(radius),
      onTap: onTap,
      child: body,
    );
  }
}

class VybeDGlobalBackground extends StatelessWidget {
  const VybeDGlobalBackground({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        // Purple-gold background everywhere (Mr. Wrong, 2026-12-05): the
        // old dark navy/black image is gone. Deep purple (the website's
        // theme colour) flows into purple and a gold-tinted mauve; the
        // app's gold text and accents sit on top of it. No blue anywhere.
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF1E0B33),
              Color(0xFF37275C),
              Color(0xFF8B5D82),
            ],
            stops: [0, .5, 1],
          ),
        ),
        child: child,
      );
}

class TinniBackground extends StatelessWidget {
  const TinniBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
