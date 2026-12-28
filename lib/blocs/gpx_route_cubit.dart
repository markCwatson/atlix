import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../models/gpx_route.dart';
import '../services/gpx/gpx_parser.dart';
import '../services/gpx/gpx_route_service.dart';
import '../services/gpx/route_corridor.dart';
import '../services/offline_region_service.dart';

/// Downloads one offline region. Matches [OfflineRegionService.downloadRegion]
/// so tests can swap in a fake.
typedef RouteRegionDownloader =
    Future<void> Function({
      required String id,
      required List<double> bounds,
      Map<String, Object?>? geometry,
      required int maxZoom,
      OfflineProgressCallback? onProgress,
    });

enum RouteDownloadStatus { running, done, failed }

/// Progress of "download offline map along route".
class RouteDownload extends Equatable {
  final String routeId;
  final String routeName;
  final RouteDownloadStatus status;
  final int completed;
  final int required;
  final int bytes;
  final int maxZoom;
  final String? error;

  const RouteDownload({
    required this.routeId,
    required this.routeName,
    required this.status,
    this.completed = 0,
    this.required = 0,
    this.bytes = 0,
    this.maxZoom = 16,
    this.error,
  });

  double get progress => required > 0 ? completed / required : 0;

  RouteDownload copyWith({
    RouteDownloadStatus? status,
    int? completed,
    int? required,
    int? bytes,
    String? error,
  }) => RouteDownload(
    routeId: routeId,
    routeName: routeName,
    status: status ?? this.status,
    completed: completed ?? this.completed,
    required: required ?? this.required,
    bytes: bytes ?? this.bytes,
    maxZoom: maxZoom,
    error: error ?? this.error,
  );

  @override
  List<Object?> get props => [
    routeId,
    status,
    completed,
    required,
    bytes,
    maxZoom,
    error,
  ];
}

class GpxRouteState extends Equatable {
  final List<GpxRoute> routes;
  final String? activeRouteId;

  /// Whether the active route is drawn on the map (hiding keeps it active).
  final bool visible;
  final RouteDownload? download;

  /// Bumped every time the user asks to show a route on the map (Routes
  /// list tap / "Show on map"), even when that route is already the active
  /// one, so the map frames it again.
  final int showSeq;

  /// Bumped every time a saved route's geometry changes (route editing), so
  /// the map and the route card redraw it. Route equality ignores the
  /// points, so this is what tells listeners the line changed.
  final int geometryRev;

  /// Bumped when the Routes list asks to edit a route ("Edit").
  final int editSeq;

  /// Route the last edit request was for.
  final String? editRouteId;

  const GpxRouteState({
    this.routes = const [],
    this.activeRouteId,
    this.visible = true,
    this.download,
    this.showSeq = 0,
    this.geometryRev = 0,
    this.editSeq = 0,
    this.editRouteId,
  });

  GpxRoute? get activeRoute {
    for (final r in routes) {
      if (r.id == activeRouteId) return r;
    }
    return null;
  }

  bool get isDownloading => download?.status == RouteDownloadStatus.running;

  GpxRouteState copyWith({
    List<GpxRoute>? routes,
    String? Function()? activeRouteId,
    bool? visible,
    RouteDownload? Function()? download,
    int? showSeq,
    int? geometryRev,
    int? editSeq,
    String? editRouteId,
  }) => GpxRouteState(
    routes: routes ?? this.routes,
    activeRouteId: activeRouteId != null ? activeRouteId() : this.activeRouteId,
    visible: visible ?? this.visible,
    download: download != null ? download() : this.download,
    showSeq: showSeq ?? this.showSeq,
    geometryRev: geometryRev ?? this.geometryRev,
    editSeq: editSeq ?? this.editSeq,
    editRouteId: editRouteId ?? this.editRouteId,
  );

  @override
  List<Object?> get props => [
    routes,
    activeRouteId,
    visible,
    download,
    showSeq,
    geometryRev,
    editSeq,
  ];
}

/// Imported GPX routes, the active route on the map, and route downloads.
class GpxRouteCubit extends Cubit<GpxRouteState> {
  final GpxRouteService _service;
  final RouteRegionDownloader _download;

  /// Padding either side of the trail for offline downloads.
  static const downloadPaddingMeters = 1000.0;

  GpxRouteCubit({
    required GpxRouteService service,
    RouteRegionDownloader? downloader,
  }) : _service = service,
       _download = downloader ?? _defaultDownloader(),
       super(const GpxRouteState());

  static RouteRegionDownloader _defaultDownloader() {
    final offline = OfflineRegionService();
    return ({
      required id,
      required bounds,
      geometry,
      required maxZoom,
      onProgress,
    }) => offline.downloadRegion(
      id: id,
      bounds: bounds,
      regionGeometry: geometry,
      minZoom: 10,
      maxZoom: maxZoom,
      onProgress: onProgress,
    );
  }

  Future<void> load() async {
    final routes = await _service.loadAll();
    var activeId = await _service.loadActiveId();
    if (activeId != null && !routes.any((r) => r.id == activeId)) {
      activeId = null;
    }
    if (isClosed) return;
    emit(state.copyWith(routes: routes, activeRouteId: () => activeId));
  }

  /// Parse and save a GPX file, then make it the active, visible route.
  /// Throws [GpxFormatException] with a user-facing message on bad input.
  Future<GpxRoute> importGpx(String source, {String? fallbackName}) async {
    final route = GpxParser.parse(source, fallbackName: fallbackName);
    await _service.save(route);
    await _service.saveActiveId(route.id);
    emit(
      state.copyWith(
        routes: [route, ...state.routes.where((r) => r.id != route.id)],
        activeRouteId: () => route.id,
        visible: true,
      ),
    );
    return route;
  }

