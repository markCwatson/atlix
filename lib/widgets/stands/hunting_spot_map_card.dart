import 'package:flutter/material.dart';

import '../../ballistics/conversions.dart' show haversineMeters;
import '../../blocs/units_cubit.dart';
import '../../models/gpx_route.dart';
import '../../models/hunting_spot.dart';
import '../../models/poi.dart';
import '../../services/hunt_forecast_service.dart';
import '../../services/stand_wind_service.dart';
import '../../services/units.dart';
import '../../services/gpx/route_math.dart';
import '../../services/sun_moon_calc.dart';
import 'best_stands_sheet.dart';

/// Floating map card shown when a hunting stand/spot is selected from the
/// Stands page. Displays conditions (wind vs good winds, scent direction,
/// deer/coyote forecast, sunrise/sunset), a Show All / Hide All switch,
/// individual layer visibility toggles, and quick spot actions.
class HuntingSpotMapCard extends StatefulWidget {
  final HuntingSpot spot;
  final Poi stand;
  final Poi? parkingPoi;
  final GpxRoute? walkInRoute;
  final List<Poi> linkedPois;
  final StandWindRating? windRating;
  final HuntForecastDay? huntForecast;
  final SunTimes? sunTimes;

  /// UTC offset of the stand's location, so sunrise/sunset show in its local
  /// time. Null falls back to the phone's time zone.
  final int? utcOffsetSeconds;
  final ValueChanged<HuntingSpotVisibility> onVisibilityChanged;
  final VoidCallback onFocusSpot;
  final VoidCallback onEditGoodWinds;
  final VoidCallback onManageLinkedPois;
  final VoidCallback onShareSpot;
  final ValueChanged<String>? onDeleteMeasurement;
  final ValueChanged<String>? onDeleteBallistic;
  final VoidCallback onClose;

  /// Whether the Assets list starts expanded. The map keeps this so the
  /// list is still open when the card comes back after an asset flow.
  final bool initiallyExpanded;
  final ValueChanged<bool>? onExpandedChanged;

  /// Whether the whole card starts minimized to a compact single-row bar.
  final bool initiallyMinimized;
  final ValueChanged<bool>? onMinimizedChanged;

  /// Shared Thermals overlay state and toggle (reuses Wind & Thermals state).
  final bool thermalsEnabled;
  final VoidCallback? onToggleThermals;
  final VoidCallback? onManageGroups;

  /// Real elevation profile for [walkInRoute] (embedded GPX or DEM lookup).
  final RouteProfile? walkInProfile;
  final bool walkInElevationLoading;
  final VoidCallback? onShowWalkInDetails;

  // Asset editing actions (shown in the expanded Assets list only; the chip
  // row stays show/hide toggles).
  final VoidCallback? onAddWalkIn;
  final VoidCallback? onEditWalkIn;
  final VoidCallback? onRedrawWalkIn;
  final VoidCallback? onRemoveWalkIn;
  final VoidCallback? onSetParking;
  final VoidCallback? onRemoveParking;
  final ValueChanged<Poi>? onFocusLinkedPoi;
  final ValueChanged<Poi>? onEditLinkedPoi;
  final ValueChanged<Poi>? onUnlinkPoi;
  final VoidCallback? onNewLinkedPoi;
  final ValueChanged<SpotMeasurement>? onShowMeasurement;
  final ValueChanged<String>? onRenameMeasurement;
  final VoidCallback? onAddMeasurement;
  final ValueChanged<SpotBallisticSolution>? onShowBallistic;
  final ValueChanged<String>? onRenameBallistic;
  final ValueChanged<String>? onSetBallisticTarget;
  final VoidCallback? onAddShot;

