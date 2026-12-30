import '../../models/camping_trip.dart';
import '../../models/location_weather.dart';
import '../location_weather_service.dart';
import 'camping_forecast.dart';
import 'camping_storage_service.dart';

/// Where one trip day sits relative to the forecast window.
enum TripDayWindow { past, inRange, beyond }

/// One calendar day of a camping trip and the camp the party is at that day.
class TripForecastDay {
  /// 1 is the first day of the trip.
  final int dayNumber;
  final DateTime date;
  final CampingTripNight camp;

  const TripForecastDay({
    required this.dayNumber,
    required this.date,
    required this.camp,
  });

  String get dateKey => campingDateKey(date);
}

/// What happened the last time the Weather section tried to fetch.
enum TripForecastFetch { idle, loading, ok, failed }

/// The trip forecast: Open-Meteo's full 16-day window, fetched with the same
/// service the rest of the app uses. Plans which days to show, fetches each
/// camp, and merges fresh days with the forecast saved on the trip.
class CampingTripForecastPlanner {
  /// Open-Meteo returns up to 16 days (today plus the next 15).
  static const int forecastDays = 16;

  /// Days ahead of today that the last forecast day falls on.
  static const int lastDayOffset = forecastDays - 1;

  /// Fetches the 16-day forecast for a spot. Null when offline or on error.
  static Future<LocationWeather?> fetch(double lat, double lon) =>
      LocationWeatherService.instance.fetch(
        lat,
        lon,
        forecastDays: forecastDays,
      );

  static String spotKey(double lat, double lon) => '$lat,$lon';

  /// Every day of [trip], from the first night through the day the party
  /// leaves. Each day uses the camp of that night; the leaving day uses the
  /// last night's camp. Empty without a start date or without nights.
  static List<TripForecastDay> tripDays(CampingTrip trip) {
    final start = trip.startDate;
    if (start == null || trip.nights.isEmpty) return const [];
    return [
      for (var d = 1; d <= trip.dayCount; d++)
        TripForecastDay(
          dayNumber: d,
          date: campingAddDays(start, d - 1),
          camp: trip.nights[(d - 1).clamp(0, trip.nights.length - 1)],
        ),
    ];
  }

  /// The trip is over: finished, or every trip day is before today.
  static bool isPastTrip(CampingTrip trip, DateTime now) {
    if (trip.isCompleted) return true;
    final days = tripDays(trip);
    if (days.isEmpty) return false;
    return CampingForecast.daysBetween(now, days.last.date) < 0;
  }

  /// Whether opening or saving [trip] should fetch a forecast.
  static bool shouldFetch(CampingTrip trip, DateTime now) =>
      tripDays(trip).isNotEmpty && !isPastTrip(trip, now);

  /// Where [date] sits relative to today and the window.
  static TripDayWindow windowFor(DateTime date, DateTime now) {
    final offset = CampingForecast.daysBetween(now, date);
    if (offset < 0) return TripDayWindow.past;
    if (offset > lastDayOffset) return TripDayWindow.beyond;
    return TripDayWindow.inRange;
  }

  /// Like [windowFor], but judged on a fetched forecast's own days, so a camp
  /// in another time zone is matched on its local calendar. A day before the
  /// forecast counts as past only if it is also before yesterday here.
  static TripDayWindow windowIn(
    DateTime date,
    LocationWeather? weather,
    DateTime now,
  ) {
    if (weather == null || weather.daily.isEmpty) return windowFor(date, now);
    final key = campingDateKey(date);
    if (key.compareTo(weather.daily.last.dateKey) > 0) {
      return TripDayWindow.beyond;
    }
    if (key.compareTo(weather.daily.first.dateKey) < 0) {
      return CampingForecast.daysBetween(now, date) < -1
          ? TripDayWindow.past
          : TripDayWindow.inRange;
    }
    return TripDayWindow.inRange;
  }

  /// The day the forecast for [date] starts to include [date]: 15 days before.
  static DateTime availableOn(DateTime date) =>
      campingAddDays(date, -lastDayOffset);

  /// Distinct camps of the trip days that could be in the window, with a day
  /// of slack either side for camps in another time zone.
  static List<CampingTripNight> spotsToFetch(CampingTrip trip, DateTime now) {
    final out = <String, CampingTripNight>{};
    for (final d in tripDays(trip)) {
      final offset = CampingForecast.daysBetween(now, d.date);
      if (offset < -1 || offset > forecastDays) continue;
      out.putIfAbsent(spotKey(d.camp.lat, d.camp.lon), () => d.camp);
    }
    return out.values.toList();
  }

  /// Forecast for one trip day from [weather], or null if it isn't covered.
  static CampingTripForecastDay? dayFrom(
    TripForecastDay day,
    LocationWeather weather,
  ) {
    final key = day.dateKey;
    DailyWeather? daily;
    for (final d in weather.daily) {
      if (d.dateKey == key) daily = d;
    }
    if (daily == null) return null;
    int? prob;
    double? wind;
    double? windDir;
    for (final h in weather.hourly) {
      if (h.dateKey != key) continue;
      final p = h.precipitationProbability;
      if (p != null && (prob == null || p > prob)) prob = p;
      if (wind == null || h.windSpeedMph > wind) {
        wind = h.windSpeedMph;
        windDir = h.windDirectionDeg;
      }
    }
    return CampingTripForecastDay(
      dateKey: key,
      campName: day.camp.campName,
      lat: day.camp.lat,
      lon: day.camp.lon,
      highF: daily.highF,
      lowF: daily.lowF,
      weatherCode: daily.weatherCode,
      precipitationIn: daily.precipitationIn,
      precipitationProbability: prob,
      windSpeedMph: wind,
      windDirectionDeg: windDir,
      overnightLowF: day.dayNumber <= day.camp.nightNumber
          ? CampingForecast.overnightLowFor(weather, day.date)
          : null,
    );
  }

