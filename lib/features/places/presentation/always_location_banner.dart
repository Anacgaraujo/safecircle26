import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import 'package:safecircle/core/theme/sc_theme.dart';
import 'package:safecircle/core/widgets/feather_icons.dart';
import 'package:safecircle/features/places/application/place_regions.dart';
import 'package:safecircle/l10n/l10n.dart';

/// Hidden for the rest of this launch once closed on the map.
bool _dismissed = false;

/// iPhone only: asks for "Always" location when the person has places whose
/// alerts would otherwise stop once the app is closed. Tapping opens Settings;
/// it disappears on its own once Always is on.
class AlwaysLocationBanner extends StatefulWidget {
  const AlwaysLocationBanner({super.key, this.dismissible = false});

  /// Shows a close button (the map); the Places screen keeps it.
  final bool dismissible;

  @override
  State<AlwaysLocationBanner> createState() => _AlwaysLocationBannerState();
}

class _AlwaysLocationBannerState extends State<AlwaysLocationBanner> {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: PlaceRegions.instance.needsAlways,
      builder: (context, needed, _) {
        if (!needed || (widget.dismissible && _dismissed)) return const SizedBox.shrink();
        return Semantics(
          button: true,
          child: Material(
            color: ScColors.amber100,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: openAppSettings,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(FeatherIcons.mapPin, size: 18, color: ScColors.amber800),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(context.l10n.alwaysLocationTitle,
                              style: ScText.sans(
                                  size: 14, weight: FontWeight.w700, color: ScColors.amber800)),
                          const SizedBox(height: 3),
                          Text(context.l10n.alwaysLocationBody,
                              style: ScText.sans(
                                  size: 12.5,
                                  weight: FontWeight.w500,
                                  color: ScColors.amber800,
                                  height: 17)),
                        ],
                      ),
                    ),
                    if (widget.dismissible)
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                        icon: const Icon(FeatherIcons.x, size: 16, color: ScColors.amber800),
                        onPressed: () => setState(() => _dismissed = true),
                      )
                    else
                      const SizedBox(width: 6),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
