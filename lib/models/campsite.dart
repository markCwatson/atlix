import 'package:equatable/equatable.dart';

/// Licensed open-data sources for Atlix Camping, plus private user pins.
enum CampsiteSource {
  parksCanada,
  recreationGov,
  blm,
  usfs,
  myCamp;

  String get label => switch (this) {
    CampsiteSource.parksCanada => 'Parks Canada',
    CampsiteSource.recreationGov => 'Recreation.gov',
    CampsiteSource.blm => 'BLM',
    CampsiteSource.usfs => 'USFS',
    CampsiteSource.myCamp => 'My Camp',
  };

  String get attribution => switch (this) {
    CampsiteSource.parksCanada =>
      'Contains information licensed under the Open Government Licence – Canada (Parks Canada)',
    CampsiteSource.recreationGov => 'Data Source: Recreation.gov',
    CampsiteSource.blm =>
      'Data Source: U.S. Bureau of Land Management (Public Domain / CC0)',
    CampsiteSource.usfs =>
      'Data Source: U.S. Forest Service (Public Domain / CC0)',
    CampsiteSource.myCamp => 'Private camp pin saved on this device',
  };

  static CampsiteSource fromKey(String? key) => switch (key) {
    'parksCanada' => CampsiteSource.parksCanada,
    'recreationGov' => CampsiteSource.recreationGov,
    'blm' => CampsiteSource.blm,
    'usfs' => CampsiteSource.usfs,
    'myCamp' => CampsiteSource.myCamp,
    _ => CampsiteSource.myCamp,
  };
}

/// Normalized campsite category.
enum CampsiteType {
  developed,
  individualSite,
  primitiveDispersed;

  String get label => switch (this) {
    CampsiteType.developed => 'Developed Campground',
    CampsiteType.individualSite => 'Individual Site',
    CampsiteType.primitiveDispersed => 'Primitive / Dispersed',
  };

  String get shortLabel => switch (this) {
    CampsiteType.developed => 'Developed',
    CampsiteType.individualSite => 'Site',
    CampsiteType.primitiveDispersed => 'Primitive',
  };

  static CampsiteType fromKey(String? key) => switch (key) {
    'developed' => CampsiteType.developed,
    'individualSite' => CampsiteType.individualSite,
    'primitiveDispersed' => CampsiteType.primitiveDispersed,
    _ => CampsiteType.developed,
  };
}

/// Fee status for a campsite.
enum CampsiteFee {
  free,
  fee,
  unknown;

  String get label => switch (this) {
    CampsiteFee.free => 'Free',
    CampsiteFee.fee => 'Fee',
    CampsiteFee.unknown => 'Fee unknown',
  };

  static CampsiteFee fromKey(String? key) => switch (key) {
    'free' => CampsiteFee.free,
    'fee' => CampsiteFee.fee,
    _ => CampsiteFee.unknown,
  };
}

/// Shared camping legal/safety disclaimer shown on menus, info cards, and
/// attribution screens.
const String kCampingDisclaimer =
    'Camping rules, seasonal closures, stay limits, and fire bans change '
    'frequently. Always check local land-management regulations and active '
    'fire restrictions before camping.';

/// Normalized campsite record shared across Parks Canada, Recreation.gov,
/// BLM, USFS, and user-created My Camps.
class Campsite extends Equatable {
  final String id;
  final CampsiteSource source;
  final String name;
  final CampsiteType type;
  final CampsiteFee fee;
  final bool? reservable;
  final bool? tent;
  final bool? rv;
  final String? url;
  final double lat;
  final double lon;
  final String agency;

  /// Parent campground name when [type] is [CampsiteType.individualSite].
  final String? parentName;

  /// Site identifier (e.g. "C24") for individual sites.
  final String? siteNumber;

  /// Number of grouped individual sites in a campground summary.
  final int? siteCount;

  /// Optional notes (used for My Camps or agency descriptions).
  final String? notes;

  /// Optional 1–5 star rating for My Camps.
  final int? rating;

  /// Optional saved photo filename/path for My Camps.
  final String? photoPath;

  /// Creation timestamp for My Camps.
  final DateTime? createdAt;

