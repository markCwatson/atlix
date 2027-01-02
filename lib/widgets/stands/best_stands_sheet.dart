import 'package:flutter/material.dart';

import '../../models/location_weather.dart';
import '../../models/poi.dart';
import '../../screens/map/waypoint_editor_sheet.dart' show WaypointGlyph;
import '../../services/stand_wind_service.dart';
import '../../services/hunt_forecast_service.dart';

/// Time slot options in the Best Stands sheet.
enum BestStandsSlot {
  now('Now'),
  plus3h('+3 hrs'),
  tomorrowAm('Tomorrow AM'),
  tomorrowPm('Tomorrow PM');

  final String label;
  const BestStandsSlot(this.label);
}

/// Ranked list of saved hunting stands & blinds rated for current or forecast
/// wind, with one-tap fly-to on the map.
class BestStandsSheet extends StatefulWidget {
  final List<Poi> allPois;
  final double windDirectionDeg;
  final double windSpeedMph;
  final LocationWeather? weather;

  /// False when neither a map wind nor a forecast is available, so "Now"
  /// cannot be rated (instead of rating against a placeholder 0 deg / 0 mph).
  final bool windKnown;
  final bool isPro;
  final bool conesEnabled;
  final VoidCallback onUpgrade;
  final ValueChanged<Poi> onSelectStand;
  final ValueChanged<Poi>? onEditGoodWinds;
  final VoidCallback? onToggleCones;
  final VoidCallback? onManageGroups;
  final DateTime? now;

  const BestStandsSheet({
    super.key,
    required this.allPois,
    required this.windDirectionDeg,
    required this.windSpeedMph,
    required this.isPro,
    required this.onUpgrade,
    required this.onSelectStand,
    this.weather,
    this.windKnown = true,
    this.conesEnabled = false,
    this.onEditGoodWinds,
    this.onToggleCones,
    this.onManageGroups,
    this.now,
  });

  static Future<void> show(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.85,
        ),
        child: builder(ctx),
      ),
    );
  }

  static Color colorForStatus(StandWindStatus status) => switch (status) {
    StandWindStatus.good => const Color(0xFF4CAF50),
    StandWindStatus.marginal => const Color(0xFFFFB74D),
    StandWindStatus.bad => const Color(0xFFEF5350),
    StandWindStatus.unconfigured => const Color(0xFF4FC3F7),
  };

  @override
  State<BestStandsSheet> createState() => _BestStandsSheetState();
}

class _BestStandsSheetState extends State<BestStandsSheet> {
  BestStandsSlot _slot = BestStandsSlot.now;

  ({double dir, double speed, DateTime time, String note}) _windForSlot() {
    // Forecast hours are the location's wall clock; compare against the
    // location's current wall clock, not the device's.
    final deviceNow = widget.now ?? DateTime.now();
    final weather = widget.weather;
    var now = weather == null || widget.now != null
        ? deviceNow
        : deviceNow.toUtc().add(Duration(seconds: weather.utcOffsetSeconds));
    final nowWall = DateTime(
      now.year, now.month, now.day, now.hour, now.minute, now.second,
    );
    now = nowWall;
    if (_slot == BestStandsSlot.now || widget.weather == null) {
      return (
        dir: widget.windDirectionDeg,
        speed: widget.windSpeedMph,
        time: now,
        note: 'Current wind',
      );
    }
    final target = switch (_slot) {
      BestStandsSlot.now => now,
      BestStandsSlot.plus3h => now.add(const Duration(hours: 3)),
      BestStandsSlot.tomorrowAm => DateTime(now.year, now.month, now.day + 1, 7),
      BestStandsSlot.tomorrowPm => DateTime(now.year, now.month, now.day + 1, 16),
    };
    HourlyWeather? closest;
    int bestDiff = 1 << 30;
    for (final h in widget.weather!.hourly) {
      final d = h.time.difference(target).inMinutes.abs();
      if (d < bestDiff) {
        bestDiff = d;
        closest = h;
      }
    }
    if (closest == null) {
      return (
        dir: widget.windDirectionDeg,
        speed: widget.windSpeedMph,
        time: target,
        note: _slot.label,
      );
    }
    return (
      dir: closest.windDirectionDeg,
      speed: closest.windSpeedMph,
      time: closest.time,
      note: _slot.label,
    );
  }