  const HuntingSpotMapCard({
    super.key,
    required this.spot,
    required this.stand,
    required this.onVisibilityChanged,
    required this.onFocusSpot,
    required this.onEditGoodWinds,
    required this.onManageLinkedPois,
    required this.onShareSpot,
    required this.onClose,
    this.parkingPoi,
    this.walkInRoute,
    this.linkedPois = const [],
    this.windRating,
    this.huntForecast,
    this.sunTimes,
    this.utcOffsetSeconds,
    this.onDeleteMeasurement,
    this.onDeleteBallistic,
    this.initiallyExpanded = false,
    this.onExpandedChanged,
    this.initiallyMinimized = false,
    this.onMinimizedChanged,
    this.thermalsEnabled = false,
    this.onToggleThermals,
    this.onManageGroups,
    this.walkInProfile,
    this.walkInElevationLoading = false,
    this.onShowWalkInDetails,
    this.onAddWalkIn,
    this.onEditWalkIn,
    this.onRedrawWalkIn,
    this.onRemoveWalkIn,
    this.onSetParking,
    this.onRemoveParking,
    this.onFocusLinkedPoi,
    this.onEditLinkedPoi,
    this.onUnlinkPoi,
    this.onNewLinkedPoi,
    this.onShowMeasurement,
    this.onRenameMeasurement,
    this.onAddMeasurement,
    this.onShowBallistic,
    this.onRenameBallistic,
    this.onSetBallisticTarget,
    this.onAddShot,
  });

  @override
  State<HuntingSpotMapCard> createState() => _HuntingSpotMapCardState();
}

class _HuntingSpotMapCardState extends State<HuntingSpotMapCard> {
  late bool _expanded = widget.initiallyExpanded;
  late bool _minimized = widget.initiallyMinimized;

  void _toggleExpanded() {
    setState(() => _expanded = !_expanded);
    widget.onExpandedChanged?.call(_expanded);
  }

  void _setMinimized(bool value) {
    setState(() => _minimized = value);
    widget.onMinimizedChanged?.call(_minimized);
  }

  String _fmtClock(DateTime dt) {
    final offset = widget.utcOffsetSeconds;
    final local = offset == null
        ? dt.toLocal()
        : dt.toUtc().add(Duration(seconds: offset));
    final h12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final min = local.minute.toString().padLeft(2, '0');
    final ampm = local.hour < 12 ? 'AM' : 'PM';
    return '$h12:$min $ampm';
  }

