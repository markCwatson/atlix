import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' hide Size;

import '../widgets/share_selection.dart';
import '../blocs/hike_calorie_prefs_cubit.dart';
import '../blocs/units_cubit.dart';
import '../models/hike_calorie_profile.dart';
import '../models/hike_track.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../blocs/gpx_route_cubit.dart';
import '../services/gpx/backtrack_route.dart';
import '../services/gpx/gpx_files.dart';
import '../services/gpx/kmz_export.dart';
import '../services/hike_calorie_calculator.dart';
import '../services/scale_bar_units.dart';
import '../widgets/hike_calorie_info_sheet.dart';
import '../widgets/hike_journal_timeline.dart';
import '../widgets/app_notification.dart';
import '../widgets/shown_hike_button.dart';
import 'share_items_screen.dart';

/// Full-screen hike summary with a Mapbox map showing the track and stats.
class HikeSummaryScreen extends StatefulWidget {
  final HikeTrack track;
  final bool viewOnly;
  final Future<void> Function(String name)? onSave;
  final VoidCallback? onDiscard;
  final Future<void> Function(String name)? onRename;
  final Future<HikeTrack?> Function(HikeCalorieProfile profile)?
  onRecalculateCalories;

  /// Replaces the Mapbox map (widget tests have no platform view).
  @visibleForTesting
  final Widget? mapOverride;

  /// Replaces the field journal lookup (tests).
  @visibleForTesting
  final FieldJournalLoader? journalLoader;

  const HikeSummaryScreen({
    super.key,
    required this.track,
    this.viewOnly = false,
    this.onSave,
    this.onDiscard,
    this.onRename,
    this.onRecalculateCalories,
    this.mapOverride,
    this.journalLoader,
  });

  @override
  State<HikeSummaryScreen> createState() => _HikeSummaryScreenState();
}

class _HikeSummaryScreenState extends State<HikeSummaryScreen> {
  final _nameController = TextEditingController();
  bool _layerReady = false;

  /// The hike as last saved (follows a Save Name).
  late HikeTrack _track;

  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _nameController.text = widget.track.name;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  // ── Bounding box for the track ──────────────────────────────────────

  ({double minLat, double maxLat, double minLon, double maxLon}) _bounds() {
    double minLat = 90, maxLat = -90, minLon = 180, maxLon = -180;
    for (final p in widget.track.points) {
      minLat = min(minLat, p.lat);
      maxLat = max(maxLat, p.lat);
      minLon = min(minLon, p.lon);
      maxLon = max(maxLon, p.lon);
    }
    // Expand by 20% so the track doesn't hug the edges
    final latPad = (maxLat - minLat) * 0.20;
    final lonPad = (maxLon - minLon) * 0.20;
    return (
      minLat: minLat - latPad,
      maxLat: maxLat + latPad,
      minLon: minLon - lonPad,
      maxLon: maxLon + lonPad,
    );
  }

  CameraOptions _initialCamera() {
    if (widget.track.points.isEmpty) {
      return CameraOptions(
        center: Point(coordinates: Position(-98.58, 39.83)),
        zoom: 4,
      );
    }
    final b = _bounds();
    final centerLat = (b.minLat + b.maxLat) / 2;
    final centerLon = (b.minLon + b.maxLon) / 2;
    return CameraOptions(
      center: Point(coordinates: Position(centerLon, centerLat)),
      zoom: 14,
    );
  }

  Future<void> _onMapCreated(MapboxMap map) async {
    applyScaleBarUnits(map, context.readUnits);
    // Fit to track bounds with padding
    if (widget.track.points.length >= 2) {
      final b = _bounds();
      await map.flyTo(
        CameraOptions(
          center: Point(
            coordinates: Position(
              (b.minLon + b.maxLon) / 2,
              (b.minLat + b.maxLat) / 2,
            ),
          ),
        ),
        MapAnimationOptions(duration: 0),
      );

      // Use coordinate bounds to fit
      final cameraForBounds = await map.cameraForCoordinateBounds(
        CoordinateBounds(
          southwest: Point(coordinates: Position(b.minLon, b.minLat)),
          northeast: Point(coordinates: Position(b.maxLon, b.maxLat)),
          infiniteBounds: false,
        ),
        MbxEdgeInsets(top: 60, left: 40, bottom: 60, right: 40),
        null,
        null,
        null,
        null,
      );
      await map.flyTo(cameraForBounds, MapAnimationOptions(duration: 800));
    }

    // Draw the track on the map
    await _drawTrack(map);
  }

  String _pointsGeoJson() {
    final features = widget.track.points
        .map(
          (p) =>
              '{"type":"Feature","geometry":{"type":"Point","coordinates":[${p.lon},${p.lat}]},"properties":{}}',
        )
        .join(',');
    return '{"type":"FeatureCollection","features":[$features]}';
  }

