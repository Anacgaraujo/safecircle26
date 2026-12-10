import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart' hide Circle, Path;

import 'package:safecircle/core/location/location_service.dart';
import 'package:safecircle/core/location/place_search.dart';
import 'package:safecircle/core/theme/sc_theme.dart';
import 'package:safecircle/core/utils/formatters.dart';
import 'package:safecircle/core/widgets/feather_icons.dart';
import 'package:safecircle/core/widgets/sc_map.dart';
import 'package:safecircle/core/widgets/sc_tiles.dart';
import 'package:safecircle/core/widgets/sc_widgets.dart';
import 'package:safecircle/features/circles/data/circle_repository.dart';
import 'package:safecircle/features/circles/domain/circle.dart';
import 'package:safecircle/features/live_map/domain/tracking.dart';
import 'package:safecircle/features/places/application/place_service.dart';
import 'package:safecircle/features/places/presentation/place_icons.dart';
import 'package:safecircle/l10n/l10n.dart';

class PlaceSheet extends ConsumerStatefulWidget {
  const PlaceSheet({super.key, required this.circle, this.existing});

  /// The circle picked when the sheet opens; the user can choose another.
  final Circle circle;
  final Place? existing;

  @override
  ConsumerState<PlaceSheet> createState() => _PlaceSheetState();
}

