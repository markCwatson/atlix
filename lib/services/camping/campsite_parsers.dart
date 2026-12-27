import '../../models/campsite.dart';

/// Allowed USFS site_type values that represent camping locations.
const Set<String> kUsfsCampingSiteTypes = {
  'CAMPGROUND',
  'CAMPING AREA',
  'GROUP CAMPGROUND',
  'HORSE CAMP',
  'LOOKOUT/CABIN',
};

String? _validHttpUrl(dynamic raw) {
  if (raw is! String) return null;
  final s = raw.trim();
  if (s.startsWith('https://') || s.startsWith('http://')) return s;
  return null;
}

(double, double)? _pointCoords(Map<String, dynamic> feature) {
  final geom = feature['geometry'];
  if (geom is! Map) return null;
  final coords = geom['coordinates'];
  if (coords is! List || coords.length < 2) return null;
  final lon = (coords[0] as num?)?.toDouble();
  final lat = (coords[1] as num?)?.toDouble();
  if (lat == null || lon == null) return null;
  if (lat.isNaN || lon.isNaN || lat < -90 || lat > 90 || lon < -180 || lon > 180) {
    return null;
  }
  return (lat, lon);
}

bool _isParksCanadaBackcountry(dynamic accType) {
  if (accType is int) {
    return accType == 12 || accType == 13;
  }
  if (accType is String) {
    final lower = accType.toLowerCase();
    return lower.contains('backcountry') || lower.contains('arrière-pays');
  }
  return false;
}

/// Parses Parks Canada Accommodation GeoJSON features into normalized
/// [Campsite] records.
///
/// Parks Canada rows represent individual sites sharing a campground name
/// (Name_e / Nom_f). Sites sharing the same campground name and local
/// 0.1-degree cell are grouped into a single campground summary record
/// ([CampsiteType.developed] or [CampsiteType.primitiveDispersed]) with
/// [Campsite.siteCount], while individual sites are also emitted as
/// [CampsiteType.individualSite] so the map can show them when zoomed in.
List<Campsite> parseParksCanadaGeoJson(Map<String, dynamic> geoJson) {
  final features = geoJson['features'];
  if (features is! List) return const [];

  final groups = <String, List<_RawPcSite>>{};
  var idx = 0;

  for (final raw in features) {
    if (raw is! Map) continue;
    final f = Map<String, dynamic>.from(raw);
    final coords = _pointCoords(f);
    if (coords == null) continue;
    final props = f['properties'] is Map
        ? Map<String, dynamic>.from(f['properties'] as Map)
        : const <String, dynamic>{};

    final name =
        ((props['Name_e'] as String?)?.trim().isNotEmpty == true
                ? (props['Name_e'] as String).trim()
                : (props['Nom_f'] as String?)?.trim()) ??
            '';
    if (name.isEmpty) continue;

    final siteNum = (props['Site_Num_Site'] as String?)?.trim();
    final url = _validHttpUrl(props['URL_e']) ?? _validHttpUrl(props['URL_f']);
    final oid = props['OBJECTID'] ?? f['id'] ?? idx;
    final isBackcountry = _isParksCanadaBackcountry(props['Accommodation_Type']);
    idx++;

    final cellLat = (coords.$1 * 10).round();
    final cellLon = (coords.$2 * 10).round();
    final key = '${name.toLowerCase()}|$cellLat|$cellLon';
    groups.putIfAbsent(key, () => []).add(
      _RawPcSite(
        oid: oid.toString(),
        name: name,
        siteNum: (siteNum != null && siteNum.isNotEmpty) ? siteNum : null,
        url: url,
        lat: coords.$1,
        lon: coords.$2,
        isBackcountry: isBackcountry,
      ),
    );
  }

  final out = <Campsite>[];
  for (final entry in groups.entries) {
    final sites = entry.value;
    final first = sites.first;
    final avgLat =
        sites.map((s) => s.lat).reduce((a, b) => a + b) / sites.length;
    final avgLon =
        sites.map((s) => s.lon).reduce((a, b) => a + b) / sites.length;
    final bestUrl =
        sites.map((s) => s.url).whereType<String>().firstOrNull;
    final anyBackcountry = sites.every((s) => s.isBackcountry);
    final summaryType = anyBackcountry
        ? CampsiteType.primitiveDispersed
        : CampsiteType.developed;

    final slug = first.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final summaryId =
        'pc_cg_${slug}_${(avgLat * 100).round()}_${(avgLon * 100).round()}';

    out.add(
      Campsite(
        id: summaryId,
        source: CampsiteSource.parksCanada,
        name: first.name,
        type: summaryType,
        fee: CampsiteFee.fee,
        reservable: true,
        tent: true,
        rv: anyBackcountry ? false : null,
        url: bestUrl ?? 'https://parks.canada.ca/voyage-travel/hebergement-accommodation',
        lat: avgLat,
        lon: avgLon,
        agency: 'Parks Canada',
        siteCount: sites.length > 1 ? sites.length : null,
      ),
    );

    if (sites.length > 1) {
      for (final s in sites) {
        final label = s.siteNum != null
            ? '${s.name} – Site ${s.siteNum}'
            : s.name;
        out.add(
          Campsite(
            id: 'pc_site_${s.oid}',
            source: CampsiteSource.parksCanada,
            name: label,
            type: CampsiteType.individualSite,
            fee: CampsiteFee.fee,
            reservable: true,
            tent: true,
            rv: s.isBackcountry ? false : null,
            url: s.url ?? bestUrl,
            lat: s.lat,
            lon: s.lon,
            agency: 'Parks Canada',
            parentName: s.name,
            siteNumber: s.siteNum,
          ),
        );
      }
    }
  }

  return out;
}

