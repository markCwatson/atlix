import 'wind_thermals_section.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../models/track_result.dart';

/// Bottom sheets behind the left-hand map toolbar buttons (AI, Hike).
///
/// They are plain widgets driven by callbacks so the map screen only wires
/// the actions and the layout can be widget-tested without Mapbox.

/// Gap left between the top safe area and the top of a tall toolbar sheet.
const double kToolbarSheetTopGap = 12;

/// Shows a toolbar sheet with the app's standard dark rounded styling.
///
/// The sheet never grows past the top safe area (status bar, notch or
/// Dynamic Island), so a tall sheet such as Settings keeps its header and
/// close button on screen and scrolls its content instead.
Future<T?> showToolbarSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final media = MediaQueryData.fromView(View.of(context));
  final maxHeight =
      media.size.height - media.viewPadding.top - kToolbarSheetTopGap;
  final theme = Theme.of(context);
  final base =
      theme.bottomSheetTheme.constraints ??
      (theme.useMaterial3
          ? const BoxConstraints(maxWidth: 640)
          : const BoxConstraints());
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.grey[900],
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    isScrollControlled: true,
    useSafeArea: true,
    constraints: maxHeight > 0
        ? base.copyWith(
            maxHeight: base.maxHeight < maxHeight ? base.maxHeight : maxHeight,
          )
        : null,
    builder: builder,
  );
}

/// Title + padded, scrollable column used by every toolbar sheet.
class ToolbarSheetScaffold extends StatelessWidget {
  final String title;
  final List<Widget> children;

  /// When set, a close (X) button is shown at the right of the title bar.
  final VoidCallback? onClose;

  /// Shown pinned under the title, above the scrolling [children].
  final Widget? pinnedTop;

  const ToolbarSheetScaffold({
    super.key,
    required this.title,
    required this.children,
    this.onClose,
    this.pinnedTop,
  });

  static const _titleStyle = TextStyle(
    color: Colors.white,
    fontSize: 20,
    fontWeight: FontWeight.bold,
  );

