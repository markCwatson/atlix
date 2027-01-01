import 'package:flutter/material.dart';

import '../../services/solunar_service.dart';

/// Solunar times for the weather sheet: major periods (moon overhead or
/// underfoot), minor periods (moonrise and moonset), a 1-4 star day rating
/// from the moon phase, legal hunting hours and a 7-day outlook.
///
/// Computed on the phone, so it works offline. Today is free; later days
/// in the outlook are Pro, like the forecast day tabs.
class SolunarSection extends StatefulWidget {
  final double latitude;
  final double longitude;

  /// "Now" as a UTC instant.
  final DateTime nowUtc;

  /// UTC offset of the location, if known. Null uses the phone's zone.
  final Duration? utcOffset;

  final bool isPro;
  final VoidCallback onUpgrade;

  const SolunarSection({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.nowUtc,
    required this.isPro,
    required this.onUpgrade,
    this.utcOffset,
  });

  @override
  State<SolunarSection> createState() => _SolunarSectionState();
}

class _SolunarSectionState extends State<SolunarSection> {
  int _selected = 0;
  List<SolunarDay>? _days;
  String? _key;

  Duration get _offset =>
      widget.utcOffset ?? widget.nowUtc.toLocal().timeZoneOffset;

  List<SolunarDay> _load() {
    final offset = _offset;
    final local = widget.nowUtc.toUtc().add(offset);
    final key = '${widget.latitude},${widget.longitude},$offset,'
        '${local.year}-${local.month}-${local.day}';
    if (_days == null || _key != key) {
      _days = SolunarService.outlook(
        firstDay: DateTime(local.year, local.month, local.day),
        lat: widget.latitude,
        lon: widget.longitude,
        utcOffset: offset,
      );
      _key = key;
    }
    return _days!;
  }

  String _time(BuildContext context, DateTime? utc, SolunarDay day) {
    if (utc == null) return '—';
    final t = day.toLocal(utc);
    return MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay(hour: t.hour, minute: t.minute),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
  }

  String _range(BuildContext context, DateTime a, DateTime b, SolunarDay d) =>
      '${_time(context, a, d)} – ${_time(context, b, d)}';

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _dayLabel(int i, SolunarDay d) {
    if (i == 0) return 'Today';
    if (i == 1) return 'Tomorrow';
    return '${_weekdays[d.date.weekday - 1]} ${_months[d.date.month - 1]} ${d.date.day}';
  }