class _PlaceSheetState extends ConsumerState<PlaceSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.existing?.name ?? '');
  late double _radius = widget.existing?.radiusM ?? 800 / 3.28084;
  late bool _arrive = widget.existing?.notifyArrive ?? true;
  late bool _leave = widget.existing?.notifyLeave ?? true;
  late String _icon = widget.existing?.icon ?? 'mapPin';
  late double? _lat = widget.existing?.lat;
  late double? _lng = widget.existing?.lng;
  late String _address = widget.existing?.address ?? '';
  late String? _circleId = widget.existing?.circleId ?? widget.circle.id;
  final TextEditingController _search = TextEditingController();
  List<PlaceSuggestion> _results = const [];
  bool _searching = false;
  bool _busy = false;
  bool _locating = false;
  Timer? _debounce;
  int _query = 0;

  @override
  void initState() {
    super.initState();
    if (_lat == null) _useCurrentLocation();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Looks the typed text up once the user pauses, like a maps app.
  void _onTyped(String text) {
    _debounce?.cancel();
    if (text.trim().length < 3) {
      _query++;
      setState(() {
        _results = const [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _lookUp(text));
  }

  Future<void> _lookUp(String text, {bool submitted = false}) async {
    final id = ++_query;
    setState(() => _searching = true);
    final found = await ref.read(placeSearchProvider).suggest(text,
        nearLat: _lat, nearLng: _lng, language: Localizations.localeOf(context).languageCode);
    // A newer keystroke has its own lookup running: drop this answer.
    if (!mounted || id != _query) return;
    setState(() {
      _searching = false;
      _results = found;
    });
    if (submitted && found.isEmpty) showScToast(context, context.l10n.addressNotFound);
  }

  void _submitted(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) return;
    if (_results.isNotEmpty) return _pick(_results.first);
    _lookUp(text, submitted: true);
  }

  void _pick(PlaceSuggestion s) {
    _debounce?.cancel();
    _query++;
    FocusScope.of(context).unfocus();
    setState(() {
      _lat = s.lat;
      _lng = s.lng;
      _address = s.label;
      _results = const [];
      _searching = false;
      _search.text = s.title;
      // "Lincoln High School" names itself; a bare street address doesn't.
      if (s.isPoi && _name.text.trim().isEmpty) _name.text = s.title;
    });
  }

  Circle _chosenCircle(List<Circle> circles) =>
      circles.where((c) => c.id == _circleId).firstOrNull ?? widget.circle;

  Future<void> _useCurrentLocation() async {
    setState(() => _locating = true);
    final loc = await LocationService.instance.getCurrent();
    if (!mounted) return;
    setState(() {
      _locating = false;
      if (loc != null) {
        _lat = loc.lat;
        _lng = loc.lng;
        _address = loc.label;
        _results = const [];
      }
    });
  }

  Future<void> _save() async {
    if (!_arrive && !_leave) {
      showScToast(context, context.l10n.pickOneAlert);
      return;
    }
    if (_lat == null || _lng == null) {
      showScToast(context, context.l10n.waitingForLocation);
      return;
    }
    setState(() => _busy = true);
    final name = _name.text.trim().isEmpty ? context.l10n.newPlace : _name.text.trim();
    final circle = _chosenCircle(ref.read(myCirclesProvider).value ?? const []);
    final place = widget.existing ??
        Place(circleId: circle.id ?? '', name: name, lat: _lat!, lng: _lng!);
    // Moving a place to another circle: watch everyone in the new one.
    if (place.circleId != (circle.id ?? '')) place.memberIds.clear();
    place
      ..circleId = circle.id ?? ''
      ..name = name
      ..icon = _icon
      ..lat = _lat!
      ..lng = _lng!
      ..radiusM = _radius
      ..notifyArrive = _arrive
      ..notifyLeave = _leave
      ..address = _address;
    try {
      await ref.read(placeServiceProvider).save(place, circle);
      if (!mounted) return;
      Navigator.of(context).pop();
      showScToast(context, context.l10n.placeAdded(name));
    } catch (e) {
      debugPrint('[SafeCircle] savePlace: $e');
      if (mounted) {
        setState(() => _busy = false);
        showScToast(context, context.l10n.couldNotSavePlace);
      }
    }
  }

  Future<void> _delete() async {
    final id = widget.existing?.id;
    if (id == null) return;
    final ok = await showScConfirm(
      context,
      title: context.l10n.deleteNamedQuestion(widget.existing!.name),
      body: context.l10n.deletePlaceBody,
      confirmLabel: context.l10n.deletePlace,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(placeServiceProvider).delete(id);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      debugPrint('[SafeCircle] deletePlace: $e');
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final circles = [
      for (final c in ref.watch(myCirclesProvider).value ?? const <Circle>[])
        if (c.id != null) c,
    ];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(
                      color: ScColors.borderDefault, borderRadius: BorderRadius.circular(3)),
                ),
              ),
              const SizedBox(height: 16),
              Text(widget.existing == null ? context.l10n.newPlace : context.l10n.editPlace,
                  style: ScText.sans(size: 20, weight: FontWeight.w800)),
              const SizedBox(height: 14),
              ScInput(
                label: context.l10n.name,
                placeholder: context.l10n.placeNameExample,
                controller: _name,
                leadingIcon: FeatherIcons.mapPin,
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  for (final k in placeIconKeys) ...[
                    ScPressable(
                      pressedScale: .94,
                      onTap: () => setState(() => _icon = k),
                      child: Container(
                        width: 44,
                        height: 44,
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: _icon == k ? ScColors.brandTint : ScColors.surfaceCard,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: _icon == k ? ScColors.brand : ScColors.borderDefault,
                              width: _icon == k ? 1.5 : 1),
                        ),
                        child: Icon(placeIcon(k),
                            size: 19,
                            color: _icon == k ? ScColors.brand : ScColors.textMuted),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              ScInput(
                label: context.l10n.placeAddress,
                placeholder: context.l10n.searchAddressHint,
                controller: _search,
                leadingIcon: FeatherIcons.search,
                keyboardType: TextInputType.streetAddress,
                textInputAction: TextInputAction.search,
                onChanged: _onTyped,
                onSubmitted: _submitted,
              ),
              if (_searching)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Center(
                      child: SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                ),
              if (_results.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  decoration: BoxDecoration(
                    color: ScColors.surfaceCard,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: ScShadows.card,
                  ),
                  child: Column(
                    children: [
                      for (final (i, r) in _results.indexed) ...[
                        if (i > 0) const Divider(height: 1, indent: 44, color: ScColors.borderDefault),
                        ScPressable(
                          pressedScale: .99,
                          onTap: () => _pick(r),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                            child: Row(children: [
                              Icon(r.isPoi ? FeatherIcons.mapPin : FeatherIcons.navigation,
                                  size: 16, color: ScColors.brand),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(r.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ScText.sans(
                                            size: 14.5,
                                            weight: FontWeight.w700,
                                            color: ScColors.textHeading)),
                                    if (r.subtitle.isNotEmpty)
                                      Text(r.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: ScText.sans(size: 12.5, color: ScColors.textMuted)),
                                  ],
                                ),
                              ),
                            ]),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: 150,
                  child: _lat == null
                      ? Container(
                          color: ScColors.surfaceSunken,
                          alignment: Alignment.center,
                          child: Text(_locating ? context.l10n.gettingLocation : context.l10n.noLocationYet,
                              style: ScText.sans(
                                  size: 13, weight: FontWeight.w600, color: ScColors.textMuted)),
                        )
                      : FlutterMap(
                          // Rebuilt when another spot is picked, to center on it.
                          key: ValueKey('$_lat,$_lng'),
                          options: MapOptions(
                            backgroundColor: kMapBackground,
                            minZoom: kMapMinZoom,
                            cameraConstraint: kWorldConstraint,
                            maxZoom: kMapMaxZoom,
                            initialCenter: LatLng(_lat!, _lng!),
                            initialZoom: 15,
                            interactionOptions:
                                const InteractionOptions(flags: InteractiveFlag.none),
                          ),
                          children: [
                            scTileLayer(),
                            CircleLayer(circles: [
                              CircleMarker(
                                point: LatLng(_lat!, _lng!),
                                radius: _radius,
                                useRadiusInMeter: true,
                                color: ScColors.brand.withValues(alpha: .14),
                                borderColor: ScColors.brand,
                                borderStrokeWidth: 2,
                              ),
                            ]),
                            MarkerLayer(markers: [
                              Marker(
                                point: LatLng(_lat!, _lng!),
                                width: 40,
                                height: 48,
                                alignment: Alignment.topCenter,
                                child: ScMapPinSmall(icon: placeIcon(_icon)),
                              ),
                            ]),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: ScButton(
                  label: context.l10n.useCurrentLocation,
                  variant: ScButtonVariant.link,
                  fullWidth: false,
                  onPressed: _useCurrentLocation,
                ),
              ),
              if (_address.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 6),
                  child: Text(_address,
                      style: ScText.sans(
                          size: 12.5, weight: FontWeight.w600, color: ScColors.textMuted)),
                ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(context.l10n.alertRadius,
                      style: ScText.sans(
                          size: 11,
                          weight: FontWeight.w700,
                          color: ScColors.textMuted,
                          spacing: 1)),
                  const Spacer(),
                  Text(scFeet(_radius),
                      style: ScText.mono(
                          size: 13, weight: FontWeight.w700, color: ScColors.brand)),
                ],
              ),
              Slider(
                value: (_radius * 3.28084).clamp(300.0, 3000.0),
                min: 300,
                max: 3000,
                divisions: 27,
                activeColor: ScColors.brand,
                onChanged: (ft) => setState(() => _radius = ft / 3.28084),
              ),
              Row(
                children: [
                  Expanded(
                    child: _RuleToggle(
                      label: context.l10n.arrives,
                      icon: FeatherIcons.logIn,
                      on: _arrive,
                      onTap: () => setState(() => _arrive = !_arrive),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _RuleToggle(
                      label: context.l10n.leaves,
                      icon: FeatherIcons.logOut,
                      on: _leave,
                      onTap: () => setState(() => _leave = !_leave),
                    ),
                  ),
                ],
              ),
              if (circles.length > 1) ...[
                const SizedBox(height: 16),
                Text(context.l10n.placeAlertsGoTo,
                    style: ScText.sans(
                        size: 11, weight: FontWeight.w700, color: ScColors.textMuted, spacing: 1)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in circles)
                      _CircleChoice(
                        label: c.name,
                        on: c.id == _chosenCircle(circles).id,
                        onTap: () => setState(() => _circleId = c.id),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              ScButton(label: context.l10n.savePlace, onPressed: _busy ? null : _save),
              if (widget.existing != null) ...[
                const SizedBox(height: 6),
                Center(
                  child: ScButton(
                    label: context.l10n.deletePlace,
                    variant: ScButtonVariant.link,
                    fullWidth: false,
                    onPressed: _busy ? null : _delete,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CircleChoice extends StatelessWidget {
  const _CircleChoice({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ScPressable(
      pressedScale: .98,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? ScColors.brandTint : ScColors.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: on ? ScColors.brand : ScColors.borderDefault, width: on ? 1.5 : 1),
        ),
        child: Text(label,
            style: ScText.sans(
                size: 14,
                weight: FontWeight.w700,
                color: on ? ScColors.brand : ScColors.textMuted)),
      ),
    );
  }
}

class _RuleToggle extends StatelessWidget {
  const _RuleToggle(
      {required this.label, required this.icon, required this.on, required this.onTap});
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ScPressable(
      pressedScale: .98,
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? ScColors.brandTint : ScColors.surfaceCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: on ? ScColors.brand : ScColors.borderDefault, width: on ? 1.5 : 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: on ? ScColors.brand : ScColors.textMuted),
            const SizedBox(width: 8),
            Text(label,
                style: ScText.sans(
                    size: 14,
                    weight: FontWeight.w700,
                    color: on ? ScColors.brand : ScColors.textMuted)),
          ],
        ),
      ),
    );
  }
}
