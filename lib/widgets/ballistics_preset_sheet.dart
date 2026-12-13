import 'package:flutter/material.dart';

import '../models/ballistics_catalog.dart';

String _n(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

/// Searchable bottom sheet for picking a factory rifle preset.
class RiflePresetSheet extends StatefulWidget {
  final BallisticsCatalog catalog;
  final String? caliberId;
  const RiflePresetSheet({super.key, required this.catalog, this.caliberId});

  static Future<RiflePreset?> show(
    BuildContext context,
    BallisticsCatalog catalog, {
    String? caliberId,
  }) => showModalBottomSheet<RiflePreset>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.grey[900],
    builder: (_) => RiflePresetSheet(catalog: catalog, caliberId: caliberId),
  );

  @override
  State<RiflePresetSheet> createState() => _RiflePresetSheetState();
}

class _RiflePresetSheetState extends State<RiflePresetSheet> {
  String _query = '';
  String? _caliberId;

  @override
  Widget build(BuildContext context) {
    final results = widget.catalog.searchRifles(
      query: _query,
      caliberId: _caliberId,
    );
    final calIds = widget.catalog.rifles.map((r) => r.caliberId).toSet();
    final calibers = widget.catalog.calibers
        .where((c) => calIds.contains(c.id))
        .toList();
    return _SheetFrame(
      title: 'Pick Rifle Preset',
      searchHint: 'Search make, model or caliber',
      searchKey: const Key('rifle-preset-search'),
      onQuery: (q) => setState(() => _query = q),
      filters: [
        _chip('All calibers', _caliberId == null, () {
          setState(() => _caliberId = null);
        }),
        for (final c in calibers)
          _chip(c.name, _caliberId == c.id, () {
            setState(() => _caliberId = c.id);
          }),
      ],
      footnote:
          'From maker spec sheets. Sight height is a typical scoped starting '
          'point - measure yours.',
      children: [
        for (final r in results)
          ListTile(
            key: Key('rifle-preset-${r.id}'),
            title: Text(
              r.displayName,
              style: const TextStyle(color: Colors.white),
            ),
            subtitle: Text(
              '${r.caliber?.name ?? r.caliberId} · ${_n(r.barrelLengthIn)}" · '
              '1:${_n(r.twistRateIn)}"',
              style: const TextStyle(color: Colors.white54),
            ),
            onTap: () => Navigator.pop(context, r),
          ),
        if (results.isEmpty) const _Empty(),
      ],
    );
  }
}

/// Searchable bottom sheet for picking a factory ammunition load.
class AmmoPresetSheet extends StatefulWidget {
  final BallisticsCatalog catalog;

  /// Current profile caliber; when set the list starts filtered to it.
  final String? caliberId;
  const AmmoPresetSheet({super.key, required this.catalog, this.caliberId});

  static Future<AmmoPreset?> show(
    BuildContext context,
    BallisticsCatalog catalog, {
    String? caliberId,
  }) => showModalBottomSheet<AmmoPreset>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.grey[900],
    builder: (_) => AmmoPresetSheet(catalog: catalog, caliberId: caliberId),
  );

  @override
  State<AmmoPresetSheet> createState() => _AmmoPresetSheetState();
}

class _AmmoPresetSheetState extends State<AmmoPresetSheet> {
  String _query = '';
  late bool _thisCaliberOnly = widget.caliberId != null;

