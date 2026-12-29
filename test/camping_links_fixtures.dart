import 'package:atlix/models/gpx_route.dart';
import 'package:atlix/models/hike_track.dart';
import 'package:atlix/models/poi.dart';
import 'package:atlix/screens/trip_detail_screen.dart' show TripLinkSources;

GpxRoute linkRoute(String id, [String? name]) => GpxRoute(
  id: id,
  name: name ?? 'Route $id',
  segments: const [
    [GpxPoint(lat: 44.0, lon: -63.5), GpxPoint(lat: 44.01, lon: -63.5)],
  ],
  importedAt: DateTime(2026, 12, 1),
);

HikeTrack linkHike(String id) => HikeTrack(
  id: id,
  name: 'Hike $id',
  points: [
    HikePoint(
      lat: 44.2,
      lon: -63.4,
      altitudeMeters: 10,
      timestamp: DateTime(2026, 11, 1, 9),
    ),
    HikePoint(
      lat: 44.21,
      lon: -63.4,
      altitudeMeters: 20,
      timestamp: DateTime(2026, 11, 1, 10),
    ),
  ],
  startTime: DateTime(2026, 11, 1, 9),
  totalDistanceMeters: 1600,
  activeDurationSeconds: 1800,
  elevationGainMeters: 10,
  elevationLossMeters: 0,
);

Poi linkPoi(String id, String typeId, String name) => Poi(
  id: id,
  typeId: typeId,
  name: name,
  latitude: 44.05,
  longitude: -63.45,
  timestamp: DateTime(2026, 12, 1),
);

TripLinkSources linkSources({
  List<GpxRoute> routes = const [],
  List<HikeTrack> hikes = const [],
  List<Poi> pois = const [],
}) => TripLinkSources(
  routes: () async => routes,
  hikes: () async => hikes,
  waypoints: () async => pois,
  offlineRegions: () async => const [],
);

HikeTrack hikeAt(
  String id,
  DateTime at, {
  double meters = 3000,
  double gain = 100,
}) => HikeTrack(
  id: id,
  name: 'Hike $id',
  points: [HikePoint(lat: 44.2, lon: -63.4, altitudeMeters: 10, timestamp: at)],
  startTime: at,
  totalDistanceMeters: meters,
  activeDurationSeconds: 1800,
  elevationGainMeters: gain,
  elevationLossMeters: 0,
);
