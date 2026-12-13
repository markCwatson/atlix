import 'package:flutter/material.dart';

import '../data/field_manual_guides.dart';
import '../models/field_manual.dart';

/// One Field Manual guide: diagram, active region/season notes, steps,
/// materials and the "Avoid These Mistakes" box.
class FieldManualDetailScreen extends StatelessWidget {
  final FieldGuide guide;
  final Bioregion bioregion;
  final Season season;
  final VoidCallback? onOpenPlantId;

  const FieldManualDetailScreen({
    super.key,
    required this.guide,
    required this.bioregion,
    required this.season,
    this.onOpenPlantId,
  });

  void _openFullScreen(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(guide.title),
          ),
          body: InteractiveViewer(
            maxScale: 5,
            child: Center(
              child: Image.asset(
                guide.imageAsset,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final regionNote = guide.regionNotes[bioregion];
    final seasonNote = guide.seasonNotes[season];
    final otherRegions = guide.regionNotes.entries
        .where((e) => e.key != bioregion)
        .toList();
    final otherSeasons = guide.seasonNotes.entries
        .where((e) => e.key != season)
        .toList();
    final isForaging = guide.id == 'foraging_edible_plants';
    final plants = isForaging
        ? plantsFor(kEdiblePlants, bioregion, season)
        : const <EdiblePlant>[];

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.grey[900],
        foregroundColor: Colors.white,
        title: Text(guide.title),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        children: [
          GestureDetector(
            key: const ValueKey('guide-diagram'),
            onTap: () => _openFullScreen(context),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: InteractiveViewer(
                maxScale: 4,
                child: Image.asset(
                  guide.imageAsset,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      Container(height: 200, color: Colors.grey[850]),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Pinch to zoom · tap for full screen',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            guide.subtitle,
            style: const TextStyle(color: Colors.white70, fontSize: 15),
          ),
          const SizedBox(height: 12),
          if (regionNote != null || seasonNote != null)
            Container(
              key: const ValueKey('active-context-box'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.teal.withValues(alpha: 0.15),
                border: Border.all(
                  color: Colors.tealAccent.withValues(alpha: 0.5),
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${bioregion.shortLabel} · ${season.label}',
                    style: const TextStyle(
                      color: Colors.tealAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (regionNote != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      regionNote,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                  if (seasonNote != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      seasonNote,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 16),
          const _Heading('Steps'),
          for (var i = 0; i < guide.steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: const Color(0xFF1F2A55),
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      guide.steps[i],
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey('avoid-mistakes'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.15),
              border: Border.all(color: Colors.amberAccent),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.amberAccent,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'Avoid These Mistakes',
                      style: TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                for (final m in guide.mistakes)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '✕  $m',
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
          if (isForaging) ...[
            const SizedBox(height: 16),
            if (onOpenPlantId != null)
              FilledButton.icon(
                key: const ValueKey('open-plant-id'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.green[700],
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: onOpenPlantId,
                icon: const Icon(Icons.eco),
                label: const Text('Identify a Plant with Atlix Plant ID'),
              ),
            const SizedBox(height: 12),
            _Heading('Edibles · ${bioregion.shortLabel} · ${season.label}'),
            if (plants.isEmpty)
              const Text(
                'No high-confidence edibles listed for this region and season — focus on shelter, water and fire.',
                style: TextStyle(color: Colors.white70),
              ),
            for (final p in plants)
              Card(
                key: ValueKey('plant-${p.name}'),
                color: Colors.grey[900],
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: const TextStyle(
                          color: Colors.lightGreenAccent,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Eat: ${p.parts}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      Text(
                        'Prep: ${p.prep}',
                        style: const TextStyle(color: Colors.white70),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '⚠ ${p.lookAlike}',
                        style: const TextStyle(color: Colors.amberAccent),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            const _Heading('Deadly look-alikes'),
            for (final d in kDeadlyLookAlikes)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '☠  $d',
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ),
          ],
          if (guide.naturalMaterials.isNotEmpty ||
              guide.packItems.isNotEmpty) ...[
            const SizedBox(height: 16),
            const _Heading('Materials & Gear'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in guide.naturalMaterials)
                  Chip(
                    avatar: const Icon(
                      Icons.forest,
                      size: 16,
                      color: Colors.lightGreenAccent,
                    ),
                    label: Text(m),
                    backgroundColor: Colors.grey[850],
                    labelStyle: const TextStyle(color: Colors.white),
                  ),
                for (final m in guide.packItems)
                  Chip(
                    avatar: const Icon(
                      Icons.backpack,
                      size: 16,
                      color: Colors.amberAccent,
                    ),
                    label: Text(m),
                    backgroundColor: Colors.grey[850],
                    labelStyle: const TextStyle(color: Colors.white),
                  ),
              ],
            ),
          ],
          if (otherRegions.isNotEmpty || otherSeasons.isNotEmpty) ...[
            const SizedBox(height: 8),
            Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: const ValueKey('other-notes'),
                tilePadding: EdgeInsets.zero,
                iconColor: Colors.white54,
                collapsedIconColor: Colors.white54,
                title: const Text(
                  'Other regions & seasons',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                children: [
                  for (final e in otherRegions)
                    _NoteRow(label: e.key.label, text: e.value),
                  for (final e in otherSeasons)
                    _NoteRow(label: e.key.label, text: e.value),
                ],
              ),
            ),
          ],
          if (guide.source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Source: ${guide.source}',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 17,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

class _NoteRow extends StatelessWidget {
  final String label;
  final String text;
  const _NoteRow({required this.label, required this.text});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.tealAccent,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(text, style: const TextStyle(color: Colors.white70)),
      ],
    ),
  );
}
