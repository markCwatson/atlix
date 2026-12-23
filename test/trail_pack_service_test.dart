import 'package:atlix/models/hike_track.dart';
import 'package:atlix/screens/map/map_screen.dart';
import 'package:atlix/services/elevation_service.dart';
import 'package:atlix/services/gpx/route_math.dart';
import 'package:atlix/services/trail_pack_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const sampleJson = '''
{
  "version": 1,
  "release_tag": "trails-v1",
  "source_layer": "trails",
  "min_zoom": 7,
  "max_zoom": 14,
  "attribution": "© OpenStreetMap contributors (ODbL)",
  "generated": "2026-12-23T14:20:00Z",
  "packs": [
    {
      "id": "ca-ns",
      "region": "ca-ns",
      "name": "Nova Scotia Trails",
      "file": "ca-ns.pmtiles",
      "names_file": "ca-ns-names.json",
      "size": 12000000,
      "names_size": 150000,
      "sha256": "aaa111",
      "bounds": [-66.5, 43.3, -59.6, 47.1],
      "trails": 200000,
      "named_trails": 2500,
      "source": "OpenStreetMap + Province of Nova Scotia",
      "license": "ODbL 1.0 / OGL-Nova Scotia",
      "notice": "© OpenStreetMap contributors (ODbL)"
    }
  ]
}
''';

  group('TrailIndex & search', () {
    test('parses trail index and matches points', () {
      final idx = TrailIndex.parse(sampleJson);
      expect(idx.packs.length, 1);
      expect(idx.attribution, contains('OpenStreetMap'));
      expect(idx.packsForPoint(44.65, -63.57).map((p) => p.id), ['ca-ns']);
      expect(idx.packsForPoint(40.0, -105.0), isEmpty);
    });

    test('filters and ranks named trails by prefix then distance', () {
      const entries = [
        NamedTrailEntry(
          name: 'Old Skyline Spur',
          kind: 'trail',
          source: 'osm',
          lengthMeters: 1200,
          lat: 44.65,
          lon: -63.57,
          packId: 'ca-ns',
        ),
        NamedTrailEntry(
          name: 'Skyline Trail',
          kind: 'trail',
          source: 'osm',
          ref: 'CB1',
          lengthMeters: 7500,
          lat: 46.72,
          lon: -60.95,
          packId: 'ca-ns',
        ),
        NamedTrailEntry(
          name: 'Bluff Wilderness Trail',
          kind: 'trail',
          source: 'osm',
          lengthMeters: 9200,
          lat: 44.66,
          lon: -63.76,
          packId: 'ca-ns',
        ),
      ];
      final res = TrailPackService.filterAndRankTrails(
        entries,
        'skyline',
        nearLat: 44.65,
        nearLon: -63.57,
      );
      expect(res.map((e) => e.name), ['Skyline Trail', 'Old Skyline Spur']);

      final byRef = TrailPackService.filterAndRankTrails(entries, 'cb1');
      expect(byRef.map((e) => e.name), ['Skyline Trail']);
    });
  });

  group('TrailFeatureInfo & personal trails', () {
    test('parses feature properties and attribution', () {
      final info = TrailFeatureInfo.fromProperties({
        'name': 'Long Trail',
        'ref': 'LT',
        'kind': 'trail',
        'highway': 'usfs_trail',
        'length_m': 4350,
        'source': 'usfs',
      });
      expect(info.displayTitle, 'Long Trail');
      expect(info.typeLabel, 'National Forest Trail');
      expect(info.attributionText, contains('USDA Forest Service'));
      expect(info.attributionText, contains('OpenStreetMap'));
    });

    test('converts saved HikeTrack into followable personal trail GpxRoute', () {
      final now = DateTime.utc(2026, 12, 23, 12, 0);
      final hike = HikeTrack(
        id: 'h1',
        name: 'Ridge Loop',
        startTime: now,
        totalDistanceMeters: 1500,
        activeDurationSeconds: 1200,
        elevationGainMeters: 120,
        elevationLossMeters: 115,
        points: [
          HikePoint(lat: 44.65, lon: -63.57, altitudeMeters: 10, timestamp: now),
          HikePoint(
            lat: 44.66,
            lon: -63.57,
            altitudeMeters: 130,
            timestamp: now.add(const Duration(minutes: 10)),
          ),
        ],
      );
      final route = hikeTrackToPersonalTrail(hike);
      expect(route.id, 'hike-h1');
      expect(route.name, 'Ridge Loop');
      expect(route.segments.single.length, 2);
      final profile = RouteProfile.fromRoute(route);
      expect(profile.hasElevation, isTrue);
      expect(profile.elevationGainMeters, closeTo(120, 0.1));
      expect(profile.totalDistanceMeters, greaterThan(1000));
    });

    test('downsamples trail points preserving endpoints', () {
      final pts = [for (var i = 0; i < 200; i++) (44.0 + i * 0.001, -63.0)];
      final sampled = ElevationService.sampleTrailPoints(pts, maxSamples: 50);
      expect(sampled.length, 50);
      expect(sampled.first, pts.first);
      expect(sampled.last, pts.last);
    });
  });
}
