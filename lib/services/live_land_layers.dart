import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'land_http_client.dart';

/// Canadian province/territory (or outside) used to pick live government
/// ArcGIS land and property-line services automatically from the map centre.
enum LiveLandRegion {
  ns,
  nb,
  pe,
  nl,
  qc,
  on,
  mb,
  sk,
  ab,
  bc,
  yt,
  nt,
  nu,
  other;

  bool get isCanada => this != LiveLandRegion.other;

  String get code => name;

  String get displayName => switch (this) {
    LiveLandRegion.ns => 'Nova Scotia',
    LiveLandRegion.nb => 'New Brunswick',
    LiveLandRegion.pe => 'Prince Edward Island',
    LiveLandRegion.nl => 'Newfoundland and Labrador',
    LiveLandRegion.qc => 'Quebec',
    LiveLandRegion.on => 'Ontario',
    LiveLandRegion.mb => 'Manitoba',
    LiveLandRegion.sk => 'Saskatchewan',
    LiveLandRegion.ab => 'Alberta',
    LiveLandRegion.bc => 'British Columbia',
    LiveLandRegion.yt => 'Yukon',
    LiveLandRegion.nt => 'Northwest Territories',
    LiveLandRegion.nu => 'Nunavut',
    LiveLandRegion.other => 'Other',
  };

  /// Short region badge matching offline PMTiles region codes (e.g. 'ca-ns').
  String get regionTag => isCanada ? 'ca-$name' : name;
}

/// Kind of live government ArcGIS raster overlay.
enum LiveLandSourceKind {
  /// Supplemental Crown / public / wildlife land layers for provinces where
  /// the offline PMTiles land packs have coverage gaps.
  publicLand,

  /// Live property parcel outlines (and PID labels) for provinces without an
  /// installed offline parcel PMTiles pack.
  propertyLines,
}

/// Definition of a single live ArcGIS MapServer raster overlay.
class LiveLandSource {
  final String id;
  final LiveLandRegion? region; // null means Canada-wide
  final LiveLandSourceKind kind;
  final String serviceUrl;
  final String tileUrlTemplate;
  final List<double> bounds; // [west, south, east, north]
  final double minZoom;
  final double maxZoom;
  final double opacity;
  final int tileSize;
  final String attribution;
  final String name;
  final String? identifyLayers;
  final String? dynamicLayersJson;

  const LiveLandSource({
    required this.id,
    required this.region,
    required this.kind,
    required this.serviceUrl,
    required this.tileUrlTemplate,
    required this.bounds,
    this.minZoom = 6.0,
    this.maxZoom = 19.0,
    this.opacity = 0.85,
    this.tileSize = 512,
    required this.attribution,
    required this.name,
    this.identifyLayers,
    this.dynamicLayersJson,
  });

  String get sourceId => 'atlix-live-land-$id-src';
  String get layerId => 'atlix-live-land-$id';
}

/// Registry and region selection for live Canadian government ArcGIS land and
/// property-line overlays.
///
/// Designed to complement Atlix's offline PMTiles packs without duplicating
/// jurisdictions that are already published offline (such as NB and BC parcels,
/// or NS/NB/ON/BC Crown land).
class LiveLandLayers {
  LiveLandLayers._();

  static const String nsCrownService =
      'https://nsgiwa.novascotia.ca/arcgis/rest/services/PLAN/PLANCrownLandsWM84V1/MapServer';
  static const String nsNovaRocService =
      'https://novarocmaps.novascotia.ca/arcgis/rest/services/NovaRoc/MapServer';
  static const String nsPrdService =
      'https://nsgiwa2.novascotia.ca/arcgis/rest/services/PLAN/PLAN_NSPRD_WM84/MapServer';
  static const String peParcelsService =
      'https://gis.princeedwardisland.ca/server/rest/services/property_parcels/MapServer';
  static const String peWildlifeService =
      'https://gis.princeedwardisland.ca/server/rest/services/GeoLincData/GeoLinc_Wildlife_Management_Area/MapServer';
  static const String qcCrownService =
      'https://servicescarto.mern.gouv.qc.ca/pes/rest/services/Forets/STF_WMS/MapServer';
  static const String qcWildlifeService =
      'https://servicescarto.mern.gouv.qc.ca/pes/rest/services/Territoire/TRQ_WMS/MapServer';
  static const String skCrownAgService =
      'https://gis.saskatchewan.ca/arcgis/rest/services/Agriculture/CrownLand_AG/MapServer';
  static const String skPlanningService =
      'https://gis.saskatchewan.ca/arcgis/rest/services/Planning/MapServer';
  static const String abGreenAreaService =
      'https://geospatial.alberta.ca/mimas/rest/services/boundaries/land_green_white_area_public/MapServer';
  static const String abGrazingService =
      'https://geospatial.alberta.ca/titan/rest/services/recaccess/recaccess_grazing/MapServer';
  static const String abMilitaryService =
      'https://geospatial.alberta.ca/titan/rest/services/recaccess/recaccess_military/MapServer';
  static const String abAtsService =
      'https://geospatial.alberta.ca/titan/rest/services/base/alberta_township_system/MapServer';
  static const String ytTenureService =
      'https://mapservices.gov.yk.ca/arcgis/rest/services/GeoYukon/GY_LandTenure/MapServer';
  static const String ntFederalLandsService =
      'https://www.apps.geomatics.gov.nt.ca/arcgis/rest/services/GNWT/PlanningCadastre_LCC/MapServer';
  static const String clssService =
      'https://proxyinternet.nrcan-rncan.gc.ca/arcgis/rest/services/CLSS-SATC/CLSS_Administrative_Boundaries/MapServer';

