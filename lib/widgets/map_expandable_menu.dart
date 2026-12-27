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
class MapExpandableMenu extends StatelessWidget {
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

  bool get _left => side == MapMenuSide.left;

  @override
  Widget build(BuildContext context) {
    // The toggle's 48 pt target extends 2 pt past the 44 pt button. Flutter
    // only hit-tests a box inside its own bounds, so a halo placed inside the
    // button's 44 pt box never receives those taps. This wrapper is the menu's
    // root, so it can claim the halo around the toggle (including outside the
    // menu's bounds) whenever nothing inside the menu was hit there.
    return _ToggleTouchHalo(
      left: _left,
      onTap: onToggle,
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
              visible: expanded,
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
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: _left
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < entries.length; i++) ...[
                        if (i > 0) const SizedBox(height: 2),
                        _EntryRow(
                          entry: entries[i],
                          left: _left,
                          onTap: () => onEntryTap(entries[i].collapseOnTap),
                        ),
                      ],
                    ],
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
              key: toggleKey,
              heroTag: _left ? 'map_tools_menu' : 'map_controls_menu',
              mini: true,
              tooltip: expanded ? 'Close' : tooltip,
              backgroundColor: expanded ? Colors.grey[850] : Colors.black87,
              shape: expanded
                  ? const CircleBorder(
                      side: BorderSide(color: Colors.orangeAccent, width: 1.5),
                    )
                  : null,
              onPressed: onToggle,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 150),
                child: Icon(
                  expanded ? Icons.close : icon,
                  key: ValueKey(expanded),
                  color: expanded ? Colors.orangeAccent : Colors.white,
                  size: 22,
                ),
              ),
            ),
          ),
          if (showActiveDot && !expanded)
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
      // included). Long-presses open their sheet and collapse too.
      onPointerUp: (_) => widget.onTap(),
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
