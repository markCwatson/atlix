import 'package:flutter/material.dart';

import '../../models/camping_trip.dart';
import '../../models/location_weather.dart';
import '../../models/weather_profile.dart';
import '../../services/camping/camping_forecast.dart';
import '../../services/camping/camping_trip_forecast.dart';
import '../../services/units.dart';

/// One row of the Weather section.
class _Row {
  final TripForecastDay day;
  final CampingTripForecastDay? forecast;
  final TripDayWindow window;
  final bool fresh;
  const _Row(this.day, this.forecast, this.window, this.fresh);
}

/// The Weather section of a camping trip's details: the forecast for each
/// trip day at that day's camp, when it was updated, and what to do when
/// days are beyond the forecast window or the forecast couldn't be fetched.
class CampingTripWeatherSection extends StatelessWidget {
  final CampingTrip trip;
  final Units units;
  final DateTime now;
  final TripForecastFetch fetchState;

  /// Forecasts fetched during this visit, by camp spot key.
  final Map<String, LocationWeather> fetched;
  final VoidCallback? onCheck;

  const CampingTripWeatherSection({
    super.key,
    required this.trip,
    required this.units,
    required this.now,
    required this.fetchState,
    this.fetched = const {},
    this.onCheck,
  });

  static const _muted = TextStyle(color: Colors.white60, fontSize: 12);
  static const _small = TextStyle(color: Colors.white54, fontSize: 11);

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[_header()];
    final days = CampingTripForecastPlanner.tripDays(trip);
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
      children.addAll(_forecastBody(days));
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
        if (fetchState == TripForecastFetch.loading)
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

  List<Widget> _forecastBody(List<TripForecastDay> days) {
    final past = CampingTripForecastPlanner.isPastTrip(trip, now);
    final rows = <_Row>[];
    for (final d in days) {
      final key = CampingTripForecastPlanner.spotKey(d.camp.lat, d.camp.lon);
      final w = fetched[key];
      final fresh = w == null ? null : CampingTripForecastPlanner.dayFrom(d, w);
      final saved = CampingTripForecastPlanner.savedDay(trip, d);
      final window = past
          ? TripDayWindow.past
          : CampingTripForecastPlanner.windowIn(d.date, w, now);
      rows.add(_Row(d, fresh ?? saved, window, fresh != null));
    }
    final severalCamps =
        trip.nights.map((n) => '${n.lat},${n.lon}').toSet().length > 1;
    final out = <Widget>[for (final r in rows) _dayRow(r, severalCamps, past)];

    final anyForecast = rows.any((r) => r.forecast != null);
    final saved = trip.tripForecast;
    if (anyForecast && saved != null) {
      final stamp = formatCampingFetchedAt(saved.fetchedAt);
      final failed = fetchState == TripForecastFetch.failed;
      final String text;
      if (past) {
        text = 'Last forecast from $stamp';
      } else if (failed) {
        text = "Couldn't update. Saved forecast from $stamp";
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
      if (!anyForecast) {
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

    // Days beyond the window, grouped into one message.
    final beyond = rows
        .where((r) => r.window == TripDayWindow.beyond && r.forecast == null)
        .toList();
    var showButton = false;
    if (beyond.isNotEmpty) {
      final first = beyond.first.day.date;
      final last = beyond.last.day.date;
      final range = beyond.length == 1
          ? formatCampingDay(first)
          : '${formatCampingDay(first)} – ${formatCampingDay(last)}';
      final on = formatCampingDate(
        CampingTripForecastPlanner.availableOn(first),
      );
      out.add(
        _note(
          Icons.update,
          'Forecast for $range available on $on.',
          key: 'trip-weather-beyond',
        ),
      );
      showButton = true;
    }
    // Some days in the window have no forecast, for example when one camp's
    // fetch failed: offer another try.
    if (fetchState == TripForecastFetch.ok &&
        rows.any(
          (r) => r.window == TripDayWindow.inRange && r.forecast == null,
        )) {
      showButton = true;
    }
    if (fetchState == TripForecastFetch.failed) {
      final inRangeMissing = rows.any(
        (r) => r.window != TripDayWindow.beyond && r.forecast == null,
      );
      out.add(
        _note(
          Icons.cloud_off_outlined,
          anyForecast
              ? "Couldn't update the forecast. Connect and try again."
              : inRangeMissing || beyond.isEmpty
              ? 'Weather unavailable. Connect to load the forecast.'
              : "Couldn't check for the forecast. Connect and try again.",
          key: 'trip-weather-failed',
        ),
      );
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
              onPressed: fetchState == TripForecastFetch.loading
                  ? null
                  : onCheck,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Check for forecast'),
            ),
          ),
        ),
      );
    }
    return out;
  }

  Widget _dayRow(_Row r, bool severalCamps, bool past) {
    final d = r.day;
    final label = d.dayNumber > d.camp.nightNumber
        ? 'Day ${d.dayNumber} · ${formatCampingDay(d.date)} · Leaving'
        : 'Day ${d.dayNumber} · ${formatCampingDay(d.date)}';
    final f = r.forecast;
    final Widget body;
    if (f != null) {
      final cond = WeatherCondition.fromWmo(f.weatherCode);
      final extras = <String>[
        if (f.precipitationProbability != null)
          '${f.precipitationProbability}% precip'
        else if (f.precipitationIn >= 0.01)
          'Precip ${units.precipitationFromInches(f.precipitationIn)}',
        if (f.windSpeedMph != null)
          'Wind ${units.speedFromMph(f.windSpeedMph!)}'
              '${f.windDirectionDeg == null ? '' : ' ${WeatherProfile.compassLabel(f.windDirectionDeg!)}'}',
        if (f.overnightLowF != null)
          'Overnight low ${units.temperatureFromF(f.overnightLowF!)}',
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
                  '${cond.label} • High ${units.temperatureFromF(f.highF)} / Low ${units.temperatureFromF(f.lowF)}',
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
          if (!r.fresh && !past && fetchState != TripForecastFetch.loading)
            Padding(
              padding: const EdgeInsets.only(left: 22),
              child: Text('Saved forecast', style: _small),
            ),
        ],
      );
    } else {
      final String text;
      switch (r.window) {
        case TripDayWindow.past:
          text = 'No forecast was saved for this day';
        case TripDayWindow.beyond:
          text =
              'Available on ${formatCampingDate(CampingTripForecastPlanner.availableOn(d.date))}';
        case TripDayWindow.inRange:
          text = fetchState == TripForecastFetch.loading
              ? 'Loading weather…'
              : 'No forecast yet';
      }
      body = Text(text, style: _muted);
    }
    return Padding(
      key: Key('trip-weather-day-${d.dayNumber}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            severalCamps ? '$label · ${d.camp.campName}' : label,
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