  static const Map<LiveLandRegion, List<double>> regionBounds = {
    LiveLandRegion.ns: [-66.45, 43.35, -59.60, 47.10],
    LiveLandRegion.pe: [-64.45, 45.92, -61.90, 47.10],
    LiveLandRegion.nb: [-69.10, 44.55, -63.70, 48.10],
    LiveLandRegion.nl: [-67.90, 46.50, -52.50, 60.45],
    LiveLandRegion.qc: [-79.80, 44.95, -57.00, 62.60],
    LiveLandRegion.on: [-95.20, 41.65, -74.30, 56.90],
    LiveLandRegion.mb: [-102.10, 48.95, -88.90, 60.05],
    LiveLandRegion.sk: [-110.05, 48.95, -101.30, 60.05],
    LiveLandRegion.ab: [-120.05, 48.95, -109.95, 60.05],
    LiveLandRegion.bc: [-139.10, 48.20, -114.00, 60.05],
    LiveLandRegion.yt: [-141.05, 59.95, -123.70, 69.70],
    LiveLandRegion.nt: [-136.50, 59.95, -101.90, 78.80],
    LiveLandRegion.nu: [-120.70, 51.90, -61.00, 83.20],
  };

  static const List<double> canadaBounds = [-141.1, 41.6, -52.5, 83.2];

  /// Builds a dynamicLayers JSON string for ArcGIS MapServer /export that
  /// renders yellow parcel outlines with bold haloed PID labels.
  static String buildParcelDynamicLayersJson(
    int layerId, {
    String labelField = 'PID',
  }) {
    return jsonEncode([
      {
        'id': layerId,
        'source': {'type': 'mapLayer', 'mapLayerId': layerId},
        'minScale': 0,
        'maxScale': 0,
        'drawingInfo': {
          'renderer': {
            'type': 'simple',
            'symbol': {
              'type': 'esriSFS',
              'style': 'esriSFSNull',
              'outline': {
                'type': 'esriSLS',
                'style': 'esriSLSSolid',
                'color': [255, 224, 40, 255],
                'width': 1.2,
              },
            },
          },
          'showLabels': true,
          'labelingInfo': [
            {
              'labelExpression': '[$labelField]',
              'labelPlacement': 'esriServerPolygonPlacementAlwaysHorizontal',
              'useCodedValues': false,
              'symbol': {
                'type': 'esriTS',
                'color': [255, 244, 170, 255],
                'haloColor': [0, 0, 0, 255],
                'haloSize': 1.2,
                'font': {'family': 'Arial', 'size': 9, 'weight': 'bold'},
              },
            },
          ],
        },
      },
    ]);
  }

  /// Builds a dynamicLayers JSON string for solid-tinted polygon overlays.
  static String buildFillDynamicLayersJson(
    List<int> layerIds, {
    required List<int> fillRgba,
    required List<int> outlineRgba,
    double outlineWidth = 1.2,
    String? where,
  }) {
    return jsonEncode([
      for (final id in layerIds)
        {
          'id': id,
          'source': {'type': 'mapLayer', 'mapLayerId': id},
          'minScale': 0,
          'maxScale': 0,
          'drawingInfo': {
            'renderer': {
              'type': 'simple',
              'symbol': {
                'type': 'esriSFS',
                'style': 'esriSFSSolid',
                'color': fillRgba,
                'outline': {
                  'type': 'esriSLS',
                  'style': 'esriSLSSolid',
                  'color': outlineRgba,
                  'width': outlineWidth,
                },
              },
            },
            'showLabels': false,
          },
          'definitionExpression': ?where,
        },
    ]);
  }

