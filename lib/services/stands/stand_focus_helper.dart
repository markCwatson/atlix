import '../../models/gpx_route.dart';
import '../../models/hunting_spot.dart';
import '../../models/poi.dart';
import '../elevation_service.dart';
import '../gpx/route_math.dart';

/// Pure helpers for Hunting Spot focus mode: waypoint visibility filtering,
/// icon emphasis sizing (replacing rings), and real walk-in route elevation
/// profile loading.
bool isPoiVisibleForHuntingSpot(Poi poi, HuntingSpot spot) {
  if (poi.id == spot.standPoiId) return true;
  if (spot.parkingPoiId != null && poi.id == spot.parkingPoiId) {
    return spot.visibility.showParking;
  }
  if (spot.linkedPoiIds.contains(poi.id)) {
    return spot.visibility.showLinkedPois;
  }
  return false;
}

/// Returns the map icon size for [poi]. While a hunting spot is focused,
/// the selected stand and its associated assets get a clean size emphasis
/// instead of rings around the pins.
double poiIconSizeForHuntingSpot(
  Poi poi,
  HuntingSpot? activeSpot,
  double baseSize,
) {
  if (activeSpot == null) return baseSize;
  if (poi.id == activeSpot.standPoiId) return baseSize * 1.25;
  if (poi.id == activeSpot.parkingPoiId ||
      activeSpot.linkedPoiIds.contains(poi.id)) {
    return baseSize * 1.1;
  }
  return baseSize;
}

/// Loads real elevation profiles for a stand's walk-in route.
///
/// Uses embedded GPX elevation points when present; otherwise fetches real
/// terrain elevations via [ElevationService] (Open-Meteo DEM) and caches them
/// per route geometry. Never invents elevation values when offline.
class StandRouteElevationLoader {
  StandRouteElevationLoader({ElevationService? elevationService})
    : _elevationService = elevationService ?? ElevationService();

  static final StandRouteElevationLoader instance = StandRouteElevationLoader();

  final ElevationService _elevationService;
  final Map<String, RouteProfile> _cache = {};

  static String _cacheKey(GpxRoute route) {
    final pts = route.points;
    if (pts.isEmpty) return route.id;
    return '${route.id}:${pts.length}:'
        '${pts.first.lat.toStringAsFixed(5)},${pts.first.lon.toStringAsFixed(5)}:'
        '${pts.last.lat.toStringAsFixed(5)},${pts.last.lon.toStringAsFixed(5)}';
  }

  /// Synchronous peek of either embedded GPX elevation or a cached terrain
  /// profile, or null if an async fetch is needed.
  RouteProfile? peekProfile(GpxRoute route) {
    final base = RouteProfile.fromRoute(route);
    if (base.hasElevation) return base;
    return _cache[_cacheKey(route)];
  }

  /// Returns a [RouteProfile] with real elevation data when available
  /// (embedded GPX elevation first, then [ElevationService]), or the base
  /// profile with `hasElevation == false` when offline.
  Future<RouteProfile> loadProfile(GpxRoute route) async {
    final base = RouteProfile.fromRoute(route);
    if (base.hasElevation) return base;
    final key = _cacheKey(route);
    final cached = _cache[key];
    if (cached != null) return cached;

    final pts = route.points;
    if (pts.length < 2) return base;

    final coords = [for (final p in pts) (p.lat, p.lon)];
    final sampled = ElevationService.sampleTrailPoints(coords, maxSamples: 60);
    final elevs = await _elevationService.getElevationsMetersOrNull(
      sampled,
      maxSamples: 60,
    );
    if (elevs == null || elevs.length != sampled.length) {
      return base;
    }

    final enriched = [
      for (var i = 0; i < sampled.length; i++)
        GpxPoint(
          lat: sampled[i].$1,
          lon: sampled[i].$2,
          elevationMeters: elevs[i],
        ),
    ];
    final profile = RouteProfile.fromSegments([enriched]);
    _cache[key] = profile;
    return profile;
  }

  void clearCache() => _cache.clear();
}