  @override
  Widget build(BuildContext context) {
    if (onClose != null) {
      // Title row with the close (X) stays pinned above the scrolling
      // content, so it never scrolls out of reach. The row is at least 48 pt
      // tall and the Stack doesn't clip, so the X keeps its full tap target.
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 48),
                      child: Center(child: Text(title, style: _titleStyle)),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      child: Center(
                        child: IconButton(
                          key: const Key('toolbar-sheet-close'),
                          tooltip: 'Close',
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: onClose,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              ?pinnedTop,
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (pinnedTop != null) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: _titleStyle),
              const SizedBox(height: 16),
              pinnedTop!,
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: _titleStyle),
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

  /// Shows an active "ON" pill when a toggleable layer/overlay is enabled.
  final bool active;

  const ToolbarSheetOption({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.locked = false,
    this.active = false,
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
        trailing: active && !locked
            ? Container(
                key: const ValueKey('sheet-option-on'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: color.withValues(alpha: 0.7)),
                ),
                child: Text(
                  'ON',
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            : Icon(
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

  /// Opens the saved waypoints list; the option is hidden when null.
  final VoidCallback? onWaypoints;

  /// Opens imported GPX routes; the option is hidden when null.
  final VoidCallback? onRoutes;

  /// Opens the tap-to-plan Route Builder (free); hidden when null.
  final VoidCallback? onPlanRoute;

  /// Toggles the Trails & Woods Tracks overlay (Pro); hidden when null.
  final VoidCallback? onTrails;

  /// Whether the Trails & Woods Tracks overlay is currently enabled.
  final bool trailsEnabled;

  /// Opens offline named trail search (Pro); hidden when null.
  final VoidCallback? onSearchTrails;

  const HikeMenuSheet({
    super.key,
    required this.isPro,
    required this.onStart,
    required this.onSaved,
    required this.onUpgrade,
    this.onTrips,
    this.onWaypoints,
    this.onRoutes,
    this.onPlanRoute,
    this.onTrails,
    this.trailsEnabled = false,
    this.onSearchTrails,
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
        if (onWaypoints != null)
          ToolbarSheetOption(
            key: const Key('hike-option-waypoints'),
            icon: Icons.place_outlined,
            color: Colors.tealAccent,
            label: 'Waypoints',
            subtitle: 'Browse and share your saved waypoints',
            onTap: onWaypoints!,
          ),
        if (onPlanRoute != null)
          ToolbarSheetOption(
            icon: Icons.edit_road,
            color: Colors.amberAccent,
            label: 'Plan Route',
            subtitle: 'Tap the map to draw a route, then save and follow it',
            onTap: onPlanRoute!,
          ),
        if (onRoutes != null)
          ToolbarSheetOption(
            icon: Icons.route,
            color: Colors.deepOrangeAccent,
            label: 'Routes (GPX)',
            subtitle: 'Import, follow and download a GPX route',
            onTap: onRoutes!,
          ),
        if (onTrails != null)
          ToolbarSheetOption(
            key: const Key('hike-option-trails'),
            icon: Icons.terrain,
            color: const Color(0xFF10B981),
            label: 'Trails',
            subtitle: isPro
                ? (trailsEnabled
                      ? 'On · Tap to hide trails & woods tracks'
                      : 'Show trails & woods tracks on the map')
                : 'Pro: show trails & woods tracks on the map',
            locked: !isPro,
            active: trailsEnabled,
            onTap: isPro ? onTrails! : onUpgrade,
          ),
        if (onSearchTrails != null)
          ToolbarSheetOption(
            key: const Key('hike-option-search-trails'),
            icon: Icons.search,
            color: const Color(0xFF10B981),
            label: 'Search Trails',
            subtitle: isPro
                ? 'Find a named trail or woods track and fly to it'
                : 'Pro: find a named trail or woods track',
            locked: !isPro,
            onTap: isPro ? onSearchTrails! : onUpgrade,
          ),
      ],
    );
  }
}

/// Layers button sheet: consistent with [HikeMenuSheet], lets the user toggle
/// Land Overlay, Setbacks, Property Lines, and Hunting Units.
class LayersMenuSheet extends StatelessWidget {
  final bool isPro;
  final bool showHuntingLayers;
  final bool landOverlayEnabled;
  final bool setbackOverlayEnabled;
  final bool parcelOverlayEnabled;
  final bool huntingUnitOverlayEnabled;
  final bool trailsEnabled;
  final bool campsitesEnabled;

  /// Topographic contour lines (free for everyone).
  final bool contoursEnabled;

  /// Shaded relief / hillshade from terrain DEM (free, works offline).
  final bool reliefEnabled;

  /// Lidar-derived slope angle overlay (Pro).
  final bool slopeEnabled;

  /// High-resolution US aerial imagery from USDA/USGS NAIP (Pro).
  final bool naipImageryEnabled;

  /// Historical satellite imagery from Esri World Imagery Wayback (Pro).
  final bool waybackImageryEnabled;

  /// Animated North American rain radar overlay (Pro).
  final bool radarEnabled;

  /// Animated terrain thermals flow overlay (Pro).
  final bool thermalsEnabled;
  /// Stand & blind downwind scent cones (free for current/manual wind).
  final bool standWindConesEnabled;
  final VoidCallback onLandOverlay;
  final VoidCallback onSetbacks;
  final VoidCallback onPropertyLines;
  final VoidCallback onHuntingUnits;

  /// Same shared trail overlay state as the Trails toggle in the Hikes sheet.
  final VoidCallback onTrails;

  /// Same shared campsites layer state as the toggle in the Camping sheet.
  final VoidCallback onCampsites;
  final VoidCallback onContours;
  final VoidCallback? onRelief;
  final VoidCallback? onSlope;
  final VoidCallback? onNaipImagery;
  final VoidCallback? onWaybackImagery;
  final VoidCallback? onRadar;
  final VoidCallback? onThermals;

  /// Animated wind overlay state (same shared state as the weather sheet's
  /// wind overlay switch). Shown beside Thermals in a Wind & Thermals row.
  final bool windOverlayEnabled;

  /// Toggles that keep the Layers sheet open so both can be set together.
  final ValueChanged<bool>? onWindOverlayChanged;
  final ValueChanged<bool>? onThermalsChanged;

  /// Live readers of the shared state for the Wind & Thermals row.
  final bool Function()? readWindOverlayEnabled;
  final bool Function()? readThermalsEnabled;
  final VoidCallback? onStandWindCones;
  final VoidCallback onUpgrade;

  /// Turns off every overlay that is on. The button is disabled when none
  /// are on.
  final VoidCallback? onRemoveAll;

  const LayersMenuSheet({
    super.key,
    required this.isPro,
    required this.showHuntingLayers,
    required this.landOverlayEnabled,
    required this.setbackOverlayEnabled,
    required this.parcelOverlayEnabled,
    required this.huntingUnitOverlayEnabled,
    required this.trailsEnabled,
    required this.campsitesEnabled,
    this.contoursEnabled = false,
    this.reliefEnabled = false,
    this.slopeEnabled = false,
    this.naipImageryEnabled = false,
    this.waybackImageryEnabled = false,
    this.radarEnabled = false,
    this.thermalsEnabled = false,
    this.standWindConesEnabled = false,
    required this.onLandOverlay,
    required this.onSetbacks,
    required this.onPropertyLines,
    required this.onHuntingUnits,
    required this.onTrails,
    required this.onCampsites,
    required this.onContours,
    this.onRelief,
    this.onSlope,
    this.onNaipImagery,
    this.onWaybackImagery,
    this.onRadar,
    this.onThermals,
    this.windOverlayEnabled = false,
    this.onWindOverlayChanged,
    this.onThermalsChanged,
    this.readWindOverlayEnabled,
    this.readThermalsEnabled,
    this.onStandWindCones,
    required this.onUpgrade,
    this.onRemoveAll,
  });

  /// How many overlays are on, including any hidden by the activity profile.
  int get activeCount => [
    landOverlayEnabled,
    setbackOverlayEnabled,
    parcelOverlayEnabled,
    huntingUnitOverlayEnabled,
    trailsEnabled,
    campsitesEnabled,
    contoursEnabled,
    reliefEnabled,
    slopeEnabled,
    naipImageryEnabled,
    waybackImageryEnabled,
    radarEnabled,
    thermalsEnabled,
    windOverlayEnabled,
    standWindConesEnabled,
  ].where((on) => on).length;

  @override
  Widget build(BuildContext context) {
    final count = activeCount;
    return ToolbarSheetScaffold(
      title: 'Layers',
      pinnedTop: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('layers-remove-all'),
            onPressed: count > 0 ? onRemoveAll : null,
            icon: const Icon(Icons.layers_clear, size: 20),
            label: Text(
              count > 0
                  ? 'Remove all overlays ($count)'
                  : 'Remove all overlays',
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.orangeAccent,
              disabledForegroundColor: Colors.white30,
              minimumSize: const Size.fromHeight(48),
              side: BorderSide(
                color: count > 0 ? Colors.orangeAccent : Colors.white24,
              ),
            ),
          ),
        ),
      ),
      children: [
        ToolbarSheetOption(
          key: const Key('layers-option-contours'),
          icon: Icons.landscape_outlined,
          color: const Color(0xFFFFF8E7),
          label: 'Contour Lines',
          subtitle: contoursEnabled
              ? 'On · Tap to hide topographic contour lines'
              : 'Show topographic contour lines with elevations',
          active: contoursEnabled,
          onTap: onContours,
        ),
        if (onRelief != null)
          ToolbarSheetOption(
            key: const Key('layers-option-relief'),
            icon: Icons.filter_hdr_outlined,
            color: const Color(0xFFD6C7A9),
            label: 'Shaded Relief',
            subtitle: reliefEnabled
                ? 'On · Tap to hide terrain hillshade'
                : 'Terrain shading for drains, ridges & creek beds (works offline)',
            active: reliefEnabled,
            onTap: onRelief!,
          ),
        if (onSlope != null)
          ToolbarSheetOption(
            key: const Key('layers-option-slope'),
            icon: Icons.show_chart,
            color: const Color(0xFFF97316),
            label: 'Slope Angle (Lidar)',
            subtitle: isPro
                ? (slopeEnabled
                      ? 'On · Tap to hide lidar slope angle shading'
                      : 'USGS 3DEP & NRCan HRDEM lidar slope steepness')
                : 'Pro: USGS 3DEP & NRCan HRDEM lidar slope steepness',
            locked: !isPro,
            active: slopeEnabled,
            onTap: isPro ? onSlope! : onUpgrade,
          ),
        if (onNaipImagery != null)
          ToolbarSheetOption(
            key: const Key('layers-option-naip'),
            icon: Icons.satellite_alt,
            color: const Color(0xFF34D399),
            label: 'High-Res Aerial (US)',
            subtitle: isPro
                ? (naipImageryEnabled
                      ? 'On · Tap to return to standard satellite'
                      : 'USDA/USGS NAIP 0.6 m orthophotos (contiguous US)')
                : 'Pro: USDA/USGS NAIP 0.6 m orthophotos (contiguous US)',
            locked: !isPro,
            active: naipImageryEnabled,
            onTap: isPro ? onNaipImagery! : onUpgrade,
          ),
        if (onWaybackImagery != null)
          ToolbarSheetOption(
            key: const Key('layers-option-wayback'),
            icon: Icons.history,
            color: Colors.amberAccent,
            label: 'Historical Imagery',
            subtitle: isPro
                ? (waybackImageryEnabled
                      ? 'On · Esri World Imagery Wayback date slider'
                      : 'Browse archived satellite imagery back to 2014 (Esri Wayback)')
                : 'Pro: archived satellite imagery back to 2014 (Esri Wayback)',
            locked: !isPro,
            active: waybackImageryEnabled,
            onTap: isPro ? onWaybackImagery! : onUpgrade,
          ),
        if (onRadar != null)
          ToolbarSheetOption(
            key: const Key('layers-option-radar'),
            icon: Icons.radar,
            color: Colors.lightBlueAccent,
            label: 'Rain Radar',
            subtitle: isPro
                ? (radarEnabled
                      ? 'On · Tap to hide animated rain radar'
                      : 'Precipitation radar data: ECCC (Canada), NOAA/NWS (continental US)')
                : 'Pro: animated North American precipitation radar',
            locked: !isPro,
            active: radarEnabled,
            onTap: isPro ? onRadar! : onUpgrade,
          ),
        if (onWindOverlayChanged != null && onThermalsChanged != null)
          WindThermalsSection(
            isPro: isPro,
            windOn: windOverlayEnabled,
            thermalsOn: thermalsEnabled,
            readWindOn: readWindOverlayEnabled,
            readThermalsOn: readThermalsEnabled,
            onWindChanged: onWindOverlayChanged!,
            onThermalsChanged: onThermalsChanged!,
            onUpgrade: onUpgrade,
          )
        else if (onThermals != null)
          ToolbarSheetOption(
            key: const Key('layers-option-thermals'),
            icon: Icons.air,
            color: Colors.orangeAccent,
            label: 'Thermals',
            subtitle: isPro
                ? (thermalsEnabled
                      ? 'On · Tap to hide animated thermals'
                      : 'Animated upslope & downslope thermal currents')
                : 'Pro: animated upslope & downslope thermal currents',
            locked: !isPro,
            active: thermalsEnabled,
            onTap: isPro ? onThermals! : onUpgrade,
          ),
        if (onStandWindCones != null)
          ToolbarSheetOption(
            key: const Key('layers-option-stand-wind-cones'),
            icon: Icons.air,
            color: const Color(0xFF4CAF50),
            label: 'Stand Wind Cones',
            subtitle: standWindConesEnabled
                ? 'On · Showing downwind scent cones & stand status'
                : 'Show downwind scent cones on stand & blind pins',
            active: standWindConesEnabled,
            onTap: onStandWindCones!,
        ),
        ToolbarSheetOption(
          key: const Key('layers-option-land'),
          icon: Icons.layers,
          color: Colors.orangeAccent,
          label: 'Land Overlay',
          subtitle: isPro
              ? (landOverlayEnabled
                    ? 'On · Tap for legend & options'
                    : 'Public, Crown & protected land boundaries')
              : 'Pro: public, Crown & protected land boundaries',
          locked: !isPro,
          active: landOverlayEnabled,
          onTap: isPro ? onLandOverlay : onUpgrade,
        ),
        if (showHuntingLayers)
          ToolbarSheetOption(
            key: const Key('layers-option-setbacks'),
            icon: Icons.shield_outlined,
            color: Colors.redAccent,
            label: 'Setbacks',
            subtitle: isPro
                ? (setbackOverlayEnabled
                      ? 'On · Tap to hide no-hunt setback zones'
                      : 'Show building & road setback buffers')
                : 'Pro: building & road setback buffers',
            locked: !isPro,
            active: setbackOverlayEnabled,
            onTap: isPro ? onSetbacks : onUpgrade,
          ),
        ToolbarSheetOption(
          key: const Key('layers-option-property-lines'),
          icon: Icons.grid_on,
          color: const Color(0xFF38BDF8),
          label: 'Property Lines',
          subtitle: isPro
              ? (parcelOverlayEnabled
                    ? 'On · Tap to hide parcel boundaries'
                    : 'Show private property parcel lines')
              : 'Pro: private property parcel lines',
          locked: !isPro,
          active: parcelOverlayEnabled,
          onTap: isPro ? onPropertyLines : onUpgrade,
        ),
        if (showHuntingLayers)
          ToolbarSheetOption(
            key: const Key('layers-option-hunting-units'),
            icon: Icons.map_outlined,
            color: const Color(0xFFF59E0B),
            label: 'Hunting Units',
            subtitle: isPro
                ? (huntingUnitOverlayEnabled
                      ? 'On · Tap to hide WMU / hunting units'
                      : 'Show wildlife management unit boundaries')
                : 'Pro: wildlife management unit boundaries',
            locked: !isPro,
            active: huntingUnitOverlayEnabled,
            onTap: isPro ? onHuntingUnits : onUpgrade,
          ),
        ToolbarSheetOption(
          key: const Key('layers-option-trails'),
          icon: Icons.terrain,
          color: const Color(0xFF10B981),
          label: 'Trails',
          subtitle: isPro
              ? (trailsEnabled
                    ? 'On · Tap to hide trails & woods tracks'
                    : 'Show trails & woods tracks on the map')
              : 'Pro: show trails & woods tracks on the map',
          locked: !isPro,
          active: trailsEnabled,
          onTap: isPro ? onTrails : onUpgrade,
        ),
        ToolbarSheetOption(
          key: const Key('layers-option-campsites'),
          icon: Icons.cabin,
          color: Colors.greenAccent,
          label: 'Campsites',
          subtitle: isPro
              ? (campsitesEnabled
                    ? 'On · Tap to hide campsites'
                    : 'Show campsites on the map')
              : 'Pro: show campsites on the map',
          locked: !isPro,
          active: campsitesEnabled,
          onTap: isPro ? onCampsites : onUpgrade,
        ),
      ],
    );
  }
}

/// Compass button: Map Heading Mode (free) and AR Compass (Pro).
///
/// Map Heading Mode is free for everyone. AR Compass is Pro: for a free
/// user ([isPro] false) it is shown locked and tapping it calls [onUpgrade]
/// instead of [onArCompass].
class CompassMenuSheet extends StatelessWidget {
  final bool isPro;
  final bool compassEnabled;
  final VoidCallback onMapHeading;
  final VoidCallback onArCompass;
  final VoidCallback onUpgrade;

  const CompassMenuSheet({
    super.key,
    required this.isPro,
    required this.compassEnabled,
    required this.onMapHeading,
    required this.onArCompass,
    required this.onUpgrade,
  });

  @override
  Widget build(BuildContext context) {
    return ToolbarSheetScaffold(
      title: 'Compass',
      children: [
        ToolbarSheetOption(
          icon: Icons.explore,
          color: Colors.white,
          label: compassEnabled ? 'Disable Map Compass' : 'Map Heading Mode',
          subtitle: 'Rotate the map to match device heading',
          active: compassEnabled,
          onTap: onMapHeading,
        ),
        const SizedBox(height: 10),
        ToolbarSheetOption(
          icon: Icons.camera_alt_outlined,
          color: Colors.white,
          label: 'AR Compass',
          subtitle: isPro
              ? 'Live camera heading ring with degrees, arcminutes & true north'
              : 'Pro: live camera heading ring with degrees, arcminutes & true north',
          locked: !isPro,
          onTap: isPro ? onArCompass : onUpgrade,
        ),
      ],
    );
  }
}