  Future<void> _drawTrack(MapboxMap map) async {
    if (_layerReady || widget.track.points.length < 2) return;

    final coords = widget.track.points
        .map((p) => Position(p.lon, p.lat))
        .toList();
    final lineString = LineString(coordinates: coords);
    final geojson =
        '{"type":"Feature","geometry":${lineString.toJson()},"properties":{}}';

    await map.style.addSource(
      GeoJsonSource(id: 'hike-track-source', data: geojson),
    );
    await map.style.addLayer(
      LineLayer(
        id: 'hike-track-line',
        sourceId: 'hike-track-source',
        lineColor: Colors.teal.toARGB32(),
        lineWidth: 3.0,
        lineOpacity: 0.5,
      ),
    );
    await map.style.addSource(
      GeoJsonSource(id: 'hike-track-pts', data: _pointsGeoJson()),
    );
    await map.style.addLayer(
      CircleLayer(
        id: 'hike-track-circles',
        sourceId: 'hike-track-pts',
        circleRadius: 4.0,
        circleColor: Colors.teal.toARGB32(),
        circleStrokeWidth: 1.5,
        circleStrokeColor: Colors.white.toARGB32(),
        circleOpacity: 0.9,
      ),
    );
    _layerReady = true;
  }

  // ── Build ─────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final units = context.units;

