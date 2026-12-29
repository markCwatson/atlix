import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' hide Size;

import '../../models/campsite.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/my_camp_pick_controller.dart';
import '../../services/gps_fix_store.dart';
import '../../services/last_location_store.dart';
import '../../services/scale_bar_units.dart';
import '../../services/startup_camera_controller.dart' show LatLonPoint;
import '../../services/units.dart';
import '../../widgets/camping/my_camp_pick_banner.dart';
import 'my_camp_editor_sheet.dart';

/// Builds a stand-in for the map in tests; call [move] to move the centre.
typedef CampSpotMapBuilder =
    Widget Function(
      BuildContext context,
      LatLonPoint start,
      ValueChanged<LatLonPoint> move,
    );

/// Where a new My Camp's location comes from.
class NewMyCampOptions {
  /// The user's current location; the device GPS by default.
  final Future<LatLonPoint?> Function()? currentLocation;

  /// Where the map starts when the trip has no camp yet.
  final Future<LatLonPoint?> Function()? mapCenter;

  /// Called after a camp is saved, e.g. to refresh the map layer.
  final VoidCallback? onSaved;

  final Units units;

  /// Test stand-in for the Mapbox map.
  final CampSpotMapBuilder? mapBuilder;

  const NewMyCampOptions({
    this.currentLocation,
    this.mapCenter,
    this.onSaved,
    this.units = Units.imperial,
    this.mapBuilder,
  });

  Future<LatLonPoint?> locate() async {
    try {
      return await (currentLocation ?? currentCampLocation)();
    } catch (_) {
      return null;
    }
  }
}

/// The device's current location, asking for permission when needed.
/// Null when location is off, denied or unavailable.
Future<LatLonPoint?> currentCampLocation() async {
  final store = GpsFixStore.instance;
  final latest = store.latest;
  if (latest != null &&
      !store.denied &&
      DateTime.now().difference(latest.receivedAt) <
          const Duration(minutes: 2)) {
    return LatLonPoint(latest.latitude, latest.longitude);
  }
  if (!await geo.Geolocator.isLocationServiceEnabled()) return null;
  var permission = await geo.Geolocator.checkPermission();
  if (permission == geo.LocationPermission.denied) {
    permission = await geo.Geolocator.requestPermission();
  }
  if (permission == geo.LocationPermission.denied ||
      permission == geo.LocationPermission.deniedForever) {
    return null;
  }
  try {
    final pos = await geo.Geolocator.getCurrentPosition(
      locationSettings: const geo.LocationSettings(
        accuracy: geo.LocationAccuracy.high,
      ),
    ).timeout(const Duration(seconds: 15));
    store.report(pos);
    return LatLonPoint(pos.latitude, pos.longitude);
  } catch (_) {
    final known = store.latest;
    if (known != null) return LatLonPoint(known.latitude, known.longitude);
    final last = await geo.Geolocator.getLastKnownPosition();
    return last == null ? null : LatLonPoint(last.latitude, last.longitude);
  }
}

/// Where a new camp's map starts: [near], else the user's location, else
/// the main map's centre or the last place the user looked at.
Future<LatLonPoint> newCampStart(
  NewMyCampOptions options, {
  LatLonPoint? near,
}) async {
  if (near != null) return near;
  final fix = GpsFixStore.instance.latest;
  if (fix != null) return LatLonPoint(fix.latitude, fix.longitude);
  try {
    final center = await options.mapCenter?.call();
    if (center != null) return center;
  } catch (_) {}
  const last = LastLocationStore();
  final viewport = await last.loadViewport();
  if (viewport != null) return viewport.center;
  final saved = await last.load();
  if (saved != null) return saved.point;
  return const LatLonPoint(39.8283, -98.5795);
}