  /// Builds an ArcGIS MapServer /export raster tile template using Mapbox's
  /// {bbox-epsg-3857} placeholder.
  static String exportTileUrl(
    String serviceUrl, {
    String? dynamicLayersJson,
    String? showLayers,
    int size = 512,
    int dpi = 144,
  }) {
    final buf = StringBuffer(serviceUrl)
      ..write('/export?bbox={bbox-epsg-3857}&bboxSR=3857&imageSR=3857')
      ..write('&size=$size,$size&dpi=$dpi&format=png32&transparent=true');
    if (dynamicLayersJson != null) {
      buf
        ..write('&dynamicLayers=')
        ..write(Uri.encodeQueryComponent(dynamicLayersJson));
    } else if (showLayers != null) {
      buf
        ..write('&layers=show:')
        ..write(showLayers);
    }
    buf.write('&f=image');
    return buf.toString();
  }

  static final String _nsParcelDl = buildParcelDynamicLayersJson(
    0,
    labelField: 'PID',
  );
  static final String _peParcelDl = buildParcelDynamicLayersJson(
    0,
    labelField: 'PID',
  );

  /// All live property-line overlays (for provinces without offline PMTiles
  /// parcel packs).
  static final List<LiveLandSource> propertyLineSources = [
    LiveLandSource(
      id: 'ns_parcels',
      region: LiveLandRegion.ns,
      kind: LiveLandSourceKind.propertyLines,
      serviceUrl: nsPrdService,
      tileUrlTemplate: exportTileUrl(
        nsPrdService,
        dynamicLayersJson: _nsParcelDl,
        size: 512,
        dpi: 144,
      ),
      bounds: regionBounds[LiveLandRegion.ns]!,
      minZoom: 13.0,
      maxZoom: 20.0,
      opacity: 0.95,
      attribution: 'Property Lines: Service Nova Scotia (NSPRD)',
      name: 'Nova Scotia Property Parcels',
      identifyLayers: 'all:0',
      dynamicLayersJson: _nsParcelDl,
    ),
    LiveLandSource(
      id: 'pe_parcels',
      region: LiveLandRegion.pe,
      kind: LiveLandSourceKind.propertyLines,
      serviceUrl: peParcelsService,
      tileUrlTemplate: exportTileUrl(
        peParcelsService,
        dynamicLayersJson: _peParcelDl,
        size: 512,
        dpi: 144,
      ),
      bounds: regionBounds[LiveLandRegion.pe]!,
      minZoom: 13.0,
      maxZoom: 20.0,
      opacity: 0.95,
      attribution: 'Property Lines: Government of Prince Edward Island',
      name: 'PEI Property Parcels',
      identifyLayers: 'all:0',
      dynamicLayersJson: _peParcelDl,
    ),
    LiveLandSource(
      id: 'ab_ats',
      region: LiveLandRegion.ab,
      kind: LiveLandSourceKind.propertyLines,
      serviceUrl: abAtsService,
      tileUrlTemplate: exportTileUrl(abAtsService, size: 512, dpi: 120),
      bounds: regionBounds[LiveLandRegion.ab]!,
      minZoom: 11.0,
      maxZoom: 18.0,
      opacity: 0.85,
      attribution: 'Legal Land Grid: Government of Alberta (ATS)',
      name: 'Alberta Township System Grid',
      identifyLayers: 'all',
    ),
    LiveLandSource(
      id: 'yt_parcels',
      region: LiveLandRegion.yt,
      kind: LiveLandSourceKind.propertyLines,
      serviceUrl: ytTenureService,
      tileUrlTemplate: exportTileUrl(
        ytTenureService,
        showLayers: '21,22',
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.yt]!,
      minZoom: 11.0,
      maxZoom: 18.0,
      opacity: 0.90,
      attribution: 'Surveyed Land: Government of Yukon (GeoYukon)',
      name: 'Yukon Surveyed Land',
      identifyLayers: 'all:21,22',
    ),
  ];

