import 'package:equatable/equatable.dart';

/// One row of a trip's packing checklist.
class PackingItem extends Equatable {
  final String id;
  final String name;
  final String? category;
  final bool isChecked;

  const PackingItem({
    required this.id,
    required this.name,
    this.category,
    this.isChecked = false,
  });

  PackingItem copyWith({String? name, String? category, bool? isChecked}) =>
      PackingItem(
        id: id,
        name: name ?? this.name,
        category: category ?? this.category,
        isChecked: isChecked ?? this.isChecked,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (category != null) 'category': category,
    'isChecked': isChecked,
  };

  factory PackingItem.fromJson(Map<String, dynamic> json) => PackingItem(
    id: json['id'] as String,
    name: json['name'] as String,
    category: json['category'] as String?,
    isChecked: json['isChecked'] as bool? ?? false,
  );

  @override
  List<Object?> get props => [id, name, category, isChecked];
}

/// A template item: name plus an optional category.
class PackingTemplateItem {
  final String name;
  final String? category;
  const PackingTemplateItem(this.name, [this.category]);
}

/// A starter packing list.
class PackingTemplate {
  final String id;
  final String name;
  final List<PackingTemplateItem> items;

  const PackingTemplate({
    required this.id,
    required this.name,
    required this.items,
  });
}

/// Built-in starter packing lists.
class PackingTemplates {
  const PackingTemplates._();

  static const dayHike = PackingTemplate(
    id: 'day_hike',
    name: 'Day Hike',
    items: [
      PackingTemplateItem('Water & filtration', 'Essentials'),
      PackingTemplateItem('First aid kit', 'Safety'),
      PackingTemplateItem('Navigation / offline map', 'Navigation'),
      PackingTemplateItem('Headlamp', 'Essentials'),
      PackingTemplateItem('Layers / rain shell', 'Clothing'),
      PackingTemplateItem('Snacks', 'Food'),
      PackingTemplateItem('Multi-tool', 'Gear'),
      PackingTemplateItem('Emergency whistle', 'Safety'),
    ],
  );

  static const overnightCamp = PackingTemplate(
    id: 'overnight_camp',
    name: 'Overnight Camp',
    items: [
      PackingTemplateItem('Tent & stakes', 'Shelter'),
      PackingTemplateItem('Sleeping bag & pad', 'Shelter'),
      PackingTemplateItem('Stove & fuel', 'Kitchen'),
      PackingTemplateItem('Water filter', 'Essentials'),
      PackingTemplateItem('Headlamp', 'Essentials'),
      PackingTemplateItem('Food & bear bag', 'Food'),
      PackingTemplateItem('First aid kit', 'Safety'),
      PackingTemplateItem('Warm layers', 'Clothing'),
      PackingTemplateItem('Fire starter', 'Gear'),
    ],
  );

  static const huntingTrip = PackingTemplate(
    id: 'hunting_trip',
    name: 'Hunting Trip',
    items: [
      PackingTemplateItem('License & tags', 'Legal'),
      PackingTemplateItem('Optics / binoculars', 'Gear'),
      PackingTemplateItem('Blaze orange', 'Clothing'),
      PackingTemplateItem('Field dressing kit', 'Gear'),
      PackingTemplateItem('Game bags', 'Gear'),
      PackingTemplateItem('Scent control', 'Gear'),
      PackingTemplateItem('Headlamp', 'Essentials'),
      PackingTemplateItem('GPS / offline maps', 'Navigation'),
      PackingTemplateItem('First aid kit', 'Safety'),
      PackingTemplateItem('Layers', 'Clothing'),
    ],
  );

  static const all = [dayHike, overnightCamp, huntingTrip];

  static PackingTemplate? byId(String id) {
    for (final t in all) {
      if (t.id == id) return t;
    }
    return null;
  }
}

/// A planned or past outing that groups hikes, waypoints and offline map
/// regions, with a packing checklist.
class Trip extends Equatable {
  final String id;
  final String name;
  final DateTime startDate;
  final DateTime? endDate;
  final String notes;
  final List<String> hikeIds;
  final List<String> waypointIds;

  /// Planned routes ([GpxRoute] ids) owned by this trip; the first is the
  /// primary route that Start Trip follows.
  final List<String> routeIds;
  final List<String> offlineRegionNames;
  final List<PackingItem> packingList;

  const Trip({
    required this.id,
    required this.name,
    required this.startDate,
    this.endDate,
    this.notes = '',
    this.hikeIds = const [],
    this.waypointIds = const [],
    this.routeIds = const [],
    this.offlineRegionNames = const [],
    this.packingList = const [],
  });

  int get packedCount => packingList.where((i) => i.isChecked).length;

