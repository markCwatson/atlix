import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'land_http_client.dart';

/// One Newfoundland and Labrador Crown title polygon hit at a tapped point.
class NlCrownTitleHit {
  final String? titleNumber;
  final String? titleType;
  final double? areaSqMeters;

  const NlCrownTitleHit({this.titleNumber, this.titleType, this.areaSqMeters});

  String get label {
    final t = titleType?.trim();
    final n = titleNumber?.trim();
    final parts = <String>[
      if (t != null && t.isNotEmpty) t,
      if (n != null && n.isNotEmpty && n != '0') 'Title $n',
    ];
    return parts.isEmpty ? 'Crown title' : parts.join(', ');
  }

  /// Grants transfer ownership away from the Crown. All other title types
  /// are treated as Crown land.
  bool get isGrant => (titleType ?? '').toLowerCase().contains('grant');

  double? get acres {
    final a = areaSqMeters;
    if (a == null || a <= 0) return null;
    return a / 4046.8564224;
  }
}

/// Live GeoJSON client for the Government of Newfoundland and Labrador
/// LandUseDetails "Crown Titles" layer (MapServer/3).
///
/// The service's /export images come back blank, so Atlix fetches polygons as
/// GeoJSON for the visible area instead. Requests are capped, cached by a
/// snapped bounding box and time out rather than hanging offline.
class NlCrownTitlesService {
  NlCrownTitlesService({http.Client? client}) : _client = client ?? createLandHttpClient();

  static final NlCrownTitlesService instance = NlCrownTitlesService();

  static const String layerUrl =
      'https://www.gov.nl.ca/landuseatlasmaps/rest/services/LandUseDetails/MapServer/3';
  static const String attribution =
      'Crown Titles: Government of Newfoundland and Labrador';

  static const String sourceId = 'atlix-nl-crown-titles-src';
  static const String fillLayerId = 'atlix-nl-crown-titles-fill';
  static const String lineLayerId = 'atlix-nl-crown-titles-line';
  static const String grantFillLayerId = 'atlix-nl-crown-titles-grant-fill';
  static const String grantLineLayerId = 'atlix-nl-crown-titles-grant-line';

  static const List<Object> grantFilter = [
    '==',
    ['get', 'atlix_grant'],
    true,
  ];
  static const List<Object> crownFilter = ['!', grantFilter];

  /// Marks private grants so the map can draw them separately from Crown land.
  static dynamic classifyFeature(dynamic feature) {
    if (feature is! Map || feature['properties'] is! Map) return feature;
    final props = feature['properties'] as Map;
    final type = props['TITLETYPE'];
    return <String, dynamic>{
      ...feature.map((k, v) => MapEntry(k.toString(), v)),
      'properties': <String, dynamic>{
        ...props.map((k, v) => MapEntry(k.toString(), v)),
        'atlix_grant': NlCrownTitleHit(
          titleType: type is String ? type : null,
        ).isGrant,
      },
    };
  }

  /// Only fetched and drawn at this zoom and above.
  static const double minZoom = 12.0;

  static const int pageSize = 2000;
  static const int maxPages = 3;
  static const Duration requestTimeout = Duration(seconds: 20);
  static const Duration cacheTtl = Duration(minutes: 30);
  static const int maxCacheEntries = 12;

  /// Grid that viewport boxes snap to, so small pans reuse cached responses.
  static const double snapDegrees = 0.02;

  final http.Client _client;
  final Map<String, ({DateTime at, String geojson})> _cache = {};
  final Map<String, Future<String?>> _viewportRequests = {};

  @visibleForTesting
  void clearCache() => _cache.clear();

  /// NL bounding box check (island + Labrador), cheap guard before requests.
  static bool inNewfoundlandLabrador(double lat, double lon) =>
      lon >= -67.9 && lon <= -52.5 && lat >= 46.5 && lat <= 60.5;

  /// Snaps [w, s, e, n] outward to [snapDegrees].
  static List<double> snapBounds(List<double> b) {
    double down(double v) => (v / snapDegrees).floor() * snapDegrees;
    double up(double v) => (v / snapDegrees).ceil() * snapDegrees;
    return [down(b[0]), down(b[1]), up(b[2]), up(b[3])];
  }

  static Uri buildQueryUri(
    List<double> bounds, {
    int offset = 0,
    double simplifyDegrees = 0.00005,
  }) {
    return Uri.parse('$layerUrl/query').replace(
      queryParameters: {
        'geometry': bounds.map((v) => v.toStringAsFixed(5)).join(','),
        'geometryType': 'esriGeometryEnvelope',
        'inSR': '4326',
        'spatialRel': 'esriSpatialRelIntersects',
        'outFields': 'OBJECTID,TITLENO,TITLETYPE',
        'returnGeometry': 'true',
        'outSR': '4326',
        'maxAllowableOffset': simplifyDegrees.toString(),
        'orderByFields': 'OBJECTID',
        'resultOffset': '$offset',
        'resultRecordCount': '$pageSize',
        'f': 'geojson',
      },
    );
  }

