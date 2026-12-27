import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Extra touch margin (pt) around the expanded entries.
const double kMapMenuTouchMargin = 8;

/// Minimum touch target (pt) for each entry and the toggle button.
const double kMapMenuMinTouchTarget = 48;

/// Which edge an expandable map menu is anchored to.
enum MapMenuSide { left, right }

/// One entry in an expanded [MapExpandableMenu]: the existing round map
/// button (kept as-is so its colours, lock badge, spinner, long-press and
/// Pro gate are unchanged) plus a short 1–2 word label.
class MapMenuEntry {
  const MapMenuEntry({
    required this.id,
    required this.label,
    required this.button,
    this.collapseOnTap = true,
  });

  /// Stable id used for widget keys (`map-menu-item-<id>`).
  final String id;

  /// At most two words.
  final String label;

  /// The existing 44x44 map button.
  final Widget button;

  /// Whether tapping this entry collapses the menu. Layer toggles keep the
  /// menu open so several layers can be switched and their state seen.
  final bool collapseOnTap;
}

/// A single round map button that expands upward into a list of labelled
/// entries.
///
/// Left side: icon then label. Right side: label then icon, right-aligned.
class MapExpandableMenu extends StatefulWidget {
  const MapExpandableMenu({
    super.key,
    required this.side,
    required this.expanded,
    required this.icon,
    required this.tooltip,
    required this.toggleKey,
    required this.onToggle,
    required this.onEntryTap,
    required this.entries,
    this.showActiveDot = false,
    this.maxHeight,
  });

  final MapMenuSide side;
  final bool expanded;
  final IconData icon;
  final String tooltip;
  final Key toggleKey;
  final VoidCallback onToggle;

  /// Called after an entry is tapped; [collapse] is that entry's
  /// [MapMenuEntry.collapseOnTap].
  final void Function(bool collapse) onEntryTap;
  final List<MapMenuEntry> entries;

  /// Subtle dot on the collapsed button when something inside is active.
  final bool showActiveDot;

  /// Tallest the whole menu (entries plus the toggle) may be, in pt.
  /// When the expanded entries need more room they scroll inside this
  /// height, starting at the entries nearest the toggle. Null: no limit.
  final double? maxHeight;

  @override
  State<MapExpandableMenu> createState() => _MapExpandableMenuState();
}

class _MapExpandableMenuState extends State<MapExpandableMenu> {
  /// Size of the toggle button.
  static const double _toggleSize = 44;

  /// Starts at the bottom, so the entries nearest the toggle show first.
  final ScrollController _scroll = ScrollController(
    initialScrollOffset: double.maxFinite,
  );

  bool get _left => widget.side == MapMenuSide.left;