  const Campsite({
    required this.id,
    required this.source,
    required this.name,
    required this.type,
    this.fee = CampsiteFee.unknown,
    this.reservable,
    this.tent,
    this.rv,
    this.url,
    required this.lat,
    required this.lon,
    required this.agency,
    this.parentName,
    this.siteNumber,
    this.siteCount,
    this.notes,
    this.rating,
    this.photoPath,
    this.createdAt,
  });

  bool get isMyCamp => source == CampsiteSource.myCamp;

  Campsite copyWith({
    String? name,
    CampsiteType? type,
    CampsiteFee? fee,
    bool? reservable,
    bool? tent,
    bool? rv,
    String? url,
    double? lat,
    double? lon,
    String? agency,
    String? parentName,
    String? siteNumber,
    int? siteCount,
    String? notes,
    int? rating,
    String? photoPath,
    bool clearPhoto = false,
    DateTime? createdAt,
  }) => Campsite(
    id: id,
    source: source,
    name: name ?? this.name,
    type: type ?? this.type,
    fee: fee ?? this.fee,
    reservable: reservable ?? this.reservable,
    tent: tent ?? this.tent,
    rv: rv ?? this.rv,
    url: url ?? this.url,
    lat: lat ?? this.lat,
    lon: lon ?? this.lon,
    agency: agency ?? this.agency,
    parentName: parentName ?? this.parentName,
    siteNumber: siteNumber ?? this.siteNumber,
    siteCount: siteCount ?? this.siteCount,
    notes: notes ?? this.notes,
    rating: rating ?? this.rating,
    photoPath: clearPhoto ? null : (photoPath ?? this.photoPath),
    createdAt: createdAt ?? this.createdAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source.name,
    'name': name,
    'type': type.name,
    'fee': fee.name,
    if (reservable != null) 'reservable': reservable,
    if (tent != null) 'tent': tent,
    if (rv != null) 'rv': rv,
    if (url != null) 'url': url,
    'lat': lat,
    'lon': lon,
    'agency': agency,
    if (parentName != null) 'parentName': parentName,
    if (siteNumber != null) 'siteNumber': siteNumber,
    if (siteCount != null) 'siteCount': siteCount,
    if (notes != null) 'notes': notes,
    if (rating != null) 'rating': rating,
    if (photoPath != null) 'photoPath': photoPath,
    if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
  };

  factory Campsite.fromJson(Map<String, dynamic> json) => Campsite(
    id: json['id'] as String,
    source: CampsiteSource.fromKey(json['source'] as String?),
    name: json['name'] as String,
    type: CampsiteType.fromKey(json['type'] as String?),
    fee: CampsiteFee.fromKey(json['fee'] as String?),
    reservable: json['reservable'] as bool?,
    tent: json['tent'] as bool?,
    rv: json['rv'] as bool?,
    url: json['url'] as String?,
    lat: (json['lat'] as num).toDouble(),
    lon: (json['lon'] as num).toDouble(),
    agency: json['agency'] as String? ?? '',
    parentName: json['parentName'] as String?,
    siteNumber: json['siteNumber'] as String?,
    siteCount: json['siteCount'] as int?,
    notes: json['notes'] as String?,
    rating: json['rating'] as int?,
    photoPath: json['photoPath'] as String?,
    createdAt: json['createdAt'] != null
        ? DateTime.tryParse(json['createdAt'] as String)
        : null,
  );

  @override
  List<Object?> get props => [
    id,
    source,
    name,
    type,
    fee,
    reservable,
    tent,
    rv,
    url,
    lat,
    lon,
    agency,
    parentName,
    siteNumber,
    siteCount,
    notes,
    rating,
    photoPath,
    createdAt,
  ];
}

enum CampsiteFeeFilter { all, freeOnly, feeOnly }

enum CampsiteTypeFilter { all, developedOnly, primitiveOnly }

/// User-controlled filter criteria for campsites on the map and nearest list.
class CampsiteFilter extends Equatable {
  final CampsiteFeeFilter feeFilter;
  final CampsiteTypeFilter typeFilter;
  final bool reservableOnly;
  final bool tentOnly;
  final bool rvOnly;

  const CampsiteFilter({
    this.feeFilter = CampsiteFeeFilter.all,
    this.typeFilter = CampsiteTypeFilter.all,
    this.reservableOnly = false,
    this.tentOnly = false,
    this.rvOnly = false,
  });

  static const empty = CampsiteFilter();