  static Uri buildPointQueryUri(double lat, double lon) {
    return Uri.parse('$layerUrl/query').replace(
      queryParameters: {
        'geometry': '${lon.toStringAsFixed(6)},${lat.toStringAsFixed(6)}',
        'geometryType': 'esriGeometryPoint',
        'inSR': '4326',
        'spatialRel': 'esriSpatialRelIntersects',
        'outFields': 'OBJECTID,TITLENO,TITLETYPE,SHAPE_Area',
        'returnGeometry': 'false',
        'f': 'json',
      },
    );
  }

  /// GeoJSON FeatureCollection for [bounds] ([w, s, e, n]), from cache when
  /// fresh. Returns null on network failure or timeout (never throws).
  Future<String?> fetchViewport(List<double> bounds) async {
    final snapped = snapBounds(bounds);
    final key = snapped.map((v) => v.toStringAsFixed(3)).join(',');
    final now = DateTime.now();
    final cached = _cache[key];
    if (cached != null && now.difference(cached.at) < cacheTtl) {
      return cached.geojson;
    }
    final pending = _viewportRequests[key];
    if (pending != null) return pending;
    final request = _fetchViewportUncached(snapped, key, cached);
    _viewportRequests[key] = request;
    try {
      return await request;
    } finally {
      if (identical(_viewportRequests[key], request)) {
        _viewportRequests.remove(key);
      }
    }
  }

  Future<String?> _fetchViewportUncached(
    List<double> snapped,
    String key,
    ({DateTime at, String geojson})? cached,
  ) async {
    final now = DateTime.now();
    try {
      final features = <dynamic>[];
      for (var page = 0; page < maxPages; page++) {
        final resp = await _client
            .get(buildQueryUri(snapped, offset: page * pageSize))
            .timeout(requestTimeout);
        if (resp.statusCode != 200) return cached?.geojson;
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map || decoded['features'] is! List) {
          return cached?.geojson;
        }
        features.addAll((decoded['features'] as List).map(classifyFeature));
        final props = decoded['properties'];
        final more =
            decoded['exceededTransferLimit'] == true ||
            (props is Map && props['exceededTransferLimit'] == true);
        if (!more || (decoded['features'] as List).isEmpty) break;
      }
      final geojson = jsonEncode({
        'type': 'FeatureCollection',
        'features': features,
      });
      _cache.remove(key);
      if (_cache.length >= maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[key] = (at: now, geojson: geojson);
      return geojson;
    } catch (e) {
      debugPrint('[NlCrownTitles] viewport fetch failed: $e');
      return cached?.geojson;
    }
  }

  /// Crown title at [lat]/[lon]. Returns (hit, failed): hit is null when the
  /// point is not on a Crown title; failed is true on network errors.
  Future<({NlCrownTitleHit? hit, bool failed})> queryPoint(
    double lat,
    double lon,
  ) async {
    try {
      final resp = await _client
          .get(buildPointQueryUri(lat, lon))
          .timeout(requestTimeout);
      if (resp.statusCode != 200) return (hit: null, failed: true);
      return (hit: parsePointResponse(jsonDecode(resp.body)), failed: false);
    } catch (e) {
      debugPrint('[NlCrownTitles] point query failed: $e');
      return (hit: null, failed: true);
    }
  }

  /// Title details carried by a feature already drawn on the map.
  static NlCrownTitleHit? parseDrawnFeature(Object? properties) {
    if (properties is! Map) return const NlCrownTitleHit();
    final attrs = <String, Object?>{};
    properties.forEach((k, v) {
      if (k != null) attrs[k.toString()] = v;
    });
    return parsePointResponse({
      'features': [
        {'attributes': attrs},
      ],
    });
  }

  static NlCrownTitleHit? parsePointResponse(Object? decoded) {
    if (decoded is! Map) return null;
    final features = decoded['features'];
    if (features is! List || features.isEmpty) return null;
    final first = features.first;
    if (first is! Map || first['attributes'] is! Map) return null;
    final a = first['attributes'] as Map;
    String? str(Object? v) {
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty || s.toLowerCase() == 'null' ? null : s;
    }

    final area = a['SHAPE_Area'];
    return NlCrownTitleHit(
      titleNumber: str(a['TITLENO']),
      titleType: str(a['TITLETYPE']),
      areaSqMeters: area is num ? area.toDouble() : null,
    );
  }
}
