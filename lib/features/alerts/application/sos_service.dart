import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:safecircle/core/location/location_service.dart';
import 'package:safecircle/features/alerts/data/alert_repository.dart';

final sosServiceProvider = Provider<SosService>((ref) => SosService(
      ref.watch(alertRepositoryProvider),
      locate: LocationService.instance.getCurrent,
      locateQuickly: LocationService.instance.getLastKnown,
    ));

class SosService {
  SosService(this._alerts, {required this.locate, Future<ScLocation?> Function()? locateQuickly})
      : locateQuickly = locateQuickly ?? (() async => null);

  final AlertRepository _alerts;
  final Future<ScLocation?> Function() locate;
  final Future<ScLocation?> Function() locateQuickly;

  Future<ScLocation?> currentPosition() => locate();

  /// Sends the SOS straight away with the phone's last known position (no
  /// waiting for GPS or the network), then [onLocation] once a fresh
  /// position is found and added to the alert.
  Future<SentAlert> send({void Function(ScLocation)? onLocation}) async {
    ScLocation? quick;
    try {
      quick = await locateQuickly().timeout(const Duration(seconds: 1));
    } catch (_) {}
    final sent = await _alerts.startAlert(type: 'sos', location: quick);
    unawaited(() async {
      final fresh = await locate();
      if (fresh == null) return;
      onLocation?.call(fresh);
      try {
        await _alerts.updateAlertLocation(sent.id, fresh);
      } catch (_) {}
    }());
    return sent;
  }

  Future<void> cancel() => _alerts.resolveMyAlerts(types: const {'sos'});

  Future<void> setResolved(String alertId, bool resolved) =>
      _alerts.resolveAlert(alertId, resolved: resolved);
}
