import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:atlix/blocs/gpx_route_cubit.dart';
import 'package:atlix/services/gpx/gpx_parser.dart';
import 'package:atlix/services/gpx/gpx_route_service.dart';

const _gpx = '''<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
<trk><name>Ridge Loop</name><trkseg>
<trkpt lat="45.0" lon="-63.0"><ele>10</ele></trkpt>
<trkpt lat="45.01" lon="-63.0"><ele>30</ele></trkpt>
</trkseg></trk></gpx>''';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('gpx_cubit_test');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('import saves, activates and survives a reload', () async {
    final cubit = GpxRouteCubit(service: GpxRouteService());
    final route = await cubit.importGpx(_gpx);
    expect(route.name, 'Ridge Loop');
    expect(cubit.state.activeRoute?.id, route.id);
    expect(cubit.state.visible, isTrue);

    final again = GpxRouteCubit(service: GpxRouteService());
    await again.load();
    expect(again.state.routes.single.id, route.id);
    expect(again.state.activeRouteId, route.id);
    await cubit.close();
    await again.close();
  });

  test('bad files throw and change nothing', () async {
    final cubit = GpxRouteCubit(service: GpxRouteService());
    await expectLater(cubit.importGpx(''), throwsA(isA<GpxFormatException>()));
    expect(cubit.state.routes, isEmpty);
    await cubit.close();
  });

  test('hide, clear, rename and delete', () async {
    final cubit = GpxRouteCubit(service: GpxRouteService());
    final r = await cubit.importGpx(_gpx);
    cubit.setVisible(false);
    expect(cubit.state.visible, isFalse);
    expect(cubit.state.activeRouteId, r.id);
    await cubit.activate(r.id);
    expect(cubit.state.visible, isTrue);
    await cubit.clearActive();
    expect(cubit.state.activeRoute, isNull);
    await cubit.rename(r.id, '  New name ');
    expect(cubit.state.routes.single.name, 'New name');
    await cubit.activate(r.id);
    await cubit.delete(r.id);
    expect(cubit.state.routes, isEmpty);
    expect(cubit.state.activeRouteId, isNull);

    final reloaded = GpxRouteCubit(service: GpxRouteService());
    await reloaded.load();
    expect(reloaded.state.routes, isEmpty);
    expect(reloaded.state.activeRouteId, isNull);
    await cubit.close();
    await reloaded.close();
  });

  test('downloadOffline sends a corridor and reports progress', () async {
    final calls = <Map<String, Object?>>[];
    final cubit = GpxRouteCubit(
      service: GpxRouteService(),
      downloader:
          ({
            required id,
            required bounds,
            geometry,
            required maxZoom,
            onProgress,
          }) async {
            calls.add({
              'id': id,
              'bounds': bounds,
              'geometry': geometry,
              'z': maxZoom,
            });
            onProgress?.call(5, 10, 1000);
          },
    );
    final r = await cubit.importGpx(_gpx);
    final seen = <RouteDownloadStatus>[];
    final sub = cubit.stream.listen((s) {
      if (s.download != null) seen.add(s.download!.status);
    });
    await cubit.downloadOffline(r.id);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(calls, hasLength(1));
    expect(calls.single['id'], startsWith('route-ridge-loop-'));
    expect((calls.single['geometry'] as Map)['type'], 'MultiPolygon');
    expect((calls.single['bounds'] as List), hasLength(4));
    expect(calls.single['z'], 16);
    expect(seen.first, RouteDownloadStatus.running);
    expect(cubit.state.download!.status, RouteDownloadStatus.done);
    expect(cubit.state.download!.completed, 5);
    await cubit.close();
  });

  test('download failures are reported, not thrown', () async {
    final cubit = GpxRouteCubit(
      service: GpxRouteService(),
      downloader:
          ({
            required id,
            required bounds,
            geometry,
            required maxZoom,
            onProgress,
          }) async => throw Exception('offline'),
    );
    final r = await cubit.importGpx(_gpx);
    await cubit.downloadOffline(r.id);
    expect(cubit.state.download!.status, RouteDownloadStatus.failed);
    expect(cubit.state.download!.error, contains('offline'));
    cubit.dismissDownload();
    expect(cubit.state.download, isNull);
    await cubit.close();
  });
}
