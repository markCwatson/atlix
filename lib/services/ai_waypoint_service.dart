import 'dart:async';

import '../models/plant_result.dart';
import '../models/poi.dart';
import '../models/track_result.dart';
import 'ai_placement_controller.dart';
import 'ai_poi_mapper.dart';
import 'poi_service.dart';

/// Map hook the AI result screens rely on: how to draw a new pin. The map
/// screen attaches it while it is alive, so result screens (fresh or saved)
/// need no map reference.
class AiWaypointMapHooks {
  /// Draws a newly saved waypoint on the map.
  final Future<void> Function(Poi poi) onAdded;

  const AiWaypointMapHooks({required this.onAdded});
}

/// Why a pin could not be placed.
enum AiPinFailure { nothingIdentified, noLocation, saveFailed }

/// Outcome of [AiWaypointService.confirmPlacement].
class AiPinResult {
  final Poi? poi;
  final AiPinFailure? failure;

  const AiPinResult.saved(Poi this.poi) : failure = null;
  const AiPinResult.failed(AiPinFailure this.failure) : poi = null;

  bool get ok => poi != null;
}

/// Outcome of asking to place an identification on the map.
enum AiPlacementStart { started, nothingIdentified, mapUnavailable }

/// Saves AI identifications as waypoints at a spot the user picks on the map.
///
/// Result screens call [beginPlaceTrack] / [beginPlacePlant], which only
/// starts placement mode; the waypoint is saved by [confirmPlacement] once
/// the user has chosen a spot.
class AiWaypointService {
  AiWaypointService({PoiService? poiService, DateTime Function()? clock})
    : _poiService = poiService ?? PoiService(),
      _clock = clock ?? DateTime.now;

  /// Shared instance used by the app.
  static final AiWaypointService instance = AiWaypointService();

  final PoiService _poiService;
  final DateTime Function() _clock;
  AiWaypointMapHooks? _hooks;

  /// The pending "pick a spot" state, observed by the map screen.
  final AiPlacementController placement = AiPlacementController();

  /// Called by the map screen when it is created.
  void attachMap(AiWaypointMapHooks hooks) => _hooks = hooks;

  /// Called by the map screen when it is disposed.
  void detachMap(AiWaypointMapHooks hooks) {
    if (identical(_hooks, hooks)) _hooks = null;
  }

  /// Starts picking a spot for a track / scat / animal identification.
  AiPlacementStart beginPlaceTrack(TrackResult result) {
    if (!AiPoiMapper.canPinTrack(result)) {
      return AiPlacementStart.nothingIdentified;
    }
    return _begin(
      result.imagePath,
      (loc, id, now, {hikeId, photoPath}) => AiPoiMapper.fromTrack(
        result,
        location: loc,
        id: id,
        now: now,
        hikeId: hikeId,
        photoPath: photoPath,
      ),
    );
  }

  /// Starts picking a spot for a plant identification.
  AiPlacementStart beginPlacePlant(PlantResult result) {
    if (!AiPoiMapper.canPinPlant(result)) {
      return AiPlacementStart.nothingIdentified;
    }
    return _begin(
      result.imagePath,
      (loc, id, now, {hikeId, photoPath}) => AiPoiMapper.fromPlant(
        result,
        location: loc,
        id: id,
        now: now,
        hikeId: hikeId,
        photoPath: photoPath,
      ),
    );
  }

  AiPlacementStart _begin(String? photo, AiPoiBuilder build) {
    if (_hooks == null) return AiPlacementStart.mapUnavailable;
    final probe = build(
      const AiPinLocation(0, 0, isMapCenter: false),
      'preview',
      _clock(),
    );
    if (probe == null) return AiPlacementStart.nothingIdentified;
    placement.begin(
      AiPlacementRequest(
        label: probe.displayName,
        typeId: probe.typeId,
        sourcePhotoPath: photo,
        build: build,
      ),
    );
    return AiPlacementStart.started;
  }

  /// Saves the pending identification at the spot the user picked, with the
  /// identification photo copied into waypoint storage, and tells the map to
  /// draw it. On success placement mode ends; on failure it stays open so
  /// the user can retry.
  Future<AiPinResult> confirmPlacement({String? hikeId}) async {
    final request = placement.request;
    final spot = placement.spot;
    if (request == null) {
      return const AiPinResult.failed(AiPinFailure.nothingIdentified);
    }
    if (spot == null) return const AiPinResult.failed(AiPinFailure.noLocation);

    final now = _clock();
    final id = now.millisecondsSinceEpoch.toString();

    // The photo is a bonus: a missing or unreadable file must not stop the
    // waypoint from being saved.
    String? photoPath;
    final source = request.sourcePhotoPath;
    if (source != null) {
      try {
        photoPath = await _poiService.savePhoto(source, id);
      } catch (_) {
        photoPath = null;
      }
    }

    final poi = request.build(
      AiPinLocation(spot.$1, spot.$2, isMapCenter: false),
      id,
      now,
      hikeId: hikeId,
      photoPath: photoPath,
    );
    if (poi == null) {
      await _poiService.deletePhoto(photoPath);
      return const AiPinResult.failed(AiPinFailure.nothingIdentified);
    }
    try {
      await _poiService.save(poi);
    } catch (_) {
      await _poiService.deletePhoto(photoPath);
      return const AiPinResult.failed(AiPinFailure.saveFailed);
    }
    placement.cancel();
    try {
      await _hooks?.onAdded(poi);
    } catch (_) {
      // Saved; the pin appears next time the map loads its waypoints.
    }
    return AiPinResult.saved(poi);
  }
}
