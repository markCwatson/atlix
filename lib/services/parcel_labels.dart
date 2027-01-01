import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';

import 'parcel_pack_service.dart';

/// PID labels for every offline parcel pack. Parcels without a PID are skipped.
class ParcelLabels {
  static const double minZoom = 16.0;

  static String layerId(String packId) => 'parcel-pack-$packId-label';

  static SymbolLayer layer({
    required String packId,
    required String sourceId,
  }) {
    return SymbolLayer(
      id: layerId(packId),
      sourceId: sourceId,
      sourceLayer: kParcelSourceLayer,
      minZoom: minZoom,
      filter: [
        'all',
        ['has', 'pid'],
        [
          '!=',
          [
            'to-string',
            [
              'coalesce',
              ['get', 'pid'],
              '',
            ],
          ],
          '',
        ],
      ],
      textFieldExpression: [
        'to-string',
        [
          'coalesce',
          ['get', 'pid'],
          '',
        ],
      ],
      textSize: 12.0,
      textColor: 0xFFFFF4AA,
      textHaloColor: 0xFF000000,
      textHaloWidth: 1.8,
      textEmissiveStrength: 1.0,
      textAllowOverlap: false,
      textMaxWidth: 12.0,
    );
  }
}
