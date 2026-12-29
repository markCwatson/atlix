import '../../models/camping_trip.dart';
import '../../models/gpx_route.dart';
import '../../models/hike_track.dart';
import '../../models/poi.dart';
import '../../models/trip.dart';
import '../units.dart';
import 'camping_forecast.dart';
import 'camping_storage_service.dart' show haversineDistanceMeters;
import 'camping_trip_links.dart';

enum CampingCold { none, near, below }

/// How a night's forecast low compares with a sleeping bag rating.
class CampingColdCheck {
  /// Warn while the low is within this many °F above the rating (about 5 °C).
  static const double marginF = 9;

  final CampingCold level;
  final double lowF;
  final double bagF;

  const CampingColdCheck(this.level, this.lowF, this.bagF);

  /// Check for the night at [index]; null without a rating or a forecast.
  static CampingColdCheck? of(CampingTrip trip, int index) {
    final bag = trip.sleepingBagF;
    final w = trip.savedWeather(index);
    if (bag == null || w == null) return null;
    final low = w.overnightLowF ?? w.lowF;
    final level = low <= bag
        ? CampingCold.below
        : low - bag <= marginF
        ? CampingCold.near
        : CampingCold.none;
    return CampingColdCheck(level, low, bag);
  }

  bool get warns => level != CampingCold.none;

  String message(Units u) {
    final low = u.temperatureFromF(lowF);
    final bag = u.temperatureFromF(bagF);
    return level == CampingCold.below
        ? 'Cold night: low $low is at or below your $bag sleeping bag rating. Bring warmer gear.'
        : 'Chilly night: low $low is near your $bag sleeping bag rating.';
  }
}

/// Converts a rating typed in the user's temperature unit to °F.
double campingTempToF(double v, Units u) =>
    u.temperature == Units.metric.temperature ? v * 9 / 5 + 32 : v;

/// The trip Water waypoint nearest a camp.
class CampingWater {
  final Poi waypoint;
  final double meters;

  const CampingWater(this.waypoint, this.meters);

  static bool isWater(Poi p) =>
      p.typeId == 'water' || p.typeId == 'waterSource';

  /// Nearest of [waypoints] linked to [trip] and typed as water.
  static CampingWater? nearest(
    CampingTrip trip,
    CampingTripNight night,
    Iterable<Poi> waypoints,
  ) {
    CampingWater? best;
    for (final p in resolveCampingLinks(
      trip.waypointIds,
      waypoints,
      (p) => p.id,
    )) {
      if (!isWater(p)) continue;
      final d = haversineDistanceMeters(
        night.lat,
        night.lon,
        p.latitude,
        p.longitude,
      );
      if (best == null || d < best.meters) best = CampingWater(p, d);
    }
    return best;
  }

  String label(Units u) =>
      'Water: ${u.distance(meters, precise: true)} to ${waypoint.displayName}';
}

enum CampingLength {
  overnight('Overnight'),
  weekend('Weekend'),
  long('3+ nights');

  final String label;
  const CampingLength(this.label);

  static CampingLength forNights(int n) => n <= 1
      ? overnight
      : n == 2
      ? weekend
      : long;
}

enum CampingSeason {
  summer('Summer'),
  shoulder('Shoulder'),
  winter('Winter');

  final String label;
  const CampingSeason(this.label);

  /// By calendar month, flipped below the equator.
  static CampingSeason forDate(DateTime d, {double lat = 1}) {
    final m = lat < 0 ? (d.month + 5) % 12 + 1 : d.month;
    if (m >= 6 && m <= 8) return summer;
    if (m == 12 || m <= 2) return winter;
    return shoulder;
  }

  static CampingSeason forTrip(CampingTrip t, DateTime now) => forDate(
    t.startDate ?? now,
    lat: t.nights.isEmpty ? 1 : t.nights.first.lat,
  );
}

typedef _Item = (String, String, String);

/// Packing templates for a trip's length, season and party.
class CampingPackingTemplates {
  const CampingPackingTemplates._();

  static const Map<CampingLength, List<_Item>> _length = {
    CampingLength.overnight: [
      ('permits', 'Permit or reservation copy', 'Essentials'),
    ],
    CampingLength.weekend: [
      ('permits', 'Permit or reservation copy', 'Essentials'),
      ('clothes', 'Change of clothes & socks', 'Clothing'),
      ('power', 'Battery bank & charging cable', 'Gear'),
      ('chairs', 'Camp chairs', 'Gear'),
    ],
    CampingLength.long: [
      ('permits', 'Permit or reservation copy', 'Essentials'),
      ('clothes', 'Change of clothes & socks', 'Clothing'),
      ('power', 'Battery bank & charging cable', 'Gear'),
      ('fuel', 'Extra stove fuel', 'Kitchen'),
      ('spare_day', 'Spare day of food', 'Kitchen'),
      ('soap', 'Biodegradable soap & towel', 'Hygiene'),
      ('meds', 'Medications for the whole trip', 'Safety'),
      ('repair', 'Tent repair kit', 'Gear'),
    ],
  };

  static const Map<CampingSeason, List<_Item>> _season = {
    CampingSeason.summer: [
      ('sun', 'Sunscreen & sun hat', 'Weather'),
      ('bugs', 'Bug repellent & head net', 'Weather'),
      ('extra_water', 'Extra drinking water', 'Essentials'),
    ],
    CampingSeason.shoulder: [
      ('insulate', 'Insulated jacket', 'Clothing'),
      ('hat', 'Warm hat & light gloves', 'Clothing'),
      ('tarp', 'Rain tarp', 'Shelter'),
      ('ground', 'Tent footprint', 'Shelter'),
    ],
    CampingSeason.winter: [
      ('base', 'Thermal base layers', 'Clothing'),
      ('insulate', 'Insulated jacket', 'Clothing'),
      ('hat_winter', 'Warm hat & insulated gloves', 'Clothing'),
      ('pad', 'Extra insulated sleeping pad', 'Sleep'),
      ('shovel', 'Snow shovel', 'Gear'),
      ('traction', 'Traction aids or snowshoes', 'Gear'),
      ('bottle', 'Insulated water bottle', 'Essentials'),
      ('warmers', 'Hand warmers', 'Safety'),
    ],
  };

