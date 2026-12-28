import 'package:flutter/material.dart';

import '../data/field_manual_guides.dart';
import '../models/field_manual.dart';
import 'field_manual_detail_screen.dart';

IconData fieldCategoryIcon(FieldCategory c) => switch (c) {
  FieldCategory.priorities => Icons.medical_services_outlined,
  FieldCategory.shelter => Icons.cabin,
  FieldCategory.fire => Icons.local_fire_department,
  FieldCategory.water => Icons.water_drop_outlined,
  FieldCategory.knots => Icons.cable,
  FieldCategory.navigation => Icons.explore_outlined,
  FieldCategory.hazards => Icons.warning_amber_rounded,
  FieldCategory.fishing => Icons.phishing,
  FieldCategory.game => Icons.outdoor_grill,
  FieldCategory.sanitation => Icons.wc,
};

Color fieldCategoryColor(FieldCategory c) => switch (c) {
  FieldCategory.priorities => Colors.redAccent,
  FieldCategory.shelter => Colors.brown.shade300,
  FieldCategory.fire => Colors.deepOrangeAccent,
  FieldCategory.water => Colors.lightBlueAccent,
  FieldCategory.knots => Colors.amberAccent,
  FieldCategory.navigation => Colors.tealAccent,
  FieldCategory.hazards => Colors.lightGreenAccent,
  FieldCategory.fishing => Colors.cyanAccent,
  FieldCategory.game => Colors.orangeAccent,
  FieldCategory.sanitation => Colors.purpleAccent,
};

/// Offline Woodsman / Survival Field Manual home.
class FieldManualScreen extends StatefulWidget {
  /// Current GPS (or map centre) used to auto-detect the bioregion.
  final double? latitude;
  final double? longitude;

  /// Override "now" (tests).
  final DateTime? now;

  /// Opens Atlix Plant ID; the button is hidden when null.
  final VoidCallback? onOpenPlantId;

  final List<FieldGuide> guides;

  const FieldManualScreen({
    super.key,
    this.latitude,
    this.longitude,
    this.now,
    this.onOpenPlantId,
    this.guides = kFieldGuides,
  });

  @override
  State<FieldManualScreen> createState() => _FieldManualScreenState();
}

class _FieldManualScreenState extends State<FieldManualScreen> {
  late FieldContext _detected;
  late Bioregion _bioregion;
  late Season _season;
  String _query = '';
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _detected = FieldContext.detect(
      lat: widget.latitude,
      lon: widget.longitude,
      now: widget.now,
    );
    _bioregion = _detected.bioregion;
    _season = _detected.season;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String get _regionChipLabel {
    final code = _detected.regionCode;
    if (code != null && _bioregion == _detected.bioregion) {
      return '${_bioregion.shortLabel} ($code)';
    }
    return _bioregion.shortLabel;
  }

