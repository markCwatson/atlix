import '../../models/camping_trip.dart';
import '../../models/hike_track.dart';
import '../units.dart';
import 'camping_forecast.dart';

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : (many ?? '${one}s')}';

/// How long a trip has been (or was) underway.
class CampingTripProgress {
  final Duration elapsed;
  final int nights;

  const CampingTripProgress(this.elapsed, this.nights);

  int get day => nights + 1;

  /// Progress between [start] and [end]; nights are calendar date changes.
  factory CampingTripProgress.between(DateTime start, DateTime end) {
    final gap = end.difference(start);
    if (gap.isNegative) return const CampingTripProgress(Duration.zero, 0);
    final nights = CampingForecast.daysBetween(start.toLocal(), end.toLocal());
    return CampingTripProgress(gap, nights < 0 ? 0 : nights);
  }

  /// Progress of a started [trip] as of [now], frozen once it has ended.
  static CampingTripProgress? of(CampingTrip trip, DateTime now) {
    final start = trip.startedAt;
    if (trip.isPlanned || start == null) return null;
    return CampingTripProgress.between(start, trip.endedAt ?? now);
  }

  String get nightsLabel => _plural(nights, 'night');

  /// "45 s", "12 min", "26 h".
  static String formatElapsed(Duration d) {
    if (d.inSeconds < 60) return '${d.inSeconds} s';
    if (d.inMinutes < 60) return '${d.inMinutes} min';
    return '${d.inHours} h';
  }

  /// "2 days 4 h", "5 h 20 min", "12 min", "45 s".
  static String formatDuration(Duration d) {
    if (d.inHours >= 24) {
      final hours = d.inHours % 24;
      final base = _plural(d.inDays, 'day');
      return hours == 0 ? base : '$base $hours h';
    }
    if (d.inMinutes >= 60) {
      final m = d.inMinutes % 60;
      return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
    }
    return formatElapsed(d);
  }

  /// "Day 2 · 1 night · 26 h".
  String get label => 'Day $day · $nightsLabel · ${formatElapsed(elapsed)}';
}

/// Index of the camp for tonight on an active trip, or null when unknown.
int? campingTonightIndex(CampingTrip trip, DateTime now) {
  if (trip.nights.isEmpty) return null;
  final start = trip.startDate ?? trip.startedAt?.toLocal();
  if (start == null) return null;
  final i = CampingForecast.daysBetween(start, now.toLocal());
  if (i < 0 || i >= trip.nights.length) return null;
  return i;
}

/// Whether starting [trip] at [now] is before its planned start date.
bool campingStartsEarly(CampingTrip trip, DateTime now) {
  final start = trip.startDate;
  return start != null && CampingForecast.daysBetween(now, start) > 0;
}

/// The active trip among [trips] other than [exceptId].
CampingTrip? otherActiveCampingTrip(
  Iterable<CampingTrip> trips, {
  String? exceptId,
}) {
  for (final t in trips) {
    if (t.isActive && t.id != exceptId) return t;
  }
  return null;
}

class CampingTripAlreadyActive implements Exception {
  final CampingTrip active;
  const CampingTripAlreadyActive(this.active);
}

/// Starts [trip] at [now] unless another trip is active. An undated trip
/// takes today's date, so its nights get weather.
CampingTrip startCampingTrip(
  CampingTrip trip,
  Iterable<CampingTrip> others,
  DateTime now,
) {
  final other = otherActiveCampingTrip(others, exceptId: trip.id);
  if (other != null) throw CampingTripAlreadyActive(other);
  if (!trip.isPlanned) throw StateError('Only a planned trip can start');
  return trip.copyWith(
    status: CampingTripStatus.active,
    startedAt: now.toUtc(),
    startDate: trip.startDate ?? campingAddDays(now, 0),
    updatedAt: now,
  );
}

/// Ends an active [trip] at [now] and keeps it as completed.
CampingTrip endCampingTrip(CampingTrip trip, DateTime now) {
  final start = trip.startedAt;
  if (!trip.isActive || start == null) {
    throw StateError('Only an active trip can end');
  }
  final end = now.isBefore(start) ? start : now;
  return trip.copyWith(
    status: CampingTripStatus.completed,
    endedAt: end.toUtc(),
    updatedAt: now,
  );
}

/// Rough food and water needs for a trip's party and planned length.
class CampingSupplies {
  static const double adultWaterL = 3;
  static const double kidWaterL = 2;
  static const double dogWaterL = 1;

