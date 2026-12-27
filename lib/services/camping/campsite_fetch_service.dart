import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../../models/campsite.dart';
import 'campsite_parsers.dart';

/// Result of fetching campsites for a bounding box across all licensed sources.
class CampsiteFetchResult {
  final List<Campsite> sites;
  final Map<CampsiteSource, int> sourceCounts;
  final List<String> warnings;

  const CampsiteFetchResult({
    required this.sites,
    required this.sourceCounts,
    this.warnings = const [],
  });
}

/// Fetches normalized campsites for Canada & the US from the four licensed
/// sources:
/// 1. Parks Canada Accommodation (OGL – Canada, ArcGIS REST)
/// 2. Recreation.gov RIDB (Public Domain, bundled gzipped bulk extract)
/// 3. BLM Recreation Points layers 2, 3, 4 (CC0, ArcGIS REST)
/// 4. USFS Recreation Sites (CC0, ArcGIS REST)
class CampsiteFetchService {
  static const String ridbAssetPath = 'assets/camping/ridb_campgrounds.json.gz';

  static const String parksCanadaPrimaryUrl =
      'https://services2.arcgis.com/wCOMu5IS7YdSyPNx/arcgis/rest/services/'
      'vw_Accommodation_Hebergement_V2_FGP/FeatureServer/0/query';

  static const String parksCanadaOpenUrl =
      'https://services2.arcgis.com/wCOMu5IS7YdSyPNx/ArcGIS/rest/services/'
      'Accommodation_Hebergement_APCA_OpenOuvert/FeatureServer/0/query';

  static const String blmMapServerBase =
      'https://gis.blm.gov/natl/rest/services/recreation/BLM_Natl_Recs_pts/MapServer';

  static const String usfsQueryUrl =
      'https://apps.fs.usda.gov/arcx/rest/services/EDW/'
      'EDW_RecInfraRecreationSites_02/MapServer/0/query';

  static const Duration requestTimeout = Duration(seconds: 15);
  static const int maxParksCanadaRecords = 4000;

  static final CampsiteFetchService instance = CampsiteFetchService();

  final http.Client? _client;
  final AssetBundle? _bundle;
  List<Campsite>? _ridbCache;

  CampsiteFetchService({http.Client? client, AssetBundle? bundle})
    : _client = client,
      _bundle = bundle;

  /// Loads and caches all Recreation.gov RIDB campgrounds from the bundled
  /// gzipped asset. Works 100% offline.
  Future<List<Campsite>> loadRidbAll() async {
    if (_ridbCache != null) return _ridbCache!;
    try {
      final data = await (_bundle ?? rootBundle).load(ridbAssetPath);
      final gzBytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final jsonBytes = const GZipDecoder().decodeBytes(gzBytes);
      final decoded = jsonDecode(utf8.decode(jsonBytes));
      if (decoded is List) {
        _ridbCache = parseRidbCompactRows(decoded);
        return _ridbCache!;
      }
    } catch (e) {
      debugPrint('[Camping] Failed to load bundled RIDB asset: $e');
    }
    return const [];
  }

