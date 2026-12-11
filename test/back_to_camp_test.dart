import 'package:atlix/blocs/back_to_camp_cubit.dart';
import 'package:atlix/models/camp_target.dart';
import 'package:atlix/services/back_to_camp_math.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore implements CampTargetStore {
  CampTarget? saved;
  int saves = 0;
  _MemoryStore([this.saved]);
  @override
  Future<CampTarget?> load() async => saved;
  @override
  Future<void> save(CampTarget? target) async {
    saves++;
    saved = target;
  }
}

/// A straight trail heading north from (45, -63), ~11 m between crumbs.
List<LatLon> northTrail(int n) => [
  for (var i = 0; i < n; i++) (lat: 45.0 + i * 0.0001, lon: -63.0),
];

void main() {
  group('bearing & distance', () {
    test('distance matches haversine (1° lat ≈ 69.1 mi)', () {
      final y = BackToCampMath.distanceYards(
        (lat: 0, lon: 0),
        (lat: 1, lon: 0),
      );
      expect(y / 1760, closeTo(69.1, 0.2));
    });
    test('bearing due south / west', () {
      expect(
        BackToCampMath.bearing((lat: 1, lon: 0), (lat: 0, lon: 0)),
        closeTo(180, 0.01),
      );
      expect(
        BackToCampMath.bearing((lat: 0, lon: 1), (lat: 0, lon: 0)),
        closeTo(270, 0.01),
      );
    });
    test('arrow rotation is bearing relative to facing, wrapped 0–360', () {
      expect(BackToCampMath.arrowRotationDegrees(90, null), 90);
      expect(BackToCampMath.arrowRotationDegrees(90, 90), 0);
      expect(BackToCampMath.arrowRotationDegrees(10, 350), closeTo(20, 1e-9));
      expect(BackToCampMath.arrowRotationDegrees(350, 10), closeTo(340, 1e-9));
      expect(BackToCampMath.arrowRotationDegrees(0, 720), 0);
    });
  });

  group('reverse breadcrumb guidance', () {
    test('needs at least two crumbs', () {
      expect(
        BackToCampMath.reverseGuidance(
          crumbs: const [],
          current: (lat: 45, lon: -63),
          target: (lat: 45, lon: -63),
        ),
        isNull,
      );
      expect(
        BackToCampMath.reverseGuidance(
          crumbs: [(lat: 45.0, lon: -63.0)],
          current: (lat: 45, lon: -63),
          target: (lat: 45, lon: -63),
        ),
        isNull,
      );
    });

    test(
      'on trail at the far end: trail distance ≈ trail length, heads south',
      () {
        final trail = northTrail(101); // ~1.1 km
        final g = BackToCampMath.reverseGuidance(
          crumbs: trail,
          current: trail.last,
          target: trail.first,
        )!;
        final straight = BackToCampMath.distanceYards(trail.last, trail.first);
        expect(g.trailYards, closeTo(straight, 2));
        expect(g.isOffTrack, isFalse);
        expect(g.offTrackYards, closeTo(0, 0.01));
        expect(g.nextBearing, closeTo(180, 0.5));
        // Look-ahead: next crumb is ~35 yd back along the trail, not 1 crumb.
        expect(
          g.nextYards,
          inInclusiveRange(BackToCampMath.lookAheadYards, 50),
        );
      },
    );

    test('winding trail: trail distance exceeds straight line', () {
      // Out north 50 crumbs, east 50 crumbs.
      final trail = [
        ...northTrail(51),
        for (var i = 1; i <= 50; i++) (lat: 45.005, lon: -63.0 + i * 0.00014),
      ];
      final g = BackToCampMath.reverseGuidance(
        crumbs: trail,
        current: trail.last,
        target: trail.first,
      )!;
      final straight = BackToCampMath.distanceYards(trail.last, trail.first);
      expect(g.trailYards, greaterThan(straight * 1.3));
      expect(g.nextBearing, closeTo(270, 1)); // first walk back west
    });

    test('off track: points back to the nearest crumb', () {
      final trail = northTrail(101);
      final current = (lat: 45.005, lon: -63.002); // ~160 m west of mid-trail
      final g = BackToCampMath.reverseGuidance(
        crumbs: trail,
        current: current,
        target: trail.first,
      )!;
      expect(g.isOffTrack, isTrue);
      expect(
        g.offTrackYards,
        greaterThan(BackToCampMath.offTrackThresholdYards),
      );
      expect(g.nextBearing, closeTo(90, 2)); // rejoin to the east
      expect(g.next, trail[50]);
    });

    test('at the trailhead end, guidance points at the target itself', () {
      final trail = northTrail(20);
      final target = (lat: 44.9999, lon: -63.0);
      final g = BackToCampMath.reverseGuidance(
        crumbs: trail,
        current: trail.first,
        target: target,
      )!;
      expect(g.next, target);
      expect(g.nextBearing, closeTo(180, 0.5));
    });

    test('target ahead of the hiker walks forward along the trail', () {
      final trail = northTrail(50);
      final g = BackToCampMath.reverseGuidance(
        crumbs: trail,
        current: trail[5],
        target: trail.last,
      )!;
      expect(g.nextBearing, closeTo(0, 0.5));
    });

    test('ignores non-finite crumbs', () {
      final g = BackToCampMath.reverseGuidance(
        crumbs: [(lat: double.nan, lon: 0), ...northTrail(3)],
        current: (lat: 45.0002, lon: -63.0),
        target: (lat: 45.0, lon: -63.0),
      );
      expect(g, isNotNull);
      expect(g!.trailYards.isFinite, isTrue);
    });
  });

  group('CampTarget', () {
    test('json roundtrip and label', () {
      const t = CampTarget(
        kind: CampTargetKind.camp,
        latitude: 44.1,
        longitude: -63.2,
        name: 'Lake site',
        poiId: '123',
      );
      expect(CampTarget.fromJson(t.toJson()), t);
      expect(t.label, 'Camp · Lake site');
      expect(
        const CampTarget(
          kind: CampTargetKind.truck,
          latitude: 0,
          longitude: 0,
        ).label,
        'Truck',
      );
    });
    test('bad json returns null; unknown kind falls back to truck', () {
      expect(CampTarget.fromJson({'latitude': 'x'}), isNull);
      expect(
        CampTarget.fromJson({
          'kind': '??',
          'latitude': 1,
          'longitude': 2,
        })!.kind,
        CampTargetKind.truck,
      );
    });
  });

  group('BackToCampCubit', () {
    const target = CampTarget(
      kind: CampTargetKind.truck,
      latitude: 1,
      longitude: 2,
      poiId: 'p1',
    );

    test('load restores target with HUD hidden', () async {
      final c = BackToCampCubit(store: _MemoryStore(target));
      await c.load();
      expect(c.state.target, target);
      expect(c.state.showHud, isFalse);
      await c.close();
    });

    test('setTarget shows HUD and persists; hide/show/clear', () async {
      final store = _MemoryStore();
      final c = BackToCampCubit(store: store);
      await c.setTarget(target);
      expect(c.state.showHud, isTrue);
      expect(store.saved, target);
      expect(c.isTargetPoi('p1'), isTrue);
      c.hideHud();
      expect(c.state.showHud, isFalse);
      expect(c.state.target, target);
      c.showHud();
      expect(c.state.showHud, isTrue);
      await c.clear();
      expect(c.state.target, isNull);
      expect(store.saved, isNull);
      c.showHud(); // no target: stays hidden
      expect(c.state.showHud, isFalse);
      await c.close();
    });
  });
}
