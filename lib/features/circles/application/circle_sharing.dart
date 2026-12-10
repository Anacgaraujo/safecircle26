import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:safecircle/core/location/location_service.dart';
import 'package:safecircle/core/session/session.dart';
import 'package:safecircle/core/widgets/feather_icons.dart';
import 'package:safecircle/core/widgets/pin_prompt.dart';
import 'package:safecircle/core/widgets/sc_widgets.dart';
import 'package:safecircle/features/alerts/data/alert_repository.dart';
import 'package:safecircle/features/circles/data/circle_repository.dart';
import 'package:safecircle/features/circles/domain/circle.dart';
import 'package:safecircle/features/journeys/domain/pin_check.dart';
import 'package:safecircle/l10n/l10n.dart';

/// Circles "paused" with the panic PIN: this phone shows them as paused,
/// but the location keeps going to them and they were silently alerted.
/// Kept in memory only, like the decoy in LiveSharing, so nobody holding the
/// phone can find out.
class DecoyPausedCircles extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String id) => state = {...state, id};
  void remove(String id) => state = {...state}..remove(id);
}

final decoyPausedCirclesProvider =
    NotifierProvider<DecoyPausedCircles, Set<String>>(DecoyPausedCircles.new);

/// Whether this phone shows sharing as on for the circle [id]; null while
/// the choice is still loading.
final circleSharingOnProvider = Provider.autoDispose.family<bool?, String>((ref, id) {
  final paused = ref.watch(pausedCirclesProvider).value;
  if (paused == null) return null;
  return !paused.contains(id) && !ref.watch(decoyPausedCirclesProvider).contains(id);
});

/// Stops sharing my location with [circle] only. Like pausing all sharing,
/// it asks for the safety PIN when one is set; the panic PIN looks the same
/// here but keeps sharing and silently alerts everyone.
Future<void> pauseCircleSharing(BuildContext context, WidgetRef ref, Circle circle) async {
  final id = circle.id;
  if (id == null) return;
  final session = ref.read(sessionProvider);
  final hasPins = session.safetyPin.isNotEmpty || session.panicPin.isNotEmpty;
  final title = context.l10n.pauseCircleSharingQuestion(circle.name);
  final body = context.l10n.pauseCircleSharingBody;
  final PinResult? result;
  if (hasPins) {
    result = await askForPin(context, title: title, body: '$body ${context.l10n.enterPinToPause}');
  } else {
    final ok = await showScConfirm(
      context,
      title: title,
      body: body,
      confirmLabel: context.l10n.pause,
      icon: FeatherIcons.pause,
    );
    result = ok ? PinResult.safety : null;
  }
  if (result == null || result == PinResult.wrong || !context.mounted) return;
  if (result == PinResult.panic) {
    ref.read(decoyPausedCirclesProvider.notifier).add(id);
    final alerts = ref.read(alertRepositoryProvider);
    LocationService.instance
        .getCurrent()
        .then((loc) => alerts.fireAlert(type: 'panic', location: loc))
        .catchError((Object e) {
      debugPrint('[SafeCircle] duress alert: $e');
      return 0;
    });
  } else {
    try {
      await ref
          .read(circleRepositoryProvider)
          .setCircleSharing(id, on: false)
          // Offline the change applies on this phone at once and is sent later.
          .timeout(const Duration(seconds: 5), onTimeout: () {});
    } catch (e) {
      debugPrint('[SafeCircle] pause circle sharing: $e');
      if (context.mounted) showScToast(context, context.l10n.couldNotChangeSharing);
      return;
    }
  }
  if (context.mounted) showScToast(context, context.l10n.circleSharingPaused(circle.name));
}

/// Shares my location with [circle] again.
Future<void> resumeCircleSharing(BuildContext context, WidgetRef ref, Circle circle) async {
  final id = circle.id;
  if (id == null) return;
  ref.read(decoyPausedCirclesProvider.notifier).remove(id);
  try {
    await ref
          .read(circleRepositoryProvider)
          .setCircleSharing(id, on: true)
          // Offline the change applies on this phone at once and is sent later.
          .timeout(const Duration(seconds: 5), onTimeout: () {});
  } catch (e) {
    debugPrint('[SafeCircle] resume circle sharing: $e');
    if (context.mounted) showScToast(context, context.l10n.couldNotChangeSharing);
    return;
  }
  if (context.mounted) showScToast(context, context.l10n.circleSharingResumed(circle.name));
}