  /// Supplemental live Crown / public / wildlife land overlays for provinces
  /// where the existing offline PMTiles land packs have coverage gaps.
  ///
  /// Does not duplicate NS, NB, ON or BC Crown land (already in PMTiles).
  static final List<LiveLandSource> publicLandGapSources = [
    LiveLandSource(
      id: 'ns_wild',
      region: LiveLandRegion.ns,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: nsNovaRocService,
      tileUrlTemplate: exportTileUrl(
        nsNovaRocService,
        showLayers: '43,44,25,26,27,23,41',
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.ns]!,
      minZoom: 6.0,
      maxZoom: 17.0,
      opacity: 0.65,
      attribution: 'Wildlife & Protected Areas: Province of Nova Scotia',
      name: 'NS Wildlife & Protected Areas',
      identifyLayers: 'all:43,44,25,26,27,23,41',
    ),
    LiveLandSource(
      id: 'pe_wild',
      region: LiveLandRegion.pe,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: peWildlifeService,
      tileUrlTemplate: exportTileUrl(peWildlifeService, size: 512, dpi: 120),
      bounds: regionBounds[LiveLandRegion.pe]!,
      minZoom: 7.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Wildlife Areas: Government of Prince Edward Island',
      name: 'PEI Wildlife Management Areas',
      identifyLayers: 'all',
    ),
    LiveLandSource(
      id: 'qc_crown',
      region: LiveLandRegion.qc,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: qcCrownService,
      tileUrlTemplate: exportTileUrl(
        qcCrownService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [44, 45, 46, 47, 48, 49, 50, 51, 52],
          fillRgba: const [46, 204, 64, 115],
          outlineRgba: const [20, 140, 30, 255],
          outlineWidth: 1.0,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.qc]!,
      minZoom: 7.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Public Land: Gouvernement du Québec (MRNF), CC BY 4.0',
      name: 'Quebec Public Land',
      identifyLayers: 'all:44,45,46,47,48,49,50,51,52',
    ),
    LiveLandSource(
      id: 'qc_wild',
      region: LiveLandRegion.qc,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: qcWildlifeService,
      tileUrlTemplate: exportTileUrl(
        qcWildlifeService,
        showLayers: '0,7,8,11,15,16',
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.qc]!,
      minZoom: 7.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Wildlife Territories: Gouvernement du Québec (MRNF), CC BY 4.0',
      name: 'Quebec Wildlife Territories',
      identifyLayers: 'all:0,7,8,11,15,16',
    ),
    LiveLandSource(
      id: 'sk_crown',
      region: LiveLandRegion.sk,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: skCrownAgService,
      tileUrlTemplate: exportTileUrl(
        skCrownAgService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [2],
          fillRgba: const [46, 204, 64, 115],
          outlineRgba: const [20, 140, 30, 255],
          outlineWidth: 1.0,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.sk]!,
      minZoom: 8.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Crown Land: Government of Saskatchewan',
      name: 'Saskatchewan Agricultural Crown Land',
      identifyLayers: 'all:2',
    ),
    LiveLandSource(
      id: 'sk_wild',
      region: LiveLandRegion.sk,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: skPlanningService,
      tileUrlTemplate: exportTileUrl(
        skPlanningService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [7, 14],
          fillRgba: const [46, 204, 64, 95],
          outlineRgba: const [20, 140, 30, 255],
          outlineWidth: 1.0,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.sk]!,
      minZoom: 7.0,
      maxZoom: 17.0,
      opacity: 0.65,
      attribution: 'Wildlife Land: Government of Saskatchewan',
      name: 'Saskatchewan Wildlife Land',
      identifyLayers: 'all:7,14',
    ),
    LiveLandSource(
      id: 'ab_green',
      region: LiveLandRegion.ab,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: abGreenAreaService,
      tileUrlTemplate: exportTileUrl(
        abGreenAreaService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [0],
          fillRgba: const [46, 204, 64, 60],
          outlineRgba: const [20, 140, 30, 255],
          outlineWidth: 1.5,
          where: "GWA_NAME = 'Green Area'",
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.ab]!,
      minZoom: 6.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Public Land: Government of Alberta (OGL-Alberta)',
      name: 'Alberta Green Area',
      identifyLayers: 'all:0',
    ),
    LiveLandSource(
      id: 'ab_grazing',
      region: LiveLandRegion.ab,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: abGrazingService,
      tileUrlTemplate: exportTileUrl(
        abGrazingService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [1],
          fillRgba: const [255, 200, 40, 100],
          outlineRgba: const [220, 160, 10, 255],
          outlineWidth: 1.2,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.ab]!,
      minZoom: 8.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Grazing Leases: Government of Alberta',
      name: 'Alberta Grazing Leases',
      identifyLayers: 'all:1',
    ),
    LiveLandSource(
      id: 'ab_military',
      region: LiveLandRegion.ab,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: abMilitaryService,
      tileUrlTemplate: exportTileUrl(
        abMilitaryService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [1, 3],
          fillRgba: const [230, 40, 40, 65],
          outlineRgba: const [230, 40, 40, 255],
          outlineWidth: 1.5,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.ab]!,
      minZoom: 7.0,
      maxZoom: 17.0,
      opacity: 0.75,
      attribution: 'Restricted Areas: Government of Alberta',
      name: 'Alberta Military Ranges',
      identifyLayers: 'all:1,3',
    ),
    LiveLandSource(
      id: 'nt_federal',
      region: LiveLandRegion.nt,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: ntFederalLandsService,
      tileUrlTemplate: exportTileUrl(
        ntFederalLandsService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [18],
          fillRgba: const [46, 204, 64, 70],
          outlineRgba: const [20, 140, 30, 255],
          outlineWidth: 1.2,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: regionBounds[LiveLandRegion.nt]!,
      minZoom: 6.0,
      maxZoom: 17.0,
      opacity: 0.70,
      attribution: 'Federal Lands: Government of Northwest Territories',
      name: 'NWT Federally Managed Lands',
      identifyLayers: 'all:18',
    ),
    LiveLandSource(
      id: 'ca_clss',
      region: null,
      kind: LiveLandSourceKind.publicLand,
      serviceUrl: clssService,
      tileUrlTemplate: exportTileUrl(
        clssService,
        dynamicLayersJson: buildFillDynamicLayersJson(
          const [0],
          fillRgba: const [255, 110, 60, 45],
          outlineRgba: const [255, 90, 40, 255],
          outlineWidth: 1.8,
        ),
        size: 512,
        dpi: 120,
      ),
      bounds: canadaBounds,
      minZoom: 7.0,
      maxZoom: 17.0,
      opacity: 0.75,
      attribution: 'Canada Lands: NRCan CLSS (OGL-Canada)',
      name: 'First Nation & Canada Lands',
      identifyLayers: 'all:0',
    ),
  ];

  /// Determines which Canadian province/territory [lat]/[lon] falls in.
  static LiveLandRegion regionForPoint(double lat, double lon) {
    bool inBox(double w, double s, double e, double n) =>
        lon >= w && lon <= e && lat >= s && lat <= n;

    // Prince Edward Island
    if (inBox(-64.45, 45.94, -61.95, 47.08)) {
      if (lat >= 46.02 || (lon >= -63.6 && lat >= 45.94)) {
        if (!(lon < -63.8 && lat < 46.35)) {
          return LiveLandRegion.pe;
        }
      }
    }

    // Nova Scotia (mainland + Cape Breton)
    if (inBox(-66.45, 43.35, -59.60, 47.08)) {
      final inMainlandNb = lon < -64.35 && lat > 45.35;
      if (!inMainlandNb) {
        return LiveLandRegion.ns;
      }
    }

    // New Brunswick
    if (inBox(-69.10, 44.55, -63.70, 48.10)) {
      if (!(lon < -67.80 && lat < 47.00)) {
        return LiveLandRegion.nb;
      }
    }

    // Newfoundland & Labrador
    if (inBox(-67.90, 46.50, -52.50, 60.45)) {
      if (lon > -59.60 || (lat >= 51.40 && lon > -67.50)) {
        return LiveLandRegion.nl;
      }
    }

    // British Columbia
    if (inBox(-139.10, 48.20, -114.00, 60.00)) {
      if (lat >= 49.0 || lon < -123.0) {
        if (lon < -120.0 ||
            (lat < 53.8 && lon < -114.05 - (lat - 49.0) * 1.15)) {
          return LiveLandRegion.bc;
        }
      }
    }

    if (inBox(-120.00, 49.00, -110.00, 60.00)) return LiveLandRegion.ab;
    if (inBox(-110.00, 49.00, -101.36, 60.00)) return LiveLandRegion.sk;
    if (inBox(-101.36, 49.00, -88.95, 60.00)) return LiveLandRegion.mb;

    // Ontario
    if (inBox(-95.16, 41.65, -74.32, 56.90)) {
      if (lat >= 49.0 ||
          (lon >= -89.5 && lat >= 46.0) ||
          (lon >= -83.1 &&
              lon <= -74.32 &&
              lat >= 41.68 &&
              !(lon > -79.0 && lat < 43.3) &&
              !(lon > -76.5 && lat < 44.2))) {
        return LiveLandRegion.on;
      }
    }

    // Quebec
    if (inBox(-79.76, 45.00, -57.10, 62.60)) {
      if (lat >= 45.00 && !(lon < -74.5 && lat < 45.5)) {
        return LiveLandRegion.qc;
      }
    }

    // Territories
    if (inBox(-141.05, 60.00, -123.70, 69.70)) return LiveLandRegion.yt;
    if (inBox(-136.50, 60.00, -102.00, 78.80)) return LiveLandRegion.nt;
    if (inBox(-120.70, 51.90, -61.00, 83.20) && lat >= 60.0) {
      return LiveLandRegion.nu;
    }

    return LiveLandRegion.other;
  }

  static List<LiveLandSource> propertyLineSourcesForPoint(
    double lat,
    double lon,
  ) {
    final r = regionForPoint(lat, lon);
    if (!r.isCanada) return const [];
    return propertyLineSources.where((s) => s.region == r).toList();
  }

  static List<LiveLandSource> publicLandGapSourcesForPoint(
    double lat,
    double lon,
  ) {
    final r = regionForPoint(lat, lon);
    if (!r.isCanada) return const [];
    return publicLandGapSources
        .where((s) => s.region == null || s.region == r)
        .toList();
  }

  static String? ownerLookupHint(LiveLandRegion region, {String? pid}) {
    final pidLabel = pid != null && pid.isNotEmpty ? 'PID $pid' : 'the PID';
    return switch (region) {
      LiveLandRegion.ns =>
        'Owner names are not public. Look up $pidLabel in Property Online (Service Nova Scotia).',
      LiveLandRegion.nb =>
        'Owner names are not public. Look up $pidLabel in Service New Brunswick\u2019s land registry.',
      LiveLandRegion.pe =>
        'Owner names are not public. Look up $pidLabel in GeoLinc Plus (Government of PEI).',
      LiveLandRegion.bc =>
        'Owner names are not public. Look up $pidLabel through the Land Title and Survey Authority of BC (LTSA).',
      _ => null,
    };
  }
}

/// Result of a live ArcGIS parcel & Crown land identify lookup at a tapped point.
class LiveParcelIdentifyResult {
  final LiveLandRegion region;
  final bool? isCrownLand;
  final String? crownLandName;
  final String? pid;
  final double? acres;
  final String? parcelSource;
  final String? ownerLookupHint;
  final String? updatedDate;
  final String? errorMessage;

