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

/// A multi-night camping trip with nightly camps and an editable packing list.
class CampingTrip extends Equatable {
  final String id;
  final String name;
  final DateTime? startDate;
  final String? notes;
  final List<CampingTripNight> nights;
  final List<PackingItem> packingList;
  final DateTime createdAt;
  final DateTime updatedAt;

  const CampingTrip({
    required this.id,
    required this.name,
    this.startDate,
    this.notes,
    this.nights = const [],
    this.packingList = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  int get packedCount => packingList.where((i) => i.isChecked).length;

  CampingTrip copyWith({
    String? name,
    DateTime? startDate,
    bool clearStartDate = false,
    String? notes,
    List<CampingTripNight>? nights,
    List<PackingItem>? packingList,
    DateTime? updatedAt,
  }) => CampingTrip(
    id: id,
    name: name ?? this.name,
    startDate: clearStartDate ? null : (startDate ?? this.startDate),
    notes: notes ?? this.notes,
    nights: nights ?? this.nights,
    packingList: packingList ?? this.packingList,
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
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory CampingTrip.fromJson(Map<String, dynamic> json) => CampingTrip(
    id: json['id'] as String,
    name: json['name'] as String,
    startDate: json['startDate'] != null
        ? DateTime.tryParse(json['startDate'] as String)
        : null,
    notes: json['notes'] as String?,
    nights: (json['nights'] as List<dynamic>? ?? const [])
        .map((e) => CampingTripNight.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    packingList: (json['packingList'] as List<dynamic>? ?? const [])
        .map((e) => PackingItem.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    updatedAt:
        DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
  );

  @override
  List<Object?> get props => [
    id,
    name,
    startDate,
    notes,
    nights,
    packingList,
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
