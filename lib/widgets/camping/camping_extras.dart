import 'package:flutter/material.dart';

import '../../data/field_manual_guides.dart';
import '../../models/camping_trip.dart';
import '../../models/field_manual.dart';
import '../../screens/field_manual_detail_screen.dart';
import '../../services/camping/camping_trip_extras.dart';
import '../../services/units.dart';

typedef CampingUpdate =
    Future<void> Function(CampingTrip Function(CampingTrip) change);

/// Sleeping bag rating and fire restriction reminder for a trip.
class CampingExtrasCard extends StatelessWidget {
  final CampingTrip trip;
  final Units units;
  final CampingUpdate onUpdate;

  const CampingExtrasCard({
    super.key,
    required this.trip,
    required this.units,
    required this.onUpdate,
  });

  Future<void> _editBag(BuildContext context) async {
    final bag = trip.sleepingBagF;
    final r = await askCampingText(
      context,
      title: 'Sleeping bag rating',
      help: 'Use the rating of the least warm bag in your group.',
      fields: [
        CampingField(
          'camping-bag-field',
          'Rating (${units.temperatureUnit})',
          bag == null
              ? ''
              : units.temperatureValueFromF(bag).round().toString(),
          number: true,
        ),
      ],
      clearable: bag != null,
    );
    if (r == null) return;
    final v = double.tryParse(r.first.replaceAll('−', '-').trim());
    if (r.first.trim().isEmpty) {
      await onUpdate((t) => t.copyWith(clearSleepingBag: true));
    } else if (v != null && v.isFinite) {
      await onUpdate((t) => t.copyWith(sleepingBagF: campingTempToF(v, units)));
    }
  }

