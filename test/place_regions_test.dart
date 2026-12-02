import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:safecircle/features/live_map/domain/tracking.dart';
import 'package:safecircle/features/places/application/place_regions.dart';
import 'package:safecircle/features/places/presentation/always_location_banner.dart';
import 'package:safecircle/l10n/app_localizations.dart';

Place _place(String? id,
        {bool enabled = true, bool arrive = true, bool leave = true, List<String>? members}) =>
    Place(
      id: id,
      circleId: 'c',
      name: 'Home',
      lat: 1,
      lng: 2,
      enabled: enabled,
      notifyArrive: arrive,
      notifyLeave: leave,
      memberIds: members,
    );

void main() {
  test('watches enabled, saved places that apply to me', () {
    final watched = placesToWatch([
      _place('everyone'),
      _place('me', members: ['me', 'zach']),
      _place('only-zach', members: ['zach']),
      _place('off', enabled: false),
      _place('no-alerts', arrive: false, leave: false),
      _place(null),
    ], 'me');
    expect(watched.map((p) => p.id), ['everyone', 'me']);
  });

  testWidgets('the Always banner shows only while it is needed', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: AlwaysLocationBanner()),
    ));
    expect(find.textContaining('Always'), findsNothing);
    PlaceRegions.instance.needsAlways.value = true;
    await tester.pump();
    expect(find.text('Turn on “Always” location'), findsOneWidget);
    PlaceRegions.instance.needsAlways.value = false;
    await tester.pump();
    expect(find.textContaining('Always'), findsNothing);
  });
}
