import 'package:equatable/equatable.dart';

import 'trip.dart';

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

  const CampingTripNight({
    required this.id,
    required this.nightNumber,
    required this.campName,
    required this.lat,
    required this.lon,
    this.campsiteId,
    this.sourceLabel,
    this.notes,
  });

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

/// Calendar date [days] after [date], safe across daylight saving changes.
DateTime campingAddDays(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

/// `YYYY-MM-DD` for the calendar date of [d].
String campingDateKey(DateTime d) =>
    "${d.year.toString().padLeft(4, '0')}-"
    "${d.month.toString().padLeft(2, '0')}-"
    "${d.day.toString().padLeft(2, '0')}";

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
  final DateTime createdAt;
  final DateTime updatedAt;

  static const int maxPartyCount = 50;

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
    required this.createdAt,
    required this.updatedAt,
  });

  int get packedCount => packingList.where((i) => i.isChecked).length;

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
    return CampingTrip(
      id: json['id'] as String,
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
    createdAt,
    updatedAt,
  ];
}

/// Sensible default packing checklist for a new camping trip.
List<PackingItem> defaultCampingPackingList() => const [
  PackingItem(id: 'camp_tent', name: 'Tent / shelter & stakes', category: 'Shelter'),
  PackingItem(id: 'camp_sleep', name: 'Sleeping bag & sleeping pad', category: 'Sleep'),
  PackingItem(id: 'camp_stove', name: 'Camp stove, fuel & lighter', category: 'Kitchen'),
  PackingItem(id: 'camp_water', name: 'Water jugs & filtration', category: 'Essentials'),
  PackingItem(id: 'camp_light', name: 'Headlamp & extra batteries', category: 'Essentials'),
  PackingItem(id: 'camp_first_aid', name: 'First aid kit', category: 'Safety'),
  PackingItem(id: 'camp_fire', name: 'Firewood / fire ban check', category: 'Safety'),
  PackingItem(id: 'camp_food', name: 'Cooler, cookware & food storage', category: 'Kitchen'),
  PackingItem(id: 'camp_clothes', name: 'Warm layers & rain shell', category: 'Clothing'),
  PackingItem(id: 'camp_maps', name: 'Offline maps & downloaded campsites', category: 'Navigation'),
  PackingItem(id: 'camp_tool', name: 'Multi-tool & paracord', category: 'Gear'),
  PackingItem(id: 'camp_trash', name: 'Trash bags (pack out everything)', category: 'Leave No Trace'),
];