  @override
  Widget build(BuildContext context) {
    final spot = widget.spot;
    final vis = spot.visibility;
    final rating = widget.windRating;
    final statusColor = rating != null
        ? BestStandsSheet.colorForStatus(rating.status)
        : Colors.orangeAccent;
    final title = spot.name?.trim().isNotEmpty == true
        ? spot.name!
        : widget.stand.displayName;
    final goodWinds = StandWindService.normalizeGoodWinds(
      widget.stand.goodWinds,
    );
    final units = context.units;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    if (_minimized) {
      return Material(
        key: const ValueKey('hunting-spot-map-card-minimized'),
        color: const Color(0xF216181D),
        borderRadius: const BorderRadius.all(Radius.circular(18)),
        elevation: 12,
        child: InkWell(
          borderRadius: const BorderRadius.all(Radius.circular(18)),
          onTap: () => _setMinimized(false),
          child: SizedBox(
            height: 50,
            child: Padding(
              padding: const EdgeInsets.only(left: 12, right: 4),
              child: Row(
                children: [
                  const Icon(
                    Icons.forest_outlined,
                    color: Colors.orangeAccent,
                    size: 19,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (rating != null) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: statusColor.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Text(
                        rating.status.label,
                        style: TextStyle(
                          color: statusColor,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                  IconButton(
                    key: const ValueKey('spot-card-expand-card'),
                    tooltip: 'Expand card',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _setMinimized(false),
                    icon: const Icon(
                      Icons.keyboard_arrow_up,
                      color: Colors.white70,
                      size: 22,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('spot-card-close'),
                    tooltip: 'Close',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onClose,
                    icon: const Icon(
                      Icons.close,
                      color: Colors.white70,
                      size: 19,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      key: const ValueKey('hunting-spot-map-card'),
      color: const Color(0xF216181D),
      borderRadius: const BorderRadius.all(Radius.circular(20)),
      elevation: 12,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 10, 14, 12 + bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.52,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header: title gets the full width beside the icon and close
                // button; the wind badge and the other actions sit on a second
                // line so the name is not squeezed (small phones included).
                Row(
                  children: [
                    const Icon(
                      Icons.forest_outlined,
                      color: Colors.orangeAccent,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        title,
                        key: const ValueKey('spot-card-title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('spot-card-close'),
                      tooltip: 'Close',
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onClose,
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    if (rating != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: statusColor.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Text(
                          rating.status.label,
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      key: const ValueKey('spot-card-focus'),
                      tooltip: 'Focus whole spot',
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onFocusSpot,
                      icon: const Icon(
                        Icons.center_focus_strong,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('spot-card-share'),
                      tooltip: 'Export hunting spot',
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onShareSpot,
                      icon: const Icon(
                        Icons.ios_share,
                        color: Colors.amberAccent,
                        size: 19,
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('spot-card-minimize'),
                      tooltip: 'Minimize card',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _setMinimized(true),
                      icon: const Icon(
                        Icons.keyboard_arrow_down,
                        color: Colors.white70,
                        size: 22,
                      ),
                    ),
                  ],
                ),

                // Conditions summary box
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (rating != null)
                        Text(
                          '${StandWindService.compassForDeg(rating.windDirectionDeg)} '
                          '${rating.windSpeedMph.round()} mph · '
                          'Scent drifting ${StandWindService.compassForDeg(rating.downwindDeg)}'
                          '${goodWinds.isNotEmpty ? ' · Good: ${goodWinds.join(', ')}' : ''}',
                          key: const ValueKey('spot-card-wind-summary'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        )
                      else
                        Text(
                          goodWinds.isEmpty
                              ? 'Good winds not set · Tap Edit Winds'
                              : 'Good winds: ${goodWinds.join(', ')}',
                          key: const ValueKey('spot-card-wind-summary'),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                          ),
                        ),
                      if (widget.huntForecast != null ||
                          widget.sunTimes?.sunrise != null) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            if (widget.huntForecast != null)
                              Text(
                                '${widget.huntForecast!.species.label}: '
                                '${widget.huntForecast!.overallScore}/100 '
                                '(${widget.huntForecast!.rating.label})',
                                key: const ValueKey('spot-card-forecast'),
                                style: const TextStyle(
                                  color: Colors.orangeAccent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (widget.sunTimes?.sunrise != null &&
                                widget.sunTimes?.sunset != null)
                              Text(
                                '↑ ${_fmtClock(widget.sunTimes!.sunrise!)}  '
                                '↓ ${_fmtClock(widget.sunTimes!.sunset!)}',
                                key: const ValueKey('spot-card-sun-times'),
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                if (widget.walkInRoute != null) ...[
                  const SizedBox(height: 6),
                  _walkInSummaryStrip(units),
                ],

                const SizedBox(height: 8),

                // Show All / Hide All, Winds, Thermals + Assets toggle
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          ActionChip(
                            key: const ValueKey('spot-card-toggle-all'),
                            avatar: Icon(
                              vis.allVisible
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 16,
                              color: vis.allVisible ? Colors.black : Colors.white,
                            ),
                            label: Text(
                              vis.allVisible ? 'Hide All' : 'Show All',
                              style: TextStyle(
                                color: vis.allVisible ? Colors.black : Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                            backgroundColor: vis.allVisible
                                ? Colors.orangeAccent
                                : Colors.white12,
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                            onPressed: () => widget.onVisibilityChanged(
                              vis.allVisible
                                  ? HuntingSpotVisibility.allOff
                                  : HuntingSpotVisibility.allOn,
                            ),
                          ),
                          ActionChip(
                            key: const ValueKey('spot-card-edit-winds'),
                            avatar: const Icon(
                              Icons.air,
                              size: 15,
                              color: Colors.greenAccent,
                            ),
                            label: const Text(
                              'Winds',
                              style: TextStyle(color: Colors.white, fontSize: 12),
                            ),
                            backgroundColor: Colors.white10,
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                            onPressed: widget.onEditGoodWinds,
                          ),
                          if (widget.onManageGroups != null)
                        ActionChip(
                          key: const ValueKey('spot-card-groups'),
                          avatar: const Icon(
                            Icons.workspaces_outline,
                            size: 15,
                            color: Colors.orangeAccent,
                          ),
                          label: const Text(
                            'Groups',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                          backgroundColor: const Color(0xFF232730),
                          side: const BorderSide(color: Colors.white24),
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onManageGroups,
                        ),
                      if (widget.onToggleThermals != null)
                            ActionChip(
                              key: const ValueKey('spot-card-toggle-thermals'),
                              avatar: Icon(
                                Icons.waves,
                                size: 15,
                                color: widget.thermalsEnabled
                                    ? Colors.black
                                    : Colors.orangeAccent,
                              ),
                              label: Text(
                                'Thermals',
                                style: TextStyle(
                                  color: widget.thermalsEnabled
                                      ? Colors.black
                                      : Colors.white,
                                  fontWeight: widget.thermalsEnabled
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontSize: 12,
                                ),
                              ),
                              backgroundColor: widget.thermalsEnabled
                                  ? Colors.orangeAccent
                                  : Colors.white10,
                              side: BorderSide.none,
                              visualDensity: VisualDensity.compact,
                              onPressed: widget.onToggleThermals,
                            ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      key: const ValueKey('spot-card-expand'),
                      onPressed: _toggleExpanded,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      icon: Icon(
                        _expanded ? Icons.expand_more : Icons.expand_less,
                        size: 18,
                      ),
                      label: Text(
                        _expanded ? 'Less' : 'Assets',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 6),

                // Individual layer toggle chips (show/hide only)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Text(
                        'SHOW',
                        key: ValueKey('spot-card-show-label'),
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _layerChip(
                            key: const ValueKey('spot-toggle-cone'),
                            label: 'Cone',
                            icon: Icons.air,
                            selected: vis.showScentCone,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showScentCone: v),
                            ),
                          ),
                          _layerChip(
                            key: const ValueKey('spot-toggle-ticks'),
                            label: 'Ticks',
                            icon: Icons.explore_outlined,
                            selected: vis.showGoodWindTicks,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showGoodWindTicks: v),
                            ),
                          ),
                          _layerChip(
                            key: const ValueKey('spot-toggle-route'),
                            label: 'Walk-in',
                            icon: Icons.route,
                            selected: vis.showWalkInRoute,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showWalkInRoute: v),
                            ),
                          ),
                          _layerChip(
                            key: const ValueKey('spot-toggle-parking'),
                            label: 'Parking',
                            icon: Icons.local_parking,
                            selected: vis.showParking,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showParking: v),
                            ),
                          ),
                          _layerChip(
                            key: const ValueKey('spot-toggle-pois'),
                            label: 'POIs (${widget.linkedPois.length})',
                            icon: Icons.place_outlined,
                            selected: vis.showLinkedPois,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showLinkedPois: v),
                            ),
                          ),
                          _layerChip(
                            key: const ValueKey('spot-toggle-measurements'),
                            label: 'Measures (${spot.measurements.length})',
                            icon: Icons.straighten,
                            selected: vis.showMeasurements,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showMeasurements: v),
                            ),
                          ),
                          _layerChip(
                            key: const ValueKey('spot-toggle-ballistics'),
                            label: 'Shots (${spot.ballisticSolutions.length})',
                            icon: Icons.gps_fixed,
                            selected: vis.showBallistics,
                            onSelected: (v) => widget.onVisibilityChanged(
                              vis.copyWith(showBallistics: v),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // Expandable assets list: each asset type is a section with
                // its own add / edit / remove actions.
                if (_expanded) ...[
                  const Divider(color: Colors.white12, height: 18),
                  ..._assetsSections(units),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _walkInSummaryStrip(Units units) {
    final route = widget.walkInRoute!;
    final profile = widget.walkInProfile;
    final distM = profile?.totalDistanceMeters ?? _routeMeters(route);
    final hasElev = profile?.hasElevation ?? false;
    final elevText = hasElev
        ? ' · +${units.elevation(profile!.elevationGainMeters)} / -${units.elevation(profile.elevationLossMeters)}'
        : '';

    return Material(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: const ValueKey('spot-card-walkin-summary'),
        borderRadius: BorderRadius.circular(10),
        onTap: widget.onShowWalkInDetails,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            children: [
              const Icon(Icons.route, color: Colors.amberAccent, size: 16),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Walk-in · ${units.distance(distM)}$elevText',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (widget.walkInElevationLoading && !hasElev) ...[
                const SizedBox(width: 6),
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: Colors.amberAccent,
                  ),
                ),
              ],
              const SizedBox(width: 4),
              const Icon(
                Icons.chevron_right,
                color: Colors.white54,
                size: 17,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static double _routeMeters(GpxRoute route) {
    var total = 0.0;
    for (final seg in route.segments) {
      for (var i = 1; i < seg.length; i++) {
        total += haversineMeters(
          seg[i - 1].lat,
          seg[i - 1].lon,
          seg[i].lat,
          seg[i].lon,
        );
      }
    }
    return total;
  }

  List<Widget> _assetsSections(Units units) {
    final spot = widget.spot;
    final walkIn = widget.walkInRoute;
    final parking = widget.parkingPoi;
    final out = <Widget>[];

    // Walk-in route
    out.add(_sectionHeader('WALK-IN ROUTE'));
    if (walkIn == null) {
      out.add(
        _addButton(
          key: const ValueKey('spot-asset-add-walk-in'),
          icon: Icons.route,
          label: 'Add walk-in',
          onPressed: widget.onAddWalkIn,
        ),
      );
    } else {
      out.add(
        _assetRow(
          key: const ValueKey('spot-asset-walk-in'),
          icon: Icons.route,
          color: Colors.amberAccent,
          title: '${walkIn.name} · ${units.distance(_routeMeters(walkIn))}',
          onTap: widget.onShowWalkInDetails,
          actions: [
            _textAction(
              key: const ValueKey('spot-asset-edit-walk-in'),
              label: 'Edit',
              onPressed: widget.onEditWalkIn,
            ),
            _textAction(
              key: const ValueKey('spot-asset-redraw-walk-in'),
              label: 'Redraw',
              onPressed: widget.onRedrawWalkIn,
            ),
            _iconAction(
              key: const ValueKey('spot-asset-remove-walk-in'),
              icon: Icons.delete_outline,
              tooltip: 'Remove walk-in route',
              color: Colors.redAccent,
              onPressed: widget.onRemoveWalkIn,
            ),
          ],
        ),
      );
    }

    // Parking
    out.add(_sectionHeader('PARKING'));
    if (parking == null) {
      out.add(
        _addButton(
          key: const ValueKey('spot-asset-add-parking'),
          icon: Icons.local_parking,
          label: 'Add parking',
          onPressed: widget.onSetParking,
        ),
      );
    } else {
      out.add(
        _assetRow(
          key: const ValueKey('spot-asset-parking'),
          icon: Icons.local_parking,
          color: Colors.lightBlueAccent,
          title: parking.displayName,
          actions: [
            _textAction(
              key: const ValueKey('spot-asset-move-parking'),
              label: 'Move',
              onPressed: widget.onSetParking,
            ),
            _iconAction(
              key: const ValueKey('spot-asset-remove-parking'),
              icon: Icons.link_off,
              tooltip: 'Remove parking from spot',
              color: Colors.redAccent,
              onPressed: widget.onRemoveParking,
            ),
          ],
        ),
      );
    }

    // Linked waypoints
    out.add(_sectionHeader('LINKED WAYPOINTS (${widget.linkedPois.length})'));
    if (widget.linkedPois.isEmpty) {
      out.add(_emptyText('No linked waypoints yet.'));
    }
    for (final p in widget.linkedPois) {
      out.add(
        _assetRow(
          key: ValueKey('spot-asset-poi-${p.id}'),
          icon: Icons.place_outlined,
          color: Colors.white70,
          title: '${p.displayName} (${p.waypointType.label})',
          onTap: widget.onFocusLinkedPoi == null
              ? null
              : () => widget.onFocusLinkedPoi!(p),
          actions: [
            if (widget.onEditLinkedPoi != null)
              _iconAction(
                key: ValueKey('spot-asset-edit-poi-${p.id}'),
                icon: Icons.edit_outlined,
                tooltip: 'Edit ${p.displayName}',
                color: Colors.white70,
                onPressed: () => widget.onEditLinkedPoi!(p),
              ),
            _iconAction(
              key: ValueKey('spot-asset-unlink-poi-${p.id}'),
              icon: Icons.link_off,
              tooltip: 'Unlink ${p.displayName}',
              color: Colors.redAccent,
              onPressed: widget.onUnlinkPoi == null
                  ? null
                  : () => widget.onUnlinkPoi!(p),
            ),
          ],
        ),
      );
    }
    out.add(
      Wrap(
        spacing: 8,
        children: [
          _addButton(
            key: const ValueKey('spot-asset-link-waypoint'),
            icon: Icons.add_link,
            label: 'Link waypoint',
            onPressed: widget.onManageLinkedPois,
          ),
          _addButton(
            key: const ValueKey('spot-asset-new-poi'),
            icon: Icons.add_location_alt_outlined,
            label: 'New POI here',
            onPressed: widget.onNewLinkedPoi,
          ),
        ],
      ),
    );

    // Measurements
    out.add(_sectionHeader('MEASUREMENTS (${spot.measurements.length})'));
    if (spot.measurements.isEmpty) {
      out.add(_emptyText('No saved measurements yet.'));
    }
    for (final m in spot.measurements) {
      out.add(
        _assetRow(
          key: ValueKey('spot-asset-measurement-${m.id}'),
          icon: Icons.straighten,
          color: Colors.tealAccent,
          title: '${m.displayLabel} · ${units.distance(m.totalMeters)}',
          onTap: widget.onShowMeasurement == null
              ? null
              : () => widget.onShowMeasurement!(m),
          actions: [
            _iconAction(
              key: ValueKey('spot-asset-rename-measurement-${m.id}'),
              icon: Icons.edit_outlined,
              tooltip: 'Rename measurement',
              color: Colors.white70,
              onPressed: widget.onRenameMeasurement == null
                  ? null
                  : () => widget.onRenameMeasurement!(m.id),
            ),
            _iconAction(
              key: ValueKey('spot-asset-delete-measurement-${m.id}'),
              icon: Icons.delete_outline,
              tooltip: 'Delete measurement',
              color: Colors.redAccent,
              onPressed: widget.onDeleteMeasurement == null
                  ? null
                  : () => widget.onDeleteMeasurement!(m.id),
            ),
          ],
        ),
      );
    }
    out.add(
      _addButton(
        key: const ValueKey('spot-asset-add-measurement'),
        icon: Icons.straighten,
        label: 'New measurement',
        onPressed: widget.onAddMeasurement,
      ),
    );

    // Shots / ballistics
    out.add(_sectionHeader('SHOTS (${spot.ballisticSolutions.length})'));
    if (spot.ballisticSolutions.isEmpty) {
      out.add(_emptyText('No saved shots yet.'));
    }
    for (final b in spot.ballisticSolutions) {
      final onMap = b.hasMapCoordinates;
      out.add(
        _assetRow(
          key: ValueKey('spot-asset-shot-${b.id}'),
          icon: Icons.gps_fixed,
          color: Colors.orangeAccent,
          title:
              '${b.displayLabel} · ${b.rangeYards.round()} yd · '
              '${b.dropMoa.abs().toStringAsFixed(1)} MOA'
              '${onMap ? '' : ' · not on map'}',
          onTap: onMap && widget.onShowBallistic != null
              ? () => widget.onShowBallistic!(b)
              : null,
          actions: [
            if (!onMap)
              _textAction(
                key: ValueKey('spot-asset-set-target-${b.id}'),
                label: 'Set target',
                onPressed: widget.onSetBallisticTarget == null
                    ? null
                    : () => widget.onSetBallisticTarget!(b.id),
              ),
            _iconAction(
              key: ValueKey('spot-asset-rename-shot-${b.id}'),
              icon: Icons.edit_outlined,
              tooltip: 'Rename shot',
              color: Colors.white70,
              onPressed: widget.onRenameBallistic == null
                  ? null
                  : () => widget.onRenameBallistic!(b.id),
            ),
            _iconAction(
              key: ValueKey('spot-asset-delete-shot-${b.id}'),
              icon: Icons.delete_outline,
              tooltip: 'Delete shot',
              color: Colors.redAccent,
              onPressed: widget.onDeleteBallistic == null
                  ? null
                  : () => widget.onDeleteBallistic!(b.id),
            ),
          ],
        ),
      );
    }
    out.add(
      _addButton(
        key: const ValueKey('spot-asset-add-shot'),
        icon: Icons.gps_fixed,
        label: 'New shot',
        onPressed: widget.onAddShot,
      ),
    );
    return out;
  }

  Widget _sectionHeader(String text) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 2),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.7,
      ),
    ),
  );

  Widget _emptyText(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white54, fontSize: 12),
    ),
  );

  Widget _addButton({
    required Key key,
    required IconData icon,
    required String label,
    VoidCallback? onPressed,
  }) {
    if (onPressed == null) return const SizedBox.shrink();
    return TextButton.icon(
      key: key,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.orangeAccent,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      icon: Icon(icon, size: 17),
      label: Text(
        '+ $label',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _textAction({
    required Key key,
    required String label,
    VoidCallback? onPressed,
  }) {
    if (onPressed == null) return const SizedBox.shrink();
    return TextButton(
      key: key,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.orangeAccent,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _iconAction({
    required Key key,
    required IconData icon,
    required String tooltip,
    required Color color,
    VoidCallback? onPressed,
  }) {
    if (onPressed == null) return const SizedBox.shrink();
    return IconButton(
      key: key,
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      padding: EdgeInsets.zero,
      icon: Icon(icon, size: 19, color: color),
    );
  }

  Widget _layerChip({
    required Key key,
    required String label,
    required IconData icon,
    required bool selected,
    required ValueChanged<bool> onSelected,
  }) {
    return FilterChip(
      key: key,
      selected: selected,
      showCheckmark: false,
      avatar: Icon(
        icon,
        size: 14,
        color: selected ? Colors.black : Colors.white60,
      ),
      label: Text(
        label,
        style: TextStyle(
          color: selected ? Colors.black : Colors.white70,
          fontSize: 11.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      selectedColor: Colors.tealAccent,
      backgroundColor: Colors.white10,
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      onSelected: onSelected,
    );
  }

  Widget _assetRow({
    Key? key,
    required IconData icon,
    required Color color,
    required String title,
    VoidCallback? onTap,
    List<Widget> actions = const [],
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
              ),
            ),
            ...actions,
          ],
        ),
      ),
    );
  }
}