  Future<void> _editFire(BuildContext context) async {
    final r = await askCampingText(
      context,
      title: 'Fire note',
      help: 'Your own note, such as a burn ban or where to check.',
      fields: [
        CampingField(
          'camping-fire-field',
          'Note',
          trip.fireNote ?? '',
          lines: 3,
        ),
      ],
      clearable: trip.fireNote != null,
    );
    if (r == null) return;
    await onUpdate(
      (t) => t.copyWith(
        fireNote: r.first,
        checkFireRestrictions: r.first.trim().isEmpty ? null : true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bag = trip.sleepingBagF;
    var cold = 0;
    for (var i = 0; i < trip.nights.length; i++) {
      if (CampingColdCheck.of(trip, i)?.warns ?? false) cold++;
    }
    return Card(
      key: const Key('camping-extras-card'),
      child: Column(
        children: [
          ListTile(
            key: const Key('camping-bag'),
            leading: const Icon(Icons.ac_unit, color: Colors.lightBlueAccent),
            title: Text(
              bag == null
                  ? 'Add sleeping bag rating'
                  : 'Sleeping bag: ${units.temperatureFromF(bag)}',
            ),
            subtitle: Text(
              bag == null
                  ? 'Get a warning when a forecast low is near or below it.'
                  : cold > 0
                  ? '$cold night${cold == 1 ? '' : 's'} near or below this rating'
                  : 'Compared with each night\'s forecast low',
              style: TextStyle(
                fontSize: 12,
                color: cold > 0 ? Colors.orangeAccent : null,
              ),
            ),
            trailing: const Icon(Icons.edit_outlined, size: 20),
            onTap: () => _editBag(context),
          ),
          const Divider(height: 1, indent: 16, endIndent: 16),
          CheckboxListTile(
            key: const Key('camping-fire-check'),
            controlAffinity: ListTileControlAffinity.leading,
            value: trip.checkFireRestrictions,
            title: const Text('Check local fire restrictions'),
            subtitle: const Text(
              'A reminder for you. Atlix does not track fire bans.',
              style: TextStyle(fontSize: 12),
            ),
            onChanged: (v) =>
                onUpdate((t) => t.copyWith(checkFireRestrictions: v ?? false)),
          ),
          ListTile(
            key: const Key('camping-fire-note'),
            dense: true,
            leading: const Icon(
              Icons.local_fire_department_outlined,
              color: Colors.deepOrangeAccent,
            ),
            title: Text(
              trip.fireNote ?? 'Add a fire note',
              style: const TextStyle(fontSize: 13),
            ),
            trailing: const Icon(Icons.edit_outlined, size: 18),
            onTap: () => _editFire(context),
          ),
        ],
      ),
    );
  }
}

class CampingField {
  final String key;
  final String label;
  final String value;
  final bool number;
  final int lines;
  const CampingField(
    this.key,
    this.label,
    this.value, {
    this.number = false,
    this.lines = 1,
  });
}

/// Small form dialog. Returns the edited values, or blanks when cleared.
Future<List<String>?> askCampingText(
  BuildContext context, {
  required String title,
  required List<CampingField> fields,
  String? help,
  bool clearable = false,
}) => showDialog<List<String>>(
  context: context,
  builder: (_) => _TextDialog(title, help, fields, clearable),
);

class _TextDialog extends StatefulWidget {
  final String title;
  final String? help;
  final List<CampingField> fields;
  final bool clearable;
  const _TextDialog(this.title, this.help, this.fields, this.clearable);

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _ctrls = [
    for (final f in widget.fields) TextEditingController(text: f.value),
  ];

  @override
  void dispose() {
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.help != null)
            Text(
              widget.help!,
              style: const TextStyle(color: Colors.white60, fontSize: 12),
            ),
          for (final (i, f) in widget.fields.indexed)
            TextField(
              key: Key(f.key),
              controller: _ctrls[i],
              autofocus: i == 0,
              minLines: 1,
              maxLines: f.lines,
              keyboardType: f.number
                  ? const TextInputType.numberWithOptions(
                      signed: true,
                      decimal: true,
                    )
                  : null,
              decoration: InputDecoration(labelText: f.label),
            ),
        ],
      ),
      actions: [
        if (widget.clearable)
          TextButton(
            key: const Key('camping-text-clear'),
            onPressed: () =>
                Navigator.pop(context, [for (final _ in _ctrls) '']),
            child: const Text('Clear'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('camping-text-save'),
          onPressed: () =>
              Navigator.pop(context, [for (final c in _ctrls) c.text.trim()]),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Picks a packing template and shows what it would add.
class CampingTemplateDialog extends StatefulWidget {
  final CampingTrip trip;
  final DateTime now;

  const CampingTemplateDialog({
    super.key,
    required this.trip,
    required this.now,
  });

  @override
  State<CampingTemplateDialog> createState() => _CampingTemplateDialogState();
}

class _CampingTemplateDialogState extends State<CampingTemplateDialog> {
  late var _length = CampingLength.forNights(widget.trip.nights.length);
  late var _season = CampingSeason.forTrip(widget.trip, widget.now);

  @override
  Widget build(BuildContext context) {
    final t = widget.trip;
    final items = CampingPackingTemplates.items(
      _length,
      _season,
      kidCount: t.partyKids,
      dogCount: t.partyDogs,
    );
    final merged = CampingPackingTemplates.merge(t.packingList, items);
    final added = merged.sublist(t.packingList.length);
    Widget chips<T>(
      String head,
      List<T> values,
      T current,
      String Function(T) label,
      String key,
      ValueChanged<T> pick,
    ) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            head,
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final v in values)
                ChoiceChip(
                  key: Key('camping-$key-${(v as Enum).name}'),
                  label: Text(label(v)),
                  selected: v == current,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => pick(v)),
                ),
            ],
          ),
        ],
      ),
    );
    final party = [if (t.partyKids > 0) 'kids', if (t.partyDogs > 0) 'dogs'];
    return AlertDialog(
      key: const Key('camping-template-dialog'),
      title: const Text('Packing template'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          chips<CampingLength>(
            'Trip length',
            CampingLength.values,
            _length,
            (v) => v.label,
            'length',
            (v) => _length = v,
          ),
          chips<CampingSeason>(
            'Season',
            CampingSeason.values,
            _season,
            (v) => v.label,
            'season',
            (v) => _season = v,
          ),
          if (party.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Includes extras for ${party.join(' and ')} from your party size.',
                style: const TextStyle(
                  color: Colors.orangeAccent,
                  fontSize: 12,
                ),
              ),
            ),
          Text(
            added.isEmpty
                ? 'Everything in this template is already on your list.'
                : 'Adds ${added.length} item${added.length == 1 ? '' : 's'}:',
            key: const Key('camping-template-count'),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          for (final i in added)
            Text(
              '• ${i.name}',
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('camping-template-apply'),
          onPressed: added.isEmpty ? null : () => Navigator.pop(context, items),
          child: const Text('Add items'),
        ),
      ],
    );
  }
}