  /// Share of checklist items packed, 0..1 (0 for an empty list).
  double get packingProgress =>
      packingList.isEmpty ? 0 : packedCount / packingList.length;

  Trip copyWith({
    String? name,
    DateTime? startDate,
    DateTime? endDate,
    bool clearEndDate = false,
    String? notes,
    List<String>? hikeIds,
    List<String>? waypointIds,
    List<String>? routeIds,
    List<String>? offlineRegionNames,
    List<PackingItem>? packingList,
  }) => Trip(
    id: id,
    name: name ?? this.name,
    startDate: startDate ?? this.startDate,
    endDate: clearEndDate ? null : (endDate ?? this.endDate),
    notes: notes ?? this.notes,
    hikeIds: hikeIds ?? this.hikeIds,
    waypointIds: waypointIds ?? this.waypointIds,
    routeIds: routeIds ?? this.routeIds,
    offlineRegionNames: offlineRegionNames ?? this.offlineRegionNames,
    packingList: packingList ?? this.packingList,
  );

  static String _key(String name) => name.trim().toLowerCase();

  /// True when the checklist already has an item with this name
  /// (case and surrounding spaces ignored).
  bool hasItemNamed(String name) =>
      packingList.any((i) => _key(i.name) == _key(name));

  /// Adds [template]'s items that aren't on the list yet (by name).
  Trip withTemplate(PackingTemplate template, String Function() newId) {
    final names = packingList.map((i) => _key(i.name)).toSet();
    final added = <PackingItem>[];
    for (final t in template.items) {
      if (names.add(_key(t.name))) {
        added.add(PackingItem(id: newId(), name: t.name, category: t.category));
      }
    }
    if (added.isEmpty) return this;
    return copyWith(packingList: [...packingList, ...added]);
  }

  /// Adds a custom item. Blank or duplicate names leave the trip unchanged.
  Trip withItem(String name, String id, {String? category}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || hasItemNamed(trimmed)) return this;
    return copyWith(
      packingList: [
        ...packingList,
        PackingItem(id: id, name: trimmed, category: category),
      ],
    );
  }

  Trip withItemToggled(String itemId) => copyWith(
    packingList: [
      for (final i in packingList)
        i.id == itemId ? i.copyWith(isChecked: !i.isChecked) : i,
    ],
  );

  Trip withoutItem(String itemId) =>
      copyWith(packingList: packingList.where((i) => i.id != itemId).toList());

  static List<String> _with(List<String> list, String v) =>
      list.contains(v) ? list : [...list, v];
  static List<String> _without(List<String> list, String v) =>
      list.where((e) => e != v).toList();

  Trip withHike(String id) => copyWith(hikeIds: _with(hikeIds, id));
  Trip withoutHike(String id) => copyWith(hikeIds: _without(hikeIds, id));
  Trip withWaypoint(String id) => copyWith(waypointIds: _with(waypointIds, id));
  Trip withoutWaypoint(String id) =>
      copyWith(waypointIds: _without(waypointIds, id));
  Trip withRoute(String id) => copyWith(routeIds: _with(routeIds, id));
  Trip withoutRoute(String id) => copyWith(routeIds: _without(routeIds, id));
  Trip withRegion(String name) {
    final n = name.trim();
    if (n.isEmpty) return this;
    return copyWith(offlineRegionNames: _with(offlineRegionNames, n));
  }

  Trip withoutRegion(String name) =>
      copyWith(offlineRegionNames: _without(offlineRegionNames, name));

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'startDate': startDate.toIso8601String(),
    'endDate': endDate?.toIso8601String(),
    'notes': notes,
    'hikeIds': hikeIds,
    'waypointIds': waypointIds,
    'routeIds': routeIds,
    'offlineRegionNames': offlineRegionNames,
    'packingList': packingList.map((i) => i.toJson()).toList(),
  };

  factory Trip.fromJson(Map<String, dynamic> json) {
    List<String> strings(String key) =>
        (json[key] as List?)?.cast<String>().toList() ?? const [];
    return Trip(
      id: json['id'] as String,
      name: json['name'] as String,
      startDate: DateTime.parse(json['startDate'] as String),
      endDate: json['endDate'] != null
          ? DateTime.parse(json['endDate'] as String)
          : null,
      notes: json['notes'] as String? ?? '',
      hikeIds: strings('hikeIds'),
      waypointIds: strings('waypointIds'),
      routeIds: strings('routeIds'),
      offlineRegionNames: strings('offlineRegionNames'),
      packingList:
          (json['packingList'] as List?)
              ?.map((i) => PackingItem.fromJson(i as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    startDate,
    endDate,
    notes,
    hikeIds,
    waypointIds,
    routeIds,
    offlineRegionNames,
    packingList,
  ];
}
