import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:safecircle/core/session/session.dart';
import 'package:safecircle/features/activity/data/activity_repository.dart';
import 'package:safecircle/features/circles/data/circle_repository.dart';
import 'package:safecircle/features/live_map/data/status_repository.dart';
import 'package:safecircle/features/live_map/domain/tracking.dart';
import 'package:safecircle/features/places/data/place_repository.dart';

/// The places whose arrive/leave alerts this person's phone reports. A
/// place belonging to a circle in [pausedCircles] is left out: the person
/// stopped sharing their location with that circle.
List<Place> placesToWatch(Iterable<Place> places, String me,
        {Set<String> pausedCircles = const {}}) =>
    [
      for (final p in places)
        if (p.id != null &&
            p.enabled &&
            (p.notifyArrive || p.notifyLeave) &&
            (p.memberIds.isEmpty || p.memberIds.contains(me)) &&
            !pausedCircles.contains(p.circleId))
          p,
    ];

/// Arrive/leave alerts on iOS through the system's region monitoring
/// (ios/Runner/AppDelegate.swift), so they still fire when the app is closed:
/// iOS relaunches it in the background on a crossing, and this writes the
/// activity event that pushes the circle (functions/push.js pushPlaceEvent).
///
/// While iOS is watching ([watching]), the in-app tracker leaves arrive/leave
/// events to this, so each crossing is reported once. Like on Android, where
/// the location service does this, nothing is watched while the person has
/// paused sharing.
class PlaceRegions {
  PlaceRegions._();
  static final PlaceRegions instance = PlaceRegions._();

  static const _channel = MethodChannel('safecircle/place_regions');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// iOS is monitoring the places (it has "Always" location permission).
  bool get watching => _watching;
  bool _watching = false;
  set watching(bool on) {
    _watching = on;
    needsAlways.value = _lastSync.isNotEmpty && !on;
  }

  /// There are places to watch but no "Always" location permission, so their
  /// alerts only work while the app is running (AlwaysLocationBanner).
  final needsAlways = ValueNotifier<bool>(false);

  StreamSubscription<User?>? _authSub;
  StreamSubscription<List<Place>>? _placesSub;
  StreamSubscription<bool>? _sharingSub;
  StreamSubscription<Set<String>>? _pausedSub;
  List<Map<String, Object>> _lastSync = const [];
  Future<void>? _draining;
  bool _drainAgain = false;