  const LiveParcelIdentifyResult({
    required this.region,
    this.isCrownLand,
    this.crownLandName,
    this.pid,
    this.acres,
    this.parcelSource,
    this.ownerLookupHint,
    this.updatedDate,
    this.errorMessage,
  });

  bool get hasHit => pid != null || isCrownLand == true;

  String? get acreageLabel {
    final a = acres;
    if (a == null || a <= 0) return null;
    final ha = a * 0.40468564224;
    return '${a.toStringAsFixed(2)} ac (${ha.toStringAsFixed(2)} ha)';
  }
}

/// Debounced, cached client for live ArcGIS /identify queries on provincial
/// parcel and Crown land services.
class LiveLandIdentifyService {
  LiveLandIdentifyService({http.Client? client})
    : _client = client ?? createLandHttpClient();

  static final LiveLandIdentifyService instance = LiveLandIdentifyService();

  final http.Client _client;
  final Map<String, ({DateTime at, LiveParcelIdentifyResult result})> _cache =
      {};

  static const Duration _cacheTtl = Duration(minutes: 15);
  static const int _maxCacheEntries = 64;
  static const Duration _requestTimeout = Duration(seconds: 10);

  /// Regions where [identifyAt] has a live parcel or Crown land service.
  static bool supportsRegion(LiveLandRegion region) =>
      LiveLandLayers.propertyLineSources.any((s) => s.region == region) ||
      region == LiveLandRegion.ns;

