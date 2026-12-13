import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('store screen shows no VIP word to the user', () {
    final source =
        File('lib/screens/cosmetics_shop_screen.dart').readAsStringSync();

    // User-visible strings only; code comments may still mention VIP.
    final visible = source
        .split('\n')
        .where((line) => !line.trimLeft().startsWith('//'))
        .join('\n');

    expect(visible, isNot(contains("'VIP Banner'")));
    expect(visible, isNot(contains("'VIP\$requiredLevel")));
    expect(visible, isNot(contains('Active VIP')));
    expect(visible, isNot(contains('active VIP')));
    expect(visible, contains("_StoreCategory('Banner', 'banner'"));
    expect(visible, contains("'Level \$requiredLevel'"));
  });
}
