import 'package:atlix/models/campsite.dart';
import 'package:atlix/services/camping/camp_picker.dart';
import 'package:atlix/services/camping/my_camp_pick_controller.dart';
import 'package:flutter_test/flutter_test.dart';

Campsite site(String id, {bool mine = false, String? name}) => Campsite(
  id: id,
  source: mine ? CampsiteSource.myCamp : CampsiteSource.recreationGov,
  name: name ?? id,
  type: CampsiteType.developed,
  lat: 44,
  lon: -63,
  agency: mine ? 'My Camp' : 'Recreation.gov',
);

void main() {
  test('My Camps come first even behind many campsites', () {
    final sites = [
      for (var i = 0; i < 200; i++) site('rec$i'),
      site('mine1', mine: true),
      site('mine2', mine: true),
    ];
    final s = campPickerSections(sites, '');
    expect(s.myCamps.map((c) => c.id), ['mine1', 'mine2']);
    expect(s.others, hasLength(78));
    expect(s.others.first.id, 'rec0');
  });

  test('search filters both sections and ignores case', () {
    final sites = [
      site('a', name: 'Lake Loop'),
      site('b', mine: true, name: 'Lakeside'),
      site('c', mine: true, name: 'Ridge'),
    ];
    final s = campPickerSections(sites, ' LAKE ');
    expect(s.myCamps.map((c) => c.id), ['b']);
    expect(s.others.map((c) => c.id), ['a']);
    expect(campPickerSections(sites, 'zzz').isEmpty, isTrue);
  });

  test('saved My Camps replace the ones the screen opened with', () {
    final merged = withSavedMyCamps(
      [site('rec'), site('old', mine: true)],
      [site('new', mine: true)],
    );
    expect(merged.map((c) => c.id), ['new', 'rec']);
  });

  test('empty message names the search', () {
    expect(campPickerEmptyMessage('Cove'), contains('No camps match "Cove"'));
    expect(campPickerEmptyMessage(''), startsWith('No campsites loaded yet.'));
  });

  test('a fresh draft can start with a name', () {
    final d = MyCampDraft.fresh(id: 'my_1', lat: 1, lon: 2, name: 'Cove');
    expect(d.name, 'Cove');
    expect(d.movedTo(3, 4).name, 'Cove');
    expect(MyCampDraft.fresh(id: 'my_2', lat: 1, lon: 2).name, '');
  });
}
