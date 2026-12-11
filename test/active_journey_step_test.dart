import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/features/circles/domain/circle.dart';
import 'package:safecircle/features/journeys/domain/journey.dart';
import 'package:safecircle/features/journeys/presentation/journey_flow/active_journey_step.dart';
import 'package:safecircle/l10n/app_localizations.dart';

void main() {
  testWidgets('an active journey can be left and has an SOS button', (tester) async {
    var backs = 0;
    var sos = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ActiveJourneyStep(
          circle: Circle(name: 'Family'),
          checkIns: [CheckIn(label: 'Arrive', date: 'Today', time: '9:00 PM')],
          location: null,
          now: DateTime.now(),
          onConfirm: (_) {},
          onFinish: () {},
          onBack: () => backs++,
          onSos: () => sos++,
        ),
      ),
    ));

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.tap(find.text('SOS'));
    expect(backs, 1);
    expect(sos, 1);
  });
}