  int get activeCount {
    var n = 0;
    if (feeFilter != CampsiteFeeFilter.all) n++;
    if (typeFilter != CampsiteTypeFilter.all) n++;
    if (reservableOnly) n++;
    if (tentOnly) n++;
    if (rvOnly) n++;
    return n;
  }

  bool get isActive => activeCount > 0;

  bool matches(Campsite site) {
    // Always keep private My Camps visible unless explicitly filtered out
    // by type; users expect their own pins to remain easy to find.
    switch (feeFilter) {
      case CampsiteFeeFilter.all:
        break;
      case CampsiteFeeFilter.freeOnly:
        if (site.fee != CampsiteFee.free) return false;
      case CampsiteFeeFilter.feeOnly:
        if (site.fee != CampsiteFee.fee) return false;
    }

    switch (typeFilter) {
      case CampsiteTypeFilter.all:
        break;
      case CampsiteTypeFilter.developedOnly:
        if (site.type == CampsiteType.primitiveDispersed) return false;
      case CampsiteTypeFilter.primitiveOnly:
        if (site.type != CampsiteType.primitiveDispersed) return false;
    }

    if (reservableOnly && site.reservable != true) return false;
    if (tentOnly && site.tent != true) return false;
    if (rvOnly && site.rv != true) return false;

    return true;
  }

  CampsiteFilter copyWith({
    CampsiteFeeFilter? feeFilter,
    CampsiteTypeFilter? typeFilter,
    bool? reservableOnly,
    bool? tentOnly,
    bool? rvOnly,
  }) => CampsiteFilter(
    feeFilter: feeFilter ?? this.feeFilter,
    typeFilter: typeFilter ?? this.typeFilter,
    reservableOnly: reservableOnly ?? this.reservableOnly,
    tentOnly: tentOnly ?? this.tentOnly,
    rvOnly: rvOnly ?? this.rvOnly,
  );

  String summary() {
    if (!isActive) return 'All campsites';
    final parts = <String>[];
    if (feeFilter == CampsiteFeeFilter.freeOnly) parts.add('Free');
    if (feeFilter == CampsiteFeeFilter.feeOnly) parts.add('Fee');
    if (typeFilter == CampsiteTypeFilter.developedOnly) parts.add('Developed');
    if (typeFilter == CampsiteTypeFilter.primitiveOnly) parts.add('Primitive');
    if (reservableOnly) parts.add('Reservable');
    if (tentOnly) parts.add('Tent');
    if (rvOnly) parts.add('RV');
    return parts.join(' • ');
  }

  @override
  List<Object?> get props => [
    feeFilter,
    typeFilter,
    reservableOnly,
    tentOnly,
    rvOnly,
  ];
}

/// Metadata for a downloaded offline camping area.
class OfflineCampingArea extends Equatable {
  final String id;
  final String name;
  final double minLat;
  final double minLon;
  final double maxLat;
  final double maxLon;
  final int siteCount;
  final DateTime downloadedAt;

  const OfflineCampingArea({
    required this.id,
    required this.name,
    required this.minLat,
    required this.minLon,
    required this.maxLat,
    required this.maxLon,
    required this.siteCount,
    required this.downloadedAt,
  });

  bool contains(double lat, double lon) =>
      lat >= minLat && lat <= maxLat && lon >= minLon && lon <= maxLon;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'minLat': minLat,
    'minLon': minLon,
    'maxLat': maxLat,
    'maxLon': maxLon,
    'siteCount': siteCount,
    'downloadedAt': downloadedAt.toIso8601String(),
  };

  factory OfflineCampingArea.fromJson(Map<String, dynamic> json) =>
      OfflineCampingArea(
        id: json['id'] as String,
        name: json['name'] as String,
        minLat: (json['minLat'] as num).toDouble(),
        minLon: (json['minLon'] as num).toDouble(),
        maxLat: (json['maxLat'] as num).toDouble(),
        maxLon: (json['maxLon'] as num).toDouble(),
        siteCount: json['siteCount'] as int? ?? 0,
        downloadedAt:
            DateTime.tryParse(json['downloadedAt'] as String? ?? '') ??
            DateTime.now(),
      );

  @override
  List<Object?> get props => [
    id,
    name,
    minLat,
    minLon,
    maxLat,
    maxLon,
    siteCount,
    downloadedAt,
  ];
}
