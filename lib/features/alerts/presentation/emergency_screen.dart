import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:safecircle/core/location/location_service.dart';
import 'package:safecircle/core/theme/sc_theme.dart';
import 'package:safecircle/core/utils/formatters.dart';
import 'package:safecircle/core/widgets/sc_widgets.dart';
import 'package:safecircle/features/alerts/application/sos_service.dart';
import 'package:safecircle/features/alerts/data/alert_repository.dart';
import 'package:safecircle/features/alerts/domain/safety_alert.dart';
import 'package:safecircle/features/alerts/presentation/widgets/alert_sent_view.dart';
import 'package:safecircle/features/alerts/presentation/widgets/sos_view.dart';
import 'package:safecircle/l10n/l10n.dart';

class EmergencyScreen extends ConsumerStatefulWidget {
  const EmergencyScreen({super.key, this.holdSeconds = 1.5});
  final double holdSeconds;

  @override
  ConsumerState<EmergencyScreen> createState() => _EmergencyScreenState();
}

class _EmergencyScreenState extends ConsumerState<EmergencyScreen>
    with SingleTickerProviderStateMixin {
  bool sent = false;
  // Written on the phone but not yet confirmed by the server.
  bool sending = false;
  // Still not confirmed after a few seconds: probably offline.
  bool stalled = false;
  Timer? _stallTimer;
  String sentAt = '';
  ScLocation? location;
  int reached = 0;

  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: (widget.holdSeconds * 1000).round()),
  )..addStatusListener((status) {
      if (status == AnimationStatus.completed) _fire();
    });

  @override
  void initState() {
    super.initState();
    ref.listenManual(myOpenSosProvider, (_, next) {
      if (next.hasError) debugPrint('[SafeCircle] open sos stream: ${next.error}');
      final open = next.value;
      if (open != null) Future.microtask(() => _syncOpenSos(open));
    }, fireImmediately: true);
  }

  void _syncOpenSos(List<SafetyAlert> open) {
    if (!mounted) return;
    if (open.isNotEmpty && !sent) {
      final a = open.first;
      setState(() {
        sent = true;
        sentAt = a.timeText;
        reached = a.watcherCount;
        location = (a.lat != null && a.lng != null)
            ? ScLocation(lat: a.lat!, lng: a.lng!, label: a.location)
            : null;
      });
    } else if (open.isNotEmpty) {
      // The server adds everyone the sender is connected to after it lands.
      final n = open.first.watcherCount;
      if (n != reached) setState(() => reached = n);
    } else if (open.isEmpty && sent) {
      setState(() => sent = false);
    }
  }

  @override
  void dispose() {
    _stallTimer?.cancel();
    _hold.dispose();
    super.dispose();
  }

  void _beginHold() => _hold.forward(from: 0);

  void _endHold() {
    if (_hold.status != AnimationStatus.completed) _hold.value = 0;
  }

  /// For screen readers and switch access, which can't press and hold: one
  /// activation opens a confirmation, so an accidental one doesn't send.
  Future<void> _confirmAndFire() async {
    final l = context.l10n;
    final send = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l.sosConfirmTitle),
        content: Text(l.sosConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l.cancel),
          ),
          FilledButton(
            key: const ValueKey('confirmSos'),
            style: FilledButton.styleFrom(backgroundColor: ScColors.red500),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l.sosConfirmSend),
          ),
        ],
      ),
    );
    if (send == true && mounted && !sent) await _fire();
  }

  /// Writes the SOS at once and shows "Sending…" until the server has it.
  /// If that takes more than a few seconds (offline), says so and points to
  /// texting the emergency contacts from the phone; the alert still goes
  /// out by itself once the connection is back.
  Future<void> _fire() async {
    final sos = ref.read(sosServiceProvider);
    setState(() {
      sentAt = scClock(DateTime.now());
      sent = true;
      sending = true;
      stalled = false;
      _hold.value = 0;
    });
    _stallTimer?.cancel();
    _stallTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && sending) setState(() => stalled = true);
    });
    try {
      final alert = await sos.send(onLocation: (loc) {
        if (mounted) setState(() => location = loc);
      });
      await alert.delivered;
      _stallTimer?.cancel();
      if (mounted) setState(() => sending = stalled = false);
    } catch (e) {
      debugPrint('[SafeCircle] fireSos: $e');
      _stallTimer?.cancel();
      if (mounted) {
        setState(() => sent = sending = stalled = false);
        showScToast(context, context.l10n.couldNotSendAlert);
      }
    }
  }

  void _cancel() {
    ref.read(sosServiceProvider).cancel();
    _stallTimer?.cancel();
    setState(() => sent = sending = stalled = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 340),
      switchInCurve: ScMotion.easeOut,
      child: sent
          ? AlertSentView(
              key: const ValueKey('sent'),
              sentAt: sentAt,
              location: location,
              reached: reached,
              sending: sending,
              stalled: stalled,
              onCancel: _cancel,
            )
          : SosView(
              key: const ValueKey('sos'),
              hold: _hold,
              onHoldStart: _beginHold,
              onHoldEnd: _endHold,
              onActivate: _confirmAndFire,
            ),
    );
  }
}
