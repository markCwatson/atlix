import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';

/// Which part of the plant the user photographed.
enum PlantPart { leaf, flower, bark, fruit, wholePlant }

/// Wildlife and game forage information for a plant species.
class PlantForageInfo extends Equatable {
  /// Animals known to eat this plant, with emphasis on game and wildlife.
  final List<String> animals;

  /// Specific botanical parts consumed (e.g. acorns, buds, twigs, berries).
  final String? partsEaten;

  /// Qualitative forage value (e.g. "Exceptional (Fall Mast)", "High").
  final String? forageValue;

  /// Botanical or wildlife authority source (e.g. "USDA FEIS", "USFS Silvics").
  final String sourceType;

  /// Specific publication or database title (e.g. "USDA Forest Service FEIS: Quercus alba").
  final String? sourceTitle;

  /// Web link or permalink to the authoritative review or publication.
  final String? sourceUrl;

  const PlantForageInfo({
    required this.animals,
    this.partsEaten,
    this.forageValue,
    required this.sourceType,
    this.sourceTitle,
    this.sourceUrl,
  });

  factory PlantForageInfo.fromJson(Map<String, dynamic> json) =>
      PlantForageInfo(
        animals: (json['animals'] as List).cast<String>(),
        partsEaten: json['parts_eaten'] as String?,
        forageValue: json['forage_value'] as String?,
        sourceType: json['source_type'] as String? ?? 'USDA FEIS',
        sourceTitle: json['source_title'] as String?,
        sourceUrl: json['source_url'] as String?,
      );

  Map<String, dynamic> toJson() => {
    'animals': animals,
    if (partsEaten != null) 'parts_eaten': partsEaten,
    if (forageValue != null) 'forage_value': forageValue,
    'source_type': sourceType,
    if (sourceTitle != null) 'source_title': sourceTitle,
    if (sourceUrl != null) 'source_url': sourceUrl,
  };

  @override
  List<Object?> get props => [
    animals,
    partsEaten,
    forageValue,
    sourceType,
    sourceTitle,
    sourceUrl,
  ];
}

/// A single species prediction from the plant classifier.
class PlantPrediction extends Equatable {
  /// Species name predicted by the model (scientific name).
  final String className;

  /// Raw confidence score from the model (0.0–1.0).
  final double confidence;

  /// Common name populated from metadata (Phase 2).
  final String? commonName;

  /// Reranked score after metadata adjustments (Phase 2).
  final double? adjustedScore;

  /// Wildlife food and game forage data (e.g. animals that eat this plant).
  final PlantForageInfo? forageInfo;

  const PlantPrediction({
    required this.className,
    required this.confidence,
    this.commonName,
    this.adjustedScore,
    this.forageInfo,
  });

  /// The display score — uses adjusted score if available, else raw confidence.
  /// Clamped to [0.0, 1.0] so confidence display never exceeds 100%.
  double get displayScore => (adjustedScore ?? confidence).clamp(0.0, 1.0);

  PlantPrediction copyWith({
    String? className,
    double? confidence,
    String? commonName,
    double? adjustedScore,
    PlantForageInfo? forageInfo,
  }) => PlantPrediction(
    className: className ?? this.className,
    confidence: confidence ?? this.confidence,
    commonName: commonName ?? this.commonName,
    adjustedScore: adjustedScore ?? this.adjustedScore,
    forageInfo: forageInfo ?? this.forageInfo,
  );

  Map<String, dynamic> toJson() => {
    'className': className,
    'confidence': confidence,
    if (commonName != null) 'commonName': commonName,
    if (adjustedScore != null) 'adjustedScore': adjustedScore,
    if (forageInfo != null) 'forageInfo': forageInfo!.toJson(),
  };

  factory PlantPrediction.fromJson(Map<String, dynamic> json) =>
      PlantPrediction(
        className: json['className'] as String,
        confidence: (json['confidence'] as num).toDouble(),
        commonName: json['commonName'] as String?,
        adjustedScore: (json['adjustedScore'] as num?)?.toDouble(),
        forageInfo: json['forageInfo'] != null
            ? PlantForageInfo.fromJson(
                json['forageInfo'] as Map<String, dynamic>,
              )
            : null,
      );