class _RawPcSite {
  final String oid;
  final String name;
  final String? siteNum;
  final String? url;
  final double lat;
  final double lon;
  final bool isBackcountry;

  const _RawPcSite({
    required this.oid,
    required this.name,
    required this.siteNum,
    required this.url,
    required this.lat,
    required this.lon,
    required this.isBackcountry,
  });
}

/// Parses BLM Recreation Points GeoJSON from layers 2 (Campground),
/// 3 (Campsite - Developed), and 4 (Campsite - Primitive).
List<Campsite> parseBlmGeoJson(
  Map<String, dynamic> geoJson, {
  required int layerId,
}) {
  final features = geoJson['features'];
  if (features is! List) return const [];

  final out = <Campsite>[];
  var idx = 0;

  for (final raw in features) {
    if (raw is! Map) continue;
    final f = Map<String, dynamic>.from(raw);
    final coords = _pointCoords(f);
    if (coords == null) continue;
    final props = f['properties'] is Map
        ? Map<String, dynamic>.from(f['properties'] as Map)
        : const <String, dynamic>{};

    final name = (props['FET_NAME'] as String?)?.trim() ?? '';
    if (name.isEmpty) continue;

    final subtype = (props['FET_SUBTYPE'] as String?)?.trim() ?? '';
    final subtypeLower = subtype.toLowerCase();

    final isPrimitive =
        layerId == 4 ||
        subtypeLower.contains('primitive') ||
        subtypeLower.contains('dispersed');
    final type = isPrimitive
        ? CampsiteType.primitiveDispersed
        : CampsiteType.developed;

    CampsiteFee fee = CampsiteFee.unknown;
    if (subtypeLower.contains('no fee') || subtypeLower.contains('free')) {
      fee = CampsiteFee.free;
    } else if (subtypeLower.contains('fee')) {
      fee = CampsiteFee.fee;
    }

    bool? reservable;
    if (subtypeLower.contains('non reservable') ||
        subtypeLower.contains('non-reservable')) {
      reservable = false;
    } else if (subtypeLower.contains('reservable')) {
      reservable = true;
    }

    final oid = props['OBJECTID'] ?? f['id'] ?? idx;
    idx++;
    final state = (props['ADMIN_ST'] as String?)?.trim();
    final agency = (state != null && state.isNotEmpty) ? 'BLM ($state)' : 'BLM';
    final url = _validHttpUrl(props['WEB_LINK']);
    final desc = (props['DESCRIPTION'] as String?)?.trim();

    out.add(
      Campsite(
        id: 'blm_${layerId}_$oid',
        source: CampsiteSource.blm,
        name: name,
        type: type,
        fee: fee,
        reservable: reservable,
        tent: true,
        url: url,
        lat: coords.$1,
        lon: coords.$2,
        agency: agency,
        notes: (desc != null && desc.isNotEmpty) ? desc : null,
      ),
    );
  }

  return out;
}

