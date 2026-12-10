import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/session/session.dart';
import 'package:safecircle/features/circles/data/circle_repository.dart';
import 'package:safecircle/features/circles/domain/circle.dart';
import 'package:safecircle/features/circles/presentation/circle_detail_screen.dart';
import 'package:safecircle/features/live_map/domain/tracking.dart';
import 'package:safecircle/features/places/application/place_regions.dart';

Circle _circle(String id, List<String> memberIds, {String owner = 'olga'}) =>
    Circle(id: id, name: id, ownerId: owner, memberIds: memberIds);

void main() {
  group('who sees my location', () {
    final family = _circle('family', ['me', 'mom', 'dad']);
    final books = _circle('books', ['me', 'mom', 'zoe']);

    test('everyone in my circles, and me', () {
      expect(sharingViewers([family, books], const {}, 'me'), ['dad', 'me', 'mom', 'zoe']);
    });

    test('a paused circle stops seeing me; the other circles keep seeing me', () {
      expect(sharingViewers([family, books], {'books'}, 'me'), ['dad', 'me', 'mom']);
    });

    test('someone also in a shared circle still sees me', () {
      expect(sharingViewers([family, books], {'family'}, 'me'), ['me', 'mom', 'zoe']);
    });

    test('with every circle paused, only I do', () {
      expect(sharingViewers([family, books], {'family', 'books'}, 'me'), ['me']);
    });
  });

  group('per-circle sharing choices', () {
    late FakeFirebaseFirestore db;
    CircleRepository repo() => CircleRepository(db, currentUid: () => 'me');

    setUp(() async {
      db = FakeFirebaseFirestore();
      await db.doc('circles/family').set({'name': 'Family', 'ownerId': 'me', 'memberIds': ['me', 'mom']});
      await db.doc('circles/books').set({'name': 'Books', 'ownerId': 'zoe', 'memberIds': ['zoe', 'me']});
    });

    test('start with sharing on for every circle', () async {
      expect(await repo().pausedCircles(), isEmpty);
      expect((await repo().circlePeers())..sort(), ['me', 'mom', 'zoe']);
    });

    test('pausing one circle leaves the others sharing, and can be undone', () async {
      await repo().setCircleSharing('books', on: false);
      expect(await repo().pausedCircles(), {'books'});
      expect((await repo().circlePeers())..sort(), ['me', 'mom']);

      await repo().setCircleSharing('books', on: true);
      expect(await repo().pausedCircles(), isEmpty);
      expect((await repo().circlePeers())..sort(), ['me', 'mom', 'zoe']);
    });

    test('the choice is private to me', () async {
      await repo().setCircleSharing('books', on: false);
      final doc = await db.doc('users/me/private/sharing').get();
      expect(doc.data()!['pausedCircles'], ['books']);
    });

    test('leaving a circle forgets its pause, so rejoining starts sharing', () async {
      await repo().setCircleSharing('books', on: false);
      await repo().leaveCircle('books');
      expect(await repo().pausedCircles(), isEmpty);
    });

    test('the stream reports changes', () async {
      final seen = <Set<String>>[];
      final sub = repo().pausedCirclesStream().listen(seen.add);
      await Future<void>.delayed(Duration.zero);
      await repo().setCircleSharing('family', on: false);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen.first, isEmpty);
      expect(seen.last, {'family'});
    });
  });

  test('places of a paused circle send no arrive/leave alerts', () {
    Place place(String id, String circleId) => Place(
          id: id,
          circleId: circleId,
          name: id,
          lat: 1,
          lng: 2,
          enabled: true,
          notifyArrive: true,
          notifyLeave: true,
        );
    final watched = placesToWatch([place('home', 'family'), place('library', 'books')], 'me',
        pausedCircles: {'books'});
    expect(watched.map((p) => p.id), ['home']);
  });

  testWidgets('the circle screen pauses and resumes sharing with that circle only', (tester) async {
    final db = FakeFirebaseFirestore();
    Session.instance.setProfile(uid: 'me', name: 'Me Person', email: 'me@example.com');
    Session.instance.setPins(safety: '', panic: '');
    final books = Circle(id: 'books', name: 'Books', ownerId: 'zoe', ownerName: 'Zoe', memberIds: ['zoe', 'me']);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        circleRepositoryProvider.overrideWithValue(CircleRepository(db, currentUid: () => 'me')),
        myCirclesProvider.overrideWith((ref) => Stream.value([books])),
      ],
      child: MaterialApp(home: CircleDetailScreen(circle: books)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Share my location'), findsOneWidget);
    expect(find.text('People in this circle see where you are.'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Stop sharing with Books?'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();

    expect((await db.doc('users/me/private/sharing').get()).data()!['pausedCircles'], ['books']);
    expect(find.textContaining('Paused for this circle.'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect((await db.doc('users/me/private/sharing').get()).data()!['pausedCircles'], isEmpty);
    expect(find.text('People in this circle see where you are.'), findsOneWidget);
    // Let the confirmation toast time out.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}
