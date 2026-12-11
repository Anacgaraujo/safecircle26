// Audit finding H3: deleting an account only reports success once the
// server has deleted it, and checks the password first.
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:safecircle/features/auth/data/auth_repository.dart';

class _Auth extends Mock implements FirebaseAuth {}

class _User extends Mock implements User {}

class _Cred extends Mock implements UserCredential {}

void main() {
  late _Auth auth;
  late _User user;
  late List<String> calls;

  setUpAll(() => registerFallbackValue(EmailAuthProvider.credential(email: 'a', password: 'b')));

  setUp(() {
    auth = _Auth();
    user = _User();
    calls = [];
    when(() => auth.currentUser).thenReturn(user);
    when(() => user.reauthenticateWithCredential(any())).thenAnswer((_) async {
      calls.add('reauth');
      return _Cred();
    });
    when(() => user.getIdToken(true)).thenAnswer((_) async => 'token');
    when(() => auth.signOut()).thenAnswer((_) async => calls.add('signOut'));
  });

  AuthRepository repo(Future<void> Function() server) => AuthRepository(auth,
      beforeSignOut: () async => calls.add('stop'), deleteOnServer: server);

  test('checks the password, stops tracking, deletes on the server, then signs out', () async {
    await repo(() async => calls.add('server')).deleteAccount(email: 'ana@example.com', password: 'pw');
    expect(calls, ['reauth', 'stop', 'server', 'signOut']);
  });

  test('a wrong password deletes nothing', () async {
    when(() => user.reauthenticateWithCredential(any()))
        .thenThrow(FirebaseAuthException(code: 'wrong-password'));
    await expectLater(
        repo(() async => calls.add('server')).deleteAccount(email: 'a@b.c', password: 'x'),
        throwsA(isA<FirebaseAuthException>()));
    expect(calls, isEmpty);
  });

  test('a server failure is reported and keeps the person signed in to retry', () async {
    await expectLater(
        repo(() async => throw FirebaseFunctionsException(code: 'internal', message: 'x'))
            .deleteAccount(email: 'a@b.c', password: 'pw'),
        throwsA(isA<AccountDeletionException>()));
    expect(calls, isNot(contains('signOut')));
  });

  test('a stale sign-in asks to sign in again', () async {
    await expectLater(
        repo(() async =>
                throw FirebaseFunctionsException(code: 'failed-precondition', message: 'x'))
            .deleteAccount(email: 'a@b.c', password: 'pw'),
        throwsA(isA<FirebaseAuthException>()
            .having((e) => e.code, 'code', 'requires-recent-login')));
  });
}