  static const List<_Item> _kids = [
    ('kid_clothes', 'Spare kids clothes', 'Kids'),
    ('kid_snacks', 'Kids snacks & water bottle', 'Kids'),
    ('kid_light', 'Kids flashlight', 'Kids'),
    ('kid_whistle', 'Whistle for each kid', 'Kids'),
    ('kid_meds', 'Children\'s medicine', 'Kids'),
  ];

  static const List<_Item> _dogs = [
    ('dog_food', 'Dog food & bowl', 'Dog'),
    ('dog_leash', 'Leash & tie-out', 'Dog'),
    ('dog_bags', 'Dog waste bags', 'Dog'),
    ('dog_bed', 'Dog bed or blanket', 'Dog'),
    ('dog_light', 'Collar light', 'Dog'),
  ];

  static List<PackingItem> items(
    CampingLength l,
    CampingSeason s, {
    int kidCount = 0,
    int dogCount = 0,
  }) {
    final seen = <String>{};
    return [
      ...defaultCampingPackingList(),
      for (final (id, name, cat) in [
        ..._length[l]!,
        ..._season[s]!,
        if (kidCount > 0) ..._kids,
        if (dogCount > 0) ..._dogs,
      ])
        if (seen.add(id)) PackingItem(id: 'tpl_$id', name: name, category: cat),
    ];
  }

  static String _key(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Adds the [extra] items that are not already in [list], by id or name.
  static List<PackingItem> merge(
    List<PackingItem> list,
    List<PackingItem> extra,
  ) {
    final ids = {for (final i in list) i.id};
    final names = {for (final i in list) _key(i.name)};
    final out = [...list];
    for (final i in extra) {
      final k = _key(i.name);
      if (ids.contains(i.id) || names.contains(k)) continue;
      ids.add(i.id);
      names.add(k);
      out.add(i);
    }
    return out;
  }
}

/// "44.81500, -63.55800".
String campingCoords(double lat, double lon) =>
    '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';

/// "Site 12 · Permit AB-1", or null when neither is set.
String? campingSiteLine(CampingTripNight n) {
  final parts = [
    if (n.siteNumber != null) 'Site ${n.siteNumber}',
    if (n.permitNumber != null) 'Permit/reservation ${n.permitNumber}',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Plain-text itinerary to send to someone at home. Built from plan fields
/// only; photos are never part of it.
String campingItineraryText(
  CampingTrip t, {
  Iterable<GpxRoute> routes = const [],
  Iterable<HikeTrack> hikes = const [],
  Iterable<Poi> waypoints = const [],
}) {
  final content = CampingTripMapContent.of(
    t,
    routes: routes,
    hikes: hikes,
    waypoints: waypoints,
  );
  String date(DateTime d) => '${formatCampingDay(d)}, ${d.year}';
  final n = t.nights.length;
  final span = formatCampingSpan(t);
  final out = <String>[
    'Camping trip: ${t.name}',
    'Dates: ${span ?? 'Not set'} (${n == 1 ? '1 night' : '$n nights'})',
    'Party: ${formatCampingParty(t.partyAdults, t.partyKids, t.partyDogs)}',
    'Expected return: ${t.departureDate == null ? 'Not set' : date(t.departureDate!)}',
  ];

  out
    ..add('')
    ..add('Camps');
  if (t.nights.isEmpty) out.add('No camps planned yet.');
  for (var i = 0; i < n; i++) {
    final night = t.nights[i];
    final d = t.nightDate(i);
    out.add(
      'Night ${i + 1}${d == null ? '' : ' (${formatCampingDay(d)})'}: ${night.campName}',
    );
    out.add('  ${campingCoords(night.lat, night.lon)}');
    final site = campingSiteLine(night);
    if (site != null) out.add('  $site');
  }

  out
    ..add('')
    ..add('Day plans');
  for (var d = 1; d <= t.plannedDayCount; d++) {
    final plan = t.day(d);
    final dd = t.dayDate(d);
    final names = [
      for (final r in resolveCampingLinks(
        plan.routeIds,
        content.routes,
        (r) => r.id,
      ))
        r.name,
      for (final h in resolveCampingLinks(
        plan.hikeIds,
        content.hikes,
        (h) => h.id,
      ))
        h.name,
    ];
    final parts = [
      if (plan.note.trim().isNotEmpty) plan.note.trim(),
      if (names.isNotEmpty) names.join(', '),
    ];
    final head = 'Day $d${dd == null ? '' : ' (${formatCampingDay(dd)})'}';
    out.add('$head: ${parts.isEmpty ? 'No plans noted' : parts.join(' · ')}');
  }

  if (content.waypoints.isNotEmpty) {
    out
      ..add('')
      ..add('Waypoints');
    for (final w in content.waypoints) {
      out.add(
        '${campingWaypointLabel(w)}: ${campingCoords(w.latitude, w.longitude)}',
      );
    }
  }
  final notes = t.notes?.trim();
  if (notes != null && notes.isNotEmpty) {
    out
      ..add('')
      ..add('Notes: $notes');
  }
  return out.join('\n');
}