  @override
  Widget build(BuildContext context) {
    final cal = widget.caliberId == null
        ? null
        : CaliberSpec.byId(widget.caliberId!);
    final results = widget.catalog.searchLoads(
      query: _query,
      caliberId: _thisCaliberOnly ? widget.caliberId : null,
    );
    return _SheetFrame(
      title: 'Pick Factory Ammo',
      searchHint: 'Search brand, line, bullet or grain',
      searchKey: const Key('ammo-preset-search'),
      onQuery: (q) => setState(() => _query = q),
      filters: [
        if (cal != null)
          _chip(cal.name, _thisCaliberOnly, () {
            setState(() => _thisCaliberOnly = true);
          }, key: const Key('ammo-filter-this-caliber')),
        _chip('All calibers', !_thisCaliberOnly, () {
          setState(() => _thisCaliberOnly = false);
        }, key: const Key('ammo-filter-all')),
      ],
      footnote:
          'Published manufacturer data. Velocity is from the maker\'s test '
          'barrel - chronograph your rifle for best results.',
      children: [
        for (final l in results)
          ListTile(
            key: Key('ammo-preset-${l.id}'),
            title: Text(
              '${l.brand} ${l.line}',
              style: const TextStyle(color: Colors.white),
            ),
            subtitle: Text(
              '${l.caliber?.name ?? l.caliberId} · ${_n(l.bulletWeightGr)} gr · '
              '${_n(l.muzzleVelocityFps)} fps · G1 ${l.bcG1}'
              '${l.bcG7 != null ? ' · G7 ${l.bcG7}' : ''}',
              style: const TextStyle(color: Colors.white54),
            ),
            onTap: () => Navigator.pop(context, l),
          ),
        if (results.isEmpty) const _Empty(),
      ],
    );
  }
}

Widget _chip(String label, bool selected, VoidCallback onTap, {Key? key}) =>
    Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        key: key,
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: Colors.orangeAccent,
      ),
    );

class _Empty extends StatelessWidget {
  const _Empty();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(
      child: Text('No matches', style: TextStyle(color: Colors.white54)),
    ),
  );
}

class _SheetFrame extends StatelessWidget {
  final String title;
  final String searchHint;
  final Key searchKey;
  final ValueChanged<String> onQuery;
  final List<Widget> filters;
  final String footnote;
  final List<Widget> children;

  const _SheetFrame({
    required this.title,
    required this.searchHint,
    required this.searchKey,
    required this.onQuery,
    required this.filters,
    required this.footnote,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                key: searchKey,
                onChanged: onQuery,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: searchHint,
                  hintStyle: const TextStyle(color: Colors.white38),
                  prefixIcon: const Icon(Icons.search, color: Colors.white54),
                ),
              ),
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                children: filters,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                footnote,
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
            Expanded(child: ListView(children: children)),
          ],
        ),
      ),
    );
  }
}

/// Result of the calibre picker: a catalog cartridge, or [custom] = true
/// for the "Custom calibre" entry.
class CaliberPick {
  final CaliberSpec? spec;
  final bool custom;
  const CaliberPick.catalog(CaliberSpec this.spec) : custom = false;
  const CaliberPick.custom() : spec = null, custom = true;
}

/// Bullet diameter for display: `.243 in · 6.17 mm`.
String formatBulletDiameter(double inches) =>
    '${inches.toStringAsFixed(3).replaceFirst('0.', '.')} in · '
    '${(inches * 25.4).toStringAsFixed(2)} mm';

/// Order catalog categories are listed in.
const List<String> kCaliberCategoryOrder = [
  'Rimfire',
  'Varmint',
  'Centerfire Hunting',
  'Magnum',
  'Straight-Wall / Lever',
];

/// Searchable calibre picker. Chamberings of the selected rifle preset
/// ([preferredIds]) are listed first; any catalog calibre can still be
/// picked, and "Custom calibre" sits at the bottom.
class CaliberPickerSheet extends StatefulWidget {
  final List<CaliberSpec> calibers;
  final Set<String> preferredIds;
  final String? selectedId;
  final String? preferredLabel;

  const CaliberPickerSheet({
    super.key,
    required this.calibers,
    this.preferredIds = const {},
    this.selectedId,
    this.preferredLabel,
  });

