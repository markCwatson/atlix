import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../models/waypoint_types.dart';
import '../../services/navigation_launcher.dart';
import '../../services/pin_directions_math.dart';
import 'waypoint_pin_renderer.dart' show kWaypointAccent;

/// Name and type chosen in the Add / Edit Waypoint sheet.
class WaypointEditResult {
  final String name;
  final String typeId;
  const WaypointEditResult({required this.name, required this.typeId});
}

/// White glyph (selected) or light glyph (unselected) for a waypoint type.
class WaypointGlyph extends StatelessWidget {
  final WaypointType type;
  final double size;
  final Color color;

  const WaypointGlyph({
    super.key,
    required this.type,
    this.size = 28,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    type.asset,
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

/// Round type button: filled accent when selected, outlined grey otherwise.
class WaypointTypeCell extends StatelessWidget {
  final String label;
  final bool selected;
  final Widget Function(Color color) glyph;
  final VoidCallback onTap;

  const WaypointTypeCell({
    super.key,
    required this.label,
    required this.selected,
    required this.glyph,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 40,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? kWaypointAccent : Colors.transparent,
              border: Border.all(
                color: selected ? kWaypointAccent : Colors.white24,
                width: 1.5,
              ),
            ),
            child: glyph(selected ? Colors.white : Colors.white70),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 30,
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 12,
                height: 1.15,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// onX-style "Add Waypoint" overlay: a top bar plus a bottom sheet that
/// expands from a Recently Used row to a searchable All Types grid.
///
/// The area between the bar and the sheet is left transparent so the map (and
/// the preview pin the caller drops on it) stays visible.
class WaypointEditorSheet extends StatefulWidget {
  final String title;
  final String initialName;
  final String initialTypeId;
  final List<String> recentTypeIds;
  final String saveLabel;

  /// Fires whenever the selected type changes (used to update the map pin).
  final ValueChanged<WaypointType>? onTypeChanged;

  /// The waypoint's position. When set, the sheet offers Directions (Apple or
  /// Google Maps) without saving, and shows distance and bearing from the
  /// user's position ([userLatitude] / [userLongitude]) when that is known.
  final double? latitude;
  final double? longitude;
  final double? userLatitude;
  final double? userLongitude;

  const WaypointEditorSheet({
    super.key,
    required this.initialName,
    required this.initialTypeId,
    required this.recentTypeIds,
    this.title = 'Add Waypoint',
    this.saveLabel = 'Save',
    this.onTypeChanged,
    this.latitude,
    this.longitude,
    this.userLatitude,
    this.userLongitude,
  });

  static const double topBarHeight = 56;
  static const double _collapsedContent = 410;

  /// Height of the collapsed sheet, so callers can pad the map camera.
  static double collapsedHeight(BuildContext context) =>
      _collapsedContent + MediaQuery.of(context).padding.bottom;

  /// Height of the top bar including the status bar inset.
  static double topInset(BuildContext context) =>
      topBarHeight + MediaQuery.of(context).padding.top;

  /// Shows the editor above the map; resolves to null when cancelled.
  static Future<WaypointEditResult?> show(
    BuildContext context, {
    required String initialName,
    required String initialTypeId,
    required List<String> recentTypeIds,
    String title = 'Add Waypoint',
    ValueChanged<WaypointType>? onTypeChanged,
    double? latitude,
    double? longitude,
    double? userLatitude,
    double? userLongitude,
  }) {
    return showGeneralDialog<WaypointEditResult>(
      context: context,
      barrierDismissible: false,
      barrierLabel: title,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 220),
      transitionBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
      pageBuilder: (_, _, _) => WaypointEditorSheet(
        title: title,
        initialName: initialName,
        initialTypeId: initialTypeId,
        recentTypeIds: recentTypeIds,
        onTypeChanged: onTypeChanged,
        latitude: latitude,
        longitude: longitude,
        userLatitude: userLatitude,
        userLongitude: userLongitude,
      ),
    );
  }

  @override
  State<WaypointEditorSheet> createState() => _WaypointEditorSheetState();
}

class _WaypointEditorSheetState extends State<WaypointEditorSheet> {
  static const _sheetColor = Color(0xFF1C1C1E);
  static const _barColor = Color(0xFF0E0E10);

  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  final TextEditingController _search = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  late String _typeId = widget.initialTypeId;
  bool _expanded = false;
  String _query = '';

  @override
  void dispose() {
    _name.dispose();
    _search.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _select(WaypointType t) {
    if (t.id == _typeId) return;
    setState(() => _typeId = t.id);
    widget.onTypeChanged?.call(t);
  }

  void _setExpanded(bool v) {
    FocusScope.of(context).unfocus();
    setState(() {
      _expanded = v;
      if (!v) {
        _search.clear();
        _query = '';
      }
    });
  }

  bool get _hasPosition => widget.latitude != null && widget.longitude != null;

  /// Opens Apple or Google Maps directions to this point; nothing is saved.
  Future<void> _directions() async {
    if (!_hasPosition) return;
    FocusScope.of(context).unfocus();
    await MapsDirections.navigateTo(
      context,
      widget.latitude!,
      widget.longitude!,
    );
  }

  /// "214 yd · 214° SW" from the user to this point, else the coordinates.
  String? get _distanceLine {
    if (!_hasPosition) return null;
    final lat = widget.latitude!, lng = widget.longitude!;
    final uLat = widget.userLatitude, uLng = widget.userLongitude;
    final coords = PinDirectionsMath.formatCoordinates(lat, lng);
    if (uLat == null || uLng == null) return coords;
    final yards = PinDirectionsMath.distanceYards(uLat, uLng, lat, lng);
    final bearing = PinDirectionsMath.bearingDegrees(uLat, uLng, lat, lng);
    return '${PinDirectionsMath.formatDistance(yards)} · '
        '${PinDirectionsMath.formatBearing(bearing)} from you · $coords';
  }

  void _save() {
    final text = _name.text.trim();
    Navigator.of(context).pop(
      WaypointEditResult(
        name: text.isEmpty ? WaypointTypes.defaultName(DateTime.now()) : text,
        typeId: _typeId,
      ),
    );
  }

  /// Recently used types; a selected type that is not in the list is shown
  /// first so the user can always see what is selected.
  List<WaypointType> get _recentRow {
    final ids = [...widget.recentTypeIds];
    if (!ids.contains(_typeId)) {
      ids.insert(0, _typeId);
      ids.removeLast();
    }
    return [for (final id in ids) WaypointTypes.byId(id)];
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final topInset = WaypointEditorSheet.topInset(context);
    final available = media.size.height - topInset - keyboard;
    final collapsed = WaypointEditorSheet.collapsedHeight(context);
    final sheetHeight = _expanded
        ? media.size.height - topInset
        : collapsed.clamp(0.0, available);

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _topBar(media.padding.top),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: _expanded ? 0 : keyboard,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              height: sheetHeight,
              decoration: const BoxDecoration(
                color: _sheetColor,
                borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
                boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 16)],
              ),
              child: _sheetBody(media.padding.bottom),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(double statusInset) {
    return Container(
      color: _barColor,
      padding: EdgeInsets.only(top: statusInset),
      height: WaypointEditorSheet.topBarHeight + statusInset,
      child: Row(
        children: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(fontSize: 16),
            ),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          Expanded(
            child: Text(
              widget.title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: kWaypointAccent,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: _save,
            child: Text(widget.saveLabel),
          ),
        ],
      ),
    );
  }

  Widget _sheetBody(double bottomInset) {
    final results = WaypointTypes.search(_query);
    return Column(
      children: [
        const SizedBox(height: 8),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.white24,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Expanded(
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverToBoxAdapter(child: _nameField()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                sliver: SliverToBoxAdapter(child: _typeHeader()),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                sliver: SliverToBoxAdapter(child: _recentRowWidget()),
              ),
              if (_expanded) ..._expandedSlivers(results),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 4, 16, 12 + bottomInset),
          child: Row(
            children: [
              if (_hasPosition) ...[
                Expanded(
                  flex: 5,
                  child: SizedBox(
                    height: 52,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white30),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      onPressed: _directions,
                      icon: const Icon(Icons.directions, size: 22),
                      label: const Text('Directions'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                flex: 4,
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kWaypointAccent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    onPressed: _save,
                    child: Text(widget.saveLabel),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _nameField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Waypoint Name',
          style: TextStyle(color: Colors.white60, fontSize: 12),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _name,
          focusNode: _nameFocus,
          textInputAction: TextInputAction.done,
          cursorColor: kWaypointAccent,
          style: const TextStyle(color: Colors.white, fontSize: 18),
          onTap: () {
            // Select the default name so typing replaces it.
            if (_name.text == widget.initialName) {
              _name.selection = TextSelection(
                baseOffset: 0,
                extentOffset: _name.text.length,
              );
            }
          },
          decoration: InputDecoration(
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Colors.white24),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: kWaypointAccent, width: 1.5),
            ),
          ),
        ),
        if (_distanceLine != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.near_me, size: 14, color: Colors.white54),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _distanceLine!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _typeHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Type',
          style: TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1, color: Colors.white12),
        const SizedBox(height: 12),
        const Text(
          'Recently Used',
          style: TextStyle(color: Colors.white54, fontSize: 13),
        ),
      ],
    );
  }

  Widget _recentRowWidget() {
    final row = _recentRow;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final t in row)
            Expanded(
              child: WaypointTypeCell(
                label: t.label,
                selected: t.id == _typeId,
                glyph: (c) => WaypointGlyph(type: t, color: c),
                onTap: () => _select(t),
              ),
            ),
          Expanded(
            child: WaypointTypeCell(
              label: _expanded ? 'Less' : 'More',
              selected: false,
              glyph: (c) =>
                  Icon(_expanded ? Icons.close : Icons.add, color: c, size: 28),
              onTap: () => _setExpanded(!_expanded),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _expandedSlivers(List<WaypointType> results) {
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        sliver: SliverToBoxAdapter(
          child: TextField(
            controller: _search,
            onChanged: (v) => setState(() => _query = v),
            cursorColor: kWaypointAccent,
            style: const TextStyle(color: Colors.white, fontSize: 16),
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search',
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.cancel, color: Colors.white38),
                      onPressed: () => setState(() {
                        _search.clear();
                        _query = '';
                      }),
                    ),
              filled: true,
              fillColor: const Color(0xFF2C2C2E),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ),
      const SliverPadding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
        sliver: SliverToBoxAdapter(
          child: Text(
            'All Types',
            style: TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ),
      ),
      if (results.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                'No matching types',
                style: TextStyle(color: Colors.white54),
              ),
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 5,
              mainAxisExtent: 100,
            ),
            delegate: SliverChildBuilderDelegate((context, i) {
              final t = results[i];
              return WaypointTypeCell(
                label: t.label,
                selected: t.id == _typeId,
                glyph: (c) => WaypointGlyph(type: t, color: c),
                onTap: () => _select(t),
              );
            }, childCount: results.length),
          ),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: GestureDetector(
            onTap: _showCredits,
            child: const Text(
              'Icon credits: game-icons.net (CC BY 3.0), Phosphor, Tabler',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white30, fontSize: 11),
            ),
          ),
        ),
      ),
    ];
  }

  void _showCredits() {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF2C2C2E),
        title: const Text(
          'Icon credits',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          WaypointTypes.iconCredits,
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