  @override
  void didUpdateWidget(MapExpandableMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Reopening the menu shows the entries nearest the toggle again.
    if (widget.expanded && !oldWidget.expanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final max = _scroll.position.maxScrollExtent;
        if (_scroll.position.pixels != max) _scroll.jumpTo(max);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The toggle's 48 pt target extends 2 pt past the 44 pt button. Flutter
    // only hit-tests a box inside its own bounds, so a halo placed inside the
    // button's 44 pt box never receives those taps. This wrapper is the menu's
    // root, so it can claim the halo around the toggle (including outside the
    // menu's bounds) whenever nothing inside the menu was hit there.
    return _ToggleTouchHalo(
      left: _left,
      onTap: widget.onToggle,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: _left
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.end,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: _left ? Alignment.bottomLeft : Alignment.bottomRight,
            // Kept mounted while collapsed (hidden, not laid out) so the
            // entries' BlocConsumers keep listening, e.g. the AI identify
            // button opens its result screen when classification finishes.
            child: Visibility(
              visible: widget.expanded,
              maintainState: true,
              // Absorbs taps in the gaps between entries and in a margin
              // around them, so a near-miss stays inside the menu instead of
              // falling through to the map's tap-outside barrier, which
              // collapses the menu. Entry taps still reach their rows first.
              child: GestureDetector(
                key: const Key('map-menu-entries-catcher'),
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: 8,
                    top: kMapMenuTouchMargin,
                    left: kMapMenuTouchMargin,
                    right: kMapMenuTouchMargin,
                  ),
                  child: _scrollIfLimited(
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: _left
                          ? CrossAxisAlignment.start
                          : CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < widget.entries.length; i++) ...[
                          if (i > 0) const SizedBox(height: 2),
                          _EntryRow(
                            entry: widget.entries[i],
                            left: _left,
                            onTap: () => widget.onEntryTap(
                              widget.entries[i].collapseOnTap,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _toggleButton(),
        ],
      ),
    );
  }

  double? get _maxHeight =>
      widget.maxHeight ?? MapMenuHeightLimit.maybeOf(context);

  /// Wraps the entries in a vertical scroll view capped at the space left
  /// above the toggle. The viewport is as tall as its child when the child
  /// fits, so a menu that fits lays out exactly as before, and the default
  /// physics ignore drags while nothing overflows.
  Widget _scrollIfLimited(Widget column) {
    final maxHeight = _maxHeight;
    if (maxHeight == null) return column;
    // Padding around the entries inside the catcher: top margin + bottom 8.
    const padding = kMapMenuTouchMargin + 8;
    final maxEntries = maxHeight - _toggleSize - padding;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxEntries > 0 ? maxEntries : 0),
      child: SingleChildScrollView(
        key: const Key('map-menu-entries-scroll'),
        controller: _scroll,
        child: column,
      ),
    );
  }

  Widget _toggleButton() {
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // The 48x48 touch target around this 44 pt button is provided by
          // _ToggleTouchHalo around the whole menu (see build).
          Positioned.fill(
            child: FloatingActionButton(
              key: widget.toggleKey,
              heroTag: _left ? 'map_tools_menu' : 'map_controls_menu',
              mini: true,
              tooltip: widget.expanded ? 'Close' : widget.tooltip,
              backgroundColor: widget.expanded
                  ? Colors.grey[850]
                  : Colors.black87,
              shape: widget.expanded
                  ? const CircleBorder(
                      side: BorderSide(color: Colors.orangeAccent, width: 1.5),
                    )
                  : null,
              onPressed: widget.onToggle,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  widget.expanded ? Icons.close : widget.icon,
                  key: ValueKey(widget.expanded),
                  color: widget.expanded ? Colors.orangeAccent : Colors.white,
                  size: 22,
                ),
              ),
            ),
          ),
          if (widget.showActiveDot && !widget.expanded)
            Align(
              alignment: _left ? Alignment.topRight : Alignment.topLeft,
              child: Container(
                key: Key(
                  _left ? 'map-tools-active-dot' : 'map-controls-active-dot',
                ),
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: Colors.orangeAccent,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.black, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatefulWidget {
  const _EntryRow({
    required this.entry,
    required this.left,
    required this.onTap,
  });

  final MapMenuEntry entry;
  final bool left;
  final VoidCallback onTap;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  final GlobalKey _buttonKey = GlobalKey();
  final Map<int, Offset> _downAt = <int, Offset>{};

  /// Tapping the label presses the real button underneath, so the entry
  /// runs exactly the same handler (and Pro gate) as the button itself.
  void _pressButton() {
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final center = box.localToGlobal(box.size.center(Offset.zero));
    final binding = GestureBinding.instance;
    const pointer = 0x4D4150; // distinct synthetic pointer id
    binding.handlePointerEvent(
      PointerDownEvent(pointer: pointer, position: center),
    );
    binding.handlePointerEvent(
      PointerUpEvent(pointer: pointer, position: center),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _pressButton,
      child: Padding(
        // The round map buttons paint a few px past their 44px box on the
        // side facing the label. 4px let that paint cover the last letter
        // on the right-hand menu (the button is painted after the label).
        // 12px keeps a clear gap between the label and the icon on both sides.
        padding: widget.left
            ? const EdgeInsets.only(left: 12, right: 16)
            : const EdgeInsets.only(left: 16, right: 12),
        child: Text(
          widget.entry.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
    final button = KeyedSubtree(key: _buttonKey, child: widget.entry.button);
    return Listener(
      // Fires for taps on the button and on the label (the synthetic press
      // included). Long-presses open their sheet and collapse too. A drag
      // that scrolls the entries is not a tap, so it leaves the menu open.
      onPointerDown: (e) => _downAt[e.pointer] = e.position,
      onPointerCancel: (e) => _downAt.remove(e.pointer),
      onPointerUp: (e) {
        final start = _downAt.remove(e.pointer);
        if (start != null && (e.position - start).distance > kTouchSlop) {
          return;
        }
        widget.onTap();
      },
      // Transparent padding makes the row's touch target at least 48 pt
      // tall; a tap there presses the entry's button.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _pressButton,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: (kMapMenuMinTouchTarget - 44) / 2,
          ),
          child: Material(
            key: Key('map-menu-item-${widget.entry.id}'),
            color: Colors.black87,
            elevation: 4,
            shadowColor: Colors.black54,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: widget.left ? [button, label] : [label, button],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Gives the menu's toggle button a [kMapMenuMinTouchTarget] touch target
/// without changing layout. Claims taps in the 2 pt halo around the 44 pt
/// toggle, even outside this box's bounds, unless something inside the menu
/// (the button itself, an entry, or the entries catcher) was hit there.
class _ToggleTouchHalo extends SingleChildRenderObjectWidget {
  const _ToggleTouchHalo({
    required this.left,
    required this.onTap,
    required super.child,
  });

  final bool left;
  final VoidCallback onTap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderToggleTouchHalo(left: left, onTap: onTap);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderToggleTouchHalo renderObject,
  ) {
    renderObject
      ..left = left
      ..onTap = onTap;
  }
}

class _RenderToggleTouchHalo extends RenderProxyBox {
  _RenderToggleTouchHalo({required bool left, required this.onTap})
    : _left = left;

  static const double _outset = (kMapMenuMinTouchTarget - 44) / 2;
  static const double _button = 44;

  bool _left;
  set left(bool value) {
    _left = value;
  }

  VoidCallback onTap;

  /// 48x48 area centred on the toggle, which sits at the bottom of the menu,
  /// on the anchored side.
  Rect get _halo {
    final top = size.height - _button - _outset;
    final bottom = size.height + _outset;
    if (_left) return Rect.fromLTRB(-_outset, top, _button + _outset, bottom);
    return Rect.fromLTRB(
      size.width - _button - _outset,
      top,
      size.width + _outset,
      bottom,
    );
  }

  bool _childHits(Offset position) {
    if (!size.contains(position)) return false;
    return hitTestChildren(BoxHitTestResult(), position: position);
  }

  bool _claimsHalo(Offset position) =>
      _halo.contains(position) && !_childHits(position);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (super.hitTest(result, position: position)) return true;
    if (_claimsHalo(position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    return false;
  }

  final Map<int, Offset> _down = <int, Offset>{};

  @override
  void handleEvent(PointerEvent event, HitTestEntry entry) {
    // Events on the hit-test path also reach this box when a child was hit,
    // so only act on pointers that went down in the unclaimed halo.
    final local = globalToLocal(event.position);
    if (event is PointerDownEvent) {
      if (_claimsHalo(local)) _down[event.pointer] = local;
    } else if (event is PointerUpEvent) {
      final start = _down.remove(event.pointer);
      if (start != null &&
          (local - start).distance <= kTouchSlop &&
          _halo.contains(local)) {
        onTap();
      }
    } else if (event is PointerCancelEvent) {
      _down.remove(event.pointer);
    }
  }
}

/// Supplies [MapExpandableMenu.maxHeight] to the menus below it, for screens
/// that build their menus through intermediate widgets.
class MapMenuHeightLimit extends InheritedWidget {
  const MapMenuHeightLimit({
    super.key,
    required this.maxHeight,
    required super.child,
  });

  final double maxHeight;

  static double? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MapMenuHeightLimit>()
      ?.maxHeight;

  @override
  bool updateShouldNotify(MapMenuHeightLimit oldWidget) =>
      maxHeight != oldWidget.maxHeight;
}
