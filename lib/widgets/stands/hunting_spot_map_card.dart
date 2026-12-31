import 'package:flutter/material.dart';

import '../../blocs/units_cubit.dart';
import '../../models/gpx_route.dart';
import '../../models/hunting_spot.dart';
import '../../models/poi.dart';
import '../../services/hunt_forecast_service.dart';
import '../../services/stand_wind_service.dart';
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
  });

  @override
  State<HuntingSpotMapCard> createState() => _HuntingSpotMapCardState();
}

class _HuntingSpotMapCardState extends State<HuntingSpotMapCard> {
  bool _expanded = false;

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

    return Material(
      key: const ValueKey('hunting-spot-map-card'),
      color: const Color(0xF216181D),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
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
                // Header row: title, status badge, focus, share, close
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
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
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

                const SizedBox(height: 8),

                // Show All / Hide All row + Details toggle
                Row(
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
                    const SizedBox(width: 8),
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
                    const Spacer(),
                    TextButton.icon(
                      key: const ValueKey('spot-card-expand'),
                      onPressed: () => setState(() => _expanded = !_expanded),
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

                // Individual layer toggle chips
                Wrap(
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

                // Expandable assets list (walk-in, parking, linked POIs, measurements, ballistics)
                if (_expanded) ...[
                  const Divider(color: Colors.white12, height: 18),
                  if (widget.walkInRoute != null)
                    _assetRow(
                      icon: Icons.route,
                      color: Colors.amberAccent,
                      title: 'Walk-in: ${widget.walkInRoute!.name}',
                    ),
                  if (widget.parkingPoi != null)
                    _assetRow(
                      icon: Icons.local_parking,
                      color: Colors.lightBlueAccent,
                      title: 'Parking: ${widget.parkingPoi!.displayName}',
                    ),
                  Row(
                    children: [
                      const Text(
                        'LINKED WAYPOINTS',
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: widget.onManageLinkedPois,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.orangeAccent,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('Manage'),
                      ),
                    ],
                  ),
                  if (widget.linkedPois.isEmpty)
                    const Text(
                      'No linked waypoints yet.',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    )
                  else
                    for (final p in widget.linkedPois)
                      _assetRow(
                        icon: Icons.place_outlined,
                        color: Colors.white70,
                        title: '${p.displayName} (${p.waypointType.label})',
                      ),
                  if (spot.measurements.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'SAVED MEASUREMENTS',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                    ),
                    for (final m in spot.measurements)
                      _assetRow(
                        icon: Icons.straighten,
                        color: Colors.tealAccent,
                        title: '${m.displayLabel} · ${units.distance(m.totalMeters)}',
                        onDelete: widget.onDeleteMeasurement == null
                            ? null
                            : () => widget.onDeleteMeasurement!(m.id),
                      ),
                  ],
                  if (spot.ballisticSolutions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'SAVED BALLISTICS',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                      ),
                    ),
                    for (final b in spot.ballisticSolutions)
                      _assetRow(
                        icon: Icons.gps_fixed,
                        color: Colors.orangeAccent,
                        title:
                            '${b.displayLabel} · ${b.dropMoa.abs().toStringAsFixed(1)} MOA '
                            '(${b.dropClicks.abs()} cl)',
                        onDelete: widget.onDeleteBallistic == null
                            ? null
                            : () => widget.onDeleteBallistic!(b.id),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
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
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      onSelected: onSelected,
    );
  }

  Widget _assetRow({
    required IconData icon,
    required Color color,
    required String title,
    VoidCallback? onDelete,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
            ),
          ),
          if (onDelete != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              onPressed: onDelete,
              icon: const Icon(
                Icons.delete_outline,
                size: 16,
                color: Colors.redAccent,
              ),
            ),
        ],
      ),
    );
  }
}