  @override
  List<Object?> get props => [
    className,
    confidence,
    commonName,
    adjustedScore,
    forageInfo,
  ];
}

/// Display-score threshold below which the result screen shows the
/// low-confidence warning and the top-3 candidate picker.
///
/// Chosen on a 282-photo held-out iNaturalist sample (new preprocessing +
/// region/season reranker): 0.4 flags ~25% of results, and flagged results are
/// right ~32% of the time vs ~75% when not flagged (0.5 flagged ~35%).
const double kPlantLowConfidenceThreshold = 0.4;

/// A saved plant identification result.
class PlantResult extends Equatable {
  final String id;
  final String imagePath;
  final PlantPart plantPart;
  final List<PlantPrediction> predictions;
  final DateTime timestamp;
  final double? latitude;
  final double? longitude;

  /// Id of the hike that was recording when this was identified (null when
  /// no hike was active and for results saved before this field).
  final String? hikeId;

  /// Original image dimensions.
  final int imageWidth;
  final int imageHeight;

  const PlantResult({
    required this.id,
    required this.imagePath,
    required this.plantPart,
    required this.predictions,
    required this.timestamp,
    required this.imageWidth,
    required this.imageHeight,
    this.latitude,
    this.longitude,
    this.hikeId,
  });

  /// Copy of this result pointing at a different image.
  PlantResult withImagePath(String path) => PlantResult(
    id: id,
    imagePath: path,
    plantPart: plantPart,
    predictions: predictions,
    timestamp: timestamp,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    latitude: latitude,
    longitude: longitude,
    hikeId: hikeId,
  );

  /// The top prediction by display score, or null if none.
  PlantPrediction? get topPrediction =>
      predictions.isEmpty ? null : predictions.first;

  /// Display name for the plant part.
  String get partLabel => switch (plantPart) {
    PlantPart.leaf => 'Leaf',
    PlantPart.flower => 'Flower',
    PlantPart.bark => 'Bark',
    PlantPart.fruit => 'Fruit',
    PlantPart.wholePlant => 'Whole Plant',
  };

  /// Emoji for the plant part.
  String get partEmoji => switch (plantPart) {
    PlantPart.leaf => '🍃',
    PlantPart.flower => '🌸',
    PlantPart.bark => '🌳',
    PlantPart.fruit => '🍎',
    PlantPart.wholePlant => '🌿',
  };

  /// Icon for the plant part.
  IconData get partIcon => switch (plantPart) {
    PlantPart.leaf => Icons.eco,
    PlantPart.flower => Icons.local_florist,
    PlantPart.bark => Icons.park,
    PlantPart.fruit => Icons.apple,
    PlantPart.wholePlant => Icons.grass,
  };

  /// Formats a species name from model class (e.g. "acer_saccharum" → "Acer Saccharum").
  static String formatSpeciesName(String raw) {
    return raw
        .replaceAll('_', ' ')
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'imagePath': imagePath,
    'plantPart': plantPart.name,
    'predictions': predictions.map((p) => p.toJson()).toList(),
    'timestamp': timestamp.toIso8601String(),
    'imageWidth': imageWidth,
    'imageHeight': imageHeight,
    'latitude': latitude,
    'longitude': longitude,
    if (hikeId != null) 'hikeId': hikeId,
  };

  factory PlantResult.fromJson(Map<String, dynamic> json) => PlantResult(
    id: json['id'] as String,
    imagePath: json['imagePath'] as String,
    plantPart: PlantPart.values.byName(json['plantPart'] as String),
    predictions: (json['predictions'] as List)
        .map((p) => PlantPrediction.fromJson(p as Map<String, dynamic>))
        .toList(),
    timestamp: DateTime.parse(json['timestamp'] as String),
    imageWidth: json['imageWidth'] as int,
    imageHeight: json['imageHeight'] as int,
    latitude: (json['latitude'] as num?)?.toDouble(),
    longitude: (json['longitude'] as num?)?.toDouble(),
    hikeId: json['hikeId'] as String?,
  );

  @override
  List<Object?> get props => [id];
}