  /// Call once from main(), after Firebase is initialized.
  Future<void> init() async {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'crossed':
          unawaited(_drain());
        case 'authorizationChanged':
          watching = call.arguments == true;
      }
      return null;
    });
    _authSub = FirebaseAuth.instance.authStateChanges().listen(_onUser);
    unawaited(_drain());
  }

  void _onUser(User? user) {
    _placesSub?.cancel();
    _sharingSub?.cancel();
    _pausedSub?.cancel();
    _placesSub = null;
    _sharingSub = null;
    _pausedSub = null;
    if (user == null) {
      unawaited(_sync(const []));
      return;
    }
    final db = FirebaseFirestore.instance;
    List<Place>? places;
    bool? sharing;
    Set<String>? paused;
    void update() {
      if (places == null || sharing == null || paused == null) return;
      unawaited(_sync(
          sharing! ? placesToWatch(places!, user.uid, pausedCircles: paused!) : const []));
    }

    _placesSub = PlaceRepository(db, currentUid: () => user.uid).placesStream().listen(
      (all) {
        places = all;
        update();
      },
      onError: (e) => debugPrint('[SafeCircle] place regions: $e'),
    );
    _sharingSub = StatusRepository(db, currentUid: () => user.uid)
        .statusOf(user.uid)
        .map((s) => s?.sharing ?? true)
        .distinct()
        .listen(
      (on) {
        sharing = on;
        update();
      },
      onError: (e) => debugPrint('[SafeCircle] place regions sharing: $e'),
    );
    _pausedSub = CircleRepository(db, currentUid: () => user.uid).pausedCirclesStream().listen(
      (ids) {
        paused = ids;
        update();
      },
      onError: (e) => debugPrint('[SafeCircle] place regions paused circles: $e'),
    );
  }

  Future<void> _sync(List<Place> places) async {
    final next = [
      for (final p in places)
        {
          'id': p.id!,
          'lat': p.lat,
          'lng': p.lng,
          'radius': p.radiusM,
          'arrive': p.notifyArrive,
          'leave': p.notifyLeave,
        },
    ];
    if (listEquals(next.map((m) => m.toString()).toList(),
        _lastSync.map((m) => m.toString()).toList())) {
      return;
    }
    _lastSync = next;
    try {
      watching = await _channel.invokeMethod<bool>('sync', {'places': next}) ?? false;
    } catch (e) {
      debugPrint('[SafeCircle] place regions sync: $e');
    }
  }

  /// Writes an activity event for every crossing iOS queued.
  Future<void> _drain() {
    if (_draining != null) {
      _drainAgain = true;
      return _draining!;
    }
    return _draining = () async {
      try {
        do {
          _drainAgain = false;
          await _report();
        } while (_drainAgain);
      } catch (e) {
        debugPrint('[SafeCircle] place crossings: $e');
      } finally {
        _draining = null;
        try {
          await _channel.invokeMethod('finished');
        } catch (_) {}
      }
    }();
  }

  Future<void> _report() async {
    final raw = await _channel.invokeListMethod<Map>('takeCrossings') ?? const [];
    if (raw.isEmpty) return;
    final user = FirebaseAuth.instance.currentUser ??
        await FirebaseAuth.instance
            .authStateChanges()
            .first
            .timeout(const Duration(seconds: 10), onTimeout: () => null);
    if (user == null) return;

    final db = FirebaseFirestore.instance;
    String uid() => user.uid;
    // Paused since iOS queued the crossing.
    final status = await StatusRepository(db, currentUid: uid).myStatus();
    if (status != null && !status.sharing) return;
    // Circles paused since iOS queued the crossing get no alert.
    final paused = await CircleRepository(db, currentUid: uid).pausedCircles();
    final mine = {
      for (final p in placesToWatch(
          await PlaceRepository(db, currentUid: uid).getPlaces(), user.uid,
          pausedCircles: paused))
        p.id!: p,
    };
    final session = Session.instance.uid == user.uid && Session.instance.userName.isNotEmpty
        ? Session.instance
        : (Session()
          ..uid = user.uid
          ..userName = await _name(db, user));
    final activity = ActivityRepository(db, currentUid: uid, session: session);
    List<String>? peers;

    for (final c in raw) {
      final place = mine[c['id']];
      final inside = c['inside'] == true;
      if (place == null) continue;
      if (inside ? !place.notifyArrive : !place.notifyLeave) continue;
      final viewers = place.viewerIds.isNotEmpty
          ? place.viewerIds
          : (peers ??= await CircleRepository(db, currentUid: uid).circlePeers());
      await activity
          .logActivity(
            type: inside ? 'arrive' : 'leave',
            viewerIds: viewers,
            placeName: place.name,
            placeId: place.id,
          )
          // Offline: Firestore keeps the write and sends it later.
          .timeout(const Duration(seconds: 15), onTimeout: () {});
    }
  }

  Future<String> _name(FirebaseFirestore db, User user) async {
    try {
      final doc = await db.doc('users/${user.uid}').get();
      final name = doc.data()?['name'] as String?;
      if (name != null && name.isNotEmpty) return name;
    } catch (_) {}
    return user.email?.split('@').first ?? 'Me';
  }

  @visibleForTesting
  Future<void> dispose() async {
    await _authSub?.cancel();
    await _placesSub?.cancel();
    await _sharingSub?.cancel();
    await _pausedSub?.cancel();
  }
}