  /// Queries bundled Recreation.gov RIDB campgrounds within a bounding box.
  Future<List<Campsite>> queryRidbInBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) async {
    final all = await loadRidbAll();
    return all
        .where(
          (s) =>
              s.lat >= minLat &&
              s.lat <= maxLat &&
              s.lon >= minLon &&
              s.lon <= maxLon,
        )
        .toList();
  }

  /// Fetches campsites across all applicable sources for the given bounding box.
  Future<CampsiteFetchResult> fetchInBounds({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    bool includeOnlineSources = true,
  }) async {
    final counts = <CampsiteSource, int>{};
    final warnings = <String>[];
    final combined = <Campsite>[];

    final ridb = await queryRidbInBounds(
      minLat: minLat,
      minLon: minLon,
      maxLat: maxLat,
      maxLon: maxLon,
    );
    counts[CampsiteSource.recreationGov] = ridb.length;
    combined.addAll(ridb);

    if (!includeOnlineSources) {
      return CampsiteFetchResult(
        sites: deduplicateCampsites(combined),
        sourceCounts: counts,
        warnings: warnings,
      );
    }

    final client = _client ?? http.Client();
    final ownsClient = _client == null;
    try {
      final futures = <Future<void>>[];

      if (maxLat >= 41.5 && minLon <= -52.0 && maxLon >= -141.5) {
        futures.add(() async {
          try {
            final pc = await _fetchParksCanada(
              client,
              minLat: minLat,
              minLon: minLon,
              maxLat: maxLat,
              maxLon: maxLon,
            );
            counts[CampsiteSource.parksCanada] = pc.length;
            combined.addAll(pc);
          } catch (e) {
            warnings.add('Parks Canada unavailable: $e');
          }
        }());
      }

      if (minLat <= 72.0 && maxLat >= 24.0 && minLon <= -66.0) {
        futures.add(() async {
          try {
            final blm = await _fetchBlm(
              client,
              minLat: minLat,
              minLon: minLon,
              maxLat: maxLat,
              maxLon: maxLon,
            );
            counts[CampsiteSource.blm] = blm.length;
            combined.addAll(blm);
          } catch (e) {
            warnings.add('BLM unavailable: $e');
          }
        }());

        futures.add(() async {
          try {
            final usfs = await _fetchUsfs(
              client,
              minLat: minLat,
              minLon: minLon,
              maxLat: maxLat,
              maxLon: maxLon,
            );
            counts[CampsiteSource.usfs] = usfs.length;
            combined.addAll(usfs);
          } catch (e) {
            warnings.add('USFS unavailable: $e');
          }
        }());
      }

      await Future.wait(futures);
    } finally {
      if (ownsClient) client.close();
    }

    return CampsiteFetchResult(
      sites: deduplicateCampsites(combined),
      sourceCounts: counts,
      warnings: warnings,
    );
  }

  Future<List<Campsite>> _fetchParksCanada(
    http.Client client, {
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) async {
    final allFeatures = <dynamic>[];
    var offset = 0;

    while (allFeatures.length < maxParksCanadaRecords) {
      final uri = Uri.parse(parksCanadaPrimaryUrl).replace(
        queryParameters: {
          'where': '1=1',
          'geometry': '$minLon,$minLat,$maxLon,$maxLat',
          'geometryType': 'esriGeometryEnvelope',
          'inSR': '4326',
          'spatialRel': 'esriSpatialRelIntersects',
          'outFields': 'OBJECTID,Name_e,Nom_f,URL_e,URL_f,Site_Num_Site,Accommodation_Type',
          'outSR': '4326',
          'resultOffset': offset.toString(),
          'resultRecordCount': '1000',
          'f': 'geojson',
        },
      );
      final resp = await client.get(uri).timeout(requestTimeout);
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) break;
      final feats = decoded['features'];
      if (feats is! List || feats.isEmpty) break;
      allFeatures.addAll(feats);
      final props = decoded['properties'];
      final exceeded =
          props is Map && props['exceededTransferLimit'] == true;
      if (!exceeded || feats.length < 1000) break;
      offset += feats.length;
    }

    return parseParksCanadaGeoJson({'features': allFeatures});
  }

  Future<List<Campsite>> _fetchBlm(
    http.Client client, {
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) async {
    const layers = [2, 3, 4];
    final results = await Future.wait(
      layers.map((layerId) async {
        final uri = Uri.parse('$blmMapServerBase/$layerId/query').replace(
          queryParameters: {
            'where': '1=1',
            'geometry': '$minLon,$minLat,$maxLon,$maxLat',
            'geometryType': 'esriGeometryEnvelope',
            'inSR': '4326',
            'spatialRel': 'esriSpatialRelIntersects',
            'outFields': 'OBJECTID,FET_NAME,FET_SUBTYPE,ADMIN_ST,WEB_LINK,DESCRIPTION',
            'outSR': '4326',
            'resultRecordCount': '1000',
            'f': 'geojson',
          },
        );
        final resp = await client.get(uri).timeout(requestTimeout);
        if (resp.statusCode != 200) {
          throw Exception('BLM layer $layerId HTTP ${resp.statusCode}');
        }
        final decoded = jsonDecode(resp.body);
        if (decoded is! Map<String, dynamic>) return const <Campsite>[];
        return parseBlmGeoJson(decoded, layerId: layerId);
      }),
    );
    return results.expand((e) => e).toList();
  }

  Future<List<Campsite>> _fetchUsfs(
    http.Client client, {
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
  }) async {
    final uri = Uri.parse(usfsQueryUrl).replace(
      queryParameters: {
        'where':
            "site_type IN ('CAMPGROUND','CAMPING AREA','GROUP CAMPGROUND','HORSE CAMP','LOOKOUT/CABIN')",
        'geometry': '$minLon,$minLat,$maxLon,$maxLat',
        'geometryType': 'esriGeometryEnvelope',
        'inSR': '4326',
        'spatialRel': 'esriSpatialRelIntersects',
        'outFields':
            'objectid,site_id,site_name,public_site_name,site_type,'
            'development_scale,fee_charged,activity_type_list,'
            'rec1stop_url,usda_portal_url,recarea_name',
        'outSR': '4326',
        'resultRecordCount': '1000',
        'f': 'geojson',
      },
    );
    final resp = await client.get(uri).timeout(requestTimeout);
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) return const [];
    return parseUsfsGeoJson(decoded);
  }
}
