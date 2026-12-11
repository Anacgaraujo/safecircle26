// Audit finding H6: the emergency number follows the phone's country
// instead of always being 911.
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/utils/emergency_number.dart';

void main() {
  test('each country the app ships for dials its own number', () {
    expect(emergencyNumberFor('US'), '911');
    expect(emergencyNumberFor('MX'), '911');
    expect(emergencyNumberFor('AR'), '911');
    expect(emergencyNumberFor('BR'), '190');
    expect(emergencyNumberFor('IN'), '112');
    expect(emergencyNumberFor('CN'), '110');
    expect(emergencyNumberFor('GB'), '999');
    expect(emergencyNumberFor('PT'), '112');
    expect(emergencyNumberFor('ES'), '112');
    expect(emergencyNumberFor('FR'), '112');
  });

  test('an unknown country falls back to 112', () {
    expect(emergencyNumberFor(null), '112');
    expect(emergencyNumberFor('ZZ'), '112');
    expect(emergencyNumberFor('br'), '190');
  });

  test('the region setting decides first, then the profile number', () {
    expect(emergencyCountry(locales: const [Locale('pt', 'BR')], profilePhone: '+1 (415) 555-2671'), 'BR');
    expect(emergencyCountry(locales: const [Locale('hi'), Locale('en', 'IN')], profilePhone: ''), 'IN');
    expect(emergencyCountry(locales: const [Locale('fr')], profilePhone: '+55 11 98765-4321'), 'BR');
  });

  test('without a region or a number with its country code, nothing is assumed', () {
    expect(emergencyCountry(locales: const [Locale('fr')], profilePhone: ''), isNull);
    expect(emergencyCountry(locales: const [Locale('fr')], profilePhone: '(415) 555-2671'), isNull);
    expect(emergencyCountry(locales: const [Locale('de')], profilePhone: '+49 30 1234567'), isNull);
    expect(emergencyNumberFor(emergencyCountry(locales: const [Locale('de')], profilePhone: '')), '112');
  });
}
