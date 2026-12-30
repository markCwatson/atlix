import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../widgets/share_selection.dart';
import '../share_items_screen.dart';
import '../../models/camping_trip.dart';
import '../../models/campsite.dart';
import '../../models/hike_track.dart';
import '../../models/location_weather.dart';
import '../../models/poi.dart';
import '../../models/trip.dart';
import '../../services/async_guard.dart';
import '../../services/camping/camp_picker.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/camping/camping_trip_forecast.dart';
import '../../services/camping/camping_offline_maps.dart';
import '../../services/camping/camping_storage_service.dart';
import '../../services/camping/camping_trip_lifecycle.dart';
import '../../services/camping/camping_trip_extras.dart';
import '../../services/camping/camping_trip_links.dart';
import '../../services/location_weather_service.dart';
import '../../services/startup_camera_controller.dart' show LatLonPoint;
import '../../services/units.dart';
import '../../services/waypoint_directions_service.dart';
import '../../widgets/app_notification.dart';
import '../../widgets/camping/camping_extras.dart';
import '../../widgets/camping/camping_trip_photos.dart';
import '../../widgets/camping/camping_trip_status.dart';
import '../../widgets/camping/camping_trip_weather_section.dart';
import '../../widgets/sky/tonights_sky_card.dart';
import '../offline_regions_screen.dart';
import '../sky/star_finder_screen.dart';
import '../trip_detail_screen.dart' show TripLinkSources;
import 'camping_start_sheet.dart';
import 'camping_trip_plan_tab.dart';
import 'new_my_camp_flow.dart';

/// Date picker for the first night of a camping trip.
Future<DateTime?> pickCampingStartDate(
  BuildContext context,
  DateTime? current, {
  DateTime? now,
}) async {
  final today = campingAddDays(now ?? DateTime.now(), 0);
  final initial = current == null ? today : campingAddDays(current, 0);
  final first = initial.isBefore(DateTime(2000)) ? initial : DateTime(2000);
  final last = initial.isAfter(DateTime(2100)) ? initial : DateTime(2100);
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: first,
    lastDate: last,
    helpText: 'First night at camp',
  );
  return picked == null ? null : campingAddDays(picked, 0);
}

enum _NightAction { changeCamp, site, moveUp, moveDown, remove }

/// Per-night fetch outcome for this screen session.
enum _FetchState { loading, ok, failed }

/// Multi-night camping trip detail screen with dated nightly camps, drive
/// legs, per-night weather forecasts, and an editable packing checklist.
class CampingTripDetailScreen extends StatefulWidget {
  final CampingTrip trip;
  final List<Campsite> availableSites;
  final Units units;
  final CampingStorageService? storage;
  final ValueChanged<Campsite>? onDirections;
  final Future<LocationWeather?> Function(double lat, double lon)? fetchWeather;

  /// Trip forecast fetch override for tests; [fetchWeather] is used if unset.
  final Future<LocationWeather?> Function(double lat, double lon)?
  fetchTripWeather;
  final Future<WaypointDirectionsRoute> Function({
    required double fromLat,
    required double fromLon,
    required double toLat,
    required double toLon,
    required String targetName,
  })?
  fetchLeg;

  /// Clock override for tests.
  final DateTime Function()? clock;

  /// Map actions (route builder, drop waypoint, show on map).
  final CampingTripMapHooks? mapHooks;

  /// Where routes, hikes and waypoints come from; the device by default.
  final TripLinkSources? linkSources;

  /// Tab to open on; [planTab] is the day plans, routes and waypoints.
  final int initialTab;
  static const int planTab = 1;

  /// Offline map regions; the device store by default.
  final CampingOfflineMaps? offlineMaps;

  /// Opens the offline map download for [bounds]; Offline Maps by default.
  final Future<void> Function(List<double> bounds, String name)?
  openOfflineMaps;

  /// Photo picker override for tests.
  final CampingPhotoPicker? pickPhoto;

  /// Share sheet override for tests.
  final Future<void> Function(String text)? shareText;

  /// Location sources for New My Camp; the map and device GPS by default.
  final NewMyCampOptions? newMyCamp;

  const CampingTripDetailScreen({
    super.key,
    required this.trip,
    required this.availableSites,
    this.units = Units.imperial,
    this.storage,
    this.onDirections,
    this.fetchWeather,
    this.fetchTripWeather,
    this.fetchLeg,
    this.clock,
    this.mapHooks,
    this.linkSources,
    this.initialTab = 0,
    this.offlineMaps,
    this.openOfflineMaps,
    this.pickPhoto,
    this.shareText,
    this.newMyCamp,
  });

  @override
  State<CampingTripDetailScreen> createState() =>
      _CampingTripDetailScreenState();
}

class _CampingTripDetailScreenState extends State<CampingTripDetailScreen> {
  CampingStorageService get _storage =>
      widget.storage ?? CampingStorageService.instance;
  DateTime get _now => (widget.clock ?? DateTime.now)();
  late CampingTrip _trip;
  int _refreshGen = 0;

  /// Forecasts fetched this session, by location.
  final Map<String, LocationWeather> _forecasts = {};
  final Map<String, _FetchState> _fetchState = {};
  final Map<String, ({double meters, double seconds, bool isStraightLine})>
  _legs = {};

  static String _spot(CampingTripNight n) => '${n.lat},${n.lon}';
  static String _legKey(CampingTripNight a, CampingTripNight b) =>
      '${_spot(a)}->${_spot(b)}';

