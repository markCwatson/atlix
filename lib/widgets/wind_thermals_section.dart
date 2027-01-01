import 'package:flutter/material.dart';

/// Shared "Wind & Thermals" controls, reused by the map Layers sheet and the
/// weather sheet so both places offer the animated wind overlay and the
/// thermals layer side by side.
///
/// The widget holds no state of its own beyond what the parent passes in:
/// both entry points read and write the same map-screen state
/// ([windOn] / [thermalsOn] come from it, and the callbacks change it), so a
/// toggle in one place is reflected in the other.
class WindThermalsSection extends StatelessWidget {
  final bool isPro;
  final bool windOn;
  final bool thermalsOn;
  final ValueChanged<bool> onWindChanged;
  final ValueChanged<bool> onThermalsChanged;
  final VoidCallback onUpgrade;

  /// Dark card background (weather sheet) vs. plain (layers sheet).
  final bool card;

  /// Reads the live shared state, so the section reflects changes made
  /// elsewhere (or asynchronously, e.g. wind fetched from the forecast).
  final bool Function()? readWindOn;
  final bool Function()? readThermalsOn;

  const WindThermalsSection({
    super.key,
    required this.isPro,
    required this.windOn,
    required this.thermalsOn,
    required this.onWindChanged,
    required this.onThermalsChanged,
    required this.onUpgrade,
    this.card = false,
    this.readWindOn,
    this.readThermalsOn,
  });

  @override
  Widget build(BuildContext context) {
    if (readWindOn != null || readThermalsOn != null) {
      return _LiveWindThermalsSection(section: this);
    }
    return _build(context, windOn, thermalsOn);
  }
}

class _LiveWindThermalsSection extends StatefulWidget {
  final WindThermalsSection section;
  const _LiveWindThermalsSection({required this.section});

  @override
  State<_LiveWindThermalsSection> createState() =>
      _LiveWindThermalsSectionState();
}

class _LiveWindThermalsSectionState extends State<_LiveWindThermalsSection> {
  Future<void> _refreshLater() async {
    // The map state may update asynchronously (forecast fetch, rebuild).
    for (final ms in [0, 150, 600, 1500, 3000]) {
      await Future<void>.delayed(Duration(milliseconds: ms));
      if (!mounted) return;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.section;
    return s._build(
      context,
      s.readWindOn?.call() ?? s.windOn,
      s.readThermalsOn?.call() ?? s.thermalsOn,
      onChanged: _refreshLater,
    );
  }
}

extension on WindThermalsSection {
  Widget _build(
    BuildContext context,
    bool windOn,
    bool thermalsOn, {
    Future<void> Function()? onChanged,
  }) {

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text(
            'Wind & Thermals',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: _WindThermalsTile(
                key: const ValueKey('wind-thermals-wind'),
                icon: Icons.air,
                color: Colors.lightBlueAccent,
                label: 'Wind Overlay',
                subtitle: 'Animated wind',
                isPro: isPro,
                on: windOn,
                onChanged: (v) {
                  onWindChanged(v);
                  onChanged?.call();
                },
                onUpgrade: onUpgrade,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _WindThermalsTile(
                key: const ValueKey('wind-thermals-thermals'),
                icon: Icons.waves,
                color: Colors.orangeAccent,
                label: 'Thermals',
                subtitle: 'Rising & falling air',
                isPro: isPro,
                on: thermalsOn,
                onChanged: (v) {
                  onThermalsChanged(v);
                  onChanged?.call();
                },
                onUpgrade: onUpgrade,
              ),
            ),
          ],
        ),
      ],
    );
    if (!card) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: content,
      );
    }
    return Material(
      color: Colors.grey[850],
      borderRadius: BorderRadius.circular(12),
      child: Padding(padding: const EdgeInsets.all(12), child: content),
    );
  }
}

class _WindThermalsTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String subtitle;
  final bool isPro;
  final bool on;
  final ValueChanged<bool> onChanged;
  final VoidCallback onUpgrade;

  const _WindThermalsTile({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.subtitle,
    required this.isPro,
    required this.on,
    required this.onChanged,
    required this.onUpgrade,
  });

  @override
  Widget build(BuildContext context) {
    final active = isPro && on;
    return Semantics(
      toggled: active,
      button: true,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: isPro ? () => onChanged(!on) : onUpgrade,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: active
                ? color.withValues(alpha: 0.18)
                : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? color : Colors.white24,
              width: active ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(icon, color: isPro ? color : Colors.white24, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isPro ? Colors.white : Colors.white38,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      active ? 'On' : subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isPro ? Colors.white54 : Colors.white24,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (!isPro)
                const Icon(Icons.lock, color: Colors.white24, size: 16)
              else
                Icon(
                  active ? Icons.check_circle : Icons.circle_outlined,
                  color: active ? color : Colors.white38,
                  size: 18,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