/// Creates a My Camp over the current screen with the same steps as Add
/// Camp in My Camps: choose the spot (on the map or at the current
/// location), then fill in the My Camp editor. The camp is saved to
/// [storage] and returned; null when the user cancels.
Future<Campsite?> createNewMyCamp(
  BuildContext context, {
  required CampingStorageService storage,
  NewMyCampOptions options = const NewMyCampOptions(),
  String initialName = '',
  LatLonPoint? near,
}) async {
  final start = await newCampStart(options, near: near);
  if (!context.mounted) return null;
  final spot = await _pickSpot(context, start, options);
  if (spot == null || !context.mounted) return null;
  var draft = MyCampDraft.fresh(
    id: newMyCampId(),
    lat: spot.lat,
    lon: spot.lon,
    name: initialName.trim(),
  );
  while (true) {
    if (!context.mounted) return null;
    final result = await showMyCampEditor(context, draft, showCancel: true);
    if (result == null) return null;
    if (result.changeLocation) {
      draft = result.draft;
      if (!context.mounted) return null;
      final moved = await _pickSpot(
        context,
        LatLonPoint(draft.lat, draft.lon),
        options,
      );
      if (moved != null) draft = draft.movedTo(moved.lat, moved.lon);
      continue;
    }
    final camp = result.camp;
    if (camp == null) return null;
    await storage.saveMyCamp(camp);
    options.onSaved?.call();
    return camp;
  }
}

Future<LatLonPoint?> _pickSpot(
  BuildContext context,
  LatLonPoint start,
  NewMyCampOptions options,
) => Navigator.of(context).push<LatLonPoint>(
  MaterialPageRoute<LatLonPoint>(
    fullscreenDialog: true,
    builder: (_) => MyCampSpotPicker(start: start, options: options),
  ),
);

/// Full-screen map for choosing a My Camp's spot, with the same crosshair
/// and banner as the main map's My Camp pick mode.
class MyCampSpotPicker extends StatefulWidget {
  final LatLonPoint start;
  final NewMyCampOptions options;

  const MyCampSpotPicker({
    super.key,
    required this.start,
    required this.options,
  });

  @override
  State<MyCampSpotPicker> createState() => _MyCampSpotPickerState();
}

class _MyCampSpotPickerState extends State<MyCampSpotPicker> {
  late LatLonPoint _spot = widget.start;
  MapboxMap? _map;
  bool _locating = false;
  bool _done = false;
  String? _error;

  void _move(LatLonPoint p) {
    if (!mounted || p == _spot) return;
    setState(() => _spot = p);
  }

  void _finish(LatLonPoint? p) {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop(p);
  }

  Future<void> _useSpot() async {
    var spot = _spot;
    try {
      final cam = await _map?.getCameraState();
      if (cam != null) {
        spot = LatLonPoint(
          cam.center.coordinates.lat.toDouble(),
          cam.center.coordinates.lng.toDouble(),
        );
      }
    } catch (_) {}
    _finish(spot);
  }

  Future<void> _useCurrent() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    final here = await widget.options.locate();
    if (!mounted || _done) return;
    if (here == null) {
      setState(() {
        _locating = false;
        _error =
            "Couldn't get your location. Check that location is on, or "
            'move the map to your camp spot.';
      });
      return;
    }
    _finish(here);
  }

  Future<void> _onMapCreated(MapboxMap map) async {
    _map = map;
    try {
      await applyScaleBarUnits(map, widget.options.units);
      if (GpsFixStore.instance.latest != null && !GpsFixStore.instance.denied) {
        await map.location.updateSettings(
          LocationComponentSettings(enabled: true),
        );
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final builder = widget.options.mapBuilder;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: builder != null
                ? builder(context, widget.start, _move)
                : MapWidget(
                    key: const ValueKey('myCampSpotMap'),
                    cameraOptions: CameraOptions(
                      center: Point(
                        coordinates: Position(
                          widget.start.lon,
                          widget.start.lat,
                        ),
                      ),
                      zoom: 13,
                    ),
                    styleUri: MapboxStyles.SATELLITE_STREETS,
                    onMapCreated: _onMapCreated,
                    onCameraChangeListener: (e) {
                      final c = e.cameraState.center.coordinates;
                      _move(LatLonPoint(c.lat.toDouble(), c.lng.toDouble()));
                    },
                  ),
          ),
          const Positioned.fill(child: MyCampPickCrosshair()),
          Positioned(
            top: MediaQuery.of(context).padding.top + 12,
            left: 12,
            right: 12,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: MyCampPickBanner(
                  moving: false,
                  lat: _spot.lat,
                  lon: _spot.lon,
                  onUseSpot: _useSpot,
                  onCancel: () => _finish(null),
                  onUseCurrentLocation: _useCurrent,
                  locating: _locating,
                  error: _error,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
