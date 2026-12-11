import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:safecircle/core/notifications/push_service.dart';
import 'package:safecircle/features/membership/data/membership_store.dart';
import 'package:safecircle/features/journeys/data/journey_monitor.dart';
import 'package:safecircle/features/live_map/data/tracking_service.dart';

final firebaseAuthProvider = Provider<FirebaseAuth>((ref) => FirebaseAuth.instance);

final authRepositoryProvider = Provider<AuthRepository>((ref) => AuthRepository(
      ref.watch(firebaseAuthProvider),
      beforeSignOut: () async {
        JourneyMonitor.instance.stop();
        await PushService.instance.unregister();
        await RevenueCatMembershipStore.instance.signOut();
        await TrackingService.instance.stop(markPaused: false);
      },
    ));

final authStateProvider = StreamProvider<User?>(
  (ref) => ref.watch(authRepositoryProvider).authStateChanges,
  retry: (_, __) => null,
);

/// The account could not be (fully) deleted on the server. Still signed in,
/// so the person can try again, which finishes the job.
class AccountDeletionException implements Exception {
  const AccountDeletionException();
}

class AuthRepository {
  AuthRepository(this._auth,
      {Future<void> Function()? beforeSignOut, Future<void> Function()? deleteOnServer})
      : _beforeSignOut = beforeSignOut,
        _deleteOnServer = deleteOnServer ?? _callDeleteAccount;

  final FirebaseAuth _auth;
  final Future<void> Function()? _beforeSignOut;
  final Future<void> Function() _deleteOnServer;

  static Future<void> _callDeleteAccount() => FirebaseFunctions.instance
      .httpsCallable('deleteAccount', options: HttpsCallableOptions(timeout: const Duration(minutes: 5)))
      .call<void>();

  User? get currentUser => _auth.currentUser;
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  Future<User> register(String email, String password) async {
    final cred = await _auth.createUserWithEmailAndPassword(
      email: _normalize(email),
      password: password,
    );
    return cred.user!;
  }

  Future<User> login(String email, String password) async {
    final cred = await _auth.signInWithEmailAndPassword(
      email: _normalize(email),
      password: password,
    );
    return cred.user!;
  }

  Future<void> sendPasswordReset(String email) =>
      _auth.sendPasswordResetEmail(email: _normalize(email));

  Future<void> changeEmail({
    required String currentEmail,
    required String password,
    required String newEmail,
  }) async {
    final user = await _reauthenticate(currentEmail, password);
    await user.verifyBeforeUpdateEmail(_normalize(newEmail));
  }

  Future<void> changePassword({
    required String email,
    required String currentPassword,
    required String newPassword,
  }) async {
    final user = await _reauthenticate(email, currentPassword);
    await user.updatePassword(newPassword);
  }

  Future<void> logout() async {
    await _beforeSignOut?.call();
    await _auth.signOut();
  }

  /// Deletes the account and everything stored for it (the deleteAccount
  /// function), then signs out. Checks [password] first: the server only
  /// deletes for a sign-in made in the last few minutes. Throws, and stays
  /// signed in, unless everything was deleted.
  Future<void> deleteAccount({required String email, required String password}) async {
    final user = await _reauthenticate(email, password);
    await user.getIdToken(true);
    // Stop tracking and pushes first, so nothing is written back afterwards.
    try {
      await _beforeSignOut?.call();
    } catch (_) {}
    try {
      await _deleteOnServer();
    } on FirebaseFunctionsException catch (e) {
      if (e.code == 'failed-precondition') {
        throw FirebaseAuthException(code: 'requires-recent-login');
      }
      throw const AccountDeletionException();
    }
    await _auth.signOut();
  }

  Future<User> _reauthenticate(String email, String password) async {
    final user = _auth.currentUser;
    if (user == null) throw FirebaseAuthException(code: 'requires-recent-login');
    await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password));
    return user;
  }

  static String _normalize(String email) => email.trim().toLowerCase();
}
