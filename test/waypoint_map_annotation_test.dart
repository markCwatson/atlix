import 'dart:io';

import 'package:atlix/screens/map/waypoint_map_annotation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

void main() {
  test('saved waypoint map pins show only the icon, no name label', () {
    final o = waypointMapAnnotationOptions(
      latitude: 45.07,
      longitude: -64.49,
      iconImage: 'wp-coyote',
      iconSize: 0.9,
    );
    expect(o.geometry.coordinates.lat, 45.07);
    expect(o.geometry.coordinates.lng, -64.49);
    expect(o.iconImage, 'wp-coyote');
    expect(o.iconSize, 0.9);
    expect(o.iconAnchor, IconAnchor.BOTTOM);
    // No text of any kind on the pin.
    expect(o.textField, isNull);
    expect(o.textSize, isNull);
    expect(o.textColor, isNull);
    expect(o.textHaloColor, isNull);
    expect(o.textOffset, isNull);
  });

  test('the map screen draws saved waypoints through the icon-only options', () {
    final poi = File('lib/screens/map/_poi.dart').readAsStringSync();
    final start = poi.indexOf('Future<void> _addPoiAnnotation(');
    expect(start, greaterThan(-1));
    final body = poi.substring(start, poi.indexOf('\n  }', start));
    expect(body, contains('waypointMapAnnotationOptions('));
    expect(body, isNot(contains('textField')));
    expect(body, isNot(contains('displayName')));
  });
}
