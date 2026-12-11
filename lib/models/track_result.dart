import 'package:equatable/equatable.dart';

import 'detection.dart';

/// Type of animal trace being identified.
enum TraceType { footprint, feces, animal }

/// A saved track identification result.
class TrackResult extends Equatable {
  final String id;
  final String imagePath;
  final TraceType traceType;
  final List<Detection> detections;
  final DateTime timestamp;
  final double? latitude;
  final double? longitude;

  /// Id of the hike that was recording when this was identified (null when
  /// no hike was active and for results saved before this field).
  final String? hikeId;

  /// Original image dimensions for mapping bbox coordinates.
  final int imageWidth;
  final int imageHeight;

  const TrackResult({
    required this.id,
    required this.imagePath,
    required this.traceType,
    required this.detections,
    required this.timestamp,
    required this.imageWidth,
    required this.imageHeight,
    this.latitude,
    this.longitude,
    this.hikeId,
  });

  /// Copy of this result pointing at a different image.
  TrackResult withImagePath(String path) => TrackResult(
    id: id,
    imagePath: path,
    traceType: traceType,
    detections: detections,
    timestamp: timestamp,
    imageWidth: imageWidth,
    imageHeight: imageHeight,
    latitude: latitude,
    longitude: longitude,
    hikeId: hikeId,
  );

  /// The top detection by confidence, or null if none.
  Detection? get topDetection => detections.isEmpty ? null : detections.first;

  /// Whether any detection carries a real bounding box (v1 YOLO results do;
  /// v2 whole-photo classifications don't).
  bool get hasBoxes => detections.any((d) => d.x2 > d.x1 && d.y2 > d.y1);

  /// Display name for the trace type.
  String get traceLabel => switch (traceType) {
    TraceType.footprint => 'Footprint',
    TraceType.feces => 'Scat',
    TraceType.animal => 'Animal',
  };

  /// Formats a species name from model class (e.g. "sus_scrofa" → "Sus Scrofa").
  /// Names from the v2 model ("Common (Scientific)") are shown as-is.
  static String formatSpeciesName(String raw) {
    if (raw.contains('(')) return raw;
    return raw
        .replaceAll('_', ' ')
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'imagePath': imagePath,
    'traceType': traceType.name,
    'detections': detections.map((d) => d.toJson()).toList(),
    'timestamp': timestamp.toIso8601String(),
    'imageWidth': imageWidth,
    'imageHeight': imageHeight,
    'latitude': latitude,
    'longitude': longitude,
    if (hikeId != null) 'hikeId': hikeId,
  };

  factory TrackResult.fromJson(Map<String, dynamic> json) => TrackResult(
    id: json['id'] as String,
    imagePath: json['imagePath'] as String,
    traceType: TraceType.values.byName(json['traceType'] as String),
    detections: (json['detections'] as List)
        .map((d) => Detection.fromJson(d as Map<String, dynamic>))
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
