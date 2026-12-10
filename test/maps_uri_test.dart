import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/utils/actions.dart';

void main() {
  test('iPhones get an Apple Maps link, never geo:', () {
    final uris = mapsUris(40.7, -74.0, label: 'Main St & 5th', platform: TargetPlatform.iOS);
    expect(uris.first.host, 'maps.apple.com');
    expect(uris.first.queryParameters['ll'], '40.7,-74.0');
    expect(uris.first.queryParameters['q'], 'Main St & 5th');
    expect(uris.any((u) => u.scheme == 'geo'), isFalse);
    expect(uris.last.host, 'www.google.com');
  });

  test('Android gets geo: first, with a web fallback', () {
    final uris = mapsUris(40.7, -74.0, platform: TargetPlatform.android);
    expect(uris.first.scheme, 'geo');
    expect(uris.first.toString(), startsWith('geo:40.7,-74.0?q=40.7,-74.0('));
    expect(uris.last.host, 'www.google.com');
  });
}
