import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../blocs/hike_track_cubit.dart';
import '../../blocs/trip_session_cubit.dart';
import '../../blocs/units_cubit.dart';
import '../../services/off_route_alert.dart';
import '../../services/pin_directions_math.dart';
import '../../services/units.dart';

/// Formats the HUD's numbers in the user's [Units].
class TripHudReadout {
  final String elapsed;
  final String done;
  final String? toGo;
  final String gain;
  final String? gainLeft;
  final String? target;
  final String? calories;

  const TripHudReadout({
    required this.elapsed,
    required this.done,
    required this.gain,
    this.toGo,
    this.gainLeft,
    this.target,
    this.calories,
  });

  factory TripHudReadout.from(
    Units units,
    ActiveTripSession session,
    HikeTrackState hike, {
    DateTime? now,
  }) {
    var seconds = 0;
    var distance = 0.0;
    var gain = 0.0;
    double? kcal;
    if (hike is HikeTrackRecording) {
      seconds = hike.activeDurationSeconds;
      distance = hike.distanceMeters;
      gain = hike.elevGainMeters;
      kcal = hike.caloriesKcal;
    } else if (hike is HikeTrackPaused) {
      seconds = hike.activeDurationSeconds;
      distance = hike.distanceMeters;
      gain = hike.elevGainMeters;
      kcal = hike.caloriesKcal;
    } else {
      seconds = (now ?? DateTime.now()).difference(session.startedAt).inSeconds;
    }
    final p = session.progress;
    final t = session.target;
    return TripHudReadout(
      elapsed: formatElapsed(seconds),
      done: units.distance(
        p != null && hike is! HikeTrackRecording && hike is! HikeTrackPaused
            ? p.distanceAlongMeters
            : distance,
      ),
      toGo: p == null ? null : units.distance(p.distanceToGoMeters),
      gain: units.elevation(gain),
      gainLeft: p?.remainingGainMeters == null
          ? null
          : units.elevation(p!.remainingGainMeters!),
      target: t == null
          ? null
          : '${t.label} · ${units.distance(t.distanceMeters)} · '
                '${PinDirectionsMath.formatBearing(t.bearingDegrees)}',
      calories: kcal == null ? null : '${kcal.round()} kcal',
    );
  }

  static String formatElapsed(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }
}

/// Compact dark HUD shown while a trip / route is being followed.
class TripHud extends StatelessWidget {
  final ActiveTripSession session;
  final HikeTrackState hike;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onRecord;
  final VoidCallback onFinish;

  /// Stop following (only offered when no hike is recording).
  final VoidCallback onEnd;

  /// The close button: shrinks the card into the small top-right pill.
  final VoidCallback onCollapse;

  const TripHud({
    super.key,
    required this.session,
    required this.hike,
    required this.onFinish,
    required this.onEnd,
    required this.onCollapse,
    this.onPause,
    this.onResume,
    this.onRecord,
  });

