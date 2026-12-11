import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:safecircle/core/session/session.dart';
import 'package:safecircle/core/utils/phone.dart';

/// Emergency numbers by country (ISO 3166 code). The app used to dial 911
/// everywhere (audit H6). Where police and ambulance differ, police: it is
/// the line for someone in danger.
const kEmergencyNumbers = <String, String>{
  // North and South America
  'US': '911', 'CA': '911', 'MX': '911', 'AR': '911', 'PR': '911',
  'CO': '123', 'CL': '133', 'PE': '105',
  'BR': '190',
  // Europe: 112 everywhere in the EU; the UK also answers 999 and 112.
  'GB': '999', 'IE': '112',
  // Asia and Oceania
  'IN': '112', 'CN': '110', 'HK': '999', 'TW': '110', 'JP': '110', 'KR': '112',
  'PH': '911', 'SG': '999', 'MY': '999', 'TH': '191', 'ID': '112',
  'AU': '000', 'NZ': '111',
  // Africa and the Middle East
  'ZA': '10111', 'NG': '112', 'KE': '999', 'EG': '122', 'AE': '999', 'SA': '911', 'IL': '100',
};

/// The number most mobile networks route to emergency services: the fallback
/// when the country is unknown.
const kFallbackEmergencyNumber = '112';

String emergencyNumberFor(String? country) =>
    kEmergencyNumbers[(country ?? '').toUpperCase()] ?? kFallbackEmergencyNumber;

/// The country to dial for: the phone's region setting first, then the
/// country of the number on the profile. Null if neither says.
String? emergencyCountry({required List<Locale> locales, required String profilePhone}) {
  for (final l in locales) {
    final c = l.countryCode;
    if (c != null && c.length == 2) return c.toUpperCase();
  }
  // Only a number written with a known country code says where it is from.
  final dial = RegExp(r'^\(?(\+\d{1,3})\)?\s').firstMatch(profilePhone.trim())?.group(1);
  for (final c in kCountries) {
    if (c.dial == dial) return c.code;
  }
  return null;
}

/// The emergency number for where this phone is set up.
String emergencyNumber() => emergencyNumberFor(emergencyCountry(
      locales: PlatformDispatcher.instance.locales,
      profilePhone: Session.instance.userPhone,
    ));
