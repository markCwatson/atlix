import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/track_result.dart';

/// Bottom sheets behind the left-hand map toolbar buttons (AI, Hike).
///
/// They are plain widgets driven by callbacks so the map screen only wires
/// the actions and the layout can be widget-tested without Mapbox.

/// Shows a toolbar sheet with the app's standard dark rounded styling.
Future<T?> showToolbarSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    isScrollControlled: true,
    builder: builder,
  );
}

/// Title + padded, scrollable column used by every toolbar sheet.
class ToolbarSheetScaffold extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const ToolbarSheetScaffold({
    super.key,
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

/// One tappable row in a toolbar sheet (icon, title, optional subtitle).
class ToolbarSheetOption extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;

  /// Shows the option dimmed with a lock (a Pro feature for a free user).
  /// [onTap] still fires so the caller can show the paywall.
  final bool locked;

  const ToolbarSheetOption({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.locked = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Icon(icon, color: locked ? Colors.white24 : color, size: 28),
        title: Row(
          children: [
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: locked ? Colors.white38 : Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (locked) ...[
              const SizedBox(width: 6),
              const Icon(
                Icons.lock,
                key: ValueKey('pro-lock'),
                color: Colors.white38,
                size: 14,
              ),
            ],
          ],
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle!,
                style: TextStyle(
                  color: locked ? Colors.white24 : Colors.white54,
                  fontSize: 12,
                ),
              ),
        trailing: Icon(
          locked ? Icons.workspace_premium : Icons.chevron_right,
          color: Colors.white38,
        ),
        onTap: onTap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        tileColor: Colors.grey[800],
      ),
    );
  }
}

/// AI button, first level: do a new identification or open saved ones.
///
/// Saved identifications are free. New identification is Pro: for a free
/// user ([isPro] false) it is shown locked and tapping it calls [onUpgrade]
/// instead of [onNew].
class AiMenuSheet extends StatelessWidget {
  final bool isPro;
  final VoidCallback onNew;
  final VoidCallback onSaved;
  final VoidCallback onUpgrade;

  const AiMenuSheet({
    super.key,
    required this.isPro,
    required this.onNew,
    required this.onSaved,
    required this.onUpgrade,
  });

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'AI Identify',
      children: [
        ToolbarSheetOption(
          icon: Icons.add_a_photo,
          color: Colors.purpleAccent,
          label: 'New Identification',
          subtitle: isPro
              ? 'Plant, animal photo, footprint or scat'
              : 'Pro: plant, animal photo, footprint or scat',
          locked: !isPro,
          onTap: isPro ? onNew : onUpgrade,
        ),
        ToolbarSheetOption(
          icon: Icons.bookmarks,
          color: Colors.purpleAccent,
          label: 'Saved Identifications',
          subtitle: 'View or delete saved plants and animals',
          onTap: onSaved,
        ),
      ],
    );
  }
}

/// AI button, "New Identification": choose what kind of classification to run.
///
/// Plant opens the plant-part picker; the three animal classifiers (photo,
/// footprint, scat) start straight from the camera or photo library.
class AiTypeSheet extends StatelessWidget {
  final VoidCallback onPlant;
  final void Function(TraceType type, ImageSource source) onTrace;

  const AiTypeSheet({super.key, required this.onPlant, required this.onTrace});

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'What do you want to identify?',
      children: [
        ToolbarSheetOption(
          icon: Icons.local_florist,
          color: Colors.green,
          label: 'Plant',
          subtitle: 'Leaf, flower, bark, fruit or whole plant',
          onTap: onPlant,
        ),
        const SizedBox(height: 4),
        const Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'Animal',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ),
        ),
        TraceTypeOption(
          icon: Icons.cruelty_free,
          label: 'Animal photo',
          subtitle: '2,273 species',
          type: TraceType.animal,
          onCapture: onTrace,
        ),
        const SizedBox(height: 8),
        TraceTypeOption(
          icon: Icons.pets,
          label: 'Footprint',
          subtitle: '100 species',
          type: TraceType.footprint,
          onCapture: onTrace,
        ),
        const SizedBox(height: 8),
        TraceTypeOption(
          icon: Icons.blur_circular,
          label: 'Scat / Feces',
          subtitle: '73 species',
          type: TraceType.feces,
          onCapture: onTrace,
        ),
      ],
    );
  }
}

