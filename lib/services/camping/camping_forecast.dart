import '../location_weather_service.dart';
import '../../models/camping_trip.dart';
import '../../models/location_weather.dart';

/// Where a night's date sits relative to the forecast window.
enum CampingForecastWindow { undated, past, inRange, beyond }

class CampingForecast {
  /// Open-Meteo daily forecast length used for camping trips: the provider's
  /// full window, today plus the next 15 days.
  static const int forecastDays = 16;

  /// Fetches a camp's 16-day forecast with the shared weather service.
  static Future<LocationWeather?> fetch(double lat, double lon) =>
      LocationWeatherService.instance.fetch(
        lat,
        lon,
        forecastDays: forecastDays,
      );

  /// Whole calendar days from [from] to [to].
  static int daysBetween(DateTime from, DateTime to) => DateTime.utc(
    to.year,
    to.month,
    to.day,
  ).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

  static CampingForecastWindow windowFor(DateTime? date, DateTime now) {
    if (date == null) return CampingForecastWindow.undated;
    final offset = daysBetween(now, date);
    if (offset < 0) return CampingForecastWindow.past;
    if (offset >= forecastDays) return CampingForecastWindow.beyond;
    return CampingForecastWindow.inRange;
  }

  /// Whether it is worth asking for a forecast for [date]. Allows a day of
  /// slack either side for camps in another time zone.
  static bool mayBeForecast(DateTime? date, DateTime now) {
    if (date == null) return false;
    final offset = daysBetween(now, date);
    return offset >= -1 && offset <= forecastDays;
  }

  /// Like [windowFor], but judged against a fetched forecast's own days, so a
  /// camp in another time zone is matched on its local calendar.
  static CampingForecastWindow windowIn(
    DateTime date,
    LocationWeather? weather,
    DateTime now,
  ) {
    if (weather == null || weather.daily.isEmpty) return windowFor(date, now);
    final key = campingDateKey(date);
    if (key.compareTo(weather.daily.first.dateKey) < 0) {
      return CampingForecastWindow.past;
    }
    if (key.compareTo(weather.daily.last.dateKey) > 0) {
      return CampingForecastWindow.beyond;
    }
    return CampingForecastWindow.inRange;
  }

  /// The forecast day dated exactly [date], or null.
  static DailyWeather? dayFor(LocationWeather weather, DateTime date) {
    final key = campingDateKey(date);
    for (final d in weather.daily) {
      if (d.dateKey == key) return d;
    }
    return null;
  }

  /// Lowest hourly temperature from 6 PM on [date] to 8 AM the next day.
  /// Null unless the forecast covers that whole night.
  static double? overnightLowFor(LocationWeather weather, DateTime date) {
    final tonight = campingDateKey(date);
    final morning = campingDateKey(campingAddDays(date, 1));
    double? low;
    var lastHour = -1;
    for (final h in weather.hourly) {
      final hour = h.time.hour;
      final evening = h.dateKey == tonight && hour >= 18;
      final next = h.dateKey == morning && hour <= 8;
      if (!evening && !next) continue;
      if (next && hour > lastHour) lastHour = hour;
      if (low == null || h.temperatureF < low) low = h.temperatureF;
    }
    return lastHour >= 8 ? low : null;
  }

  /// Snapshot for [night] on [date], or null when that day isn't forecast.
  static CampingNightWeather? snapshot({
    required CampingTripNight night,
    required DateTime date,
    required LocationWeather weather,
    required DateTime fetchedAt,
  }) {
    final day = dayFor(weather, date);
    if (day == null) return null;
    return CampingNightWeather(
      nightId: night.id,
      fetchedAt: fetchedAt,
      dateKey: day.dateKey,
      highF: day.highF,
      lowF: day.lowF,
      weatherCode: day.weatherCode,
      precipitationIn: day.precipitationIn,
      overnightLowF: overnightLowFor(weather, date),
      lat: night.lat,
      lon: night.lon,
    );
  }
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Thu, Dec 31".
String formatCampingDay(DateTime d) =>
    '${_weekdays[d.weekday - 1]}, ${_months[d.month - 1]} ${d.day}';

/// "Dec 31, 2026".
String formatCampingDate(DateTime d) =>
    '${_months[d.month - 1]} ${d.day}, ${d.year}';

/// "Dec 28, 9:05 PM".
String formatCampingFetchedAt(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  final mm = l.minute.toString().padLeft(2, '0');
  final ap = l.hour >= 12 ? 'PM' : 'AM';
  return '${_months[l.month - 1]} ${l.day}, $h:$mm $ap';
}

/// "2 adults, 1 kid, 1 dog".
String formatCampingParty(int adults, int kids, int dogs) {
  String part(int n, String one, String many) => '$n ${n == 1 ? one : many}';
  return [
    part(adults, 'adult', 'adults'),
    if (kids > 0) part(kids, 'kid', 'kids'),
    if (dogs > 0) part(dogs, 'dog', 'dogs'),
  ].join(', ');
}

/// Trip span for lists, e.g. "Dec 31, 2026 – Jan 3, 2027".
String? formatCampingSpan(CampingTrip t) {
  final start = t.startDate;
  if (start == null) return null;
  final end = t.departureDate;
  if (end == null) return formatCampingDate(start);
  if (start.year == end.year) {
    return '${_months[start.month - 1]} ${start.day} – ${formatCampingDate(end)}';
  }
  return '${formatCampingDate(start)} – ${formatCampingDate(end)}';
}
