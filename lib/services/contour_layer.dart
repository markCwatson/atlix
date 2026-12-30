import 'package:hive_flutter/hive_flutter.dart';

import 'units.dart';

/// Pure logic for the topographic contour-lines overlay (Mapbox Terrain v2
/// vector tiles, source-layer `contour`).
///
/// The map code in `lib/screens/map/_contours.dart` builds the style layers
/// from these constants and expressions, and [OfflineRegionService] uses
/// [contourTileset] so downloaded offline areas include the contour tiles.
class ContourLayer {
  ContourLayer._();

  /// Mapbox Terrain v2 vector tileset.
  static const contourTileset = 'mapbox://mapbox.mapbox-terrain-v2';

  /// Source-layer holding the contour lines.
  static const sourceLayer = 'contour';

  /// Highest zoom the tileset serves contour data at; offline downloads stop
  /// here (higher zooms reuse these tiles).
  static const maxDataZoom = 14;

  /// Index lines are available from zoom 9, full coverage from zoom 12.
  static const minZoom = 9.0;

  static const sourceId = 'atlix-contours-src';
  static const casingLayerId = 'atlix-contours-casing';
  static const minorLayerId = 'atlix-contours-minor';
  static const indexLayerId = 'atlix-contours-index';
  static const labelLayerId = 'atlix-contours-labels';

  /// Bottom-to-top order of the contour layers.
  static const layerIds = [
    casingLayerId,
    minorLayerId,
    indexLayerId,
    labelLayerId,
  ];

  /// Hive 'settings' key for the saved on/off choice.
  static const prefsKey = 'contour_lines_enabled';
  static const _settingsBox = 'settings';

  /// Contour lines except the sea-level coastline (index -1).
  static const List<Object> allContoursFilter = [
    '!=',
    ['get', 'index'],
    -1,
  ];

  /// Index contours: every fifth line (index 5) and every tenth (index 10).
  static const List<Object> indexFilter = [
    'in',
    ['get', 'index'],
    [
      'literal',
      [5, 10],
    ],
  ];

  /// Label text for an index contour, in the user's elevation units:
  /// "1,250 ft" or "380 m". `ele` in the tileset is metres.
  static List<Object> labelExpression(Units units) {
    final Object value = units.isMetric
        ? [
            'round',
            ['get', 'ele'],
          ]
        : [
            'round',
            [
              '/',
              ['get', 'ele'],
              Units.metersPerFoot,
            ],
          ];
    return [
      'concat',
      [
        'number-format',
        value,
        {'locale': 'en'},
      ],
      ' ${units.elevationUnit}',
    ];
  }

  /// Plain-text version of [labelExpression] for tests and previews.
  static String formatLabel(double elevationMeters, Units units) {
    final v = units.elevationValue(elevationMeters).round();
    final digits = v.abs().toString();
    final buf = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
      buf.write(digits[i]);
    }
    return '${v < 0 ? '-' : ''}$buf ${units.elevationUnit}';
  }

  /// Layer id prefixes / markers of layers drawn by the app itself
  /// (waypoints, routes, tracks, overlays) or by the annotation plugin.
  static const _appLayerPrefixes = [
    'hike-track-',
    'trail-pack-',
    'land-pack-',
    'setback-',
    'parcel-pack-',
    'hunt-pack-',
    'camping-',
    'shown-hike-',
    'gpx-route-',
    'trip-',
    'wp-dir-',
    'saved-weather-',
  ];

  /// Annotation manager layers get generated ids: the first 5 characters
  /// of a UUID on iOS (e.g. `B2AD7`), or a running number on Android
  /// (`0`, `1`, ...). Base-style layer ids are descriptive names.
  static final _iosAnnotationId = RegExp(r'^[0-9A-F]{5}$');
  static final _androidAnnotationId = RegExp(r'^[0-9]+$');

  /// True for a style layer that belongs to the app's own content rather
  /// than the base satellite-streets style.
  static bool isAppLayer(String id, String type) {
    final lower = id.toLowerCase();
    if (lower.contains('annotation')) return true;
    if (_iosAnnotationId.hasMatch(id) || _androidAnnotationId.hasMatch(id)) {
      return true;
    }
    if (lower.startsWith('puck') || lower.contains('location-indicator')) {
      return true;
    }
    return _appLayerPrefixes.any(id.startsWith);
  }

  /// Where to insert the contour layers so they sit above the base map but
  /// below the app's waypoints, routes, tracks and overlays.
  ///
  /// [layersBottomToTop] is the style's layers in order. Returns the id of
  /// the lowest app layer (insert below it), or null to add on top when the
  /// app has not added any layers yet (anything it adds later goes on top).
  static String? insertBelowLayerId(
    List<({String id, String type})> layersBottomToTop,
  ) {
    for (final l in layersBottomToTop) {
      if (layerIds.contains(l.id)) continue;
      if (isAppLayer(l.id, l.type)) return l.id;
    }
    return null;
  }

  /// Saved on/off choice. Defaults to off. Never throws.
  static Future<bool> loadEnabled() async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      return box.get(prefsKey) == true;
    } catch (_) {
      return false;
    }
  }

  /// Saves the on/off choice. Never throws.
  static Future<void> saveEnabled(bool enabled) async {
    try {
      final box = Hive.isBoxOpen(_settingsBox)
          ? Hive.box(_settingsBox)
          : await Hive.openBox(_settingsBox);
      await box.put(prefsKey, enabled);
    } catch (_) {
      // Storage unavailable: the choice just won't survive a restart.
    }
  }
}