  /// Save a route built in the app (e.g. the Plan Route tool) and, by
  /// default, make it the active, visible route. Goes through the same
  /// storage as imports, so offline downloads, the route card and GPX export
  /// work unchanged.
  Future<GpxRoute> saveRoute(GpxRoute route, {bool activate = true}) async {
    await _service.save(route);
    if (activate) await _service.saveActiveId(route.id);
    emit(
      state.copyWith(
        routes: [route, ...state.routes.where((r) => r.id != route.id)],
        activeRouteId: activate ? () => route.id : null,
        visible: activate ? true : null,
      ),
    );
    return route;
  }

  Future<void> activate(String id) async {
    if (!state.routes.any((r) => r.id == id)) return;
    await _service.saveActiveId(id);
    if (isClosed) return;
    emit(
      state.copyWith(
        activeRouteId: () => id,
        visible: true,
        showSeq: state.showSeq + 1,
      ),
    );
  }

  /// Replace a saved route's geometry with an edited copy (same id, name
  /// and waypoints), keeping it active and visible. Used by route editing.
  Future<void> updateGeometry(GpxRoute edited) async {
    final current = state.routes.where((r) => r.id == edited.id).firstOrNull;
    if (current == null) return;
    final saved = current.copyWith(segments: edited.segments);
    await _service.save(saved);
    if (isClosed) return;
    emit(
      state.copyWith(
        routes: [for (final r in state.routes) r.id == saved.id ? saved : r],
        geometryRev: state.geometryRev + 1,
      ),
    );
  }

  /// Show [id] on the map and ask the map to start editing it.
  Future<void> requestEdit(String id) async {
    if (!state.routes.any((r) => r.id == id)) return;
    await _service.saveActiveId(id);
    if (isClosed) return;
    emit(
      state.copyWith(
        activeRouteId: () => id,
        visible: true,
        showSeq: state.showSeq + 1,
        editSeq: state.editSeq + 1,
        editRouteId: id,
      ),
    );
  }

  void setVisible(bool visible) => emit(state.copyWith(visible: visible));

  Future<void> clearActive() async {
    await _service.saveActiveId(null);
    emit(state.copyWith(activeRouteId: () => null));
  }

  Future<void> rename(String id, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final routes = [
      for (final r in state.routes) r.id == id ? r.copyWith(name: trimmed) : r,
    ];
    final renamed = routes.where((r) => r.id == id).firstOrNull;
    if (renamed == null) return;
    await _service.save(renamed);
    emit(state.copyWith(routes: routes));
  }

  Future<void> delete(String id) async {
    await _service.delete(id);
    emit(
      state.copyWith(
        routes: state.routes.where((r) => r.id != id).toList(),
        activeRouteId: state.activeRouteId == id ? () => null : null,
      ),
    );
  }

  /// Offline region id for a route, e.g. `route-ridge-loop-1a2b3c4d`.
  static String regionIdFor(GpxRoute route) {
    final slug = route.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final short = route.id.replaceAll('-', '');
    final tail = short.length > 8 ? short.substring(0, 8) : short;
    final head = slug.length > 40 ? slug.substring(0, 40) : slug;
    return 'route-${head.isEmpty ? 'gpx' : head}-$tail';
  }

  /// Download offline tiles for a corridor along the route. Only one route
  /// download runs at a time; the result lands in [GpxRouteState.download].
  Future<void> downloadOffline(String routeId) async {
    if (state.isDownloading) return;
    final route = state.routes.where((r) => r.id == routeId).firstOrNull;
    if (route == null) return;

    final boxes = RouteCorridor.corridor(
      route,
      paddingMeters: downloadPaddingMeters,
    );
    final maxZoom = RouteCorridor.chooseMaxZoom(boxes);
    if (maxZoom == null) {
      emit(
        state.copyWith(
          download: () => RouteDownload(
            routeId: route.id,
            routeName: route.name,
            status: RouteDownloadStatus.failed,
            error:
                'This route is too long to download in one go. Use Offline '
                'Maps to save the areas you need.',
          ),
        ),
      );
      return;
    }

    var dl = RouteDownload(
      routeId: route.id,
      routeName: route.name,
      status: RouteDownloadStatus.running,
      maxZoom: maxZoom,
    );
    emit(state.copyWith(download: () => dl));

    final overall = RouteCorridor.routeBounds(
      route,
      paddingMeters: downloadPaddingMeters,
    );
    try {
      await _download(
        id: regionIdFor(route),
        bounds: overall.first.toList(),
        geometry: RouteCorridor.geometry(boxes),
        maxZoom: maxZoom,
        onProgress: (completed, required, bytes) {
          if (isClosed) return;
          dl = dl.copyWith(
            completed: completed,
            required: required,
            bytes: bytes,
          );
          emit(state.copyWith(download: () => dl));
        },
      );
      if (isClosed) return;
      emit(
        state.copyWith(
          download: () => dl.copyWith(status: RouteDownloadStatus.done),
        ),
      );
    } catch (e) {
      if (isClosed) return;
      emit(
        state.copyWith(
          download: () =>
              dl.copyWith(status: RouteDownloadStatus.failed, error: '$e'),
        ),
      );
    }
  }

  /// Forget a finished/failed download so its banner goes away.
  void dismissDownload() {
    if (state.isDownloading) return;
    emit(state.copyWith(download: () => null));
  }
}
