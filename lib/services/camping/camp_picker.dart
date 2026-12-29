import '../../models/campsite.dart';

/// The camps a night camp picker lists: the user's My Camps first, then the
/// other campsites.
class CampPickerSections {
  final List<Campsite> myCamps;
  final List<Campsite> others;

  const CampPickerSections(this.myCamps, this.others);

  bool get isEmpty => myCamps.isEmpty && others.isEmpty;
}

/// Splits the [sites] whose name matches [query] into My Camps and other
/// campsites. Every matching My Camp is kept; other campsites fill what is
/// left of [limit].
CampPickerSections campPickerSections(
  Iterable<Campsite> sites,
  String query, {
  int limit = 80,
}) {
  final q = query.trim().toLowerCase();
  final mine = <Campsite>[];
  final others = <Campsite>[];
  for (final s in sites) {
    if (q.isNotEmpty && !s.name.toLowerCase().contains(q)) continue;
    (s.isMyCamp ? mine : others).add(s);
  }
  final room = limit - mine.length;
  return CampPickerSections(
    mine,
    room <= 0 ? const [] : others.take(room).toList(),
  );
}

/// [sites] with its My Camps replaced by the ones saved now ([saved]), so a
/// camp created since [sites] was loaded is listed.
List<Campsite> withSavedMyCamps(List<Campsite> sites, List<Campsite> saved) {
  final ids = {for (final c in saved) c.id};
  return [
    ...saved,
    for (final s in sites)
      if (!s.isMyCamp && !ids.contains(s.id)) s,
  ];
}

/// What the picker says when nothing is listed.
String campPickerEmptyMessage(String query) {
  final q = query.trim();
  if (q.isNotEmpty) {
    return 'No camps match "$q". Tap New My Camp to add it as your own camp.';
  }
  return 'No campsites loaded yet. Tap New My Camp to add your own, or turn '
      'on the Campsites layer or download an area.';
}