    return Scaffold(
      backgroundColor: Colors.grey[900],
      appBar: AppBar(
        backgroundColor: Colors.grey[850],
        foregroundColor: Colors.white,
        title: Text(widget.viewOnly ? 'Hike Summary' : 'Hike Complete!'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () {
            if (widget.viewOnly) {
              Navigator.pop(context);
            } else {
              _confirmDiscard();
            }
          },
        ),
        actions: [
          if (widget.viewOnly)
            ShareItemButton(
              domain: 'hikes',
              id: _track.id,
              tooltip: 'Share hike',
              alternative: ShareAlternative(
                key: 'hike-share-gpx',
                label: 'Export GPX',
                description: 'A GPX track for other mapping apps',
                icon: Icons.route,
                onShare: (anchor) => GpxFiles.shareHike(anchor, _track),
              ),
            moreAlternatives: [
              ShareAlternative(
                key: 'hike-share-kmz',
                label: 'Export KMZ (Google Earth)',
                description: 'A KMZ track that opens in Google Earth',
                icon: Icons.public,
                onShare: (anchor) async {
                  final bytes = await KmzExport.build(
                    name: _track.name,
                    tracks: [KmzExport.hike(_track)],
                  );
                  if (anchor.mounted) {
                    await KmzExport.share(anchor, _track.name, bytes);
                  }
                },
              ),
            ],
            ),
        ],
      ),
      body: Column(
        children: [
          // Map taking roughly the top half
          Expanded(
            flex: 3,
            child: ClipRRect(
              child:
                  widget.mapOverride ??
                  MapWidget(
                    key: const ValueKey('hikeSummaryMap'),
                    cameraOptions: _initialCamera(),
                    styleUri: MapboxStyles.SATELLITE_STREETS,
                    onMapCreated: _onMapCreated,
                    gestureRecognizers: const {},
                  ),
            ),
          ),

          // Stats + actions in the bottom section
          Expanded(
            flex: 4,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              child: Column(
                children: [
                  const Icon(
                    Icons.directions_walk,
                    color: Colors.teal,
                    size: 36,
                  ),
                  const SizedBox(height: 8),
                  // Stats grid
                  Row(
                    children: [
                      _stat(
                        'Distance',
                        units.distance(
                          track.totalDistanceMeters,
                          precise: true,
                        ),
                        '',
                      ),
                      _stat('Time', track.formattedDuration, ''),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _stat(
                        'Elev Gain',
                        '↑ ${units.elevation(track.elevationGainMeters)}',
                        '',
                      ),
                      _stat(
                        'Elev Loss',
                        '↓ ${units.elevation(track.elevationLossMeters)}',
                        '',
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _stat(
                        'Avg Pace',
                        units.paceFromMinPerKm(track.paceMinPerKm),
                        '',
                      ),
                      _stat('Points', '${track.points.length}', ''),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _buildCaloriesCard(context),
                  const SizedBox(height: 20),
                  HikeJournalTimeline(
                    track: track,
                    loader: widget.journalLoader,
                  ),

                  // Editable name — always shown
                  const SizedBox(height: 20),
                  TextField(
                    controller: _nameController,
                    style: const TextStyle(color: Colors.white),
                    decoration: const InputDecoration(
                      labelText: 'Hike Name',
                      labelStyle: TextStyle(color: Colors.white54),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.white24),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: Colors.teal),
                      ),
                    ),
                  ),

                  if (!widget.viewOnly) ...[
                    const SizedBox(height: 20),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 48),
                      ),
                      onPressed: () async {
                        await widget.onSave?.call(_nameController.text);
                        if (context.mounted) Navigator.pop(context, true);
                      },
                      child: const Text('Save Hike'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _confirmDiscard,
                      child: const Text(
                        'Discard',
                        style: TextStyle(color: Colors.white54),
                      ),
                    ),
                  ],

                  if (widget.viewOnly) ...[
                    const SizedBox(height: 20),
                    ShownHikeButton(
                      track: _track,
                      // Back to the main map, which fits the camera to it.
                      onShown: () =>
                          Navigator.of(context).popUntil((r) => r.isFirst),
                    ),
                    if (_track.points.length >= 2) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        key: const Key('hike-backtrack-btn'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.deepOrangeAccent,
                          side: const BorderSide(color: Colors.deepOrangeAccent),
                          minimumSize: const Size(double.infinity, 46),
                        ),
                        icon: const Icon(Icons.u_turn_left),
                        label: const Text('Back-Track Out'),
                        onPressed: () async {
                          final route = BacktrackRoute.fromHike(_track);
                          if (route == null) return;
                          GpxRouteCubit? cubit;
                          try {
                            cubit = context.read<GpxRouteCubit>();
                          } catch (_) {
                            cubit = null;
                          }
                          if (cubit == null) return;
                          await cubit.saveRoute(route, activate: true);
                          if (context.mounted) {
                            Navigator.of(context).popUntil((r) => r.isFirst);
                          }
                        },
                      ),
                    ],
                  ],

                  if (widget.viewOnly)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (widget.onRename != null)
                            Padding(
                              padding: const EdgeInsets.only(right: 16),
                              child: ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.teal,
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () async {
                                  final name = _nameController.text.trim();
                                  await widget.onRename?.call(name);
                                  if (name.isNotEmpty) {
                                    setState(
                                      () => _track = _track.withName(name),
                                    );
                                  }
                                  if (context.mounted) {
                                    AppNotification.success(
                                      context,
                                      'Name updated',
                                    );
                                  }
                                },
                                child: const Text('Save Name'),
                              ),
                            ),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text(
                              'Done',
                              style: TextStyle(color: Colors.white54),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDiscard() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: Colors.grey[850],
        title: const Text(
          'Discard Hike?',
          style: TextStyle(color: Colors.white),
        ),
        content: const Text(
          'This hike will not be saved.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, true),
            child: const Text('Discard', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      widget.onDiscard?.call();
      Navigator.pop(context, false);
    }
  }

  Future<void> _applyUpdatedProfile(HikeCalorieProfile profile) async {
    if (widget.onRecalculateCalories != null) {
      final updated = await widget.onRecalculateCalories!(profile);
      if (updated != null && mounted) {
        setState(() => _track = updated);
        return;
      }
    }
    final est = HikeCalorieCalculator.estimateSavedTrack(_track, profile);
    if (mounted) {
      setState(() {
        _track = _track.copyWith(
          caloriesKcal: est.totalKcal,
          bodyWeightKg: est.bodyWeightKg,
          packWeightKg: est.packWeightKg,
          terrainFactor: est.terrainFactor,
          usedDefaultBodyWeight: est.usedDefaultBodyWeight,
        );
      });
    }
  }

  Widget _buildCaloriesCard(BuildContext context) {
    final profile = context.hikeCalorieProfile;
    final units = context.units;
    final effectiveKcal =
        _track.caloriesKcal ??
        HikeCalorieCalculator.estimateSavedTrack(_track, profile).totalKcal;
    final usedDefault =
        _track.usedDefaultBodyWeight ?? !profile.hasCustomBodyWeight;
    final packKg = _track.packWeightKg ?? profile.effectivePackWeightKg;
    final terrain = _track.terrainFactor != null
        ? HikeTerrain.fromFactor(_track.terrainFactor)
        : profile.terrain;

    return Container(
      key: const ValueKey('hike-summary-calories-card'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      margin: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.grey[800],
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.local_fire_department,
                color: Colors.orangeAccent,
                size: 16,
              ),
              const SizedBox(width: 4),
              const Text(
                'Est. Calories (Gross)',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
              const SizedBox(width: 4),
              InkWell(
                key: const ValueKey('hike-summary-calories-info'),
                borderRadius: BorderRadius.circular(12),
                onTap: () => showHikeCalorieInfoSheet(
                  context,
                  track: _track.caloriesKcal != null
                      ? _track
                      : _track.copyWith(caloriesKcal: effectiveKcal),
                  onProfileUpdated: _applyUpdatedProfile,
                ),
                child: const Padding(
                  padding: EdgeInsets.all(2),
                  child: Icon(
                    Icons.info_outline,
                    color: Colors.tealAccent,
                    size: 16,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            HikeCalorieCalculator.formatKcal(effectiveKcal),
            key: const ValueKey('hike-summary-calories-value'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            packKg > 0
                ? '${terrain.label} · ${units.weightFromKg(packKg, decimals: 1)} pack'
                : terrain.label,
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
          if (usedDefault) ...[
            const SizedBox(height: 6),
            GestureDetector(
              key: const ValueKey('hike-summary-set-weight-hint'),
              onTap: () async {
                final updated = await showHikeCalorieProfileDialog(
                  context,
                  initial: profile,
                );
                if (updated == null) return;
                if (context.mounted) {
                  await context.maybeHikeCaloriePrefsCubit?.update(updated);
                }
                await _applyUpdatedProfile(updated);
              },
              child: const Text(
                'Using default weight — tap to set your weight for accuracy',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.amberAccent,
                  fontSize: 11,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.amberAccent,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value, String secondary) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        margin: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: Colors.grey[800],
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (secondary.isNotEmpty)
              Text(
                secondary,
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }
}
