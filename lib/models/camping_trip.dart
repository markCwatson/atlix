import 'package:equatable/equatable.dart';

import 'trip.dart';

/// Trimmed text, or null when blank or not text.
String? _text(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

/// One night's camp stop in a multi-night [CampingTrip].
class CampingTripNight extends Equatable {
  final String id;
  final int nightNumber;
  final String campName;
  final double lat;
  final double lon;
  final String? campsiteId;
  final String? sourceLabel;
  final String? notes;

  /// Permit or reservation number for this night.
  final String? permitNumber;

  /// Campsite number at this camp.
  final String? siteNumber;

  const CampingTripNight({
    required this.id,
    required this.nightNumber,
    required this.campName,
    required this.lat,
    required this.lon,
    this.campsiteId,
    this.sourceLabel,
    this.notes,
    this.permitNumber,
    this.siteNumber,
  });

  /// This night with its site and permit numbers replaced; blank clears.
  CampingTripNight withSite(String? site, String? permit) => CampingTripNight(
    id: id,
    nightNumber: nightNumber,
    campName: campName,
    lat: lat,
    lon: lon,
    campsiteId: campsiteId,
    sourceLabel: sourceLabel,
    notes: notes,
    permitNumber: _text(permit),
    siteNumber: _text(site),
  );

  CampingTripNight copyWith({
    int? nightNumber,
    String? campName,
    double? lat,
    double? lon,
    String? campsiteId,
    String? sourceLabel,
    String? notes,
  }) => CampingTripNight(
    id: id,
    nightNumber: nightNumber ?? this.nightNumber,
    campName: campName ?? this.campName,
    lat: lat ?? this.lat,
    lon: lon ?? this.lon,
    campsiteId: campsiteId ?? this.campsiteId,
    sourceLabel: sourceLabel ?? this.sourceLabel,
    notes: notes ?? this.notes,
    permitNumber: permitNumber,
    siteNumber: siteNumber,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'nightNumber': nightNumber,
    'campName': campName,
    'lat': lat,
    'lon': lon,
    if (campsiteId != null) 'campsiteId': campsiteId,
    if (sourceLabel != null) 'sourceLabel': sourceLabel,
    if (notes != null) 'notes': notes,
    if (permitNumber != null) 'permitNumber': permitNumber,
    if (siteNumber != null) 'siteNumber': siteNumber,
  };

  factory CampingTripNight.fromJson(Map<String, dynamic> json) =>
      CampingTripNight(
        id: json['id'] as String,
        nightNumber: json['nightNumber'] as int? ?? 1,
        campName: json['campName'] as String,
        lat: (json['lat'] as num).toDouble(),
        lon: (json['lon'] as num).toDouble(),
        campsiteId: json['campsiteId'] as String?,
        sourceLabel: json['sourceLabel'] as String?,
        notes: json['notes'] as String?,
        permitNumber: _text(json['permitNumber']),
        siteNumber: _text(json['siteNumber']),
      );

  @override
  List<Object?> get props => [
    id,
    nightNumber,
    campName,
    lat,
    lon,
    campsiteId,
    sourceLabel,
    notes,
    permitNumber,
    siteNumber,
  ];
}

/// Last fetched forecast for one night, kept on the trip for offline use.
/// Temperatures are °F and precipitation is in inches, like DailyWeather.
class CampingNightWeather extends Equatable {
  final String nightId;
  final DateTime fetchedAt;

  /// Local calendar date the forecast is for, `YYYY-MM-DD`.
  final String dateKey;
  final double highF;
  final double lowF;
  final int weatherCode;
  final double precipitationIn;

  /// Lowest hourly temperature from the evening into the next morning.
  final double? overnightLowF;

  /// Where the forecast was fetched, so a changed camp never reuses it.
  final double lat;
  final double lon;

  const CampingNightWeather({
    required this.nightId,
    required this.fetchedAt,
    required this.dateKey,
    required this.highF,
    required this.lowF,
    required this.weatherCode,
    required this.precipitationIn,
    this.overnightLowF,
    required this.lat,
    required this.lon,
  });

  bool matches(CampingTripNight night, String key) =>
      nightId == night.id &&
      dateKey == key &&
      (lat - night.lat).abs() < 1e-6 &&
      (lon - night.lon).abs() < 1e-6;

  Map<String, dynamic> toJson() => {
    'nightId': nightId,
    'fetchedAt': fetchedAt.toIso8601String(),
    'dateKey': dateKey,
    'highF': highF,
    'lowF': lowF,
    'weatherCode': weatherCode,
    'precipitationIn': precipitationIn,
    if (overnightLowF != null) 'overnightLowF': overnightLowF,
    'lat': lat,
    'lon': lon,
  };

  /// Null when the snapshot can't be read; a bad cache never blocks a trip.
  static CampingNightWeather? fromJson(Object? json) {
    if (json is! Map) return null;
    double? n(Object? v) => v is num ? v.toDouble() : null;
    final id = json['nightId'];
    final key = json['dateKey'];
    final at = DateTime.tryParse("${json['fetchedAt']}");
    final hi = n(json['highF']);
    final lo = n(json['lowF']);
    final lat = n(json['lat']);
    final lon = n(json['lon']);
    if (id is! String ||
        key is! String ||
        at == null ||
        hi == null ||
        lo == null ||
        lat == null ||
        lon == null) {
      return null;
    }
    return CampingNightWeather(
      nightId: id,
      fetchedAt: at,
      dateKey: key,
      highF: hi,
      lowF: lo,
      weatherCode: n(json['weatherCode'])?.round() ?? 0,
      precipitationIn: n(json['precipitationIn']) ?? 0,
      overnightLowF: n(json['overnightLowF']),
      lat: lat,
      lon: lon,
    );
  }

  @override
  List<Object?> get props => [
    nightId,
    fetchedAt,
    dateKey,
    highF,
    lowF,
    weatherCode,
    precipitationIn,
    overnightLowF,
    lat,
    lon,
  ];
}

/// Reads a list of ids, dropping anything unusable and repeats.
List<String> campingIdList(Object? raw) {
  if (raw is! List) return const [];
  final out = <String>[];
  for (final e in raw) {
    if (e is String && e.isNotEmpty && !out.contains(e)) out.add(e);
  }
  return out;
}

/// What the party plans to do on one day of a [CampingTrip].
/// Kept by day number, so moving the start date keeps the plan in place.
class CampingTripDay extends Equatable {
  /// 1 is the first day of the trip.
  final int dayNumber;
  final String note;
  final List<String> routeIds;
  final List<String> hikeIds;

  const CampingTripDay({
    required this.dayNumber,
    this.note = '',
    this.routeIds = const [],
    this.hikeIds = const [],
  });

  bool get isEmpty =>
      note.trim().isEmpty && routeIds.isEmpty && hikeIds.isEmpty;

  Map<String, dynamic> toJson() => {
    'dayNumber': dayNumber,
    if (note.isNotEmpty) 'note': note,
    if (routeIds.isNotEmpty) 'routeIds': routeIds,
    if (hikeIds.isNotEmpty) 'hikeIds': hikeIds,
  };

  /// Null when the day can't be read; a bad entry never blocks a trip.
  static CampingTripDay? fromJson(Object? json) {
    if (json is! Map) return null;
    final n = json['dayNumber'];
    if (n is! num || !n.isFinite || n < 1 || n > CampingTrip.maxDays) {
      return null;
    }
    final note = json['note'];
    return CampingTripDay(
      dayNumber: n.round(),
      note: note is String ? note : '',
      routeIds: campingIdList(json['routeIds']),
      hikeIds: campingIdList(json['hikeIds']),
    );
  }

  @override
  List<Object?> get props => [dayNumber, note, routeIds, hikeIds];
}

/// One trip day's forecast at the camp for that day, kept on the trip so the
/// Weather section still shows it offline. Temperatures are °F, precipitation
/// is in inches and wind is mph, like the rest of the weather models.
class CampingTripForecastDay extends Equatable {
  /// Local calendar date the forecast is for, `YYYY-MM-DD`.
  final String dateKey;

  /// The camp this day's forecast was fetched for.
  final String campName;
  final double lat;
  final double lon;
  final double highF;
  final double lowF;
  final int weatherCode;
  final double precipitationIn;

  /// Highest hourly chance of precipitation that day, percent.
  final int? precipitationProbability;

  /// Strongest hourly wind that day.
  final double? windSpeedMph;
  final double? windDirectionDeg;

  /// Lowest hourly temperature from the evening into the next morning.
  final double? overnightLowF;

  const CampingTripForecastDay({
    required this.dateKey,
    required this.campName,
    required this.lat,
    required this.lon,
    required this.highF,
    required this.lowF,
    required this.weatherCode,
    required this.precipitationIn,
    this.precipitationProbability,
    this.windSpeedMph,
    this.windDirectionDeg,
    this.overnightLowF,
  });

  /// Whether this forecast was fetched for the camp at [atLat]/[atLon].
  bool sameSpot(double atLat, double atLon) =>
      (lat - atLat).abs() < 1e-6 && (lon - atLon).abs() < 1e-6;

  Map<String, dynamic> toJson() => {
    'dateKey': dateKey,
    'campName': campName,
    'lat': lat,
    'lon': lon,
    'highF': highF,
    'lowF': lowF,
    'weatherCode': weatherCode,
    'precipitationIn': precipitationIn,
    if (precipitationProbability != null)
      'precipitationProbability': precipitationProbability,
    if (windSpeedMph != null) 'windSpeedMph': windSpeedMph,
    if (windDirectionDeg != null) 'windDirectionDeg': windDirectionDeg,
    if (overnightLowF != null) 'overnightLowF': overnightLowF,
  };

  /// Null when the day can't be read; a bad cache never blocks a trip.
  static CampingTripForecastDay? fromJson(Object? json) {
    if (json is! Map) return null;
    double? n(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    final key = json['dateKey'];
    final lat = n(json['lat']);
    final lon = n(json['lon']);
    final hi = n(json['highF']);
    final lo = n(json['lowF']);
    if (key is! String ||
        DateTime.tryParse(key) == null ||
        lat == null ||
        lon == null ||
        hi == null ||
        lo == null) {
      return null;
    }
    final camp = json['campName'];
    return CampingTripForecastDay(
      dateKey: key,
      campName: camp is String ? camp : '',
      lat: lat,
      lon: lon,
      highF: hi,
      lowF: lo,
      weatherCode: n(json['weatherCode'])?.round() ?? 0,
      precipitationIn: n(json['precipitationIn']) ?? 0,
      precipitationProbability: n(json['precipitationProbability'])?.round(),
      windSpeedMph: n(json['windSpeedMph']),
      windDirectionDeg: n(json['windDirectionDeg']),
      overnightLowF: n(json['overnightLowF']),
    );
  }

  @override
  List<Object?> get props => [
    dateKey,
    campName,
    lat,
    lon,
    highF,
    lowF,
    weatherCode,
    precipitationIn,
    precipitationProbability,
    windSpeedMph,
    windDirectionDeg,
    overnightLowF,
  ];
}

/// The last forecast fetched for a camping trip's Weather section.
class CampingTripForecast extends Equatable {
  final DateTime fetchedAt;
  final List<CampingTripForecastDay> days;

  const CampingTripForecast({required this.fetchedAt, required this.days});

  CampingTripForecastDay? dayFor(String dateKey) {
    for (final d in days) {
      if (d.dateKey == dateKey) return d;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
    'days': days.map((d) => d.toJson()).toList(),
  };

  /// Null when there is nothing usable saved.
  static CampingTripForecast? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['fetchedAt']}');
    if (at == null) return null;
    final days = <CampingTripForecastDay>[];
    final raw = json['days'];
    if (raw is List) {
      for (final e in raw) {
        final d = CampingTripForecastDay.fromJson(e);
        if (d != null && !days.any((x) => x.dateKey == d.dateKey)) days.add(d);
      }
    }
    if (days.isEmpty) return null;
    days.sort((a, b) => a.dateKey.compareTo(b.dateKey));
    return CampingTripForecast(fetchedAt: at, days: days);
  }

  @override
  List<Object?> get props => [fetchedAt, days];
}

/// Calendar date [days] after [date], safe across daylight saving changes.
DateTime campingAddDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

/// `YYYY-MM-DD` for the calendar date of [d].
String campingDateKey(DateTime d) =>
    "${d.year.toString().padLeft(4, '0')}-"
    "${d.month.toString().padLeft(2, '0')}-"
    "${d.day.toString().padLeft(2, '0')}";

/// Where a [CampingTrip] is in its life.
enum CampingTripStatus {
  planned,
  active,
  completed;

  static CampingTripStatus fromName(Object? v) =>
      CampingTripStatus.values.asNameMap()[v] ?? CampingTripStatus.planned;
}

/// A multi-night camping trip with nightly camps and an editable packing list.
class CampingTrip extends Equatable {
  final String id;
  final String name;
  final DateTime? startDate;
  final String? notes;
  final List<CampingTripNight> nights;
  final List<PackingItem> packingList;
  final int partyAdults;
  final int partyKids;
  final int partyDogs;
  final List<CampingNightWeather> weatherByNight;

  /// Last forecast for the trip's Weather section, kept for offline use.
  final CampingTripForecast? tripForecast;

  /// Linked saved GPX routes, saved hikes and waypoints, by id.
  final List<String> routeIds;
  final List<String> hikeIds;
  final List<String> waypointIds;

  /// Day plans that have content.
  final List<CampingTripDay> days;

  /// Planned until started, active while out, completed once ended.
  final CampingTripStatus status;

  /// When the trip was actually started and ended.
  final DateTime? startedAt;
  final DateTime? endedAt;

  /// Trip photos, as file names in the waypoint photo store.
  final List<String> photoPaths;

  /// Offline map region downloaded for this trip, by id.
  final String? offlineRegionId;

  /// Sleeping bag temperature rating in °F, when given.
  final double? sleepingBagF;

  /// Reminder to check local fire restrictions, and the user's own note.
  final bool checkFireRestrictions;
  final String? fireNote;

  final DateTime createdAt;
  final DateTime updatedAt;

  static const int maxPartyCount = 50;
  static const int maxDays = 366;

  const CampingTrip({
    required this.id,
    required this.name,
    this.startDate,
    this.notes,
    this.nights = const [],
    this.packingList = const [],
    this.partyAdults = 1,
    this.partyKids = 0,
    this.partyDogs = 0,
    this.weatherByNight = const [],
    this.tripForecast,
    this.routeIds = const [],
    this.hikeIds = const [],
    this.waypointIds = const [],
    this.days = const [],
    this.status = CampingTripStatus.planned,
    this.startedAt,
    this.endedAt,
    this.photoPaths = const [],
    this.offlineRegionId,
    this.sleepingBagF,
    this.checkFireRestrictions = false,
    this.fireNote,
    required this.createdAt,
    required this.updatedAt,
  });

  /// Number of trip days: the first day through the day after the last night.
  int get dayCount => nights.isEmpty ? 1 : nights.length + 1;

  /// Days to show: [dayCount], plus any later day that still has a plan
  /// (for example after a night was removed).
  int get plannedDayCount {
    var count = dayCount;
    for (final d in days) {
      if (d.dayNumber > count) count = d.dayNumber;
    }
    return count;
  }

  /// Date of day [dayNumber] (1-based), or null without a start date.
  DateTime? dayDate(int dayNumber) {
    final start = startDate;
    if (start == null) return null;
    return campingAddDays(start, dayNumber - 1);
  }

  /// The plan for day [dayNumber], empty when nothing was planned yet.
  CampingTripDay day(int dayNumber) {
    for (final d in days) {
      if (d.dayNumber == dayNumber) return d;
    }
    return CampingTripDay(dayNumber: dayNumber);
  }

  /// Saves one day's plan. Routes and hikes linked to the day join the trip.
  CampingTrip withDay(CampingTripDay plan) {
    final next = [
      for (final d in days)
        if (d.dayNumber != plan.dayNumber) d,
      if (!plan.isEmpty) plan,
    ]..sort((a, b) => a.dayNumber.compareTo(b.dayNumber));
    return copyWith(
      days: next,
      routeIds: campingIdList([...routeIds, ...plan.routeIds]),
      hikeIds: campingIdList([...hikeIds, ...plan.hikeIds]),
    );
  }

  CampingTrip withRoute(String id) =>
      copyWith(routeIds: campingIdList([...routeIds, id]));
  CampingTrip withHike(String id) =>
      copyWith(hikeIds: campingIdList([...hikeIds, id]));
  CampingTrip withWaypoint(String id) =>
      copyWith(waypointIds: campingIdList([...waypointIds, id]));

  /// Unlinks a route from the trip and from every day.
  CampingTrip withoutRoute(String id) => copyWith(
    routeIds: routeIds.where((r) => r != id).toList(),
    days: _daysWithout(routeId: id),
  );

  /// Unlinks a hike from the trip and from every day.
  CampingTrip withoutHike(String id) => copyWith(
    hikeIds: hikeIds.where((h) => h != id).toList(),
    days: _daysWithout(hikeId: id),
  );

  CampingTrip withoutWaypoint(String id) =>
      copyWith(waypointIds: waypointIds.where((w) => w != id).toList());

  List<CampingTripDay> _daysWithout({String? routeId, String? hikeId}) => [
    for (final d in days)
      CampingTripDay(
        dayNumber: d.dayNumber,
        note: d.note,
        routeIds: d.routeIds.where((r) => r != routeId).toList(),
        hikeIds: d.hikeIds.where((h) => h != hikeId).toList(),
      ),
  ].where((d) => !d.isEmpty).toList();

  int get packedCount => packingList.where((i) => i.isChecked).length;

  bool get isPlanned => status == CampingTripStatus.planned;
  bool get isActive => status == CampingTripStatus.active;
  bool get isCompleted => status == CampingTripStatus.completed;

  /// Every packing item checked off.
  CampingTrip withAllPacked() => copyWith(
    packingList: [for (final i in packingList) i.copyWith(isChecked: true)],
  );

  /// Date of the night at [index], or null while the trip has no start date.
  DateTime? nightDate(int index) {
    final start = startDate;
    if (start == null) return null;
    return campingAddDays(start, index);
  }

  /// The day the party leaves after the last night.
  DateTime? get departureDate {
    final start = startDate;
    if (start == null || nights.isEmpty) return null;
    return campingAddDays(start, nights.length);
  }

  /// Saved forecast that still fits the night at [index] (same camp and date).
  CampingNightWeather? savedWeather(int index) {
    if (index < 0 || index >= nights.length) return null;
    final date = nightDate(index);
    if (date == null) return null;
    final key = campingDateKey(date);
    for (final w in weatherByNight) {
      if (w.matches(nights[index], key)) return w;
    }
    return null;
  }

  /// Drops saved forecasts that no longer match their night.
  CampingTrip withoutStaleWeather() {
    final kept = <CampingNightWeather>[];
    for (var i = 0; i < nights.length; i++) {
      final w = savedWeather(i);
      if (w != null) kept.add(w);
    }
    if (kept.length == weatherByNight.length) return this;
    return copyWith(weatherByNight: kept, updatedAt: updatedAt);
  }

  /// Replaces the nights in the given order and renumbers them.
  CampingTrip withNights(List<CampingTripNight> ordered) => copyWith(
    nights: [
      for (var i = 0; i < ordered.length; i++)
        ordered[i].copyWith(nightNumber: i + 1),
    ],
  ).withoutStaleWeather();

  /// Moves the night at [from] to [to]. Dates follow the new positions.
  CampingTrip moveNight(int from, int to) {
    if (from == to ||
        from < 0 ||
        to < 0 ||
        from >= nights.length ||
        to >= nights.length) {
      return this;
    }
    final ordered = [...nights];
    final moved = ordered.removeAt(from);
    ordered.insert(to, moved);
    return withNights(ordered);
  }

  CampingTrip copyWith({
    String? name,
    DateTime? startDate,
    bool clearStartDate = false,
    String? notes,
    List<CampingTripNight>? nights,
    List<PackingItem>? packingList,
    int? partyAdults,
    int? partyKids,
    int? partyDogs,
    List<CampingNightWeather>? weatherByNight,
    CampingTripForecast? tripForecast,
    bool clearTripForecast = false,
    List<String>? routeIds,
    List<String>? hikeIds,
    List<String>? waypointIds,
    List<CampingTripDay>? days,
    CampingTripStatus? status,
    DateTime? startedAt,
    DateTime? endedAt,
    List<String>? photoPaths,
    String? offlineRegionId,
    double? sleepingBagF,
    bool clearSleepingBag = false,
    bool? checkFireRestrictions,
    String? fireNote,
    DateTime? updatedAt,
  }) => CampingTrip(
    id: id,
    name: name ?? this.name,
    startDate: clearStartDate ? null : (startDate ?? this.startDate),
    notes: notes ?? this.notes,
    nights: nights ?? this.nights,
    packingList: packingList ?? this.packingList,
    partyAdults: partyAdults ?? this.partyAdults,
    partyKids: partyKids ?? this.partyKids,
    partyDogs: partyDogs ?? this.partyDogs,
    weatherByNight: weatherByNight ?? this.weatherByNight,
    tripForecast: clearTripForecast
        ? null
        : (tripForecast ?? this.tripForecast),
    routeIds: routeIds ?? this.routeIds,
    hikeIds: hikeIds ?? this.hikeIds,
    waypointIds: waypointIds ?? this.waypointIds,
    days: days ?? this.days,
    status: status ?? this.status,
    startedAt: startedAt ?? this.startedAt,
    endedAt: endedAt ?? this.endedAt,
    photoPaths: photoPaths ?? this.photoPaths,
    offlineRegionId: offlineRegionId ?? this.offlineRegionId,
    sleepingBagF: clearSleepingBag ? null : (sleepingBagF ?? this.sleepingBagF),
    checkFireRestrictions: checkFireRestrictions ?? this.checkFireRestrictions,
    fireNote: fireNote == null ? this.fireNote : _text(fireNote),
    createdAt: createdAt,
    updatedAt: updatedAt ?? DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (startDate != null) 'startDate': startDate!.toIso8601String(),
    if (notes != null) 'notes': notes,
    'nights': nights.map((n) => n.toJson()).toList(),
    'packingList': packingList.map((i) => i.toJson()).toList(),
    if (partyAdults != 1) 'partyAdults': partyAdults,
    if (partyKids != 0) 'partyKids': partyKids,
    if (partyDogs != 0) 'partyDogs': partyDogs,
    if (weatherByNight.isNotEmpty)
      'weatherByNight': weatherByNight.map((w) => w.toJson()).toList(),
    if (tripForecast != null) 'tripForecast': tripForecast!.toJson(),
    if (routeIds.isNotEmpty) 'routeIds': routeIds,
    if (hikeIds.isNotEmpty) 'hikeIds': hikeIds,
    if (waypointIds.isNotEmpty) 'waypointIds': waypointIds,
    if (days.isNotEmpty) 'days': days.map((d) => d.toJson()).toList(),
    if (status != CampingTripStatus.planned) 'status': status.name,
    if (startedAt != null) 'startedAt': startedAt!.toUtc().toIso8601String(),
    if (endedAt != null) 'endedAt': endedAt!.toUtc().toIso8601String(),
    if (photoPaths.isNotEmpty) 'photoPaths': photoPaths,
    if (offlineRegionId != null) 'offlineRegionId': offlineRegionId,
    if (sleepingBagF != null) 'sleepingBagF': sleepingBagF,
    if (checkFireRestrictions) 'checkFireRestrictions': true,
    if (fireNote != null) 'fireNote': fireNote,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  static int _count(Object? v, {required int fallback, required int min}) {
    if (v is! num) return fallback;
    return v.round().clamp(min, maxPartyCount).toInt();
  }

  factory CampingTrip.fromJson(Map<String, dynamic> json) {
    final weather = <CampingNightWeather>[];
    final rawWeather = json['weatherByNight'];
    if (rawWeather is List) {
      for (final e in rawWeather) {
        final w = CampingNightWeather.fromJson(e);
        if (w != null) weather.add(w);
      }
    }
    final days = <int, CampingTripDay>{};
    final rawDays = json['days'];
    if (rawDays is List) {
      for (final e in rawDays) {
        final d = CampingTripDay.fromJson(e);
        if (d != null && !d.isEmpty) days[d.dayNumber] = d;
      }
    }
    DateTime? stamp(Object? v) => v is String ? DateTime.tryParse(v) : null;
    final startedAt = stamp(json['startedAt']);
    final endedAt = stamp(json['endedAt']);
    var status = CampingTripStatus.fromName(json['status']);
    // A running or finished trip needs its times; otherwise it is a plan.
    if (startedAt == null ||
        (status == CampingTripStatus.completed && endedAt == null)) {
      status = CampingTripStatus.planned;
    }
    final region = json['offlineRegionId'];
    final bag = json['sleepingBagF'];
    return CampingTrip(
      id: json['id'] as String,
      status: status,
      startedAt: status == CampingTripStatus.planned ? null : startedAt,
      endedAt: status == CampingTripStatus.completed ? endedAt : null,
      photoPaths: campingIdList(json['photoPaths']),
      offlineRegionId: region is String && region.isNotEmpty ? region : null,
      sleepingBagF: bag is num && bag.isFinite ? bag.toDouble() : null,
      checkFireRestrictions: json['checkFireRestrictions'] == true,
      fireNote: _text(json['fireNote']),
      routeIds: campingIdList(json['routeIds']),
      hikeIds: campingIdList(json['hikeIds']),
      waypointIds: campingIdList(json['waypointIds']),
      days: days.values.toList()
        ..sort((a, b) => a.dayNumber.compareTo(b.dayNumber)),
      name: json['name'] as String,
      startDate: json['startDate'] != null
          ? DateTime.tryParse(json['startDate'] as String)
          : null,
      notes: json['notes'] as String?,
      nights: (json['nights'] as List<dynamic>? ?? const [])
          .map(
            (e) =>
                CampingTripNight.fromJson(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
      packingList: (json['packingList'] as List<dynamic>? ?? const [])
          .map((e) => PackingItem.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList(),
      partyAdults: _count(json['partyAdults'], fallback: 1, min: 1),
      partyKids: _count(json['partyKids'], fallback: 0, min: 0),
      partyDogs: _count(json['partyDogs'], fallback: 0, min: 0),
      weatherByNight: weather,
      tripForecast: CampingTripForecast.fromJson(json['tripForecast']),
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    startDate,
    notes,
    nights,
    packingList,
    partyAdults,
    partyKids,
    partyDogs,
    weatherByNight,
    tripForecast,
    routeIds,
    hikeIds,
    waypointIds,
    days,
    status,
    startedAt?.microsecondsSinceEpoch,
    endedAt?.microsecondsSinceEpoch,
    photoPaths,
    offlineRegionId,
    sleepingBagF,
    checkFireRestrictions,
    fireNote,
    createdAt,
    updatedAt,
  ];
}

/// Sensible default packing checklist for a new camping trip.
List<PackingItem> defaultCampingPackingList() => const [
  PackingItem(
    id: 'camp_tent',
    name: 'Tent / shelter & stakes',
    category: 'Shelter',
  ),
  PackingItem(
    id: 'camp_sleep',
    name: 'Sleeping bag & sleeping pad',
    category: 'Sleep',
  ),
  PackingItem(
    id: 'camp_stove',
    name: 'Camp stove, fuel & lighter',
    category: 'Kitchen',
  ),
  PackingItem(
    id: 'camp_water',
    name: 'Water jugs & filtration',
    category: 'Essentials',
  ),
  PackingItem(
    id: 'camp_light',
    name: 'Headlamp & extra batteries',
    category: 'Essentials',
  ),
  PackingItem(id: 'camp_first_aid', name: 'First aid kit', category: 'Safety'),
  PackingItem(
    id: 'camp_fire',
    name: 'Firewood / fire ban check',
    category: 'Safety',
  ),
  PackingItem(
    id: 'camp_food',
    name: 'Cooler, cookware & food storage',
    category: 'Kitchen',
  ),
  PackingItem(
    id: 'camp_clothes',
    name: 'Warm layers & rain shell',
    category: 'Clothing',
  ),
  PackingItem(
    id: 'camp_maps',
    name: 'Offline maps & downloaded campsites',
    category: 'Navigation',
  ),
  PackingItem(id: 'camp_tool', name: 'Multi-tool & paracord', category: 'Gear'),
  PackingItem(
    id: 'camp_trash',
    name: 'Trash bags (pack out everything)',
    category: 'Leave No Trace',
  ),
];