  @override
  void initState() {
    super.initState();
    _trip = widget.trip;
    if (_trip.isCompleted) unawaited(_loadHikes());
    unawaited(_loadWaypoints());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshEnrichments();
    });
  }

  Future<void> _save(CampingTrip updated) async {
    final relinked = !identical(updated.waypointIds, _trip.waypointIds);
    setState(() => _trip = updated);
    if (relinked) unawaited(_loadWaypoints());
    // A forecast saved in the background while this screen was open must not
    // be lost when this screen saves its own copy.
    var toSave = updated;
    try {
      final stored = await _storage.loadTrip(updated.id);
      final mine = updated.tripForecast;
      final theirs = stored?.tripForecast;
      if (theirs != null &&
          (mine == null || theirs.fetchedAt.isAfter(mine.fetchedAt))) {
        toSave = updated.copyWith(
          tripForecast: theirs,
          updatedAt: updated.updatedAt,
        );
        if (identical(_trip, updated) && mounted) {
          setState(() => _trip = toSave);
        }
      }
    } catch (_) {}
    await _storage.saveTrip(toSave);
  }

  // ---------------------------------------------------------------------
  // Trip Weather section
  // ---------------------------------------------------------------------

  TripForecastFetch _tripForecastState = TripForecastFetch.idle;
  final Map<String, LocationWeather> _tripForecasts = {};
  int _tripForecastGen = 0;

  /// Fetches the trip forecast for every camp and saves it on the trip.
  /// Runs each time the details open, after the dates or camps change, on
  /// pull to refresh and from "Check for forecast".
  Future<void> _refreshTripForecast({bool fresh = false}) async {
    final gen = ++_tripForecastGen;
    final now = _now;
    if (!CampingTripForecastPlanner.shouldFetch(_trip, now)) {
      if (_tripForecastState != TripForecastFetch.idle && mounted) {
        setState(() => _tripForecastState = TripForecastFetch.idle);
      }
      return;
    }
    final spots = CampingTripForecastPlanner.spotsToFetch(_trip, now);
    if (spots.isEmpty) {
      // Every remaining trip day is beyond the window. Still let a manual
      // check ask, in case the window has moved on.
      if (!fresh) {
        if (mounted) {
          setState(() => _tripForecastState = TripForecastFetch.idle);
        }
        return;
      }
      for (final n in _trip.nights) {
        if (!spots.any((s) => s.lat == n.lat && s.lon == n.lon)) spots.add(n);
      }
    }
    final fetcher =
        widget.fetchTripWeather ??
        (widget.fetchWeather == null
            ? CampingTripForecastPlanner.fetch
            : (double lat, double lon) => widget.fetchWeather!(lat, lon));
    if (fresh &&
        widget.fetchWeather == null &&
        widget.fetchTripWeather == null) {
      LocationWeatherService.instance.clearCache();
    }
    setState(() => _tripForecastState = TripForecastFetch.loading);
    final fetched = <String, LocationWeather>{};
    final fetchedAt = <String, DateTime>{};
    await awaitOrNull(
      Future.wait([
        for (final s in spots)
          () async {
            LocationWeather? w;
            try {
              w = await fetcher(s.lat, s.lon);
            } catch (_) {}
            if (w == null || w.daily.isEmpty) return;
            final key = CampingTripForecastPlanner.spotKey(s.lat, s.lon);
            fetched[key] = w;
            fetchedAt[key] = _now;
          }(),
      ]),
      const Duration(seconds: 20),
    );
    if (!mounted || gen != _tripForecastGen) return;
    if (fetched.isEmpty) {
      setState(() => _tripForecastState = TripForecastFetch.failed);
      return;
    }
    _tripForecasts.addAll(fetched);
    try {
      final stored = await _storage.updateTripForecast(_trip.id, (latest) {
        return CampingTripForecastPlanner.merge(
          trip: latest,
          fetched: fetched,
          fetchedAt: fetchedAt,
          now: now,
        );
      });
      if (!mounted || gen != _tripForecastGen) return;
      setState(() {
        if (stored != null) {
          _trip = stored.tripForecast == null
              ? _trip.copyWith(
                  clearTripForecast: true,
                  updatedAt: _trip.updatedAt,
                )
              : _trip.copyWith(
                  tripForecast: stored.tripForecast,
                  updatedAt: _trip.updatedAt,
                );
        }
        _tripForecastState = TripForecastFetch.ok;
      });
    } catch (_) {
      if (mounted && gen == _tripForecastGen) {
        setState(() => _tripForecastState = TripForecastFetch.failed);
      }
    }
  }

  Widget _buildTripWeather() => CampingTripWeatherSection(
    trip: _trip,
    units: widget.units,
    now: _now,
    fetchState: _tripForecastState,
    fetched: _tripForecasts,
    onCheck: () => unawaited(_refreshTripForecast(fresh: true)),
  );

  Future<void> _saveNights(CampingTrip updated) async {
    await _save(updated.withoutStaleWeather());
    if (mounted) await _refreshEnrichments();
  }

  Future<void> _refreshEnrichments() async {
    final gen = ++_refreshGen;
    await Future.wait([
      _refreshWeather(gen),
      _refreshLegs(gen),
      _refreshTripForecast(),
    ]);
  }

  int _weatherGen = 0;

  Future<void> _refreshWeather(int gen) async {
    // A finished trip keeps the forecasts it was camped with.
    if (_trip.isCompleted) return;
    final weatherGen = ++_weatherGen;
    final weatherFetcher =
        widget.fetchWeather ?? LocationWeatherService.instance.fetch;
    final spots = <String, CampingTripNight>{};
    for (var i = 0; i < _trip.nights.length; i++) {
      final n = _trip.nights[i];
      if (!CampingForecast.mayBeForecast(_trip.nightDate(i), _now)) continue;
      if (_fetchState[_spot(n)] == _FetchState.ok) continue;
      spots[_spot(n)] = n;
    }
    if (spots.isNotEmpty) {
      _fetchState.addAll({for (final k in spots.keys) k: _FetchState.loading});
      if (mounted) _rebuild();
      await Future.wait([
        for (final entry in spots.entries)
          () async {
            LocationWeather? w;
            try {
              w = await weatherFetcher(entry.value.lat, entry.value.lon);
            } catch (_) {}
            if (weatherGen != _weatherGen) return;
            if (w != null && w.daily.isNotEmpty) {
              _forecasts[entry.key] = w;
              _fetchedAt[entry.key] = _now;
              _fetchState[entry.key] = _FetchState.ok;
            } else {
              _fetchState[entry.key] = _FetchState.failed;
            }
          }(),
      ]);
    }
    if (!mounted || gen != _refreshGen || weatherGen != _weatherGen) return;
    await _storeWeather();
  }

  final Map<String, DateTime> _fetchedAt = {};

  void _rebuild() {
    if (!mounted) return;
    setState(() {});
  }

  /// Writes the forecasts that match each night's date onto the trip.
  Future<void> _storeWeather() async {
    final next = <CampingNightWeather>[];
    for (var i = 0; i < _trip.nights.length; i++) {
      final n = _trip.nights[i];
      final date = _trip.nightDate(i);
      if (date == null) continue;
      final forecast = _forecasts[_spot(n)];
      final fresh = forecast == null
          ? null
          : CampingForecast.snapshot(
              night: n,
              date: date,
              weather: forecast,
              fetchedAt: _fetchedAt[_spot(n)] ?? _now,
            );
      final saved = _trip.savedWeather(i);
      final chosen = fresh ?? saved;
      if (chosen != null) next.add(chosen);
    }
    final updated = _trip.copyWith(
      weatherByNight: next,
      updatedAt: _trip.updatedAt,
    );
    if (updated == _trip) {
      _rebuild();
      return;
    }
    await _save(updated);
  }

  Future<void> _refreshLegs(int gen) async {
    final nights = _trip.nights;
    if (nights.length < 2) return;
    final dirs = WaypointDirectionsService();
    for (var i = 0; i < nights.length - 1; i++) {
      final from = nights[i];
      final to = nights[i + 1];
      final key = _legKey(from, to);
      if (_legs.containsKey(key)) continue;
      try {
        final route = widget.fetchLeg != null
            ? await widget.fetchLeg!(
                fromLat: from.lat,
                fromLon: from.lon,
                toLat: to.lat,
                toLon: to.lon,
                targetName: to.campName,
              )
            : await dirs.fetchRoute(
                fromLat: from.lat,
                fromLon: from.lon,
                toLat: to.lat,
                toLon: to.lon,
                targetName: to.campName,
              );
        if (!mounted || gen != _refreshGen) return;
        setState(() {
          _legs[key] = (
            meters: route.distanceMeters,
            seconds: route.durationSeconds,
            isStraightLine: route.isStraightLineFallback,
          );
        });
      } catch (_) {
        final dist = haversineDistanceMeters(
          from.lat,
          from.lon,
          to.lat,
          to.lon,
        );
        if (!mounted || gen != _refreshGen) return;
        setState(() {
          _legs[key] = (
            meters: dist,
            seconds: dist / 20.0,
            isStraightLine: true,
          );
        });
      }
    }
  }

  String _formatDuration(double seconds) {
    final mins = (seconds / 60).round();
    if (mins < 60) return '$mins min';
    final h = mins ~/ 60;
    final m = mins % 60;
    return m == 0 ? '${h}h' : '${h}h ${m}m';
  }

  bool _picking = false;

  NewMyCampOptions get _newMyCampOptions {
    final given = widget.newMyCamp;
    if (given != null) return given;
    final hooks = widget.mapHooks;
    return NewMyCampOptions(
      units: widget.units,
      mapCenter: hooks?.mapCenter,
      onSaved: hooks?.onMyCampsChanged,
      currentLocation: () async =>
          hooks?.userLocation?.call() ?? await currentCampLocation(),
    );
  }

  Future<Campsite?> _pickCamp({
    String title = 'Pick Night Camp',
    CampingTripNight? replacing,
  }) async {
    if (_picking) return null;
    _picking = true;
    try {
      var sites = widget.availableSites;
      if (_storage.myCampsLoaded) {
        try {
          sites = withSavedMyCamps(sites, await _storage.loadMyCamps());
        } catch (_) {
          // Keep the sites this screen was opened with.
        }
      }
      if (!mounted) return null;
      final candidates = sites
          .where((s) => s.isMyCamp || s.type != CampsiteType.individualSite)
          .toList();
      final anchor =
          replacing ?? (_trip.nights.isEmpty ? null : _trip.nights.last);
      final options = _newMyCampOptions;
      return await showModalBottomSheet<Campsite>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.grey[900],
        builder: (ctx) => _PickCampForNightSheet(
          sites: candidates,
          title: title,
          onCreate: (sheetContext, name) => createNewMyCamp(
            sheetContext,
            storage: _storage,
            options: options,
            initialName: name,
            near: anchor == null ? null : LatLonPoint(anchor.lat, anchor.lon),
          ),
        ),
      );
    } finally {
      _picking = false;
    }
  }

  Future<void> _addNight() async {
    final picked = await _pickCamp();
    if (picked == null || !mounted) return;
    final nextNum = _trip.nights.length + 1;
    final night = CampingTripNight(
      id: const Uuid().v4(),
      nightNumber: nextNum,
      campName: picked.name,
      lat: picked.lat,
      lon: picked.lon,
      campsiteId: picked.id,
      sourceLabel: picked.agency,
    );
    await _saveNights(_trip.withNights([..._trip.nights, night]));
  }

  Future<void> _changeCamp(CampingTripNight n) async {
    final picked = await _pickCamp(
      title: 'Change Night ${n.nightNumber} Camp',
      replacing: n,
    );
    if (picked == null || !mounted) return;
    final nights = [
      for (final x in _trip.nights)
        x.id == n.id
            ? CampingTripNight(
                id: x.id,
                nightNumber: x.nightNumber,
                campName: picked.name,
                lat: picked.lat,
                lon: picked.lon,
                campsiteId: picked.id,
                sourceLabel: picked.agency,
                notes: x.notes,
                // Site and permit numbers stay with the camp they were for.
                siteNumber: picked.id == x.campsiteId ? x.siteNumber : null,
                permitNumber: picked.id == x.campsiteId ? x.permitNumber : null,
              )
            : x,
    ];
    await _saveNights(_trip.withNights(nights));
  }

  Future<void> _removeNight(String nightId) async {
    await _saveNights(
      _trip.withNights(_trip.nights.where((n) => n.id != nightId).toList()),
    );
  }

  Future<void> _onNightAction(_NightAction action, CampingTripNight n) async {
    final i = _trip.nights.indexWhere((x) => x.id == n.id);
    if (i < 0) return;
    switch (action) {
      case _NightAction.changeCamp:
        await _changeCamp(n);
      case _NightAction.site:
        await _editSite(n);
      case _NightAction.moveUp:
        await _saveNights(_trip.moveNight(i, i - 1));
      case _NightAction.moveDown:
        await _saveNights(_trip.moveNight(i, i + 1));
      case _NightAction.remove:
        await _removeNight(n.id);
    }
  }

  Future<void> _editStartDate() async {
    final picked = await pickCampingStartDate(
      context,
      _trip.startDate,
      now: _now,
    );
    if (picked == null || !mounted) return;
    await _saveNights(_trip.copyWith(startDate: picked));
  }

  Future<void> _editParty() async {
    final result = await showDialog<(int, int, int)>(
      context: context,
      builder: (_) => _PartyDialog(
        adults: _trip.partyAdults,
        kids: _trip.partyKids,
        dogs: _trip.partyDogs,
      ),
    );
    if (result == null || !mounted) return;
    await _save(
      _trip.copyWith(
        partyAdults: result.$1,
        partyKids: result.$2,
        partyDogs: result.$3,
      ),
    );
  }

  Future<void> _addPackingItem() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Packing Item'),
        content: TextField(
          key: const Key('add-packing-item-field'),
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'e.g. Bear spray'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('add-packing-item-confirm'),
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final item = PackingItem(
      id: const Uuid().v4(),
      name: name,
      category: 'Custom',
    );
    await _save(_trip.copyWith(packingList: [..._trip.packingList, item]));
  }

  // ── Start, run and end ───────────────────────────────────────────────

  bool _lifecycleBusy = false;
  List<HikeTrack> _hikes = const [];
  DateTime Function() get _clock => widget.clock ?? DateTime.now;
  TripLinkSources get _sources =>
      widget.linkSources ?? TripLinkSources.device();

  Future<List<HikeTrack>> _loadHikes() async {
    try {
      final hikes = await _sources.hikes();
      if (mounted) setState(() => _hikes = hikes);
      return hikes;
    } catch (_) {
      return _hikes;
    }
  }

  Future<bool> _confirm(
    String title,
    String body,
    String yes,
    String key,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: Key(key),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Fetches fresh forecasts for every night in range and saves them.
  Future<void> _forceWeatherRefresh() async {
    _forecasts.clear();
    _fetchState.clear();
    _fetchedAt.clear();
    if (widget.fetchWeather == null) {
      LocationWeatherService.instance.clearCache();
    }
    await awaitOrNull(
      _refreshWeather(_refreshGen),
      const Duration(seconds: 20),
    );
  }

  Future<void> _startTrip() async {
    if (_lifecycleBusy || !_trip.isPlanned) return;
    _lifecycleBusy = true;
    try {
      final other = otherActiveCampingTrip(
        await _storage.loadTrips(),
        exceptId: _trip.id,
      );
      if (!mounted) return;
      if (other != null) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Another trip is underway'),
            content: Text('End "${other.name}" before starting this one.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }
      if (campingStartsEarly(_trip, _now)) {
        final early = await _confirm(
          'Start early?',
          'This trip is planned for ${formatCampingDay(_trip.startDate!)}. Start it now anyway?',
          'Start early',
          'camping-start-early-confirm',
        );
        if (!early || !mounted) return;
      }
      final refresh = _forceWeatherRefresh();
      final go = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Colors.grey[900],
        builder: (_) => FractionallySizedBox(
          heightFactor: 0.92,
          child: CampingStartSheet(
            trip: () => _trip,
            onUpdate: (change) => _save(change(_trip)),
            weatherRefresh: refresh,
            now: _now,
            units: widget.units,
          ),
        ),
      );
      if (go != true || !mounted) return;
      final undated = _trip.startDate == null;
      final started = startCampingTrip(_trip, await _storage.loadTrips(), _now);
      if (!mounted) return;
      await _save(started);
      if (undated) {
        await _forceWeatherRefresh();
      } else {
        await refresh;
      }
      if (mounted) await _promptOfflineMaps();
    } on CampingTripAlreadyActive catch (e) {
      if (mounted) {
        AppNotification.warning(context, 'End "${e.active.name}" first.');
      }
    } finally {
      _lifecycleBusy = false;
    }
  }

  Future<void> _promptOfflineMaps() async {
    var content = CampingTripMapContent.of(_trip);
    try {
      content = CampingTripMapContent.of(
        _trip,
        routes: await _sources.routes(),
        hikes: await _sources.hikes(),
        waypoints: await _sources.waypoints(),
      );
    } catch (_) {}
    final coords = content.coords;
    final bounds = CampingOfflineMaps.boundsFor(coords);
    if (bounds == null || !mounted) return;
    final maps = widget.offlineMaps ?? CampingOfflineMaps.device();
    final before =
        await awaitOrNull(maps.load(), const Duration(seconds: 4)) ?? const [];
    if (!mounted) return;
    if (CampingOfflineMaps.covers(_trip, before, coords: coords)) return;
    final download = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('camping-offline-prompt'),
        title: const Text('Download offline maps?'),
        content: const Text(
          'There is no offline map for this trip area yet. Download one so the map still works without signal.',
        ),
        actions: [
          TextButton(
            key: const Key('camping-offline-skip'),
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const Key('camping-offline-download'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (download != true || !mounted) return;
    final name = _trip.name;
    if (widget.openOfflineMaps != null) {
      await widget.openOfflineMaps!(bounds, name);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              OfflineRegionsScreen(currentBounds: bounds, initialName: name),
        ),
      );
    }
    if (!mounted) return;
    final after =
        await awaitOrNull(maps.load(), const Duration(seconds: 4)) ?? const [];
    final known = {
      for (final r in before)
        if (r.complete) r.id,
    };
    final wanted = CampingOfflineMaps.regionIdFor(name);
    final fresh = after.where(
      (r) => r.complete && (r.id == wanted || !known.contains(r.id)),
    );
    if (fresh.isEmpty || !mounted) return;
    await _save(_trip.copyWith(offlineRegionId: fresh.first.id));
  }

  Future<void> _endTrip() async {
    if (_lifecycleBusy || !_trip.isActive) return;
    _lifecycleBusy = true;
    try {
      final ok = await _confirm(
        'End this trip?',
        'The trip is saved as completed with its summary and photos.',
        'End trip',
        'camping-end-confirm',
      );
      if (!ok || !mounted) return;
      final ended = endCampingTrip(_trip, _now);
      await _save(ended);
      final hikes = await _loadHikes();
      if (!mounted) return;
      final tabs = DefaultTabController.maybeOf(
        _bodyKey.currentContext ?? context,
      );
      tabs?.animateTo(0);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('camping-summary-dialog'),
          title: const Text('Trip saved'),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 280,
              child: CampingSummaryGrid(
                summary: CampingTripSummary.of(ended, hikes),
                units: widget.units,
              ),
            ),
          ),
          actions: [
            FilledButton(
              key: const Key('camping-summary-done'),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } finally {
      _lifecycleBusy = false;
    }
  }

  Future<void> _addPhoto() async {
    if (_trip.isCompleted) return;
    final source = await chooseCampingPhotoSource(context);
    if (source == null || !mounted) return;
    try {
      final path = await (widget.pickPhoto ?? pickCampingPhoto)(source);
      if (path == null || !mounted) return;
      final store = _storage.tripPhotos;
      final name = await store.importPhoto(path, 'ctrip-${const Uuid().v4()}');
      if (!mounted) {
        await store.delete(name);
        return;
      }
      await _save(_trip.copyWith(photoPaths: [..._trip.photoPaths, name]));
    } catch (_) {
      if (mounted) AppNotification.error(context, "Couldn't add that photo.");
    }
  }

  Future<void> _removePhoto(String name) async {
    await _save(
      _trip.copyWith(
        photoPaths: _trip.photoPaths.where((p) => p != name).toList(),
      ),
    );
    await _storage.deleteUnusedTripPhotos([name]);
  }

  void _openGallery() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CampingPhotoGalleryScreen(
          photos: () => _trip.photoPaths,
          store: _storage.tripPhotos,
          onAdd: _trip.isCompleted ? null : _addPhoto,
          onRemove: _removePhoto,
        ),
      ),
    );
  }

  final _bodyKey = GlobalKey();

  Widget _buildActiveBar() {
    final tonight = campingTonightIndex(_trip, _now);
    String? where;
    if (tonight != null) {
      final n = _trip.nights[tonight];
      final w = _trip.savedWeather(tonight);
      where = w == null
          ? 'Tonight: ${n.campName}'
          : 'Tonight: ${n.campName} · Low ${widget.units.temperatureFromF(w.overnightLowF ?? w.lowF)}';
    }
    return Container(
      key: const Key('camping-active-card'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: Colors.greenAccent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.greenAccent.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cabin, color: Colors.greenAccent, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CampingTicker(
                  trip: _trip,
                  clock: _clock,
                  builder: (_, p) => Text(
                    p.label,
                    key: const Key('camping-active-label'),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  where ??
                      'Started ${formatCampingFetchedAt(_trip.startedAt!)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          TextButton(
            key: const Key('camping-end-trip'),
            onPressed: _endTrip,
            style: TextButton.styleFrom(foregroundColor: Colors.orangeAccent),
            child: const Text('End Trip'),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard() {
    final ended = _trip.endedAt;
    return Card(
      key: const Key('camping-summary-card'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(
                  Icons.check_circle_outline,
                  color: Colors.greenAccent,
                  size: 20,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Trip summary',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            if (_trip.startedAt != null && ended != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '${formatCampingFetchedAt(_trip.startedAt!)} – ${formatCampingFetchedAt(ended)}',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ),
            const SizedBox(height: 10),
            CampingSummaryGrid(
              summary: CampingTripSummary.of(_trip, _hikes),
              units: widget.units,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhotosCard() {
    final photos = _trip.photoPaths;
    final shown = photos.length > 4 ? photos.sublist(0, 4) : photos;
    return Card(
      key: const Key('camping-photos-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.photo_library_outlined,
                  color: Colors.orangeAccent,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Photos (${photos.length})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (photos.isNotEmpty)
                  TextButton(
                    key: const Key('camping-open-gallery'),
                    onPressed: _openGallery,
                    child: const Text('View all'),
                  ),
                if (!_trip.isCompleted)
                  IconButton(
                    key: const Key('camping-add-photo'),
                    tooltip: 'Add photo',
                    onPressed: _addPhoto,
                    icon: const Icon(Icons.add_a_photo_outlined),
                  ),
              ],
            ),
            if (photos.isEmpty)
              Text(
                _trip.isCompleted
                    ? 'No photos on this trip.'
                    : 'Add photos as memories of this trip.',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 6, right: 6),
                child: LayoutBuilder(
                  builder: (context, box) => _photoRow(shown, box.maxWidth),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _photoRow(List<String> shown, double width) {
    final size = ((width - 18) / 4).clamp(0.0, 72.0);
    return SizedBox(
      height: size,
      child: Row(
        children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            SizedBox(
              width: size,
              child: CampingPhotoThumb(
                key: ValueKey('camping-photo-$i'),
                name: shown[i],
                store: _storage.tripPhotos,
                onTap: _openGallery,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Extras ───────────────────────────────────────────────────────────

  List<Poi> _waypoints = const [];

  Future<void> _loadWaypoints() async {
    if (_trip.waypointIds.isEmpty) return;
    try {
      final all = await _sources.waypoints();
      if (mounted) setState(() => _waypoints = all);
    } catch (_) {}
  }

  Future<void> _update(CampingTrip Function(CampingTrip) change) =>
      _save(change(_trip));

  Future<void> _editSite(CampingTripNight n) async {
    final r = await askCampingText(
      context,
      title: 'Night ${n.nightNumber} site',
      help: n.campName,
      fields: [
        CampingField('camping-site-field', 'Site number', n.siteNumber ?? ''),
        CampingField(
          'camping-permit-field',
          'Permit or reservation number',
          n.permitNumber ?? '',
        ),
      ],
    );
    if (r == null || !mounted) return;
    await _save(
      _trip.copyWith(
        nights: [
          for (final x in _trip.nights)
            x.id == n.id ? x.withSite(r[0], r[1]) : x,
        ],
      ),
    );
  }

  Widget _nightLine(String key, IconData icon, Color color, String text) =>
      Padding(
        key: Key(key),
        padding: const EdgeInsets.only(top: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 14, color: color),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(text, style: TextStyle(color: color, fontSize: 12)),
            ),
          ],
        ),
      );

  List<Widget> _nightSite(CampingTripNight n) {
    final line = campingSiteLine(n);
    if (line == null) return const [];
    return [
      InkWell(
        onTap: () => _editSite(n),
        child: _nightLine(
          'trip-night-sitedetails-${n.id}',
          Icons.confirmation_number_outlined,
          Colors.white70,
          line,
        ),
      ),
    ];
  }

  List<Widget> _nightExtras(int i, CampingTripNight n) {
    final cold = CampingColdCheck.of(_trip, i);
    final water = CampingWater.nearest(_trip, n, _waypoints);
    return [
      if (cold != null && cold.warns)
        _nightLine(
          'trip-night-cold-${n.id}',
          Icons.ac_unit,
          cold.level == CampingCold.below
              ? Colors.redAccent
              : Colors.orangeAccent,
          cold.message(widget.units),
        ),
      if (water != null)
        _nightLine(
          'trip-night-water-${n.id}',
          Icons.water_drop_outlined,
          Colors.cyanAccent,
          water.label(widget.units),
        ),
    ];
  }

  Future<void> _applyTemplate() async {
    final items = await showDialog<List<PackingItem>>(
      context: context,
      builder: (_) => CampingTemplateDialog(trip: _trip, now: _now),
    );
    if (items == null || !mounted) return;
    final before = _trip.packingList.length;
    final merged = CampingPackingTemplates.merge(_trip.packingList, items);
    await _save(_trip.copyWith(packingList: merged));
    final added = merged.length - before;
    if (mounted) {
      AppNotification.info(
        context,
        'Added $added packing item${added == 1 ? '' : 's'}',
      );
    }
  }

  Future<void> _shareItinerary(BuildContext button) async {
    final box = button.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final src = _sources;
    Future<List<T>> load<T>(Future<List<T>> Function() f) async {
      try {
        return await f();
      } catch (_) {
        return const [];
      }
    }

    final text = campingItineraryText(
      _trip,
      routes: await load(src.routes),
      hikes: await load(src.hikes),
      waypoints: await load(src.waypoints),
    );
    try {
      if (widget.shareText != null) {
        await widget.shareText!(text);
      } else {
        await SharePlus.instance.share(
          ShareParams(
            text: text,
            subject: 'Camping trip: ${_trip.name}',
            sharePositionOrigin: origin,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        AppNotification.error(context, "Couldn't share the itinerary.");
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _trip.isActive;
    return DefaultTabController(
      length: 3,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          // Two lines, so the map button does not cut a long trip name.
          title: Text(
            _trip.name,
            key: const Key('camping-trip-title'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: _trip.name.length > 22
                ? const TextStyle(fontSize: 17)
                : null,
          ),
          actions: [
            ShareItemButton(
              domain: 'camping_trips',
              id: _trip.id,
              tooltip: 'Share trip',
              beforeShare: () => _storage.saveTrip(_trip),
              alternative: ShareAlternative(
                key: 'camping-share-text',
                label: 'Share itinerary as text',
                description: 'A plain-text summary of the trip',
                icon: Icons.notes,
                onShare: _shareItinerary,
              ),
            ),
            if (widget.mapHooks != null && campingTripHasMapContent(_trip))
              IconButton(
                key: const Key('camping-map-action'),
                tooltip: 'Show trip on map',
                icon: const Icon(Icons.map_outlined),
                onPressed: () => _onMapAction(
                  CampingTripMapRequest(CampingTripMapAction.showOnMap, _trip),
                ),
              ),
          ],
          bottom: TabBar(
            labelPadding: const EdgeInsets.symmetric(horizontal: 4),
            tabs: [
              _tab('Nights (${_trip.nights.length})'),
              _tab('Itinerary', key: 'camping-itinerary-tab'),
              _tab(
                'Packing (${_trip.packedCount}/${_trip.packingList.length})',
              ),
            ],
          ),
        ),
        body: Column(
          key: _bodyKey,
          children: [
            if (active) _buildActiveBar(),
            Expanded(key: const ValueKey('camping-tabs'), child: _buildTabs()),
          ],
        ),
      ),
    );
  }

  Widget _buildTabs() => TabBarView(
    children: [
      _buildNightsTab(),
      CampingTripPlanTab(
        trip: _trip,
        units: widget.units,
        sources: widget.linkSources,
        onUpdate: (change) => _save(change(_trip)),
        onSetStartDate: _editStartDate,
        onMapAction: widget.mapHooks == null ? null : _onMapAction,
        onImportGpx: widget.mapHooks?.onImportGpx,
      ),
      _buildPackingTab(),
    ],
  );

  Widget _tab(String text, {String? key}) => Tab(
    key: key == null ? null : Key(key),
    child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1)),
  );

  Future<void> _onMapAction(CampingTripMapRequest request) async {
    final hooks = widget.mapHooks;
    if (hooks == null) return;
    // The map works from the saved copy, so make sure it is current.
    await _storage.saveTrip(_trip);
    if (!mounted) return;
    hooks.onAction(
      CampingTripMapRequest(
        request.action,
        _trip,
        waypointTypeId: request.waypointTypeId,
      ),
    );
  }

  Widget _buildPlanCard() {
    final span = formatCampingSpan(_trip);
    final hasStart = _trip.startDate != null;
    final count = _trip.nights.length;
    final detail = !hasStart
        ? 'Pick your first night to date each camp and see its weather.'
        : count == 0
        ? 'First night. Add camps to plan the rest.'
        : '$count night${count == 1 ? '' : 's'}, leaves ${formatCampingDay(_trip.departureDate!)}';
    return Card(
      key: const Key('camping-plan-card'),
      child: Column(
        children: [
          ListTile(
            key: const Key('camping-start-date'),
            leading: const Icon(Icons.event, color: Colors.orangeAccent),
            title: Text(span ?? 'Set start date'),
            subtitle: Text(detail, style: const TextStyle(fontSize: 12)),
            trailing: const Icon(Icons.edit_calendar_outlined, size: 20),
            onTap: _editStartDate,
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          ListTile(
            key: const Key('camping-party'),
            leading: const Icon(
              Icons.groups_outlined,
              color: Colors.orangeAccent,
            ),
            title: Text(
              formatCampingParty(
                _trip.partyAdults,
                _trip.partyKids,
                _trip.partyDogs,
              ),
            ),
            subtitle: const Text('Party size', style: TextStyle(fontSize: 12)),
            trailing: const Icon(Icons.edit_outlined, size: 20),
            onTap: _editParty,
          ),
        ],
      ),
    );
  }

  Widget _buildWeather(int i) {
    final n = _trip.nights[i];
    final date = _trip.nightDate(i);
    final forecast = _forecasts[_spot(n)];
    final window = date == null
        ? CampingForecastWindow.undated
        : CampingForecast.windowIn(date, forecast, _now);
    final saved = _trip.savedWeather(i);
    const muted = TextStyle(color: Colors.white60, fontSize: 12);

    Widget note(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        key: Key('trip-night-weather-state-${n.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 14, color: Colors.white54),
          ),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: muted)),
        ],
      ),
    );

    if (saved != null) {
      final cond = WeatherCondition.fromWmo(saved.weatherCode);
      final units = widget.units;
      final offline = _fetchState[_spot(n)] == _FetchState.failed;
      final extras = [
        if (saved.overnightLowF != null)
          'Overnight low ${units.temperatureFromF(saved.overnightLowF!)}',
        if (saved.precipitationIn >= 0.01)
          'Precip ${units.precipitationFromInches(saved.precipitationIn)}',
      ];
      final stamp = formatCampingFetchedAt(saved.fetchedAt);
      return Column(
        key: Key('trip-night-weather-${n.id}'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(cond.icon, size: 14, color: Colors.lightBlueAccent),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${cond.label} • High ${units.temperatureFromF(saved.highF)} / Low ${units.temperatureFromF(saved.lowF)}',
                  style: const TextStyle(
                    color: Colors.lightBlueAccent,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          if (extras.isNotEmpty)
            Text(extras.join(' • '), style: const TextStyle(fontSize: 12)),
          Text(
            offline
                ? 'Saved forecast from $stamp'
                : window == CampingForecastWindow.past
                ? 'Last forecast from $stamp'
                : 'Fetched $stamp',
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      );
    }

    if (_trip.isCompleted) {
      return note(Icons.history, 'No forecast was saved for this night');
    }

    switch (window) {
      case CampingForecastWindow.undated:
        return note(Icons.cloud_off_outlined, 'Set a start date for weather');
      case CampingForecastWindow.beyond:
        return note(Icons.update, 'Forecast closer to the date');
      case CampingForecastWindow.past:
        return note(Icons.history, 'This date has passed');
      case CampingForecastWindow.inRange:
        if (_fetchState[_spot(n)] == _FetchState.failed || forecast != null) {
          return note(
            Icons.cloud_off_outlined,
            'Weather unavailable. Connect to load the forecast.',
          );
        }
        return note(Icons.cloud_outlined, 'Loading weather…');
    }
  }

  Widget _buildNightMenu(int i) {
    final n = _trip.nights[i];
    return PopupMenuButton<_NightAction>(
      key: Key('trip-night-menu-${n.id}'),
      tooltip: 'Night ${n.nightNumber} options',
      icon: const Icon(Icons.more_vert),
      onSelected: (a) => _onNightAction(a, n),
      itemBuilder: (_) => [
        PopupMenuItem(
          key: Key('trip-night-change-${n.id}'),
          value: _NightAction.changeCamp,
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.swap_horiz),
            title: Text('Change camp'),
          ),
        ),
        PopupMenuItem(
          key: Key('trip-night-site-${n.id}'),
          value: _NightAction.site,
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.confirmation_number_outlined),
            title: Text('Site & permit'),
          ),
        ),
        if (i > 0)
          PopupMenuItem(
            key: Key('trip-night-up-${n.id}'),
            value: _NightAction.moveUp,
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.arrow_upward),
              title: Text('Move earlier'),
            ),
          ),
        if (i < _trip.nights.length - 1)
          PopupMenuItem(
            key: Key('trip-night-down-${n.id}'),
            value: _NightAction.moveDown,
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.arrow_downward),
              title: Text('Move later'),
            ),
          ),
        PopupMenuItem(
          key: Key('trip-night-remove-${n.id}'),
          value: _NightAction.remove,
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.delete_outline, color: Colors.redAccent),
            title: Text('Remove night'),
          ),
        ),
      ],
    );
  }

  Widget _buildNight(BuildContext context, int i) {
    final n = _trip.nights[i];
    final date = _trip.nightDate(i);
    final leg = i < _trip.nights.length - 1
        ? _legs[_legKey(n, _trip.nights[i + 1])]
        : null;
    return Column(
      key: ValueKey('trip-night-${n.id}'),
      children: [
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.only(left: 12, right: 0),
            leading: CircleAvatar(
              backgroundColor: Colors.orangeAccent.withValues(alpha: 0.2),
              child: Text(
                'N${n.nightNumber}',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (date != null)
                  Text(
                    formatCampingDay(date),
                    key: Key('trip-night-date-${n.id}'),
                    style: const TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                Text(n.campName),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (n.sourceLabel != null)
                  Text(n.sourceLabel!, style: const TextStyle(fontSize: 12)),
                ..._nightSite(n),
                _buildWeather(i),
                ..._nightExtras(i, n),
              ],
            ),
            trailing: _buildNightMenu(i),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 4),
          child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: Key('trip-night-sky-${n.id}'),
              initiallyExpanded: false,
              dense: true,
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              leading: const Icon(
                Icons.nights_stay,
                color: Colors.white70,
                size: 18,
              ),
              title: Text(
                date == null
                    ? 'Night ${n.nightNumber} Sky'
                    : 'Night ${n.nightNumber} Sky • ${formatCampingDay(date)}',
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              children: [
                if (date == null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextButton.icon(
                      onPressed: _editStartDate,
                      icon: const Icon(Icons.event, size: 18),
                      label: const Text(
                        'Set a start date to see sunrise, sunset and the moon',
                      ),
                    ),
                  )
                else
                  TonightsSkyCard(
                    // A new camp needs its own weather fetch.
                    key: ValueKey('sky-${n.id}-${_spot(n)}'),
                    title: 'Sky for ${formatCampingDay(date)}',
                    lat: n.lat,
                    lon: n.lon,
                    date: date,
                    weather: _forecasts[_spot(n)],
                    fetchWeather: widget.fetchWeather,
                    compact: true,
                    onOpenStarFinder: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              StarFinderScreen(lat: n.lat, lon: n.lon),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        if (leg != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.directions_car,
                  size: 15,
                  color: Colors.white54,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    "${widget.units.distance(leg.meters)} • ${_formatDuration(leg.seconds)}${leg.isStraightLine ? ' (est.)' : ''}",
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _pullToRefresh() async {
    _forecasts.clear();
    _fetchState.clear();
    _fetchedAt.clear();
    if (widget.fetchWeather == null) {
      LocationWeatherService.instance.clearCache();
    }
    await _refreshEnrichments();
  }

  Widget _buildNightsTab() {
    final nightItems = _trip.nights.isEmpty ? 2 : _trip.nights.length + 1;
    return Column(
      children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _pullToRefresh,
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: nightItems + 2,
              itemBuilder: (context, index) {
                if (index == nightItems) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Column(
                      children: [
                        CampingExtrasCard(
                          trip: _trip,
                          units: widget.units,
                          onUpdate: _update,
                        ),
                        CampingSuppliesCard(trip: _trip, units: widget.units),
                      ],
                    ),
                  );
                }
                if (index > nightItems) return _buildPhotosCard();
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      children: [
                        if (_trip.isCompleted) ...[
                          _buildSummaryCard(),
                          const SizedBox(height: 8),
                        ],
                        _buildPlanCard(),
                        const SizedBox(height: 8),
                        _buildTripWeather(),
                      ],
                    ),
                  );
                }
                if (_trip.nights.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Add your first night camp from downloaded campsites or My Camps.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54),
                    ),
                  );
                }
                return _buildNight(context, index - 1);
              },
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _trip.isPlanned
                ? Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('add-trip-night-btn'),
                          onPressed: _addNight,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(
                            Icons.add_location_alt_outlined,
                            size: 18,
                          ),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Add Night Camp', maxLines: 1),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('camping-start-trip'),
                          onPressed: _startTrip,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          icon: const Icon(Icons.play_arrow, size: 18),
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Start Trip', maxLines: 1),
                          ),
                        ),
                      ),
                    ],
                  )
                : SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('add-trip-night-btn'),
                      onPressed: _addNight,
                      icon: const Icon(Icons.add_location_alt_outlined),
                      label: const Text('Add Night Camp'),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildPackingTab() {
    final total = _trip.packingList.length;
    final packed = _trip.packedCount;
    return Column(
      children: [
        if (total > 0)
          LinearProgressIndicator(
            value: packed / total,
            minHeight: 4,
            color: Colors.greenAccent,
          ),
        Expanded(
          child: ListView.builder(
            itemCount: _trip.packingList.length,
            itemBuilder: (context, i) {
              final item = _trip.packingList[i];
              return CheckboxListTile(
                value: item.isChecked,
                title: Text(
                  item.name,
                  style: TextStyle(
                    decoration: item.isChecked
                        ? TextDecoration.lineThrough
                        : null,
                    color: item.isChecked ? Colors.white54 : Colors.white,
                  ),
                ),
                subtitle: item.category == null ? null : Text(item.category!),
                secondary: IconButton(
                  icon: const Icon(
                    Icons.close,
                    size: 18,
                    color: Colors.white38,
                  ),
                  onPressed: () {
                    final updated = _trip.packingList
                        .where((x) => x.id != item.id)
                        .toList();
                    _save(_trip.copyWith(packingList: updated));
                  },
                ),
                onChanged: (checked) {
                  final updated = [
                    for (final x in _trip.packingList)
                      x.id == item.id
                          ? x.copyWith(isChecked: checked ?? false)
                          : x,
                  ];
                  _save(_trip.copyWith(packingList: updated));
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('camping-template'),
                    onPressed: _applyTemplate,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.playlist_add, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Templates', maxLines: 1),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('add-packing-item-btn'),
                    onPressed: _addPackingItem,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Add Packing Item', maxLines: 1),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _PickCampForNightSheet extends StatefulWidget {
  final List<Campsite> sites;
  final String title;

  /// Creates and saves a new My Camp, starting with [name].
  final Future<Campsite?> Function(BuildContext context, String name) onCreate;

  const _PickCampForNightSheet({
    required this.sites,
    required this.onCreate,
    this.title = 'Pick Night Camp',
  });

  @override
  State<_PickCampForNightSheet> createState() => _PickCampForNightSheetState();
}

class _PickCampForNightSheetState extends State<_PickCampForNightSheet> {
  String _query = '';
  bool _creating = false;
  String? _error;

  Future<void> _create() async {
    if (_creating) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _creating = true;
      _error = null;
    });
    Campsite? camp;
    try {
      camp = await widget.onCreate(context, _query);
    } catch (_) {
      if (mounted) {
        setState(() => _error = "Couldn't save that camp. Please try again.");
      }
    }
    if (!mounted) return;
    if (camp != null) {
      Navigator.of(context).pop(camp);
      return;
    }
    setState(() => _creating = false);
  }

  Widget _header(String text, String key) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
    child: Text(
      text,
      key: Key(key),
      style: const TextStyle(
        color: Colors.orangeAccent,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
      ),
    ),
  );

  Widget _tile(Campsite s) => ListTile(
    title: Text(s.name, style: const TextStyle(color: Colors.white)),
    subtitle: Text(
      '${s.agency} • ${s.type.shortLabel}',
      style: const TextStyle(color: Colors.white54, fontSize: 12),
    ),
    onTap: _creating ? null : () => Navigator.of(context).pop(s),
  );

  @override
  Widget build(BuildContext context) {
    final sections = campPickerSections(widget.sites, _query);
    final rows = <Object>[
      if (sections.myCamps.isNotEmpty) ...[
        _header('My Camps', 'camp-picker-my-camps-header'),
        ...sections.myCamps,
        if (sections.others.isNotEmpty)
          _header('Campsites', 'camp-picker-campsites-header'),
      ],
      ...sections.others,
    ];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('camp-picker-search'),
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search campsites or My Camps...',
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: (v) => setState(() => _query = v.trim()),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('camp-picker-new-my-camp'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.cyanAccent,
                  side: const BorderSide(color: Colors.cyanAccent),
                ),
                onPressed: _creating ? null : _create,
                icon: const Icon(Icons.add_location_alt, size: 18),
                label: const Text('New My Camp'),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontSize: 12,
                  ),
                ),
              ),
            const SizedBox(height: 6),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: rows.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          campPickerEmptyMessage(_query),
                          key: const Key('camp-picker-empty'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white54),
                        ),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: rows.length,
                        itemBuilder: (ctx, i) {
                          final row = rows[i];
                          return row is Campsite ? _tile(row) : row as Widget;
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PartyDialog extends StatefulWidget {
  final int adults;
  final int kids;
  final int dogs;
  const _PartyDialog({
    required this.adults,
    required this.kids,
    required this.dogs,
  });

  @override
  State<_PartyDialog> createState() => _PartyDialogState();
}

class _PartyDialogState extends State<_PartyDialog> {
  late int _adults = widget.adults;
  late int _kids = widget.kids;
  late int _dogs = widget.dogs;

  Widget _row(
    String id,
    String label,
    IconData icon,
    int value,
    int min,
    ValueChanged<int> set,
  ) => Row(
    children: [
      Icon(icon, size: 20, color: Colors.orangeAccent),
      const SizedBox(width: 10),
      Expanded(child: Text(label)),
      IconButton(
        key: Key('party-$id-minus'),
        tooltip: 'Fewer ${label.toLowerCase()}',
        onPressed: value > min ? () => setState(() => set(value - 1)) : null,
        icon: const Icon(Icons.remove_circle_outline),
      ),
      SizedBox(
        width: 28,
        child: Text(
          '$value',
          key: Key('party-$id-count'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      IconButton(
        key: Key('party-$id-plus'),
        tooltip: 'More ${label.toLowerCase()}',
        onPressed: value < CampingTrip.maxPartyCount
            ? () => setState(() => set(value + 1))
            : null,
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Party size'),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(
            'adults',
            'Adults',
            Icons.person_outline,
            _adults,
            1,
            (v) => _adults = v,
          ),
          _row('kids', 'Kids', Icons.child_care, _kids, 0, (v) => _kids = v),
          _row('dogs', 'Dogs', Icons.pets, _dogs, 0, (v) => _dogs = v),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('party-save'),
          onPressed: () => Navigator.of(context).pop((_adults, _kids, _dogs)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
