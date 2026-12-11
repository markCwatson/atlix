import 'dart:async';

import '../models/plant_result.dart';
import '../models/poi.dart';
import '../models/track_result.dart';
import 'ai_poi_mapper.dart';
import 'poi_service.dart';

/// Map hooks the AI result screens use to drop a waypoint: where the map is
/// centred and how to draw a new pin. The map screen attaches them while it
/// is alive, so result screens (fresh or saved) need no map reference.
class AiWaypointMapHooks {
  /// Current map center as (lat, lon), or null if unknown.
  final Future<(double, double)?> Function() mapCenter;

  /// Draws a newly saved waypoint on the map.
  final Future<void> Function(Poi poi) onAdded;

  const AiWaypointMapHooks({required this.mapCenter, required this.onAdded});
}

/// Why a pin could not be dropped.
enum AiPinFailure { nothingIdentified, noLocation, saveFailed }

/// Outcome of [AiWaypointService.dropPlant] / [AiWaypointService.dropTrack].
class AiPinResult {
  final Poi? poi;
  final AiPinFailure? failure;

  const AiPinResult.saved(Poi this.poi) : failure = null;
  const AiPinResult.failed(AiPinFailure this.failure) : poi = null;

  bool get ok => poi != null;
}

/// Saves AI identifications as waypoints and tells the map to draw them.
class AiWaypointService {
  AiWaypointService({PoiService? poiService, DateTime Function()? clock})
    : _poiService = poiService ?? PoiService(),
      _clock = clock ?? DateTime.now;

  /// Shared instance used by the app.
  static final AiWaypointService instance = AiWaypointService();

  final PoiService _poiService;
  final DateTime Function() _clock;
  AiWaypointMapHooks? _hooks;

  /// Called by the map screen when it is created.
  void attachMap(AiWaypointMapHooks hooks) => _hooks = hooks;

  /// Called by the map screen when it is disposed.
  void detachMap(AiWaypointMapHooks hooks) {
    if (identical(_hooks, hooks)) _hooks = null;
  }

  Future<AiPinResult> dropPlant(PlantResult result) {
    if (!AiPoiMapper.canPinPlant(result)) {
      return Future.value(
        const AiPinResult.failed(AiPinFailure.nothingIdentified),
      );
    }
    return _drop(
      result.latitude,
      result.longitude,
      (loc, id, now) =>
          AiPoiMapper.fromPlant(result, location: loc, id: id, now: now),
    );
  }

  Future<AiPinResult> dropTrack(TrackResult result) {
    if (!AiPoiMapper.canPinTrack(result)) {
      return Future.value(
        const AiPinResult.failed(AiPinFailure.nothingIdentified),
      );
    }
    return _drop(
      result.latitude,
      result.longitude,
      (loc, id, now) =>
          AiPoiMapper.fromTrack(result, location: loc, id: id, now: now),
    );
  }

  Future<AiPinResult> _drop(
    double? lat,
    double? lon,
    Poi? Function(AiPinLocation loc, String id, DateTime now) build,
  ) async {
    (double, double)? center;
    if (lat == null || lon == null) {
      try {
        center = await _hooks?.mapCenter();
      } catch (_) {
        center = null;
      }
    }
    final loc = AiPoiMapper.resolveLocation(
      sightingLat: lat,
      sightingLon: lon,
      mapCenterLat: center?.$1,
      mapCenterLon: center?.$2,
    );
    if (loc == null) return const AiPinResult.failed(AiPinFailure.noLocation);

    final now = _clock();
    final poi = build(loc, now.millisecondsSinceEpoch.toString(), now);
    if (poi == null) {
      return const AiPinResult.failed(AiPinFailure.nothingIdentified);
    }
    try {
      await _poiService.save(poi);
    } catch (_) {
      return const AiPinResult.failed(AiPinFailure.saveFailed);
    }
    try {
      await _hooks?.onAdded(poi);
    } catch (_) {
      // Saved; the pin appears next time the map loads its waypoints.
    }
    return AiPinResult.saved(poi);
  }
}