/// Short static safety and stewardship reminders before leaving.
class CampingReminders extends StatelessWidget {
  final CampingTrip trip;
  final Units units;
  final DateTime now;

  const CampingReminders({
    super.key,
    required this.trip,
    required this.units,
    required this.now,
  });

  void _openGuide(BuildContext context, FieldGuide g) {
    final n = trip.nights.isEmpty ? null : trip.nights.first;
    final c = FieldContext.detect(
      lat: n?.lat,
      lon: n?.lon,
      now: trip.startDate ?? now,
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FieldManualDetailScreen(
          guide: g,
          bioregion: c.bioregion,
          season: c.season,
        ),
      ),
    );
  }

  Widget _block(
    BuildContext context,
    String key,
    IconData icon,
    Color color,
    String title,
    String body, [
    Map<String, String> links = const {},
  ]) {
    final guides = {for (final g in kFieldGuides) g.id: g};
    return Padding(
      key: Key(key),
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  body,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                if (links.isNotEmpty)
                  Wrap(
                    spacing: 12,
                    children: [
                      for (final e in links.entries)
                        if (guides[e.key] case final g?)
                          TextButton(
                            key: Key('camping-guide-${e.key}'),
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 30),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => _openGuide(context, g),
                            child: Text(
                              e.value,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    CampingColdCheck? coldest;
    var night = 0;
    for (var i = 0; i < trip.nights.length; i++) {
      final c = CampingColdCheck.of(trip, i);
      if (c != null && c.warns && (coldest == null || c.lowF < coldest.lowF)) {
        coldest = c;
        night = i + 1;
      }
    }
    final fire = trip.checkFireRestrictions || trip.fireNote != null;
    return Container(
      key: const Key('camping-reminders'),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 2),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (coldest != null)
            _block(
              context,
              'camping-start-cold',
              Icons.ac_unit,
              Colors.lightBlueAccent,
              'Night $night is the coldest',
              coldest.message(units),
              const {'hypothermia_cold': 'Field Manual: Hypothermia'},
            ),
          if (fire)
            _block(
              context,
              'camping-start-fire',
              Icons.local_fire_department_outlined,
              Colors.deepOrangeAccent,
              'Check local fire restrictions',
              trip.fireNote ??
                  'Confirm current rules with the park or local authority.',
            ),
          _block(
            context,
            'camping-bear-reminder',
            Icons.pets_outlined,
            Colors.brown.shade200,
            'Bear safety',
            'Store food and scented items away from your tent, keep a clean camp, and carry bear spray where you can reach it.',
            const {
              'bear_hang_pct': 'Field Manual: Food storage',
              'wildlife_hazards': 'Wildlife safety',
            },
          ),
          _block(
            context,
            'camping-lnt-reminder',
            Icons.park_outlined,
            Colors.lightGreenAccent,
            'Leave No Trace',
            'Camp on durable surfaces, pack out all trash, leave what you find, and keep fires small where they are allowed.',
            const {
              'sanitation_classic_squat': 'Field Manual: Backcountry waste',
            },
          ),
        ],
      ),
    );
  }
}