  @visibleForTesting
  void clearCache() => _cache.clear();

  static Uri buildIdentifyUri(
    String serviceUrl, {
    required double lat,
    required double lon,
    String layers = 'all',
    bool returnGeometry = false,
  }) {
    const d = 0.004;
    final extent =
        '${(lon - d).toStringAsFixed(5)},${(lat - d).toStringAsFixed(5)},'
        '${(lon + d).toStringAsFixed(5)},${(lat + d).toStringAsFixed(5)}';
    return Uri.parse('$serviceUrl/identify').replace(
      queryParameters: {
        'geometry': '${lon.toStringAsFixed(6)},${lat.toStringAsFixed(6)}',
        'geometryType': 'esriGeometryPoint',
        'sr': '4326',
        'layers': layers,
        'tolerance': '3',
        'mapExtent': extent,
        'imageDisplay': '512,512,96',
        'returnGeometry': returnGeometry ? 'true' : 'false',
        'f': 'json',
      },
    );
  }

  Future<LiveParcelIdentifyResult> identifyAt(double lat, double lon) async {
    final region = LiveLandLayers.regionForPoint(lat, lon);
    final key =
        '${region.code}:${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
    final now = DateTime.now();
    final cached = _cache[key];
    if (cached != null && now.difference(cached.at) < _cacheTtl) {
      return cached.result;
    }

    final parcelSources = LiveLandLayers.propertyLineSourcesForPoint(lat, lon);
    final parcelSource = parcelSources.isNotEmpty ? parcelSources.first : null;
    if (!supportsRegion(region)) {
      return LiveParcelIdentifyResult(
        region: region,
        errorMessage:
            'No live parcel lookup service is available for ${region.displayName}.',
      );
    }
    final String? crownServiceUrl = switch (region) {
      LiveLandRegion.ns => LiveLandLayers.nsCrownService,
      _ => null,
    };

    try {
      final futures = <Future<Map<String, dynamic>?>>[
        if (parcelSource != null)
          _fetchJson(
            buildIdentifyUri(
              parcelSource.serviceUrl,
              lat: lat,
              lon: lon,
              layers: parcelSource.identifyLayers ?? 'all',
              returnGeometry: true,
            ),
          )
        else
          Future.value(null),
        if (crownServiceUrl != null)
          _fetchJson(
            buildIdentifyUri(
              crownServiceUrl,
              lat: lat,
              lon: lon,
              layers: 'all',
              returnGeometry: false,
            ),
          )
        else
          Future.value(null),
      ];

      final responses = await Future.wait(futures);
      final parsed = parseIdentifyResponses(
        region: region,
        parcelJson: responses[0],
        crownJson: responses[1],
        parcelSourceName: parcelSource?.attribution,
      );

      if (_cache.length >= _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      _cache[key] = (at: now, result: parsed);
      return parsed;
    } catch (e) {
      debugPrint('[LiveLandIdentify] lookup failed: $e');
      return LiveParcelIdentifyResult(
        region: region,
        errorMessage:
            'Parcel lookup requires an internet connection or the provincial map server is temporarily unavailable.',
      );
    }
  }

  Future<Map<String, dynamic>?> _fetchJson(Uri uri) async {
    final resp = await _client.get(uri).timeout(_requestTimeout);
    if (resp.statusCode != 200) {
      throw Exception('HTTP ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  static LiveParcelIdentifyResult parseIdentifyResponses({
    required LiveLandRegion region,
    Map<String, dynamic>? parcelJson,
    Map<String, dynamic>? crownJson,
    String? parcelSourceName,
  }) {
    bool? isCrown;
    String? crownName;
    if (crownJson != null) {
      final results = crownJson['results'];
      if (results is List) {
        isCrown = results.isNotEmpty;
        if (results.isNotEmpty && results.first is Map) {
          final first = results.first as Map;
          final attrs = first['attributes'];
          if (attrs is Map) {
            crownName = _firstNonEmpty(attrs, const [
              'TENURE',
              'LAND_TYPE',
              'DESCRIPTIO',
              'DESCRIPTION',
              'NAME',
              'CLASS',
            ]);
          }
          crownName ??= first['value']?.toString();
        }
      }
    }

    String? pid;
    double? acres;
    String? updatedDate;
    if (parcelJson != null) {
      final results = parcelJson['results'];
      if (results is List && results.isNotEmpty) {
        Map? chosen;
        int chosenRank = 1 << 20;
        Map? fallback;
        for (final item in results) {
          if (item is! Map) continue;
          final attrs = item['attributes'];
          if (attrs is! Map) continue;
          final geom = item['geometry'];
          final isPolygon = geom is Map && geom['rings'] is List;
          final candidatePid = _extractPid(attrs);
          if (candidatePid == null) {
            // Only polygon features without an id may stand in (never lines,
            // annotation or survey-admin areas such as Yukon QUAD/GROUP).
            if (fallback == null &&
                isPolygon &&
                !_isNonParcelLayer(item['layerName']?.toString())) {
              fallback = item;
            }
            continue;
          }
          final srcId = attrs['SOURCE_ID']?.toString().toUpperCase() ?? '';
          if (srcId == 'ROAD_SEG') {
            fallback ??= item;
            continue;
          }
          final rank = _parcelLayerRank(item['layerName']?.toString());
          if (rank < chosenRank) {
            chosen = item;
            chosenRank = rank;
          }
        }
        chosen ??= fallback;

        if (chosen != null) {
          final attrs = chosen['attributes'] is Map
              ? chosen['attributes'] as Map
              : const <String, dynamic>{};
          pid = _extractPid(attrs);
          updatedDate = _formatCompactDate(attrs['UPDAT_DATE']?.toString());

          final geom = chosen['geometry'];
          if (geom is Map && geom['rings'] is List) {
            final sqMeters = computeRingsAreaSqMeters(geom['rings'] as List);
            if (sqMeters != null && sqMeters > 0) {
              acres = sqMeters / 4046.8564224;
            }
          }
          if (acres == null) {
            final rawSqm = _parseDouble(
              attrs['SHAPE.AREA'] ?? attrs['Shape_Area'] ?? attrs['AREA_SQM'],
            );
            if (rawSqm != null && rawSqm > 0) {
              acres = rawSqm / 4046.8564224;
            } else {
              final rawAcres = _parseDouble(
                attrs['ACRES'] ?? attrs['GIS_ACRES'] ?? attrs['CALC_ACRES'],
              );
              if (rawAcres != null && rawAcres > 0) {
                acres = rawAcres;
              }
            }
          }
        }
      }
    }

    return LiveParcelIdentifyResult(
      region: region,
      isCrownLand: isCrown,
      crownLandName: crownName,
      pid: pid,
      acres: acres,
      parcelSource: parcelSourceName,
      ownerLookupHint: isCrown == true
          ? null
          : LiveLandLayers.ownerLookupHint(region, pid: pid),
      updatedDate: updatedDate,
    );
  }

  static String? _extractPid(Map attrs) {
    return _firstNonEmpty(attrs, const [
      'PID',
      'pid',
      'PIN',
      'PARCEL_ID',
      'PARCEL_ID_NUMBER',
      'PARCEL_NO',
      'LOT_NO',
      'ATS_LABEL',
    ]);
  }

  static bool _isNonParcelLayer(String? layerName) {
    final n = (layerName ?? '').toLowerCase();
    return n.contains('annotation') ||
        n.contains('communities and subdivisions') ||
        n.contains(' line');
  }

  /// Lower is better: prefer the most detailed parcel polygon when a service
  /// returns several overlapping grid/parcel layers (e.g. Alberta ATS legal
  /// subdivisions over sections over townships).
  static int _parcelLayerRank(String? layerName) {
    final n = (layerName ?? '').toLowerCase();
    if (n.contains('legal subdivision')) return 0;
    if (n.contains('quarter section')) return 1;
    if (n.contains('parcel')) return 2;
    if (n.contains('section')) return 3;
    if (n.contains('township')) return 5;
    return 4;
  }

  static String? _firstNonEmpty(Map attrs, List<String> keys) {
    for (final k in keys) {
      final v = attrs[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty && s.toLowerCase() != 'null') return s;
    }
    return null;
  }

  static double? _parseDouble(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.trim());
    return null;
  }

  static String? _formatCompactDate(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (RegExp(r'^\d{8}$').hasMatch(s)) {
      return '${s.substring(0, 4)}-${s.substring(4, 6)}-${s.substring(6, 8)}';
    }
    return null;
  }

  /// Computes spherical polygon area (m2) for Esri JSON rings in WGS84.
  static double? computeRingsAreaSqMeters(List rings) {
    if (rings.isEmpty) return null;
    // Esri JSON: outer rings are clockwise, holes counter-clockwise. Use the
    // signed area so holes are subtracted and multi-part parcels are summed,
    // independent of ring order.
    final signed = <double>[];
    for (final ring in rings) {
      if (ring is! List || ring.length < 3) continue;
      signed.add(_ringSignedAreaSqMeters(ring));
    }
    if (signed.isEmpty) return null;
    double total = signed.fold(0.0, (a, b) => a + b);
    if (!signed.any((a) => a > 0)) {
      // No clockwise outer ring (unexpected orientation): use magnitudes.
      total = signed.fold(0.0, (a, b) => a + b.abs());
    }
    return total > 0 ? total : null;
  }

  /// Positive for clockwise rings in lon/lat (Esri outer-ring orientation).
  static double _ringSignedAreaSqMeters(List ring) {
    const earthRadius = 6378137.0;
    const degToRad = math.pi / 180.0;
    double sum = 0.0;
    final n = ring.length;
    for (int i = 0; i < n; i++) {
      final p1 = ring[i];
      final p2 = ring[(i + 1) % n];
      if (p1 is! List || p2 is! List || p1.length < 2 || p2.length < 2) {
        continue;
      }
      final lon1 = (p1[0] as num).toDouble() * degToRad;
      final lat1 = (p1[1] as num).toDouble() * degToRad;
      final lon2 = (p2[0] as num).toDouble() * degToRad;
      final lat2 = (p2[1] as num).toDouble() * degToRad;
      sum += (lon2 - lon1) * (2.0 + math.sin(lat1) + math.sin(lat2));
    }
    return (sum * earthRadius * earthRadius) / 2.0;
  }
}
