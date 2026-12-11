import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:safecircle/core/data/firestore_repository.dart';
import 'package:safecircle/core/location/location_service.dart';
import 'package:safecircle/core/session/session.dart';
import 'package:safecircle/core/utils/formatters.dart';
import 'package:safecircle/features/alerts/domain/safety_alert.dart';
import 'package:safecircle/features/contacts/data/contacts_repository.dart';

final alertRepositoryProvider = Provider<AlertRepository>((ref) => AlertRepository(
      ref.watch(firestoreProvider),
      session: ref.watch(sessionProvider),
      contacts: ref.watch(contactsRepositoryProvider),
    ));

final incomingAlertsProvider = StreamProvider.autoDispose<List<SafetyAlert>>(
    (ref) => ref.watch(alertRepositoryProvider).incomingAlertsStream());

final myOpenSosProvider = StreamProvider.autoDispose<List<SafetyAlert>>(
    (ref) => ref.watch(alertRepositoryProvider).myOpenSosStream());

/// An alert that was written on the phone. [delivered] completes when the
/// server has it (it waits while offline) and fails if it was refused.
class SentAlert {
  SentAlert(this.id, this.delivered);
  final String id;
  final Future<void> delivered;
}

class AlertRepository extends FirestoreRepository {
  AlertRepository(super.db, {required this.contacts, super.currentUid, super.session});

  final ContactsRepository contacts;

  /// Writes the alert at once and returns without waiting for the network:
  /// the write is queued while offline and [SentAlert.delivered] completes
  /// when the server has it. People to alert come from what is already on
  /// the phone; the server adds everyone the sender is connected to
  /// (pushAlert), so nothing waits on queries here.
  Future<SentAlert> startAlert({required String type, ScLocation? location, String detail = ''}) async {
    final watchers = <String>{};
    try {
      final circles = await db
          .collection('circles')
          .where('memberIds', arrayContains: uid)
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(seconds: 1));
      for (final d in circles.docs) {
        watchers.addAll(((d.data()['memberIds'] ?? []) as List).cast<String>());
      }
    } catch (_) {}
    watchers.remove(uid);

    final ref = db.collection('alerts').doc();
    final delivered = ref.set({
      'fromUid': uid,
      'fromName': session.userName,
      'fromPhone': session.userPhone,
      'type': type,
      'detail': detail,
      'watcherIds': watchers.toList(),
      'location': location?.label ?? '',
      if (location != null) ...{'lat': location.lat, 'lng': location.lng},
      'resolved': false,
      'timeLabel': scClockEn(DateTime.now()),
      'createdAt': FieldValue.serverTimestamp(),
    });
    return SentAlert(ref.id, delivered);
  }

  /// Writes the alert and waits until the server has it.
  Future<void> fireAlert({required String type, ScLocation? location, String detail = ''}) async =>
      (await startAlert(type: type, location: location, detail: detail)).delivered;

  /// A better position found after the alert went out.
  Future<void> updateAlertLocation(String id, ScLocation location) =>
      db.collection('alerts').doc(id).update({
        'location': location.label,
        'lat': location.lat,
        'lng': location.lng,
      });

  Future<void> resolveMyAlerts({Set<String> types = const {'sos'}}) async {
    final q = await db
        .collection('alerts')
        .where('fromUid', isEqualTo: uid)
        .where('resolved', isEqualTo: false)
        .get();
    for (final d in q.docs) {
      if (types.contains(d.data()['type'])) {
        await d.reference.update({'resolved': true});
      }
    }
  }

  Future<void> resolveAlert(String id, {required bool resolved}) =>
      db.collection('alerts').doc(id).update({'resolved': resolved});

  Stream<List<SafetyAlert>> myOpenSosStream() => db
      .collection('alerts')
      .where('fromUid', isEqualTo: uid)
      .where('resolved', isEqualTo: false)
      .snapshots()
      .map((s) => s.docs
          .map((d) => SafetyAlert.fromMap(d.data(), d.id))
          .where((a) => a.type == 'sos')
          .toList());

  Stream<List<SafetyAlert>> incomingAlertsStream() => db
      .collection('alerts')
      .where('watcherIds', arrayContains: uid)
      .where('resolved', isEqualTo: false)
      .snapshots()
      .map((s) => s.docs.map((d) => SafetyAlert.fromMap(d.data(), d.id)).toList());
}