/// Animal classifier row with camera / photo-library buttons.
class TraceTypeOption extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final TraceType type;
  final void Function(TraceType type, ImageSource source) onCapture;

  const TraceTypeOption({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.type,
    required this.onCapture,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.grey[800],
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: Colors.orangeAccent, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => onCapture(type, ImageSource.camera),
            icon: const Icon(Icons.camera_alt, color: Colors.orangeAccent),
            tooltip: 'Camera',
          ),
          IconButton(
            onPressed: () => onCapture(type, ImageSource.gallery),
            icon: const Icon(Icons.photo_library, color: Colors.orangeAccent),
            tooltip: 'Photos',
          ),
        ],
      ),
    );
  }
}

/// AI button, "Saved Identifications": the plant and animal lists that used
/// to live under History.
class SavedIdentificationsSheet extends StatelessWidget {
  final VoidCallback onPlants;
  final VoidCallback onAnimals;

  const SavedIdentificationsSheet({
    super.key,
    required this.onPlants,
    required this.onAnimals,
  });

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'Saved Identifications',
      children: [
        ToolbarSheetOption(
          icon: Icons.local_florist,
          color: Colors.green,
          label: 'Saved Plants',
          onTap: onPlants,
        ),
        ToolbarSheetOption(
          icon: Icons.pets,
          color: Colors.orangeAccent,
          label: 'Saved Animals',
          subtitle: 'Photos, footprints and scat',
          onTap: onAnimals,
        ),
      ],
    );
  }
}

/// Hike button when no hike is active: start a new one or open saved hikes.
///
/// Saved hikes are free. Starting a hike is Pro: for a free user ([isPro]
/// false) it is shown locked and tapping it calls [onUpgrade] instead of
/// [onStart].
class HikeMenuSheet extends StatelessWidget {
  final bool isPro;
  final VoidCallback onStart;
  final VoidCallback onSaved;
  final VoidCallback onUpgrade;

  /// Opens trips & packing lists; the row is hidden when null.
  final VoidCallback? onTrips;

  /// Opens the map distance / elevation measuring tool (free). The option
  /// is hidden when null.
  final VoidCallback? onMeasure;

  /// Opens imported GPX routes; the option is hidden when null.
  final VoidCallback? onRoutes;

  /// Opens the tap-to-plan Route Builder (free); hidden when null.
  final VoidCallback? onPlanRoute;

  /// Opens the offline Woodsman / Survival Field Manual (free); hidden when
  /// null.
  final VoidCallback? onFieldManual;

  const HikeMenuSheet({
    super.key,
    required this.isPro,
    required this.onStart,
    required this.onSaved,
    required this.onUpgrade,
    this.onTrips,
    this.onMeasure,
    this.onRoutes,
    this.onPlanRoute,
    this.onFieldManual,
  });

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'Hike',
      children: [
        ToolbarSheetOption(
          icon: Icons.play_arrow,
          color: Colors.teal,
          label: 'Start New Hike',
          subtitle: isPro
              ? 'GPS tracking begins in the background'
              : 'Pro: GPS tracking in the background',
          locked: !isPro,
          onTap: isPro ? onStart : onUpgrade,
        ),
        ToolbarSheetOption(
          icon: Icons.directions_walk,
          color: Colors.teal,
          label: 'Saved Hikes',
          subtitle: 'View, rename or delete recorded hikes',
          onTap: onSaved,
        ),
        if (onTrips != null)
          ToolbarSheetOption(
            icon: Icons.backpack_outlined,
            color: Colors.teal,
            label: 'Trips',
            subtitle: 'Plan trips, link hikes and pack your gear',
            onTap: onTrips!,
          ),
        if (onPlanRoute != null)
          ToolbarSheetOption(
            icon: Icons.edit_road,
            color: Colors.amberAccent,
            label: 'Plan Route',
            subtitle: 'Tap the map to draw a route, then save and follow it',
            onTap: onPlanRoute!,
          ),
        if (onMeasure != null)
          ToolbarSheetOption(
            icon: Icons.straighten,
            color: Colors.teal,
            label: 'Measure Distance',
            subtitle: 'Tap points for distance, bearing and elevation',
            onTap: onMeasure!,
          ),
        if (onRoutes != null)
          ToolbarSheetOption(
            icon: Icons.route,
            color: Colors.deepOrangeAccent,
            label: 'Routes (GPX)',
            subtitle: 'Import, follow and download a GPX route',
            onTap: onRoutes!,
          ),
        if (onFieldManual != null)
          ToolbarSheetOption(
            icon: Icons.menu_book,
            color: Colors.lightGreenAccent,
            label: 'Field Manual',
            subtitle: 'Offline survival guides for your region & season',
            onTap: onFieldManual!,
          ),
      ],
    );
  }
}
