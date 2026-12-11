import 'package:flutter/material.dart';

/// The map tools whose visibility an [ActivityProfile] controls.
enum MapTool {
  land,
  setback,
  wind,
  hike,
  ai,
  waypoints,
  offlineMaps,
  ballistics,
}

/// What the user mainly uses Atlix for. It only hides tools; it never
/// deletes data, so switching back restores everything as it was.
enum ActivityProfile {
  all(
    label: 'All',
    description: 'Every tool, for hunting, hiking and camping.',
    icon: Icons.apps,
  ),
  hunting(
    label: 'Hunting',
    description: 'Every tool, including ballistics and setback zones.',
    icon: Icons.gps_fixed,
  ),
  hikingCamping(
    label: 'Hiking & Camping',
    description: 'Hides ballistics and setback zones for a simpler map.',
    icon: Icons.hiking,
  );

  const ActivityProfile({
    required this.label,
    required this.description,
    required this.icon,
  });

  final String label;
  final String description;
  final IconData icon;

  /// Rifle/shotgun weapon profile, shot lines and solution cards.
  bool get showBallistics => this != ActivityProfile.hikingCamping;

  /// Setback (no-hunt zone) overlay.
  bool get showSetback => this != ActivityProfile.hikingCamping;

  bool shows(MapTool tool) => switch (tool) {
    MapTool.ballistics => showBallistics,
    MapTool.setback => showSetback,
    _ => true,
  };

  /// Parses a stored [name]; anything unknown falls back to [all].
  static ActivityProfile fromName(String? name) => ActivityProfile.values
      .firstWhere((p) => p.name == name, orElse: () => ActivityProfile.all);
}
