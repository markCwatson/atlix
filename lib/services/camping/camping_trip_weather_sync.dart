import '../../models/camping_trip.dart';
import '../../models/location_weather.dart';
import 'camping_forecast.dart';
import 'camping_storage_service.dart';

/// Fetches and saves a camping trip's per-night forecasts in the background
/// when the trip is created or saved, so the trip already has its forecast
/// before its details are opened. Uses the same 16-day camping fetch and the
/// same saved weatherByNight as the trip details screen.
class CampingTripWeatherSync {
  CampingTripWeatherSync._();

  static final CampingTripWeatherSync instance = CampingTripWeatherSync._();

  /// Off until the app starts, so tests never reach the network on save.
  bool enabled = false;

  /// Fetch override for tests.
  Future<LocationWeather?> Function(double lat, double lon)? fetchOverride;

  /// Clock override for tests.
  DateTime Function()? clock;

  final Set<String> _busy = {};

  /// Trips whose dates and camps were already fetched after a save.
  final Map<String, String> _done = {};

  DateTime get _now => (clock ?? DateTime.now)();

  /// Forgets which trips were fetched (tests).
  void resetForTests() {
    _done.clear();
    _busy.clear();
  }

  static String _spot(CampingTripNight n) => '${n.lat},${n.lon}';

  static String signature(CampingTrip t) => [
    t.startDate == null ? '' : campingDateKey(t.startDate!),
    t.status.name,
    for (final n in t.nights) '${n.id}@${_spot(n)}',
  ].join('|');

  /// Whether [trip] can have a forecast fetched now: it has a start date and
  /// camps, it isn't finished or past, and at least one night may be in the
  /// forecast window.
  static bool shouldFetch(CampingTrip trip, DateTime now) {
    if (trip.startDate == null || trip.nights.isEmpty) return false;
    if (trip.isCompleted) return false;
    final leave = trip.departureDate;
    if (leave != null && CampingForecast.daysBetween(now, leave) < 0) {
      return false;
    }
    for (var i = 0; i < trip.nights.length; i++) {
      if (CampingForecast.mayBeForecast(trip.nightDate(i), now)) return true;
    }
    return false;
  }

  /// Called after a trip is saved. Starts a background fetch when the trip's
  /// dates or camps are new or changed. Never blocks the save.
  void onTripSaved(CampingStorageService storage, CampingTrip trip) {
    if (!enabled) return;
    final sig = signature(trip);
    if (_done[trip.id] == sig) return;
    if (!shouldFetch(trip, _now)) return;
    _done[trip.id] = sig;
    refresh(storage, trip.id).catchError((Object _) => null);
  }

  /// Fetches the forecast for each camp of the saved trip [tripId] and saves
  /// the nights it covers into the trip's weatherByNight. Returns the stored
  /// trip, or null when nothing was fetched.
  Future<CampingTrip?> refresh(
    CampingStorageService storage,
    String tripId,
  ) async {
    if (!_busy.add(tripId)) return null;
    try {
      final trip = await storage.loadTrip(tripId);
      if (trip == null || !shouldFetch(trip, _now)) return null;
      final fetcher = fetchOverride ?? CampingForecast.fetch;
      final spots = <String, CampingTripNight>{};
      for (var i = 0; i < trip.nights.length; i++) {
        if (!CampingForecast.mayBeForecast(trip.nightDate(i), _now)) continue;
        spots.putIfAbsent(_spot(trip.nights[i]), () => trip.nights[i]);
      }
      final fetched = <String, LocationWeather>{};
      final fetchedAt = <String, DateTime>{};
      await Future.wait([
        for (final s in spots.values)
          () async {
            LocationWeather? w;
            try {
              w = await fetcher(s.lat, s.lon);
            } catch (_) {}
            if (w == null || w.daily.isEmpty) return;
            fetched[_spot(s)] = w;
            fetchedAt[_spot(s)] = _now;
          }(),
      ]);
      if (fetched.isEmpty) {
        // Offline or failed: try again on the next save.
        _done.remove(tripId);
        return null;
      }
      return await storage.updateTripWeather(tripId, (latest) {
        final next = <CampingNightWeather>[];
        for (var i = 0; i < latest.nights.length; i++) {
          final n = latest.nights[i];
          final date = latest.nightDate(i);
          final w = fetched[_spot(n)];
          final fresh = date == null || w == null
              ? null
              : CampingForecast.snapshot(
                  night: n,
                  date: date,
                  weather: w,
                  fetchedAt: fetchedAt[_spot(n)] ?? _now,
                );
          final chosen = fresh ?? latest.savedWeather(i);
          if (chosen != null) next.add(chosen);
        }
        return latest.copyWith(
          weatherByNight: next,
          updatedAt: latest.updatedAt,
        );
      });
    } finally {
      _busy.remove(tripId);
    }
  }
}
