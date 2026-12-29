import 'package:flutter/material.dart';

/// Banner shown over the map while the user picks where a My Camp goes.
/// The spot is the map centre, marked by [MyCampPickCrosshair]; nothing is
/// saved until the editor's Save Camp.
class MyCampPickBanner extends StatelessWidget {
  /// True when moving an existing camp (or one being edited) rather than
  /// adding a new one.
  final bool moving;
  final double? lat;
  final double? lon;
  final VoidCallback onUseSpot;
  final VoidCallback onCancel;

  /// When set, the banner also offers "Use Current Location".
  final VoidCallback? onUseCurrentLocation;

  /// True while the current location is being looked up.
  final bool locating;

  /// Shown under the banner's buttons, e.g. when GPS is unavailable.
  final String? error;

  const MyCampPickBanner({
    super.key,
    required this.moving,
    required this.lat,
    required this.lon,
    required this.onUseSpot,
    required this.onCancel,
    this.onUseCurrentLocation,
    this.locating = false,
    this.error,
  });

  static const String message = 'Move the map to your camp spot';

  static String formatCoords(double lat, double lon) =>
      '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';

  @override
  Widget build(BuildContext context) {
    final lat = this.lat;
    final lon = this.lon;
    return Material(
      key: const ValueKey('my-camp-pick-banner'),
      color: Colors.black87,
      elevation: 4,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.add_location_alt,
                  color: Colors.cyanAccent,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    moving ? 'Move your camp' : 'Add My Camp',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            const Text(
              message,
              key: ValueKey('my-camp-pick-message'),
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
            if (lat != null && lon != null) ...[
              const SizedBox(height: 2),
              Text(
                formatCoords(lat, lon),
                key: const ValueKey('my-camp-pick-coords'),
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ],
            if (onUseCurrentLocation != null) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const ValueKey('my-camp-pick-current'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.cyanAccent,
                  side: const BorderSide(color: Colors.cyanAccent),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: locating ? null : onUseCurrentLocation,
                icon: locating
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 18),
                label: Text(
                  locating
                      ? 'Finding your location...'
                      : 'Use Current Location',
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 4),
                Text(
                  error!,
                  key: const ValueKey('my-camp-pick-error'),
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const ValueKey('my-camp-pick-cancel'),
                  onPressed: onCancel,
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  key: const ValueKey('my-camp-pick-use'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.cyanAccent,
                    foregroundColor: Colors.black,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: onUseSpot,
                  child: const Text('Use This Spot'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Centre crosshair marking the spot "Use This Spot" will choose.
class MyCampPickCrosshair extends StatelessWidget {
  const MyCampPickCrosshair({super.key});

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      key: ValueKey('my-camp-pick-crosshair'),
      child: Center(
        child: Icon(
          Icons.filter_center_focus,
          size: 44,
          color: Colors.cyanAccent,
          shadows: [Shadow(color: Colors.black, blurRadius: 6)],
        ),
      ),
    );
  }
}

/// Actions offered by a map long-press while the Campsites layer is on.
enum CampLongPressAction { existing, saveMyCamp }

/// Small long-press menu: the long-press's usual action (add a waypoint, or
/// ballistics to this point) plus "Save as My Camp", so the existing
/// long-press behaviour stays available.
class CampLongPressSheet extends StatelessWidget {
  final String existingLabel;
  final IconData existingIcon;
  final bool isPro;
  final double lat;
  final double lon;

  const CampLongPressSheet({
    super.key,
    required this.existingLabel,
    required this.existingIcon,
    required this.isPro,
    required this.lat,
    required this.lon,
  });

  static Future<CampLongPressAction?> show(
    BuildContext context, {
    required String existingLabel,
    required IconData existingIcon,
    required bool isPro,
    required double lat,
    required double lon,
  }) => showModalBottomSheet<CampLongPressAction>(
    context: context,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (_) => CampLongPressSheet(
      existingLabel: existingLabel,
      existingIcon: existingIcon,
      isPro: isPro,
      lat: lat,
      lon: lon,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text(
              MyCampPickBanner.formatCoords(lat, lon),
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
          ListTile(
            key: const Key('long-press-existing-action'),
            leading: Icon(existingIcon, color: Colors.white),
            title: Text(
              existingLabel,
              style: const TextStyle(color: Colors.white),
            ),
            onTap: () =>
                Navigator.of(context).pop(CampLongPressAction.existing),
          ),
          ListTile(
            key: const Key('long-press-save-my-camp'),
            leading: const Icon(Icons.cabin, color: Colors.cyanAccent),
            title: const Text(
              'Save as My Camp',
              style: TextStyle(color: Colors.white),
            ),
            subtitle: const Text(
              'Private camp pin saved on this device',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            trailing: isPro
                ? null
                : const Icon(Icons.lock, color: Colors.white54, size: 18),
            onTap: () =>
                Navigator.of(context).pop(CampLongPressAction.saveMyCamp),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
