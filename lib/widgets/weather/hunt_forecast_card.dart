import 'package:flutter/material.dart';

import '../../services/hunt_forecast_service.dart';

/// Compact, transparent Hunt / Deer-Movement Forecast card for
/// [LocationWeatherSheet] (and reusable per stand).
class HuntForecastCard extends StatefulWidget {
  final HuntForecastDay forecast;
  final HuntPeriod? initialPeriod;

  /// When set, shows a Deer/Coyote toggle; called with the new choice.
  final ValueChanged<HuntSpecies>? onSpeciesChanged;

  const HuntForecastCard({
    super.key,
    required this.forecast,
    this.initialPeriod,
    this.onSpeciesChanged,
  });

  @override
  State<HuntForecastCard> createState() => _HuntForecastCardState();
}

class _HuntForecastCardState extends State<HuntForecastCard> {
  late HuntPeriod _selectedPeriod =
      widget.initialPeriod ?? widget.forecast.bestPeriod;
  bool _expanded = false;

  @override
  void didUpdateWidget(covariant HuntForecastCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.forecast.dateKey != widget.forecast.dateKey) {
      _selectedPeriod = widget.initialPeriod ?? widget.forecast.bestPeriod;
    }
  }

  static Color colorForRating(HuntRating rating) => switch (rating) {
    HuntRating.prime => const Color(0xFF4CAF50),
    HuntRating.great => const Color(0xFF8BC34A),
    HuntRating.good => Colors.orangeAccent,
    HuntRating.fair => const Color(0xFFFFB74D),
    HuntRating.poor => Colors.white54,
  };

  String _formatTime(BuildContext context, DateTime? time) {
    if (time == null) return '—';
    final use24h = MediaQuery.alwaysUse24HourFormatOf(context);
    final mm = time.minute.toString().padLeft(2, '0');
    if (use24h) return '${time.hour.toString().padLeft(2, '0')}:$mm';
    final h12 = time.hour == 0 ? 12 : (time.hour > 12 ? time.hour - 12 : time.hour);
    return '$h12:$mm ${time.hour < 12 ? 'AM' : 'PM'}';
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.forecast;
    final active = f.forecastFor(_selectedPeriod);
    final overallColor = colorForRating(f.rating);

    return Container(
      key: const ValueKey('hunt-forecast-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey[850],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: overallColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.track_changes, color: overallColor, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  f.species == HuntSpecies.coyote
                      ? 'Coyote Hunt Forecast'
                      : 'Deer Movement Forecast',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                key: const ValueKey('hunt-forecast-overall-badge'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: overallColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: overallColor.withValues(alpha: 0.6)),
                ),
                child: Text(
                  '${f.overallScore} · ${f.rating.label}',
                  style: TextStyle(
                    color: overallColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (widget.onSpeciesChanged != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                for (final sp in HuntSpecies.values) ...[
                  if (sp != HuntSpecies.deer) const SizedBox(width: 6),
                  ChoiceChip(
                    key: ValueKey('hunt-species-${sp.name}'),
                    label: Text(sp.label),
                    selected: f.species == sp,
                    onSelected: (_) => widget.onSpeciesChanged!(sp),
                    visualDensity: VisualDensity.compact,
                    selectedColor: Colors.orangeAccent.withValues(alpha: 0.3),
                    labelStyle: TextStyle(
                      color: f.species == sp ? Colors.orangeAccent : Colors.white70,
                      fontSize: 12,
                    ),
                    backgroundColor: Colors.grey[800],
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              for (final period in HuntPeriod.values) ...[
                if (period != HuntPeriod.morning) const SizedBox(width: 6),
                Expanded(child: _periodChip(f.forecastFor(period))),
              ],
            ],
          ),
          const SizedBox(height: 10),
          _moonRow(context, f.moon),
          const SizedBox(height: 6),
          InkWell(
            key: const ValueKey('hunt-forecast-toggle-factors'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Text(
                    _expanded
                        ? 'Hide ${active.period.label.toLowerCase()} score breakdown'
                        : 'Why ${active.period.label.toLowerCase()} is ${active.score}/100 (${active.rating.label})',
                    style: const TextStyle(
                      color: Colors.orangeAccent,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    color: Colors.orangeAccent,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(color: Colors.white12, height: 14),
            Text(
              '${active.period.label} window (${active.windowLabel}) — ${active.score}/100',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (final factor in active.factors) _factorRow(factor),
            const SizedBox(height: 6),
            Text(
              f.species == HuntSpecies.coyote
                  ? HuntForecastService.coyoteDisclaimer
                  : HuntForecastService.disclaimer,
              style: TextStyle(
                color: Colors.white38,
                fontSize: 11,
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _periodChip(HuntPeriodForecast p) {
    final selected = p.period == _selectedPeriod;
    final color = colorForRating(p.rating);
    return InkWell(
      key: ValueKey('hunt-period-${p.period.name}'),
      borderRadius: BorderRadius.circular(10),
      onTap: () => setState(() => _selectedPeriod = p.period),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? color.withValues(alpha: 0.18) : Colors.grey[900],
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? color : Colors.white12,
            width: selected ? 1.2 : 1,
          ),
        ),
        child: Column(
          children: [
            Text(
              p.period.label,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white60,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${p.score}',
              style: TextStyle(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              p.rating.label,
              style: const TextStyle(color: Colors.white54, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  Widget _moonRow(BuildContext context, MoonDaySummary moon) {
    final rise = _formatTime(context, moon.moonrise);
    final set = _formatTime(context, moon.moonset);
    return Row(
      children: [
        const Icon(Icons.brightness_3, color: Colors.amberAccent, size: 15),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '${moon.phase.label} (${moon.illuminationPercent}%) · Rise $rise · Set $set',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 11.5),
          ),
        ),
      ],
    );
  }

  Widget _factorRow(HuntFactor factor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  factor.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '+${factor.points}/${factor.maxPoints}',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: factor.fraction,
              minHeight: 4,
              backgroundColor: Colors.white12,
              valueColor: const AlwaysStoppedAnimation<Color>(
                Colors.orangeAccent,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            '${factor.reading} — ${factor.explanation}',
            style: const TextStyle(
              color: Colors.white60,
              fontSize: 11,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
