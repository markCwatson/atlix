import 'package:flutter/material.dart';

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

  const TripHudReadout({
    required this.elapsed,
    required this.done,
    required this.gain,
    this.toGo,
    this.gainLeft,
    this.target,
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
    if (hike is HikeTrackRecording) {
      seconds = hike.activeDurationSeconds;
      distance = hike.distanceMeters;
      gain = hike.elevGainMeters;
    } else if (hike is HikeTrackPaused) {
      seconds = hike.activeDurationSeconds;
      distance = hike.distanceMeters;
      gain = hike.elevGainMeters;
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
  final VoidCallback onEnd;

  const TripHud({
    super.key,
    required this.session,
    required this.hike,
    required this.onFinish,
    required this.onEnd,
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
    Widget stat(String l, String v, [String? k]) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l, style: label),
          Text(v, key: k == null ? null : ValueKey(k), style: value),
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
                _icon('hud-finish', Icons.flag, 'Finish hike', onFinish),
              _icon('hud-end', Icons.close, 'End follow', onEnd),
            ],
          ),
          Row(
            children: [
              stat('TIME', r.elapsed, 'hud-elapsed'),
              stat('DONE', r.done, 'hud-done'),
              if (r.toGo != null) stat('TO GO', r.toGo!, 'hud-to-go'),
              stat(
                'GAIN',
                r.gainLeft == null ? r.gain : '${r.gain} (${r.gainLeft} left)',
                'hud-gain',
              ),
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