  static Future<CaliberPick?> show(
    BuildContext context, {
    required List<CaliberSpec> calibers,
    Set<String> preferredIds = const {},
    String? selectedId,
    String? preferredLabel,
  }) => showModalBottomSheet<CaliberPick>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.grey[900],
    builder: (_) => CaliberPickerSheet(
      calibers: calibers,
      preferredIds: preferredIds,
      selectedId: selectedId,
      preferredLabel: preferredLabel,
    ),
  );

  @override
  State<CaliberPickerSheet> createState() => _CaliberPickerSheetState();
}

class _CaliberPickerSheetState extends State<CaliberPickerSheet> {
  String _query = '';
  String? _category;

  bool _matches(CaliberSpec c) {
    if (_category != null && c.category != _category) return false;
    if (_query.trim().isEmpty) return true;
    final n = CaliberSpec.normalize(_query);
    if (n.isEmpty) return true;
    return CaliberSpec.normalize(c.name).contains(n) ||
        c.aliases.any((a) => a.contains(n)) ||
        c.category.toLowerCase().contains(_query.trim().toLowerCase());
  }

  Widget _tile(CaliberSpec c, {bool preferred = false}) {
    final selected = c.id == widget.selectedId;
    return ListTile(
      key: Key('caliber-option-${c.id}'),
      leading: Icon(
        selected
            ? Icons.check_circle
            : preferred
            ? Icons.star
            : Icons.circle_outlined,
        color: selected || preferred ? Colors.orangeAccent : Colors.white24,
        size: 20,
      ),
      title: Text(c.name, style: const TextStyle(color: Colors.white)),
      subtitle: Text(
        '${formatBulletDiameter(c.bulletDiameterIn)} · ${c.category}',
        style: const TextStyle(color: Colors.white54),
      ),
      onTap: () => Navigator.pop(context, CaliberPick.catalog(c)),
    );
  }

  Widget _header(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        color: Colors.orangeAccent,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.2,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final matches = widget.calibers.where(_matches).toList();
    final preferred = matches
        .where((c) => widget.preferredIds.contains(c.id))
        .toList();
    final cats = [
      ...kCaliberCategoryOrder,
      ...widget.calibers
          .map((c) => c.category)
          .where((c) => !kCaliberCategoryOrder.contains(c))
          .toSet(),
    ];
    final children = <Widget>[];
    if (preferred.isNotEmpty) {
      children.add(
        _header(
          widget.preferredLabel != null
              ? 'Chambered in ${widget.preferredLabel}'
              : 'This rifle',
        ),
      );
      children.addAll(preferred.map((c) => _tile(c, preferred: true)));
    }
    for (final cat in cats) {
      final inCat = matches
          .where((c) => c.category == cat && !preferred.contains(c))
          .toList();
      if (inCat.isEmpty) continue;
      children.add(_header(cat));
      children.addAll(inCat.map(_tile));
    }
    if (matches.isEmpty) children.add(const _Empty());
    children.add(const Divider(color: Colors.white12));
    children.add(
      ListTile(
        key: const Key('caliber-option-custom'),
        leading: const Icon(Icons.edit, color: Colors.orangeAccent, size: 20),
        title: const Text(
          'Custom calibre',
          style: TextStyle(color: Colors.white),
        ),
        subtitle: const Text(
          'Wildcat or rare round - enter a name and bullet diameter',
          style: TextStyle(color: Colors.white54),
        ),
        onTap: () => Navigator.pop(context, const CaliberPick.custom()),
      ),
    );
    return _SheetFrame(
      title: 'Pick Calibre',
      searchHint: 'Search calibre, e.g. 243, 22-250, WMR',
      searchKey: const Key('caliber-search'),
      onQuery: (q) => setState(() => _query = q),
      filters: [
        _chip('All', _category == null, () {
          setState(() => _category = null);
        }),
        for (final c in cats)
          _chip(c, _category == c, () {
            setState(() => _category = c);
          }),
      ],
      footnote:
          'Bullet diameter comes from the SAAMI/CIP cartridge spec and is '
          'used in the ballistic solution (stability and spin drift).',
      children: children,
    );
  }
}
