import 'package:flutter_test/flutter_test.dart';
import 'package:vybed/h5/h5_page.dart';

// Live fix (2026-12-16): the H5 version comes from the server file
// live/vybed.json, so an H5 fix shows in the installed app without a
// new APK. urlFor must use whatever the live version currently is.
void main() {
  test('urlFor uses the current live h5Version', () {
    final String before = H5Urls.h5Version;
    addTearDown(() => H5Urls.h5Version = before);
    H5Urls.h5Version = '2099-01-01-9';
    expect(
      H5Urls.urlFor(H5Page.greedyGirl),
      contains('greedy-girl.html?v=2099-01-01-9'),
    );
    expect(
      H5Urls.urlFor(H5Page.lucky777),
      contains('lucky777.html?app='),
    );
    expect(H5Urls.urlFor(H5Page.lucky777), contains('&v=2099-01-01-9'));
  });
}
