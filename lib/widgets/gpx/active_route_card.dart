import 'dart:async';
import 'dart:math' as math;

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
/// Collapsed it is one line: name plus distance to go (or total distance)
/// and a compact Follow pill.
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

  /// Starts editing this route (split segments). Null hides the edit button.
  final VoidCallback? onEdit;

  /// Pre-dawn red-light night-vision palette for following in the dark.
  final bool nightMode;

  /// Toggles red-light night mode on/off.
  final VoidCallback? onToggleNightMode;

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
    this.onEdit,
    this.nightMode = false,
    this.onToggleNightMode,
  });

  @override
  State<ActiveRouteCard> createState() => _ActiveRouteCardState();
}

class _ActiveRouteCardState extends State<ActiveRouteCard> {
  late RouteProfile _profile;
  RouteProgress? _progress;
  RouteProgress? _rawProgress;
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
    // A new route, or the same route with edited points.
    if (old.route.id != widget.route.id ||
        !identical(old.route.segments, widget.route.segments)) {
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
            _progress?.distanceAlongMeters.round() ||
        p?.offRouteMeters.round() != _rawProgress?.offRouteMeters.round()) {
      setState(() {
        _progress = next;
        _rawProgress = p;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _progress;
    final units = context.units;
    final summary = p != null
        ? '${formatRouteDistance(p.distanceToGoMeters, units)} to go'
        : formatRouteDistance(_profile.totalDistanceMeters, units);
    final night = widget.nightMode;
    final showWalkInBar = night || widget.route.isWalkIn;
    return Material(
      key: night ? const Key('active-route-night-surface') : null,
      color: night ? const Color(0xF00A0000) : Colors.black87,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: night
            ? const BorderSide(color: Color(0xFFB71C1C), width: 1.2)
            : BorderSide.none,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _expanded = !_expanded),
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, 0, 4, _expanded ? 6 : 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, c) {
                  // On a very narrow card the pencil does not fit in the
                  // header next to Follow, the eye and the X: it moves into
                  // the expanded card body instead.
                  final editInBody =
                      widget.onEdit != null &&
                      !_headerFits(summary, c.maxWidth, withEdit: true);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(summary, c.maxWidth, hideEdit: editInBody),
                      if (showWalkInBar) _walkInStatusBar(units),
                      if (_expanded) ...[
                        if (editInBody) _editInBody(),
                        ..._details(p, units),
                      ],
                    ],
                  );
                },
              ),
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
      if (widget.onToggleNightMode != null && !widget.nightMode && !widget.route.isWalkIn)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('route-night-mode-toggle'),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF5252),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            icon: const Icon(Icons.nightlight_round, size: 15),
            label: const Text('Red-light night mode', style: TextStyle(fontSize: 12)),
            onPressed: widget.onToggleNightMode,
          ),
        ),
      _downloadRow(),
    ];
  }

  Widget _walkInStatusBar(Units units) {
    final night = widget.nightMode;
    final raw = _rawProgress;
    final offMeters = raw?.offRouteMeters;
    final isOff = offMeters != null && offMeters > 25;
    final offText = offMeters == null
        ? 'Waiting for GPS'
        : isOff
        ? 'Off route · ${formatRouteDistance(offMeters, units)}'
        : 'On route';
    final statusColor = night
        ? (isOff ? const Color(0xFFFF5252) : const Color(0xFFD32F2F))
        : (isOff ? Colors.amberAccent : Colors.tealAccent);
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 6, 6),
      child: Row(
        children: [
          Icon(
            isOff ? Icons.warning_amber_rounded : Icons.navigation_outlined,
            size: 14,
            color: statusColor,
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              offText,
              key: const Key('route-off-route-readout'),
              style: TextStyle(
                color: statusColor,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (widget.onToggleNightMode != null)
            InkWell(
              key: const Key('route-night-mode-toggle'),
              borderRadius: BorderRadius.circular(10),
              onTap: widget.onToggleNightMode,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: night
                      ? const Color(0xFF7F0000)
                      : Colors.white12,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      night ? Icons.wb_sunny_outlined : Icons.nightlight_round,
                      size: 12,
                      color: night ? const Color(0xFFFF8A80) : Colors.white70,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      night ? 'Night ON' : 'Night',
                      style: TextStyle(
                        color: night ? const Color(0xFFFF8A80) : Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  static const _nameStyle = TextStyle(
    color: Colors.white,
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );
  static const _summaryStyle = TextStyle(color: Colors.white70, fontSize: 12);

  /// Width kept for the route name before the distance text is dropped.
  static const _minNameWidth = 56.0;

  /// Header row: route icon, name, distance, the compact Follow pill, the
  /// edit pencil, the eye and the X. The distance is dropped when the name
  /// would otherwise get less than [_minNameWidth].
  /// Whether the header row fits [maxWidth] with the edit pencil (when
  /// [withEdit]) after shrinking the title, dropping the distance, the
  /// route icon and slimming the icon buttons, while every icon button
  /// keeps a 44 pt wide tap target.
  bool _headerFits(String summary, double maxWidth, {required bool withEdit}) {
    final l = _headerLayout(summary, maxWidth, withEdit: withEdit);
    return maxWidth - l.fixed >= 0;
  }

  _HeaderLayout _headerLayout(
    String summary,
    double maxWidth, {
    required bool withEdit,
  }) {
    final showFollow = widget.onFollow != null || widget.following;
    final showEdit = withEdit && widget.onEdit != null;
    // With the edit pencil, every icon button keeps a 44 pt tap target.
    var iconButtonWidth = showEdit ? 44.0 : 40.0; // edit + eye + close
    final iconCount = showEdit ? 3 : 2;
    const leading = 16.0 + 6.0;
    final pillWidth = showFollow ? _followPillWidth(widget.following) : 0.0;
    final summaryWidth = _textWidth(summary, _summaryStyle) + 4;
    final forName =
        maxWidth -
        leading -
        iconButtonWidth * iconCount -
        pillWidth -
        summaryWidth;
    // Without the Follow pill the header is unchanged from before.
    var showSummary = !showFollow || forName >= _minNameWidth;
    // Very narrow cards (320 pt phones): drop the small route icon too so
    // the name keeps some room.
    var showLeading = true;
    if (!showSummary && showFollow) {
      final withoutIcon = forName + leading;
      if (withoutIcon < _minNameWidth && forName < 40) {
        showLeading = false;
      }
    }
    // Still too tight (very narrow phones): slim the edit / eye / close
    // buttons from 40 to 34 pt wide so the row does not overflow.
    final leadW = showLeading ? leading : 0.0;
    var fixed =
        leadW +
        iconButtonWidth * iconCount +
        pillWidth +
        (showSummary ? summaryWidth : 0);
    if (!showEdit && maxWidth - fixed < 24) {
      iconButtonWidth = 34.0;
      fixed =
          leadW +
          iconButtonWidth * iconCount +
          pillWidth +
          (showSummary ? summaryWidth : 0);
    }
    // With the edit button on a very narrow card, drop the distance and
    // then the route icon so the row never overflows.
    if (showEdit && maxWidth - fixed < 8 && showSummary) {
      showSummary = false;
      fixed -= summaryWidth;
    }
    if (showEdit && maxWidth - fixed < 8 && showLeading) {
      showLeading = false;
      fixed -= leading;
    }
    return _HeaderLayout(
      showEdit: showEdit,
      showSummary: showSummary,
      showLeading: showLeading,
      iconButtonWidth: iconButtonWidth,
      fixed: fixed,
    );
  }

  Widget _header(String summary, double maxWidth, {bool hideEdit = false}) {
    final layout = _headerLayout(
      summary,
      maxWidth,
      withEdit: widget.onEdit != null && !hideEdit,
    );
    final showEdit = layout.showEdit;
    final showSummary = layout.showSummary;
    final showLeading = layout.showLeading;
    final iconButtonWidth = layout.iconButtonWidth;
    final showFollow = widget.onFollow != null || widget.following;
    final row = Row(
      children: [
        if (showLeading) ...[
          const Icon(Icons.route, color: Colors.deepOrangeAccent, size: 16),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            widget.route.name,
            style: _nameStyle,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ),
        if (showSummary)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(summary, style: _summaryStyle),
          ),
        if (showFollow) _followPill(),
        if (showEdit)
          _iconButton(
            Icons.edit_outlined,
            'Edit route',
            widget.onEdit!,
            width: iconButtonWidth,
            height: 44,
            key: const ValueKey('route-card-edit'),
          ),
        _iconButton(
          widget.visible ? Icons.visibility : Icons.visibility_off,
          widget.visible ? 'Hide route' : 'Show route',
          () => widget.onVisibleChanged(!widget.visible),
          width: iconButtonWidth,
        ),
        _iconButton(
          Icons.close,
          'Clear route',
          widget.onClose,
          width: iconButtonWidth,
        ),
      ],
    );
    // Collapsed, the card keeps its original single-row height (50 pt):
    // the 44 pt Follow tap target fits inside it without the old 4/6 pt
    // vertical padding. Expanded keeps the original top padding.
    if (_expanded) {
      return Padding(padding: const EdgeInsets.only(top: 4), child: row);
    }
    return SizedBox(height: 50, child: row);
  }

  double _textWidth(String text, TextStyle style) {
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  /// Layout width of the Follow pill, including its 4 pt side margins.
  double _followPillWidth(bool following) {
    final w =
        4 + 12 + 14 + 3 +
        _textWidth(following ? 'Stop' : 'Follow', _pillTextStyle);
    return math.max(44.0, w);
  }

  static const _pillTextStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w600,
  );

  /// Compact "Follow" pill (or "Stop" while this route is followed) in the
  /// header row, shown in both the collapsed and expanded card. The pill is
  /// 32 pt tall; the tap target around it is at least 44 pt.
  Widget _followPill() {
    final following = widget.following;
    final fg = following ? Colors.tealAccent : Colors.white;
    return Semantics(
      button: true,
      label: following ? 'Following  ·  Stop' : 'Follow route',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: const ValueKey('route-card-follow'),
            borderRadius: BorderRadius.circular(22),
            onTap: following ? widget.onStopFollowing : widget.onFollow,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: following
                        ? Colors.transparent
                        : Colors.deepOrangeAccent,
                    border: following
                        ? Border.all(color: Colors.tealAccent)
                        : null,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.near_me, size: 14, color: fg),
                      const SizedBox(width: 3),
                      Text(
                        following ? 'Stop' : 'Follow',
                        style: _pillTextStyle.copyWith(color: fg),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The edit pencil, shown in the expanded card body when the header is
  /// too narrow for it.
  Widget _editInBody() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      key: const ValueKey('route-card-edit'),
      style: TextButton.styleFrom(
        foregroundColor: Colors.white70,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(44, 44),
        tapTargetSize: MaterialTapTargetSize.padded,
      ),
      onPressed: widget.onEdit,
      icon: const Icon(Icons.edit_outlined, size: 18),
      label: const Text('Edit route', style: TextStyle(fontSize: 12)),
    ),
  );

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

  Widget _iconButton(
    IconData icon,
    String tooltip,
    VoidCallback onTap, {
    double width = 40,
    double height = 40,
    Key? key,
  }) =>
      SizedBox(
        key: key,
        width: width,
        height: height,
        child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 18, color: Colors.white70),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        onPressed: onTap,
        ),
      );
}

/// Result of fitting the route card header into the available width.
class _HeaderLayout {
  final bool showEdit;
  final bool showSummary;
  final bool showLeading;
  final double iconButtonWidth;

  /// Width taken by everything except the route name.
  final double fixed;

  const _HeaderLayout({
    required this.showEdit,
    required this.showSummary,
    required this.showLeading,
    required this.iconButtonWidth,
    required this.fixed,
  });
}
