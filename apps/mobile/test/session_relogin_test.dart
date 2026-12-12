import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/infra/backend_api.dart';

void main() {
  test('old session body is detected for Google re-login routing', () {
    expect(
      BackendApi.isReloginBody(const {
        'ok': false,
        'error': 'session_relogin_required',
        'relogin_required': true,
      }),
      isTrue,
    );
    expect(
      BackendApi.isReloginBody(const {'ok': false, 'error': 'unauthorized'}),
      isFalse,
    );
  });
}
