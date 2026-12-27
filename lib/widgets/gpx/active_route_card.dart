import 'dart:async';

import 'package:flutter/material.dart';

import '../../blocs/gpx_route_cubit.dart';
import '../../blocs/units_cubit.dart';
import '../../models/gpx_route.dart';
import '../../services/gpx/route_math.dart';
import '../../services/units.dart';
import 'elevation_profile_chart.dart';

/// Returns the user's current (lat, lon), or null when unknown.
typedef RoutePositionGetter = (double, double)? Function();

/// Compact card for the active GPX route, shown over the map.
///
/// Collapsed it is one line: name plus distance to go (or total distance).
/// Tapping expands the stats, elevation profile and the offline download.
/// The eye hides the line on the map; the X clears the active route.
class ActiveRouteCard extends StatefulWidget {
  final GpxRoute route;
  final bool visible;
  final RouteDownload? download;
  final RoutePositionGetter position;
  final ValueChanged<bool> onVisibleChanged;
  final VoidCallback onClose;
  final VoidCallback onDownload;
  final ValueChanged<double?>? onScrub;

  /// Starts following this route (the same Follow Route flow as the Routes
  /// list). Null hides the Follow route action.
  final VoidCallback? onFollow;

  /// This route is being followed right now: the action reads "Following"
  /// and tapping it stops following ([onStopFollowing]).
  final bool following;
  final VoidCallback? onStopFollowing;

  /// How far from the line the user can be and still count as following.
  static const followRadiusMeters = 250.0;

  const ActiveRouteCard({
    super.key,
    required this.route,
    required this.visible,
    required this.position,
    required this.onVisibleChanged,
    required this.onClose,
    required this.onDownload,
    this.download,
    this.onScrub,
    this.onFollow,
    this.following = false,
    this.onStopFollowing,
  });

  @override
  State<ActiveRouteCard> createState() => _ActiveRouteCardState();
}

class _ActiveRouteCardState extends State<ActiveRouteCard> {
  late RouteProfile _profile;
  RouteProgress? _progress;
  bool _expanded = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _profile = RouteProfile.fromRoute(widget.route);
    _updateProgress();
    _timer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _updateProgress(),
    );
  }

  @override
  void didUpdateWidget(ActiveRouteCard old) {
    super.didUpdateWidget(old);
    if (old.route.id != widget.route.id) {
      _profile = RouteProfile.fromRoute(widget.route);
      _updateProgress();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _updateProgress() {
    final pos = widget.position();
    final p = pos == null ? null : _profile.progressAt(pos.$1, pos.$2);
    final following =
        p != null && p.offRouteMeters <= ActiveRouteCard.followRadiusMeters;
    final next = following ? p : null;
    if (!mounted) return;
    if (next?.distanceAlongMeters.round() !=
        _progress?.distanceAlongMeters.round()) {
      setState(() => _progress = next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _progress;
    final units = context.units;
    final summary = p != null
        ? '${formatRouteDistance(p.distanceToGoMeters, units)} to go'
        : formatRouteDistance(_profile.totalDistanceMeters, units);
    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 4, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.route,
                    color: Colors.deepOrangeAccent,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.route.name,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  Text(
                    summary,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  _iconButton(
                    widget.visible ? Icons.visibility : Icons.visibility_off,
                    widget.visible ? 'Hide route' : 'Show route',
                    () => widget.onVisibleChanged(!widget.visible),
                  ),
                  _iconButton(Icons.close, 'Clear route', widget.onClose),
                ],
              ),
              if (widget.onFollow != null || widget.following) _followRow(),
              if (_expanded) ..._details(p, units),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _details(RouteProgress? p, Units units) {
    final prof = _profile;
    final stats = <String>[
      formatRouteDistance(prof.totalDistanceMeters, units),
      if (prof.hasElevation) ...[
        '↑${formatRouteElevation(prof.elevationGainMeters, units)}',
        '↓${formatRouteElevation(prof.elevationLossMeters, units)}',
      ],
    ].join('  •  ');
    final range = prof.hasElevation
        ? 'Low ${formatRouteElevation(prof.minElevationMeters!, units)}  •  '
              'High ${formatRouteElevation(prof.maxElevationMeters!, units)}'
        : null;
    final toGo = p == null
        ? null
        : '${formatRouteDistance(p.distanceToGoMeters, units)} to go'
              '${p.remainingGainMeters != null ? '  •  ↑${formatRouteElevation(p.remainingGainMeters!, units)} left' : ''}';
    return [
      const SizedBox(height: 2),
      _line(stats),
      if (range != null) _line(range),
      if (toGo != null) _line(toGo, color: Colors.tealAccent),
      const SizedBox(height: 6),
      Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ElevationProfileChart(
          profile: prof,
          progressMeters: p?.distanceAlongMeters,
          onScrub: widget.onScrub,
        ),
      ),
      const SizedBox(height: 4),
      _downloadRow(),
    ];
  }

  /// "Follow route" (or "Following" while this route is followed), shown in
  /// both the collapsed and expanded card. At least 48 pt tall to tap.
  Widget _followRow() {
    final following = widget.following;
    return Padding(
      padding: const EdgeInsets.only(right: 6, top: 2, bottom: 2),
      child: SizedBox(
        width: double.infinity,
        child: following
            ? OutlinedButton.icon(
                key: const ValueKey('route-card-follow'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.tealAccent,
                  side: const BorderSide(color: Colors.tealAccent),
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: widget.onStopFollowing,
                icon: const Icon(Icons.near_me, size: 18),
                label: const Text(
                  'Following  ·  Stop',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              )
            : FilledButton.icon(
                key: const ValueKey('route-card-follow'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.deepOrangeAccent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: widget.onFollow,
                icon: const Icon(Icons.near_me, size: 18),
                label: const Text(
                  'Follow route',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
      ),
    );
  }

  Widget _downloadRow() {
    final dl = widget.download?.routeId == widget.route.id
        ? widget.download
        : null;
    if (dl != null && dl.status == RouteDownloadStatus.running) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 6, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(
              value: dl.required > 0 ? dl.progress : null,
              color: Colors.teal,
              backgroundColor: Colors.white12,
            ),
            const SizedBox(height: 4),
            _line(
              dl.required > 0
                  ? 'Downloading offline map  ${(dl.progress * 100).round()}%'
                  : 'Preparing offline download…',
            ),
          ],
        ),
      );
    }
    final done = dl?.status == RouteDownloadStatus.done;
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          foregroundColor: done ? Colors.tealAccent : Colors.orangeAccent,
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        ),
        onPressed: widget.onDownload,
        icon: Icon(
          done ? Icons.offline_pin : Icons.download_for_offline,
          size: 18,
        ),
        label: Text(
          done ? 'Offline map saved' : 'Download offline map along route',
          style: const TextStyle(fontSize: 12),
        ),
      ),
    );
  }

  Widget _line(String text, {Color color = Colors.white60}) => Text(
    text,
    style: TextStyle(color: color, fontSize: 12),
    overflow: TextOverflow.ellipsis,
  );

  Widget _iconButton(IconData icon, String tooltip, VoidCallback onTap) =>
      IconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 18, color: Colors.white70),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        onPressed: onTap,
      );
}