  /// The saved forecast day for [day], only if it was fetched for the same
  /// camp. A changed camp never shows the old camp's weather.
  static CampingTripForecastDay? savedDay(
    CampingTrip trip,
    TripForecastDay day,
  ) {
    final saved = trip.tripForecast?.dayFor(day.dateKey);
    if (saved == null || !saved.sameSpot(day.camp.lat, day.camp.lon)) {
      return null;
    }
    return saved;
  }

  /// The forecast to save after fetching [fetched] (by spot key) at
  /// [fetchedAt]. Fresh days replace saved ones; saved days are kept for trip
  /// days the fetch didn't cover (past days, days beyond the window, or a
  /// camp whose fetch failed), as long as the camp is unchanged. Days no
  /// longer in the trip are dropped. Null when nothing is left.
  static CampingTripForecast? merge({
    required CampingTrip trip,
    required Map<String, LocationWeather> fetched,
    required Map<String, DateTime> fetchedAt,
    required DateTime now,
  }) {
    final days = <CampingTripForecastDay>[];
    DateTime? newest;
    var anyFresh = false;
    for (final d in tripDays(trip)) {
      final key = spotKey(d.camp.lat, d.camp.lon);
      final w = fetched[key];
      final fresh = w == null ? null : dayFrom(d, w);
      if (fresh != null) {
        days.add(fresh);
        anyFresh = true;
        final at = fetchedAt[key] ?? now;
        if (newest == null || at.isAfter(newest)) newest = at;
        continue;
      }
      final saved = savedDay(trip, d);
      if (saved != null) days.add(saved);
    }
    if (days.isEmpty) return null;
    final previous = trip.tripForecast?.fetchedAt;
    return CampingTripForecast(
      fetchedAt: anyFresh ? (newest ?? now) : (previous ?? now),
      days: days,
    );
  }
}

/// Fetches and saves trip forecasts when a trip is created or saved, so a
/// trip already has its forecast before its details are opened.
class CampingTripForecastSync {
  CampingTripForecastSync._();

  static final CampingTripForecastSync instance = CampingTripForecastSync._();

  /// Off until the app starts, so tests never reach the network on save.
  bool enabled = false;

  /// Fetch override for tests.
  Future<LocationWeather?> Function(double lat, double lon)? fetchOverride;

  /// Clock override for tests.
  DateTime Function()? clock;

  final Set<String> _busy = {};

  /// Trips whose plan (dates and camps) was already fetched after a save.
  final Map<String, String> _done = {};

  static String signature(CampingTrip t) => [
    t.startDate == null ? '' : campingDateKey(t.startDate!),
    for (final n in t.nights) '${n.id}@${spotOf(n)}',
  ].join('|');

  static String spotOf(CampingTripNight n) =>
      CampingTripForecastPlanner.spotKey(n.lat, n.lon);

  /// Called after a trip is saved. Fetches in the background when the trip's
  /// dates or camps are new or changed.
  void onTripSaved(CampingStorageService storage, CampingTrip trip) {
    if (!enabled) return;
    final sig = signature(trip);
    if (_done[trip.id] == sig) return;
    if (!CampingTripForecastPlanner.shouldFetch(
      trip,
      (clock ?? DateTime.now)(),
    )) {
      return;
    }
    // Beyond the window: try again on a later save, once it is in range.
    if (CampingTripForecastPlanner.spotsToFetch(
      trip,
      (clock ?? DateTime.now)(),
    ).isEmpty) {
      return;
    }
    _done[trip.id] = sig;
    refresh(storage, trip.id).catchError((Object _) => null);
  }

  /// Fetches the forecast for the saved trip [tripId] and stores it on the
  /// trip. Returns the stored trip, or null when nothing was fetched.
  Future<CampingTrip?> refresh(
    CampingStorageService storage,
    String tripId,
  ) async {
    if (!_busy.add(tripId)) return null;
    try {
      final trip = await storage.loadTrip(tripId);
      if (trip == null) return null;
      final now = (clock ?? DateTime.now)();
      if (!CampingTripForecastPlanner.shouldFetch(trip, now)) return null;
      final spots = CampingTripForecastPlanner.spotsToFetch(trip, now);
      if (spots.isEmpty) return null;
      final fetcher = fetchOverride ?? CampingTripForecastPlanner.fetch;
      final fetched = <String, LocationWeather>{};
      final fetchedAt = <String, DateTime>{};
      await Future.wait([
        for (final s in spots)
          () async {
            LocationWeather? w;
            try {
              w = await fetcher(s.lat, s.lon);
            } catch (_) {}
            if (w == null || w.daily.isEmpty) return;
            final key = CampingTripForecastPlanner.spotKey(s.lat, s.lon);
            fetched[key] = w;
            fetchedAt[key] = (clock ?? DateTime.now)();
          }(),
      ]);
      if (fetched.isEmpty) {
        // Try again on the next save.
        _done.remove(tripId);
        return null;
      }
      return await storage.updateTripForecast(tripId, (latest) {
        return CampingTripForecastPlanner.merge(
          trip: latest,
          fetched: fetched,
          fetchedAt: fetchedAt,
          now: now,
        );
      });
    } finally {
      _busy.remove(tripId);
    }
  }
}
