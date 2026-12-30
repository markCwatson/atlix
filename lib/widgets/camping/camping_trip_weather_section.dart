import 'package:flutter/material.dart';

import '../../models/camping_trip.dart';
import '../../models/location_weather.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/units.dart';

/// How the last forecast fetch for a camp went.
enum TripWeatherFetch { idle, loading, ok, failed }

/// One night's row in the Weather section.
class _Row {
  final int index;
  final CampingTripNight night;
  final DateTime? date;
  final CampingNightWeather? saved;
  final CampingForecastWindow window;
  final TripWeatherFetch fetch;
  const _Row(
    this.index,
    this.night,
    this.date,
    this.saved,
    this.window,
    this.fetch,
  );
}

/// The Weather section of a camping trip's details. It shows the same saved
/// per-night forecasts (CampingTrip.weatherByNight) that each night card
/// shows, filled by the same fetch, so the two always agree. It adds a
/// trip-wide view: when the forecast was updated, when days beyond the
/// forecast window become available, and a "Check for forecast" button.
class CampingTripWeatherSection extends StatelessWidget {
  final CampingTrip trip;
  final Units units;
  final DateTime now;

  /// Forecasts fetched during this visit, by camp spot key ("lat,lon").
  final Map<String, LocationWeather> fetched;

  /// Fetch state by camp spot key.
  final Map<String, TripWeatherFetch> fetchStates;

  /// A manual check is running.
  final bool checking;
  final VoidCallback? onCheck;

  const CampingTripWeatherSection({
    super.key,
    required this.trip,
    required this.units,
    required this.now,
    this.fetched = const {},
    this.fetchStates = const {},
    this.checking = false,
    this.onCheck,
  });

  static const _muted = TextStyle(color: Colors.white60, fontSize: 12);
  static const _small = TextStyle(color: Colors.white54, fontSize: 11);

  static String spotKey(CampingTripNight n) => '${n.lat},${n.lon}';

  /// The day the forecast starts to include [date]: the window is
  /// [CampingForecast.forecastDays] days long, today included.
  static DateTime availableOn(DateTime date) =>
      campingAddDays(date, -(CampingForecast.forecastDays - 1));

