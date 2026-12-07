import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../i18n/vybed_localization.dart';
import '../ui/tinni_style.dart';
import 'legal_policy_screen.dart';
import 'mine_social_screens.dart';
import 'call_settings_screen.dart';
import 'settings_function_screens.dart';
import '../utils/nav_guard.dart';

class AppSettingsScreen extends StatelessWidget {
  const AppSettingsScreen({super.key, required this.state});

  final AppState state;

  Widget _row(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return ListTile(
      key: key,
      leading: Icon(icon, color: TinniPalette.gold),
      title: Text(title),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String>(
        valueListenable: state.languagePreference,
        builder: (context, language, _) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: Text(darkVibeXText(language, 'setting'))),
        body: TinniBackground(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              TinniPanel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    _row(
                      context,
                      key: const Key('setting-message-notification'),
                      icon: Icons.notifications_active_rounded,
                      title: darkVibeXText(language, 'message_notification'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              MessageNotificationScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-call-settings'),
                      icon: Icons.call_rounded,
                      title: 'Call settings',
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              CallSettingsScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-bind-account'),
                      icon: Icons.link_rounded,
                      title: darkVibeXText(language, 'bind_account'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) => BindAccountScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-language'),
                      icon: Icons.language_rounded,
                      title: darkVibeXText(language, 'language_settings'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) => LanguageSettingsScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-about'),
                      icon: Icons.info_outline_rounded,
                      title: darkVibeXText(language, 'about_tinni'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) => AboutVybeDScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-feedback'),
                      icon: Icons.chat_bubble_outline_rounded,
                      title: darkVibeXText(language, 'feedback'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) => FeedbackScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-blocklist'),
                      icon: Icons.block_rounded,
                      title: darkVibeXText(language, 'blocklist'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) => BlocklistScreen(state: state),
                        ),
                      ),
                    ),
                    _row(
                      context,
                      key: const Key('setting-privacy-statement'),
                      icon: Icons.privacy_tip_outlined,
                      title: darkVibeXText(language, 'privacy_statement'),
                      onTap: () => NavGuard.push(context, 
                        MaterialPageRoute<void>(
                          builder: (_) => const LegalPolicyScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TinniPanel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  key: const Key('setting-sign-out'),
                  leading: const Icon(
                    Icons.logout_rounded,
                    color: Colors.redAccent,
                  ),
                  title: Text(darkVibeXText(language, 'sign_out')),
                  subtitle: Text(
                    state.authProvider == 'google'
                        ? 'Google account'
                        : 'Email account',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    await state.signOut();
                    if (!context.mounted) return;
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
}
