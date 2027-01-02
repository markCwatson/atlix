import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart';

/// Kind of imported item to open automatically on the map.
enum MapFocusKind { stand, gpxRoute, hikeTrack, poi }

/// Target passed across navigation or app restart so [MapScreen] flies to
/// and selects an imported stand, route, hike or waypoint.
class MapFocusTarget extends Equatable {
  final MapFocusKind kind;
  final String id;

  const MapFocusTarget({required this.kind, required this.id});

  @override
  List<Object?> get props => [kind, id];
}

/// Process-wide handoff for opening a specific item on [MapScreen] right
/// after a .atlix share import (or when the user taps "Show on map" on a
/// duplicate-only import).
class PendingMapFocus {
  PendingMapFocus._();

  static final ValueNotifier<MapFocusTarget?> pending =
      ValueNotifier<MapFocusTarget?>(null);

  static void request(MapFocusTarget target) {
    pending.value = target;
  }

  static MapFocusTarget? take() {
    final current = pending.value;
    if (current != null) pending.value = null;
    return current;
  }

  static void clear() {
    pending.value = null;
  }

  /// Picks the primary map target from a share import's resolved local IDs.
  /// Priority: stand (hunting spot) > GPX route > hike track > waypoint POI.
  static MapFocusTarget? resolveFromShare(
    Map<String, List<String>> resolvedIds,
  ) {
    final spots = resolvedIds['hunting_spots'];
    if (spots != null && spots.isNotEmpty) {
      return MapFocusTarget(kind: MapFocusKind.stand, id: spots.first);
    }
    final routes = resolvedIds['gpx_routes'];
    if (routes != null && routes.isNotEmpty) {
      return MapFocusTarget(kind: MapFocusKind.gpxRoute, id: routes.first);
    }
    final hikes = resolvedIds['hike_tracks'];
    if (hikes != null && hikes.isNotEmpty) {
      return MapFocusTarget(kind: MapFocusKind.hikeTrack, id: hikes.first);
    }
    final pois = resolvedIds['pois'];
    if (pois != null && pois.isNotEmpty) {
      return MapFocusTarget(kind: MapFocusKind.poi, id: pois.first);
    }
    return null;
  }
}