/// Parses USFS Recreation Sites GeoJSON (EDW_RecInfraRecreationSites_02).
List<Campsite> parseUsfsGeoJson(Map<String, dynamic> geoJson) {
  final features = geoJson['features'];
  if (features is! List) return const [];

  final out = <Campsite>[];
  var idx = 0;

  for (final raw in features) {
    if (raw is! Map) continue;
    final f = Map<String, dynamic>.from(raw);
    final coords = _pointCoords(f);
    if (coords == null) continue;
    final props = f['properties'] is Map
        ? Map<String, dynamic>.from(f['properties'] as Map)
        : const <String, dynamic>{};

    final siteType = (props['site_type'] as String?)?.trim().toUpperCase() ?? '';
    if (!kUsfsCampingSiteTypes.contains(siteType)) continue;

    final pubName = (props['public_site_name'] as String?)?.trim();
    final rawName = (props['site_name'] as String?)?.trim();
    final name = (pubName != null && pubName.isNotEmpty)
        ? pubName
        : (rawName ?? '');
    if (name.isEmpty) continue;

    final devScale = (props['development_scale'] as String?)?.trim() ?? '';
    final isPrimitive =
        siteType == 'CAMPING AREA' ||
        devScale == '0' ||
        devScale == '1' ||
        devScale == '2';

    final feeCharged = (props['fee_charged'] as String?)?.trim().toUpperCase();
    final fee = switch (feeCharged) {
      'Y' => CampsiteFee.fee,
      'N' => CampsiteFee.free,
      _ => CampsiteFee.unknown,
    };

    final rec1Url = _validHttpUrl(props['rec1stop_url']);
    final portalUrl = _validHttpUrl(props['usda_portal_url']);
    final reservable = rec1Url != null ? true : null;

    final acts = (props['activity_type_list'] as String?)?.toUpperCase() ?? '';
    final tent = acts.contains('TENT') ? true : null;
    final rv =
        (acts.contains('TRAILER') ||
                acts.contains('RV') ||
                acts.contains('VEHICLE'))
            ? true
            : null;

    final oid = props['site_id'] ?? props['objectid'] ?? f['id'] ?? idx;
    idx++;
    final recArea = (props['recarea_name'] as String?)?.trim();
    final agency = (recArea != null && recArea.isNotEmpty)
        ? 'USFS – $recArea'
        : 'USFS';

    out.add(
      Campsite(
        id: 'usfs_$oid',
        source: CampsiteSource.usfs,
        name: name,
        type: isPrimitive
            ? CampsiteType.primitiveDispersed
            : CampsiteType.developed,
        fee: fee,
        reservable: reservable,
        tent: tent,
        rv: rv,
        url: rec1Url ?? portalUrl,
        lat: coords.$1,
        lon: coords.$2,
        agency: agency,
      ),
    );
  }

  return out;
}

/// Parses compact RIDB array rows from assets/camping/ridb_campgrounds.json.gz.
/// Row format: [id, name, lat, lon, kind(0=dev,1=prim), fee(-1/0/1), reservable(0/1), tent(0/1), rv(0/1), agency].
List<Campsite> parseRidbCompactRows(List<dynamic> rows) {
  final out = <Campsite>[];
  for (final raw in rows) {
    if (raw is! List || raw.length < 10) continue;
    final id = raw[0]?.toString().trim() ?? '';
    final name = raw[1]?.toString().trim() ?? '';
    final lat = (raw[2] as num?)?.toDouble();
    final lon = (raw[3] as num?)?.toDouble();
    if (id.isEmpty || name.isEmpty || lat == null || lon == null) continue;

    final kind = (raw[4] as num?)?.toInt() ?? 0;
    final feeCode = (raw[5] as num?)?.toInt() ?? -1;
    final resCode = (raw[6] as num?)?.toInt() ?? 0;
    final tentCode = (raw[7] as num?)?.toInt() ?? 0;
    final rvCode = (raw[8] as num?)?.toInt() ?? 0;
    final agency = raw[9]?.toString().trim();

    out.add(
      Campsite(
        id: 'ridb_$id',
        source: CampsiteSource.recreationGov,
        name: name,
        type: kind == 1
            ? CampsiteType.primitiveDispersed
            : CampsiteType.developed,
        fee: switch (feeCode) {
          0 => CampsiteFee.free,
          1 => CampsiteFee.fee,
          _ => CampsiteFee.unknown,
        },
        reservable: resCode == 1,
        tent: tentCode == 1 ? true : null,
        rv: rvCode == 1 ? true : null,
        url: 'https://www.recreation.gov/camping/campgrounds/$id',
        lat: lat,
        lon: lon,
        agency: (agency != null && agency.isNotEmpty)
            ? agency
            : 'Recreation.gov',
      ),
    );
  }
  return out;
}

final _recGovIdRe = RegExp(r'recreation\.gov/camping/campgrounds/(\d+)');

/// Deduplicates campsites by ID and merges USFS/BLM records that reference
/// the same Recreation.gov facility ID as a RIDB record.
List<Campsite> deduplicateCampsites(List<Campsite> sites) {
  final byId = <String, Campsite>{};
  final ridbIdsPresent = <String>{};

  for (final s in sites) {
    byId[s.id] = s;
    if (s.source == CampsiteSource.recreationGov && s.id.startsWith('ridb_')) {
      ridbIdsPresent.add(s.id.substring(5));
    }
  }

  final toRemove = <String>{};
  for (final s in byId.values.toList()) {
    if (s.source == CampsiteSource.recreationGov || s.isMyCamp) continue;
    final url = s.url;
    if (url == null) continue;
    final m = _recGovIdRe.firstMatch(url);
    if (m == null) continue;
    final fid = m.group(1)!;
    if (!ridbIdsPresent.contains(fid)) continue;
    final ridbKey = 'ridb_$fid';
    final existing = byId[ridbKey];
    if (existing != null) {
      byId[ridbKey] = existing.copyWith(
        fee: existing.fee == CampsiteFee.unknown ? s.fee : existing.fee,
        tent: existing.tent ?? s.tent,
        rv: existing.rv ?? s.rv,
        agency: existing.agency == 'Recreation.gov' ? s.agency : existing.agency,
      );
      toRemove.add(s.id);
    }
  }

  for (final id in toRemove) {
    byId.remove(id);
  }
  return byId.values.toList();
}
