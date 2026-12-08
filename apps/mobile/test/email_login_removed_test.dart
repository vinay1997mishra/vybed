import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('email login is removed: Google login only, H5 voice page removed', () {
    expect(
      File('lib/screens/reset_password_screen.dart').existsSync(),
      isFalse,
      reason: 'reset password screen goes away with email login',
    );

    final login = File('lib/screens/login_screen.dart').readAsStringSync();
    expect(login, isNot(contains('Email / Gmail Login')));
    expect(login, isNot(contains('_emailLogin')));
    expect(login, isNot(contains('_createEmailAccount')));
    expect(login, isNot(contains('ResetPasswordScreen')));
    expect(login, isNot(contains('signInWithEmail')));
    expect(login, isNot(contains('startEmailOtp')));
    expect(login, isNot(contains('verifyEmailOtp')));
    expect(login, contains('continue_google'));
    expect(login, contains('login-language-selector'));
    expect(login, contains('darkVibeXText('));

    final localization =
        File('lib/i18n/vybed_localization.dart').readAsStringSync();
    expect(
      localization,
      contains("'continue_google': 'Continue with Google'"),
    );

    final appState = File('lib/app/app_state.dart').readAsStringSync();
    expect(appState, isNot(contains('signInWithEmail')));
    expect(appState, isNot(contains('completeEmailSignup')));

    final backend = File('lib/infra/backend_api.dart').readAsStringSync();
    expect(backend, isNot(contains('startEmailOtp')));
    expect(backend, isNot(contains('verifyEmailOtp')));
    expect(backend, isNot(contains('completeEmailPassword')));
    expect(backend, isNot(contains('startEmailSession')));

    final h5 = File('lib/h5/h5_page.dart').readAsStringSync();
    expect(h5, isNot(contains('H5Page.voice')));
    expect(h5, isNot(contains('engine/room.html')));
  });
}
