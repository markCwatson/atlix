import 'package:flutter/material.dart';

import '../../services/stand_wind_service.dart';

/// 8-point compass chip picker for choosing a stand/blind's good wind
/// directions (meteorological wind FROM).
class GoodWindPicker extends StatelessWidget {
  final List<String> selected;
  final ValueChanged<List<String>> onChanged;

  const GoodWindPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  void _toggle(String dir) {
    final set = {...selected};
    if (set.contains(dir)) {
      set.remove(dir);
    } else {
      set.add(dir);
    }
    onChanged(StandWindService.normalizeGoodWinds(set));
  }

  @override
  Widget build(BuildContext context) {
    final active = selected.toSet();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.air, color: Colors.orangeAccent, size: 16),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'Good Wind Directions (wind FROM)',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (active.isNotEmpty)
              TextButton(
                onPressed: () => onChanged(const []),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'Clear',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          'Pick winds safe to hunt this stand. Scent blows the opposite way.',
          style: TextStyle(color: Colors.white54, fontSize: 11.5),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final dir in StandWindService.compassDirections)
              FilterChip(
                key: ValueKey('good-wind-$dir'),
                label: Text(dir),
                selected: active.contains(dir),
                onSelected: (_) => _toggle(dir),
                selectedColor: const Color(0xFF2E7D32),
                backgroundColor: const Color(0xFF2C2C2E),
                checkmarkColor: Colors.white,
                labelStyle: TextStyle(
                  color: active.contains(dir) ? Colors.white : Colors.white70,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
                side: BorderSide(
                  color: active.contains(dir)
                      ? const Color(0xFF66BB6A)
                      : Colors.white12,
                ),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
      ],
    );
  }
}