  Widget _stars(int n, {double size = 16, Key? key}) => Row(
    key: key,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 1; i <= 4; i++)
        Icon(
          i <= n ? Icons.star_rounded : Icons.star_outline_rounded,
          size: size,
          color: i <= n ? Colors.amber : Colors.white30,
        ),
    ],
  );

  BoxDecoration _card() => BoxDecoration(
    color: Colors.grey[850],
    borderRadius: BorderRadius.circular(12),
  );

  @override
  Widget build(BuildContext context) {
    final days = _load();
    final selected = _selected.clamp(0, days.length - 1);
    final day = days[selected];
    final now = widget.nowUtc.toUtc();

    return Column(
      key: const ValueKey('solunar-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.nightlight_round, color: Colors.amber, size: 20),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Solunar Times',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            _stars(day.stars, key: const ValueKey('solunar-stars')),
            const SizedBox(width: 6),
            Text(
              day.ratingLabel,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < days.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _dayChip(i, days[i], selected == i),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: _card(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${_dayLabel(selected, day)} · ${day.moon.phaseName} · '
                '${day.moon.illuminationPercent}% lit',
                key: const ValueKey('solunar-day-title'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              if (day.periods.isEmpty)
                const Text(
                  'No solunar periods fall on this day.',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              for (final p in day.periods) _periodRow(context, p, day, now),
              const Divider(color: Colors.white12, height: 18),
              _infoRow(
                Icons.brightness_3,
                'Moon',
                [
                  if (day.moonrises.isNotEmpty)
                    'Rise ${day.moonrises.map((t) => _time(context, t, day)).join(', ')}',
                  if (day.moonsets.isNotEmpty)
                    'Set ${day.moonsets.map((t) => _time(context, t, day)).join(', ')}',
                  if (day.moonTransits.isNotEmpty)
                    'Overhead ${day.moonTransits.map((t) => _time(context, t, day)).join(', ')}',
                ].join(' · ').ifEmpty('No moonrise or moonset this day'),
                key: const ValueKey('solunar-moon'),
              ),
              const SizedBox(height: 6),
              _infoRow(
                Icons.schedule,
                'Legal hunting hours',
                day.legalStart != null && day.legalEnd != null
                    ? _range(context, day.legalStart!, day.legalEnd!, day)
                    : (day.sun.polar != null ? 'Sun up or down all day' : '—'),
                key: const ValueKey('solunar-legal'),
              ),
              const SizedBox(height: 2),
              const Padding(
                padding: EdgeInsets.only(left: 24),
                child: Text(
                  '30 min before sunrise to 30 min after sunset. A general guide only; legal hours vary by province and state.',
                  style: TextStyle(color: Colors.white38, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _outlook(days),
        const SizedBox(height: 6),
        const Text(
          '★ marks periods near sunrise or sunset. Major periods last about 2 hours around the moon overhead or underfoot; minor periods about 1 hour around moonrise or moonset. Solunar theory is popular but not proven.',
          style: TextStyle(color: Colors.white38, fontSize: 11),
        ),
      ],
    );
  }

  Widget _dayChip(int i, SolunarDay d, bool selected) {
    final locked = i > 0 && !widget.isPro;
    return GestureDetector(
      key: ValueKey('solunar-day-$i'),
      onTap: () {
        if (locked) {
          widget.onUpgrade();
          return;
        }
        setState(() => _selected = i);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? Colors.orangeAccent : Colors.grey[850],
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _dayLabel(i, d),
              style: TextStyle(
                color: selected ? Colors.black : Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (locked) ...[
              const SizedBox(width: 4),
              Icon(
                Icons.lock_outline,
                size: 12,
                color: selected ? Colors.black54 : Colors.white38,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _periodRow(
    BuildContext context,
    SolunarPeriod p,
    SolunarDay day,
    DateTime now,
  ) {
    final major = p.kind == SolunarKind.major;
    final active = p.contains(now);
    final color = major ? Colors.orangeAccent : Colors.lightBlueAccent;
    return Container(
      key: ValueKey('solunar-period-${p.cause.name}-${p.center.millisecondsSinceEpoch}'),
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: active ? color.withValues(alpha: 0.14) : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            padding: const EdgeInsets.symmetric(vertical: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              major ? 'Major' : 'Minor',
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _range(context, p.start, p.end, day),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  '${p.cause.label}${active ? ' · happening now' : ''}',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
          ),
          if (p.nearSunEvent)
            const Tooltip(
              message: 'Near sunrise or sunset',
              child: Icon(
                Icons.star_rounded,
                key: ValueKey('solunar-prime-star'),
                color: Colors.amber,
                size: 18,
              ),
            ),
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String label, String value, {Key? key}) =>
      Row(
        key: key,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Colors.white54, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$label: ',
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  TextSpan(
                    text: value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );

  Widget _outlook(List<SolunarDay> days) => Container(
    key: const ValueKey('solunar-outlook'),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    decoration: _card(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 4),
          child: Text(
            '7-day outlook',
            style: TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ),
        Row(
          children: [
            for (var i = 0; i < days.length; i++)
              Expanded(
                child: GestureDetector(
                  key: ValueKey('solunar-outlook-$i'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i > 0 && !widget.isPro) {
                      widget.onUpgrade();
                      return;
                    }
                    setState(() => _selected = i);
                  },
                  child: Column(
                    children: [
                      Text(
                        i == 0 ? 'Today' : _weekdays[days[i].date.weekday - 1],
                        style: TextStyle(
                          color: i == _selected
                              ? Colors.orangeAccent
                              : Colors.white54,
                          fontSize: 10,
                        ),
                      ),
                      const SizedBox(height: 2),
                      if (i > 0 && !widget.isPro)
                        const Icon(
                          Icons.lock_outline,
                          size: 14,
                          color: Colors.white38,
                        )
                      else
                        Text(
                          '★' * days[i].stars,
                          style: const TextStyle(
                            color: Colors.amber,
                            fontSize: 9,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    ),
  );
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}
