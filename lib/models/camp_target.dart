/// What the Back-to point is.
enum CampTargetKind {
  truck('Truck'),
  camp('Camp');

  final String label;
  const CampTargetKind(this.label);
}

/// The point the "Back to Truck / Camp" HUD guides the user to.
class CampTarget {
  final CampTargetKind kind;
  final double latitude;
  final double longitude;

  /// Pin name or "Hike start" / "Marked spot".
  final String? name;

  /// Saved waypoint id when the target was set from a pin.
  final String? poiId;

  const CampTarget({
    required this.kind,
    required this.latitude,
    required this.longitude,
    this.name,
    this.poiId,
  });

  String get label {
    final n = name?.trim();
    return n == null || n.isEmpty ? kind.label : '${kind.label} · $n';
  }

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'latitude': latitude,
    'longitude': longitude,
    'name': name,
    'poiId': poiId,
  };

  static CampTarget? fromJson(Map<String, dynamic> json) {
    final lat = json['latitude'];
    final lon = json['longitude'];
    if (lat is! num || lon is! num) return null;
    return CampTarget(
      kind: CampTargetKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => CampTargetKind.truck,
      ),
      latitude: lat.toDouble(),
      longitude: lon.toDouble(),
      name: json['name'] as String?,
      poiId: json['poiId'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CampTarget &&
      other.kind == kind &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.name == name &&
      other.poiId == poiId;

  @override
  int get hashCode => Object.hash(kind, latitude, longitude, name, poiId);
}