  /// Dry food weight per person per day, in kg.
  static const double adultFoodLowKg = 0.7;
  static const double adultFoodHighKg = 0.9;
  static const double kidFoodLowKg = 0.4;
  static const double kidFoodHighKg = 0.6;

  final int adults;
  final int kids;
  final int dogs;
  final int nights;

  /// Planned days: one more than the nights.
  final int days;

  const CampingSupplies({
    required this.adults,
    this.kids = 0,
    this.dogs = 0,
    required this.nights,
  }) : days = nights + 1;

  factory CampingSupplies.of(CampingTrip t) => CampingSupplies(
    adults: t.partyAdults,
    kids: t.partyKids,
    dogs: t.partyDogs,
    nights: t.nights.length,
  );

  double get waterPerDayL =>
      adults * adultWaterL + kids * kidWaterL + dogs * dogWaterL;
  double get waterL => waterPerDayL * days;

  double get foodPerDayLowKg => adults * adultFoodLowKg + kids * kidFoodLowKg;
  double get foodPerDayHighKg =>
      adults * adultFoodHighKg + kids * kidFoodHighKg;
  double get foodLowKg => foodPerDayLowKg * days;
  double get foodHighKg => foodPerDayHighKg * days;

  /// Days of dog food to pack per dog: the trip plus one spare day.
  int get dogFoodDays => days + 1;

  static String _n(double v) {
    final r = (v * 10).roundToDouble() / 10;
    return r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(1);
  }

  static String _gal(double l) => _n(l / 3.785411784);

  String get basis =>
      '${formatCampingParty(adults, kids, dogs)} · '
      '${_plural(days, 'day')}, ${_plural(nights, 'night')}';

  String _water(double l, Units units) =>
      units.isMetric ? '${_n(l)} L' : '${_n(l)} L (${_gal(l)} gal)';

  String waterTotal(Units units) => _water(waterL, units);
  String waterDaily(Units units) => '${_water(waterPerDayL, units)} a day';

  String _range(double lo, double hi, Units units) => units.isMetric
      ? '${_n(lo)}–${_n(hi)} kg'
      : '${_n(Units.kgToLb(lo))}–${_n(Units.kgToLb(hi))} lb';

  String foodTotal(Units units) => _range(foodLowKg, foodHighKg, units);
  String foodDaily(Units units) =>
      '${_range(foodPerDayLowKg, foodPerDayHighKg, units)} a day';

  String get waterRule =>
      'About 3 L per adult'
      "${kids > 0 ? ', 2 L per kid' : ''}"
      "${dogs > 0 ? ', 1 L per dog' : ''} a day for drinking and cooking.";

  String foodRule(Units units) {
    final adult = _range(adultFoodLowKg, adultFoodHighKg, units);
    final kid = _range(kidFoodLowKg, kidFoodHighKg, units);
    return 'About $adult of dry food per adult'
        "${kids > 0 ? ' and $kid per kid' : ''} a day.";
  }

  String? get dogFood {
    if (dogs <= 0) return null;
    final who = dogs == 1 ? "your dog's" : "each dog's";
    return "Pack $who usual daily food for ${_plural(days, 'day')}, "
        'plus an extra day ($dogFoodDays days in total).';
  }
}

/// What a finished trip amounted to.
class CampingTripSummary {
  final CampingTripProgress progress;
  final List<HikeTrack> hikes;
  final int photoCount;

  const CampingTripSummary(this.progress, this.hikes, this.photoCount);

  /// Counts the hikes recorded while the trip was underway. Saved hikes
  /// attached while planning are usually earlier recordings, so they only
  /// count when they were recorded inside the trip.
  factory CampingTripSummary.of(
    CampingTrip trip,
    Iterable<HikeTrack> all, {
    DateTime? now,
  }) {
    final start = trip.startedAt ?? trip.createdAt;
    final end = trip.endedAt ?? now ?? DateTime.now();
    final hikes = [
      for (final h in all)
        if (!h.startTime.isBefore(start) && !h.startTime.isAfter(end)) h,
    ]..sort((a, b) => a.startTime.compareTo(b.startTime));
    return CampingTripSummary(
      CampingTripProgress.between(start, end),
      hikes,
      trip.photoPaths.length,
    );
  }

  double get distanceMeters =>
      hikes.fold(0.0, (s, h) => s + h.totalDistanceMeters);

  /// Total climb, or null when no hike recorded any elevation.
  double? get elevationGainMeters {
    final gain = hikes.fold(0.0, (s, h) => s + h.elevationGainMeters);
    final loss = hikes.fold(0.0, (s, h) => s + h.elevationLossMeters);
    return gain > 0 || loss > 0 ? gain : null;
  }
}
