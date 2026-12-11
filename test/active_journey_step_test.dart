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
          others: [Person(name: 'Zach', uid: 'zach')],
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

  group('who Messages texts on a journey', () {
    final me = Person(name: 'Ana', uid: 'me', digits: '2155550100', email: 'ana@example.com');
    final zach = Person(name: 'Zach', uid: 'zach', digits: '2155550199');

    test('a member of someone else\'s circle texts the owner, not themself', () {
      final family = Circle(name: 'Family', ownerId: 'zach', ownerName: 'Zach', members: [me]);
      final mine = Circle(name: 'Mine', ownerId: 'me', members: [zach]);
      final others = othersInCircle(family, [family, mine],
          me: 'me', myEmail: 'ana@example.com', myPhone: '+1 215-555-0100');
      expect(others.map((p) => p.uid), ['zach']);
      expect(others.single.digits, '2155550199');
    });

    test('the owner texts the members but not their own number', () {
      final family = Circle(
          name: 'Family',
          ownerId: 'me',
          members: [zach, Person(name: 'Ana phone', digits: '2155550100')]);
      final others = othersInCircle(family, [family], me: 'me', myPhone: '+1 215-555-0100');
      expect(others.map((p) => p.name), ['Zach']);
    });
  });
}