  @override
  Widget build(BuildContext context) {
    final w = _windForSlot();
    final windUnavailable = !widget.windKnown && (_slot == BestStandsSlot.now || widget.weather == null);
    final summaries = StandWindService.rankStands(
      allPois: widget.allPois,
      windDirectionDeg: w.dir,
      windSpeedMph: w.speed,
      weather: widget.weather,
      atTime: w.time,
    );
    final fromLabel = StandWindService.compassForDeg(w.dir);
    final toLabel = StandWindService.compassForDeg((w.dir + 180) % 360);
    final goodCount = summaries
        .where((s) => s.currentRating.status == StandWindStatus.good)
        .length;
    HuntForecastDay? huntOf(HuntSpecies sp) {
      for (final s in summaries) {
        final h = s.huntForecast;
        if (h != null && h.species == sp) return h;
      }
      return null;
    }

    final deerHunt = huntOf(HuntSpecies.deer);
    final coyoteHunt = huntOf(HuntSpecies.coyote);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.explore, color: Colors.orangeAccent, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Best Stands Now',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (widget.onManageGroups != null)
                  TextButton.icon(
                    key: const ValueKey('best-stands-groups-btn'),
                    onPressed: widget.onManageGroups,
                    icon: const Icon(Icons.workspaces_outline, size: 16),
                    label: const Text('Groups'),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.orangeAccent,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                if (widget.onToggleCones != null)
                  TextButton.icon(
                    key: const ValueKey('best-stands-toggle-cones'),
                    onPressed: widget.onToggleCones,
                    icon: Icon(
                      widget.conesEnabled ? Icons.visibility : Icons.visibility_off,
                      size: 16,
                    ),
                    label: Text(widget.conesEnabled ? 'Cones On' : 'Show Cones'),
                    style: TextButton.styleFrom(
                      foregroundColor: widget.conesEnabled
                          ? const Color(0xFF4CAF50)
                          : Colors.orangeAccent,
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white54),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.grey[850],
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  const Icon(Icons.air, color: Colors.orangeAccent, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      windUnavailable
                          ? 'Wind unavailable. Turn on wind in Weather or connect to load the forecast.'
                          : 'Wind $fromLabel ${w.speed.round()} mph · Scent drifting $toLabel',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  for (final hunt in [?deerHunt, ?coyoteHunt])
                    Container(
                      margin: const EdgeInsets.only(left: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.orangeAccent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${hunt.species.label} ${hunt.overallScore}',
                        style: const TextStyle(
                          color: Colors.orangeAccent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final slot in BestStandsSlot.values) ...[
                    _slotChip(slot),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (summaries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Column(
                  children: const [
                    Icon(Icons.forest_outlined, color: Colors.white38, size: 40),
                    SizedBox(height: 10),
                    Text(
                      'No stands or blinds saved yet',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Drop a Tree Stand, Ladder Stand, Blind, Prepped Tree, or Coyote Stand pin on the map and pick its good wind directions.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ],
                ),
              )
            else if (windUnavailable)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Stands can be rated once the wind is known.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54, fontSize: 13),
                ),
              )
            else ...
              [
                Text(
                  '$goodCount of ${summaries.length} stand${summaries.length == 1 ? '' : 's'} good for ${w.note.toLowerCase()}',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: summaries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _standTile(summaries[i]),
                  ),
                ),
              ],
          ],
        ),
      ),
    );
  }

  Widget _slotChip(BestStandsSlot slot) {
    final locked = slot != BestStandsSlot.now && !widget.isPro;
    final selected = _slot == slot;
    return ChoiceChip(
      key: ValueKey('best-stands-slot-${slot.name}'),
      selected: selected,
      onSelected: (_) {
        if (locked) {
          widget.onUpgrade();
          return;
        }
        setState(() => _slot = slot);
      },
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (locked) ...[
            const Icon(Icons.lock_outline, size: 13, color: Colors.white54),
            const SizedBox(width: 4),
          ],
          Text(slot.label),
        ],
      ),
      selectedColor: Colors.orangeAccent.withValues(alpha: 0.25),
      backgroundColor: Colors.grey[850],
      labelStyle: TextStyle(
        color: selected ? Colors.orangeAccent : Colors.white70,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(
        color: selected ? Colors.orangeAccent : Colors.white12,
      ),
      visualDensity: VisualDensity.compact,
    );
  }

  Widget _standTile(StandForecastSummary s) {
    final status = s.currentRating.status;
    final color = BestStandsSheet.colorForStatus(status);
    final stand = s.stand;
    final goodWinds = StandWindService.normalizeGoodWinds(stand.goodWinds);

    return InkWell(
      key: ValueKey('best-stand-tile-${stand.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () {
        Navigator.of(context).pop();
        widget.onSelectStand(stand);
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.grey[850],
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.2),
                border: Border.all(color: color),
              ),
              child: WaypointGlyph(
                type: stand.waypointType,
                size: 20,
                color: color,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          stand.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: color.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          status.label,
                          style: TextStyle(
                            color: color,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    s.currentRating.reason,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (goodWinds.isNotEmpty)
                        Text(
                          'Good: ${goodWinds.join(', ')}',
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 11,
                          ),
                        ),
                      if (s.windowHours > 0 && goodWinds.isNotEmpty)
                        Text(
                          'Good ${s.goodHoursInWindow}/${s.windowHours}h ahead',
                          style: TextStyle(
                            color: s.goodHoursInWindow > 0
                                ? const Color(0xFF81C784)
                                : Colors.white38,
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (status == StandWindStatus.unconfigured &&
                widget.onEditGoodWinds != null)
              IconButton(
                tooltip: 'Set good winds',
                icon: const Icon(Icons.tune, color: Colors.orangeAccent, size: 20),
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onEditGoodWinds!(stand);
                },
              ),
          ],
        ),
      ),
    );
  }
}