  void _open(FieldGuide g) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FieldManualDetailScreen(
          guide: g,
          bioregion: _bioregion,
          season: _season,
          onOpenPlantId: widget.onOpenPlantId,
        ),
      ),
    );
  }

  Future<void> _pickBioregion() async {
    final picked = await showModalBottomSheet<Bioregion>(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Bioregion',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              for (final b in Bioregion.values)
                ListTile(
                  key: ValueKey('bioregion-${b.id}'),
                  leading: Icon(
                    b == _bioregion
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: Colors.tealAccent,
                  ),
                  title: Text(
                    b.label,
                    style: const TextStyle(color: Colors.white),
                  ),
                  subtitle: Text(
                    kRegionBioregion.entries
                        .where((e) => e.value == b && e.key != 'DC')
                        .map((e) => e.key)
                        .join(' · '),
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  trailing: b == _detected.bioregion && _detected.detected
                      ? const Icon(
                          Icons.my_location,
                          color: Colors.white54,
                          size: 18,
                        )
                      : null,
                  onTap: () => Navigator.pop(ctx, b),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null) setState(() => _bioregion = picked);
  }

  Future<void> _pickSeason() async {
    final picked = await showModalBottomSheet<Season>(
      context: context,
      backgroundColor: Colors.grey[900],
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Season',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            for (final s in Season.values)
              ListTile(
                key: ValueKey('season-${s.name}'),
                leading: Icon(
                  s == _season
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: Colors.amberAccent,
                ),
                title: Text(
                  s.label,
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () => Navigator.pop(ctx, s),
              ),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _season = picked);
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.trim().isNotEmpty;
    final results = searching
        ? rankGuides(
            widget.guides.where((g) => g.matches(_query)).toList(),
            _bioregion,
            _season,
          )
        : const <FieldGuide>[];
    final recommended = recommendedGuides(widget.guides, _bioregion, _season);
    final subNote = _detected.regionCode == null
        ? null
        : kSubRegionNotes[_detected.regionCode];

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.grey[900],
        foregroundColor: Colors.white,
        title: const Text('Field Manual'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
        children: [
          TextField(
            key: const ValueKey('field-manual-search'),
            controller: _searchCtrl,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Search shelter, fire, water, plants…',
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              suffixIcon: searching
                  ? IconButton(
                      icon: const Icon(Icons.close, color: Colors.white54),
                      onPressed: () => setState(() {
                        _searchCtrl.clear();
                        _query = '';
                      }),
                    )
                  : null,
              filled: true,
              fillColor: Colors.grey[850],
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SelectorChip(
                  key: const ValueKey('bioregion-chip'),
                  icon: _detected.detected && _bioregion == _detected.bioregion
                      ? Icons.my_location
                      : Icons.public,
                  color: Colors.tealAccent,
                  label: _regionChipLabel,
                  onTap: _pickBioregion,
                ),
              ),
              const SizedBox(width: 8),
              _SelectorChip(
                key: const ValueKey('season-chip'),
                icon: Icons.calendar_month,
                color: Colors.amberAccent,
                label: _season.label,
                onTap: _pickSeason,
              ),
            ],
          ),
          if (subNote != null && _bioregion == _detected.bioregion) ...[
            const SizedBox(height: 6),
            Text(
              subNote,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
          if (!_detected.detected) ...[
            const SizedBox(height: 6),
            const Text(
              'No location fix — pick your bioregion above.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
          const SizedBox(height: 16),
          if (searching) ...[
            Text(
              '${results.length} result${results.length == 1 ? '' : 's'}',
              style: const TextStyle(color: Colors.white54),
            ),
            const SizedBox(height: 8),
            for (final g in results)
              _GuideTile(guide: g, onTap: () => _open(g)),
            if (results.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    'No guides match.',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              ),
          ] else ...[
            Text(
              'Recommended now · ${_bioregion.shortLabel} · ${_season.label}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 150,
              child: ListView.separated(
                key: const ValueKey('recommended-strip'),
                scrollDirection: Axis.horizontal,
                itemCount: recommended.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => _RecommendedCard(
                  guide: recommended[i],
                  onTap: () => _open(recommended[i]),
                ),
              ),
            ),
            const SizedBox(height: 16),
            for (final c in FieldCategory.values) _categorySection(c),
            const SizedBox(height: 16),
            const Text(
              'Guidance is general education based on US Army FM 21-76 / TC 3-21.76, NOLS and SAR protocols. It is not a substitute for training. In an emergency call 911 or use your satellite SOS.',
              style: TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _categorySection(FieldCategory c) {
    final guides = rankGuides(
      widget.guides.where((g) => g.category == c).toList(),
      _bioregion,
      _season,
    );
    return Card(
      color: Colors.grey[900],
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: ValueKey('category-${c.name}'),
          iconColor: Colors.white54,
          collapsedIconColor: Colors.white54,
          leading: Icon(fieldCategoryIcon(c), color: fieldCategoryColor(c)),
          title: Text(
            c.label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            '${guides.length} guides',
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          children: [
            for (final g in guides)
              _GuideTile(
                guide: g,
                onTap: () => _open(g),
                dim: !(g.appliesTo(_bioregion) && g.appliesIn(_season)),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectorChip extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;
  const _SelectorChip({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.grey[850],
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(Icons.arrow_drop_down, color: Colors.white54),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecommendedCard extends StatelessWidget {
  final FieldGuide guide;
  final VoidCallback onTap;
  const _RecommendedCard({required this.guide, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: ValueKey('recommended-${guide.id}'),
      onTap: onTap,
      child: Container(
        width: 140,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.grey[900],
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Image.asset(
                guide.imageAsset,
                width: 140,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Container(
                  color: Colors.grey[800],
                  alignment: Alignment.center,
                  child: Icon(
                    fieldCategoryIcon(guide.category),
                    color: fieldCategoryColor(guide.category),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                guide.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideTile extends StatelessWidget {
  final FieldGuide guide;
  final VoidCallback onTap;
  final bool dim;
  const _GuideTile({
    required this.guide,
    required this.onTap,
    this.dim = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        key: ValueKey('guide-${guide.id}'),
        tileColor: Colors.grey[850],
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        leading: Icon(
          fieldCategoryIcon(guide.category),
          color: dim ? Colors.white30 : fieldCategoryColor(guide.category),
        ),
        title: Text(
          guide.title,
          style: TextStyle(
            color: dim ? Colors.white60 : Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          guide.subtitle,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right, color: Colors.white38),
        onTap: onTap,
      ),
    );
  }
}
