import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

/// Mapbox options for a saved waypoint pin on the map.
///
/// Waypoint names are deliberately not drawn on the map: when several pins
/// sit close together their labels overlap and become unreadable (Mark,
/// 2026-12-19). The name is still shown in the waypoint detail sheet, editor,
/// lists, sharing and exports.
PointAnnotationOptions waypointMapAnnotationOptions({
  required double latitude,
  required double longitude,
  required String iconImage,
  required double iconSize,
}) {
  return PointAnnotationOptions(
    geometry: Point(coordinates: Position(longitude, latitude)),
    iconImage: iconImage,
    iconSize: iconSize,
    iconAnchor: IconAnchor.BOTTOM,
  );
}