  @override
  Widget build(BuildContext context) {
    final r = TripHudReadout.from(context.units, session, hike);
    final recording = hike is HikeTrackRecording;
    final paused = hike is HikeTrackPaused;
    const label = TextStyle(color: Colors.white54, fontSize: 10);
    const value = TextStyle(
      color: Colors.white,
      fontSize: 14,
      fontWeight: FontWeight.w700,
    );
    Widget stat(String l, String v, {String? k, String? sub}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l, style: label),
          Text(
            v,
            key: k == null ? null : ValueKey(k),
            style: value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (sub != null)
            Text(
              sub,
              key: k == null ? null : ValueKey('$k-sub'),
              style: const TextStyle(color: Colors.white60, fontSize: 10),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
    return Container(
      key: const ValueKey('trip-hud'),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.tealAccent.withAlpha(90)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                recording ? Icons.fiber_manual_record : Icons.hiking,
                color: recording ? Colors.redAccent : Colors.tealAccent,
                size: 14,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  session.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (recording && onPause != null)
                _icon('hud-pause', Icons.pause, 'Pause', onPause!),
              if (paused && onResume != null)
                _icon('hud-resume', Icons.play_arrow, 'Resume', onResume!),
              if (!recording && !paused && onRecord != null)
                _icon(
                  'hud-record',
                  Icons.fiber_manual_record,
                  'Record hike',
                  onRecord!,
                ),
              if (recording || paused)
                _icon('hud-finish', Icons.flag, 'Finish hike', onFinish)
              else
                _icon('hud-end', Icons.stop, 'Stop following', onEnd),
              _icon('hud-collapse', Icons.close, 'Minimize', onCollapse),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              stat('TIME', r.elapsed, k: 'hud-elapsed'),
              stat('DONE', r.done, k: 'hud-done'),
              if (r.toGo != null) stat('TO GO', r.toGo!, k: 'hud-to-go'),
              stat(
                'GAIN',
                r.gain,
                k: 'hud-gain',
                sub: r.gainLeft == null ? null : '${r.gainLeft} left',
              ),
              if (r.calories != null) stat('CAL', r.calories!, k: 'hud-cal'),
            ],
          ),
          if (r.target != null) ...[
            const SizedBox(height: 2),
            Row(
              children: [
                const Icon(Icons.near_me, color: Colors.tealAccent, size: 14),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    r.target!,
                    key: const ValueKey('hud-target'),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _icon(String key, IconData icon, String tip, VoidCallback onTap) =>
      IconButton(
        key: ValueKey(key),
        tooltip: tip,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        onPressed: onTap,
        icon: Icon(icon, color: Colors.white, size: 20),
      );
}

/// Small top-right pill shown while the big [TripHud] card is closed.
/// Tapping it brings the big card back.
class TripHudPill extends StatelessWidget {
  final ActiveTripSession session;
  final HikeTrackState hike;
  final VoidCallback onTap;

  const TripHudPill({
    super.key,
    required this.session,
    required this.hike,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final r = TripHudReadout.from(context.units, session, hike);
    final recording = hike is HikeTrackRecording;
    final paused = hike is HikeTrackPaused;
    return Material(
      key: const ValueKey('trip-hud-pill'),
      color: paused ? Colors.amber.withAlpha(230) : Colors.teal.withAlpha(230),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                recording
                    ? Icons.fiber_manual_record
                    : paused
                    ? Icons.pause
                    : Icons.route,
                color: recording
                    ? Colors.redAccent
                    : paused
                    ? Colors.black87
                    : Colors.white,
                size: 12,
              ),
              const SizedBox(width: 6),
              Text(
                '${r.done}  •  ${r.elapsed}',
                style: TextStyle(
                  color: paused ? Colors.black87 : Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The minimized HUD: shows [TripHudPill] while a session's big card is
/// closed (nothing otherwise). Lives in the map's top-right column.
class TripHudPillSlot extends StatelessWidget {
  const TripHudPillSlot({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TripSessionCubit, TripSessionState>(
      buildWhen: (a, b) =>
          a.showHudPill != b.showHudPill || a.session != b.session,
      builder: (context, st) {
        final s = st.session;
        if (!st.showHudPill || s == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: BlocBuilder<HikeTrackCubit, HikeTrackState>(
            builder: (context, hs) => TripHudPill(
              session: s,
              hike: hs,
              onTap: context.read<TripSessionCubit>().expandHud,
            ),
          ),
        );
      },
    );
  }
}

/// Shows [child] (the bottom active-route bar) only when neither a trip
/// session's HUD nor a trip preview is up, so there is never a second bar.
class TripRouteBarGate extends StatelessWidget {
  final Widget child;
  const TripRouteBarGate({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final show = context.select<TripSessionCubit, bool>(
      (c) => c.state.showRouteBar,
    );
    return show ? child : const SizedBox.shrink();
  }
}

/// What the trip layer draws below the profile / weather pills: the one
/// yellow "Trip preview · name  Start  ✕" pill (only without an active
/// session), the big HUD card (until it is minimized) and the off-route
/// banner. Place it directly in
/// the map's [Stack].
class TripOverlayLayer extends StatelessWidget {
  /// Distance from the top of the screen (below the status bar and the
  /// profile / weather row).
  final double top;
  final void Function(ActiveTripSession session) onRecord;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onFinish;

  const TripOverlayLayer({
    super.key,
    required this.top,
    required this.onRecord,
    required this.onPause,
    required this.onResume,
    required this.onFinish,
  });

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TripSessionCubit>();
    return BlocBuilder<TripSessionCubit, TripSessionState>(
      buildWhen: (a, b) =>
          a.shownTrip != b.shownTrip ||
          a.session != b.session ||
          a.offRoute != b.offRoute ||
          a.hudCollapsed != b.hudCollapsed,
      builder: (context, st) {
        final s = st.session;
        final trip = st.shownTrip;
        if (!st.showTripPreview && s == null) return const SizedBox.shrink();
        return Positioned(
          top: top,
          left: 12,
          right: 12,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (st.showTripPreview && trip != null)
                Center(
                  child: Material(
                    key: const ValueKey('trip-preview-pill'),
                    color: Colors.black87,
                    shape: const StadiumBorder(
                      side: BorderSide(color: Colors.yellowAccent),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 2, 0, 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Trip preview · ${trip.name}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                          TextButton(
                            key: const ValueKey('trip-preview-start'),
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.tealAccent,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              minimumSize: const Size(0, 30),
                            ),
                            onPressed: () =>
                                cubit.request(TripMapAction.start, trip: trip),
                            child: const Text('Start'),
                          ),
                          IconButton(
                            key: const ValueKey('trip-preview-close'),
                            tooltip: 'Close preview',
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 30,
                              minHeight: 30,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: cubit.hideFromMap,
                            icon: const Icon(
                              Icons.close,
                              color: Colors.white70,
                              size: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (st.showHudCard && s != null)
                BlocBuilder<HikeTrackCubit, HikeTrackState>(
                  builder: (context, hs) => TripHud(
                    session: s,
                    hike: hs,
                    onPause: onPause,
                    onResume: onResume,
                    onRecord: () => onRecord(s),
                    onFinish: onFinish,
                    onEnd: cubit.endSession,
                    onCollapse: cubit.collapseHud,
                  ),
                ),
              if (s != null && st.offRoute.showBanner) ...[
                const SizedBox(height: 6),
                OffRouteBanner(status: st.offRoute, onMute: cubit.muteOffRoute),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Red "62 m off route" banner with a Mute button.
class OffRouteBanner extends StatelessWidget {
  final OffRouteStatus status;
  final VoidCallback onMute;

  const OffRouteBanner({super.key, required this.status, required this.onMute});

  @override
  Widget build(BuildContext context) {
    if (!status.showBanner) return const SizedBox.shrink();
    final units = context.units;
    final meters = status.offRouteMeters ?? 0;
    return Material(
      key: const ValueKey('off-route-banner'),
      color: Colors.red[700],
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
        child: Row(
          children: [
            const Icon(Icons.wrong_location, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${units.distance(meters)} off route',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton.icon(
              key: const ValueKey('off-route-mute'),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              onPressed: onMute,
              icon: const Icon(Icons.notifications_off, size: 18),
              label: const Text('Mute'),
            ),
          ],
        ),
      ),
    );
  }
}