  /// The trip is over: finished, or its leaving day is before today.
  static bool isPastTrip(CampingTrip trip, DateTime now) {
    if (trip.isCompleted) return true;
    final leave = trip.departureDate;
    if (leave == null) return false;
    return CampingForecast.daysBetween(now, leave) < 0;
  }

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[_header()];
    if (trip.nights.isEmpty) {
      children.add(
        _note(
          Icons.location_off_outlined,
          'Add a night camp to see the weather for its location.',
          key: 'trip-weather-no-location',
        ),
      );
    } else if (trip.startDate == null) {
      children.add(
        _note(
          Icons.event,
          'Set a start date to see the forecast for your trip dates.',
          key: 'trip-weather-no-date',
        ),
      );
    } else {
      children.addAll(_forecastBody());
    }
    return Card(
      key: const Key('trip-weather-section'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }

  Widget _header() => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      children: [
        const Icon(Icons.wb_cloudy_outlined, color: Colors.lightBlueAccent),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(
            'Weather',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        if (checking)
          const SizedBox(
            key: Key('trip-weather-loading'),
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    ),
  );

  Widget _note(IconData icon, String text, {String? key}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      key: key == null ? null : Key(key),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 16, color: Colors.white54),
        ),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: _muted)),
      ],
    ),
  );

  List<_Row> _rows() {
    final past = isPastTrip(trip, now);
    return [
      for (var i = 0; i < trip.nights.length; i++)
        () {
          final n = trip.nights[i];
          final date = trip.nightDate(i);
          final key = spotKey(n);
          final window = past
              ? CampingForecastWindow.past
              : date == null
              ? CampingForecastWindow.undated
              : CampingForecast.windowIn(date, fetched[key], now);
          return _Row(
            i,
            n,
            date,
            trip.savedWeather(i),
            window,
            fetchStates[key] ?? TripWeatherFetch.idle,
          );
        }(),
    ];
  }

  List<Widget> _forecastBody() {
    final past = isPastTrip(trip, now);
    final rows = _rows();
    final severalCamps =
        trip.nights.map((n) => spotKey(n)).toSet().length > 1;
    final out = <Widget>[for (final r in rows) _nightRow(r, severalCamps, past)];

    final savedRows = rows.where((r) => r.saved != null).toList();
    final anyFailed = rows.any((r) => r.fetch == TripWeatherFetch.failed);
    if (savedRows.isNotEmpty) {
      var newest = savedRows.first.saved!.fetchedAt;
      for (final r in savedRows) {
        if (r.saved!.fetchedAt.isAfter(newest)) newest = r.saved!.fetchedAt;
      }
      final stamp = formatCampingFetchedAt(newest);
      final String text;
      if (past) {
        text = 'Last forecast from $stamp';
      } else if (anyFailed) {
        text = 'Showing the saved forecast from $stamp';
      } else {
        text = 'Updated $stamp';
      }
      out.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            text,
            key: const Key('trip-weather-updated'),
            style: _small,
          ),
        ),
      );
    }

    if (past) {
      if (savedRows.isEmpty) {
        out.add(
          _note(
            Icons.history,
            'No forecast was saved for this trip.',
            key: 'trip-weather-past-none',
          ),
        );
      }
      return out;
    }

    // Nights beyond the window, grouped into one message.
    final beyond = rows
        .where(
          (r) =>
              r.window == CampingForecastWindow.beyond &&
              r.saved == null &&
              r.date != null,
        )
        .toList();
    var showButton = false;
    if (beyond.isNotEmpty) {
      final first = beyond.first.date!;
      final last = beyond.last.date!;
      final range = beyond.length == 1
          ? formatCampingDay(first)
          : '${formatCampingDay(first)} – ${formatCampingDay(last)}';
      out.add(
        _note(
          Icons.update,
          'Forecast for $range available on '
          '${formatCampingDate(availableOn(first))}.',
          key: 'trip-weather-beyond',
        ),
      );
      showButton = true;
    }

    final failedMissing = rows.any(
      (r) =>
          r.fetch == TripWeatherFetch.failed &&
          r.saved == null &&
          r.window != CampingForecastWindow.beyond &&
          r.window != CampingForecastWindow.past,
    );
    if (anyFailed && (savedRows.isNotEmpty || failedMissing)) {
      out.add(
        _note(
          Icons.cloud_off_outlined,
          savedRows.isNotEmpty
              ? "Couldn't update the forecast. Connect and try again."
              : 'Forecast unavailable. Connect and try again.',
          key: 'trip-weather-failed',
        ),
      );
      showButton = true;
    } else if (anyFailed) {
      showButton = true;
    }
    // A camp in the window whose fetch finished without that night's day.
    if (!showButton &&
        rows.any(
          (r) =>
              r.saved == null &&
              r.window == CampingForecastWindow.inRange &&
              r.fetch == TripWeatherFetch.ok,
        )) {
      showButton = true;
    }

    if (showButton && onCheck != null) {
      out.add(
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton.icon(
              key: const Key('trip-weather-check'),
              onPressed: checking ? null : onCheck,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Check for forecast'),
            ),
          ),
        ),
      );
    }
    return out;
  }

  Widget _nightRow(_Row r, bool severalCamps, bool past) {
    final n = r.night;
    final date = r.date;
    final label = date == null
        ? 'Night ${n.nightNumber}'
        : 'Night ${n.nightNumber} · ${formatCampingDay(date)}';
    final saved = r.saved;
    final Widget body;
    if (saved != null) {
      final cond = WeatherCondition.fromWmo(saved.weatherCode);
      final extras = <String>[
        if (saved.overnightLowF != null)
          'Overnight low ${units.temperatureFromF(saved.overnightLowF!)}',
        if (saved.precipitationIn >= 0.01)
          'Precip ${units.precipitationFromInches(saved.precipitationIn)}',
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(cond.icon, size: 16, color: Colors.lightBlueAccent),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${cond.label} • High ${units.temperatureFromF(saved.highF)} / Low ${units.temperatureFromF(saved.lowF)}',
                  style: const TextStyle(
                    color: Colors.lightBlueAccent,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          if (extras.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: Text(
                extras.join(' • '),
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      );
    } else {
      final String text;
      if (past || r.window == CampingForecastWindow.past) {
        text = 'No forecast was saved for this night';
      } else if (r.window == CampingForecastWindow.beyond && date != null) {
        text = 'Available on ${formatCampingDate(availableOn(date))}';
      } else if (r.fetch == TripWeatherFetch.failed) {
        text = 'No forecast yet';
      } else {
        text = 'Loading weather…';
      }
      body = Text(text, style: _muted);
    }
    return Padding(
      key: Key('trip-weather-night-${n.id}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            severalCamps ? '$label · ${n.campName}' : label,
            style: const TextStyle(
              color: Colors.orangeAccent,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          body,
        ],
      ),
    );
  }
}
