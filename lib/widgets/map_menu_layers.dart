import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Order of bottom cards while a stand is selected, from the bottom up.
enum MapCardOrder { route, stand, detail, radar, thermals, historicalImagery }

/// Tells the cards on the map whether a map menu is open.
class MapMenuScope extends InheritedWidget {
  const MapMenuScope({super.key, required this.open, required super.child});

  final bool open;

  static bool isOpen(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MapMenuScope>()?.open ?? false;

  @override
  bool updateShouldNotify(MapMenuScope oldWidget) => open != oldWidget.open;
}

/// Fades a bottom card out of the way while a map menu is open. The card
/// stays mounted and laid out, so its state (selected time, expanded
/// sections, scroll position) is unchanged when the menu closes.
class MapMenuCard extends StatelessWidget {
  const MapMenuCard({
    super.key,
    required this.child,
    this.isTerrainController = false,
    this.stackOrder,
  });

  final Widget child;

  /// Cards with an order stack above and below a selected stand's card.
  final MapCardOrder? stackOrder;

  /// True for the 3D controller, which moves above the other cards when it
  /// would otherwise cover them.
  final bool isTerrainController;

  @override
  Widget build(BuildContext context) {
    final hidden = MapMenuScope.isOpen(context);
    final duration = MediaQuery.maybeDisableAnimationsOf(context) == true
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return _MapCardMarker(
      controller: isTerrainController,
      stackOrder: stackOrder,
      child: IgnorePointer(
        ignoring: hidden,
        child: ExcludeSemantics(
          excluding: hidden,
          child: ExcludeFocus(
            excluding: hidden,
            child: AnimatedSlide(
              offset: hidden ? const Offset(0, 0.12) : Offset.zero,
              duration: duration,
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: hidden ? 0 : 1,
                duration: duration,
                curve: Curves.easeOutCubic,
                child: _MapCardContent(
                  child: stackOrder == null
                      ? child
                      : SingleChildScrollView(
                          primary: false,
                          physics: const ClampingScrollPhysics(),
                          clipBehavior: Clip.none,
                          child: _NaturalCardSize(child: child),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Records the content size, which can be zero when a card is inactive.
class _MapCardContent extends SingleChildRenderObjectWidget {
  const _MapCardContent({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMapCardContent();
}

class _RenderMapCardContent extends RenderProxyBox {
  @override
  void performLayout() {
    super.performLayout();
    RenderObject? ancestor = parent;
    while (ancestor != null && ancestor is! _RenderMapCardMarker) {
      ancestor = ancestor.parent;
    }
    if (ancestor is _RenderMapCardMarker) {
      ancestor.contentSize = size;
      final nextClip = ancestor.stackOrder != null &&
          ancestor.naturalHeight > size.height + 0.5;
      if (nextClip != _clip) {
        _clip = nextClip;
        markNeedsPaint();
      }
    }
  }

  bool _clip = false;
  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_clip && child != null) {
      _clipLayer.layer = context.pushClipRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        super.paint,
        oldLayer: _clipLayer.layer,
      );
    } else {
      _clipLayer.layer = null;
      super.paint(context, offset);
    }
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }
}

class _NaturalCardSize extends SingleChildRenderObjectWidget {
  const _NaturalCardSize({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderNaturalCardSize();
}

class _RenderNaturalCardSize extends RenderProxyBox {
  @override
  void performLayout() {
    super.performLayout();
    RenderObject? ancestor = parent;
    while (ancestor != null && ancestor is! _RenderMapCardMarker) {
      ancestor = ancestor.parent;
    }
    if (ancestor is _RenderMapCardMarker) {
      if (ancestor.recordedNaturalHeight != size.height) {
        ancestor.recordedNaturalHeight = size.height;
        ancestor._stack?._scheduleCheck();
      }
    }
  }
}

/// Reports the controller and the bottom cards to the map stack.
class _MapCardMarker extends SingleChildRenderObjectWidget {
  const _MapCardMarker({
    required this.controller,
    required this.stackOrder,
    required super.child,
  });

  final bool controller;
  final MapCardOrder? stackOrder;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMapCardMarker(controller, stackOrder);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMapCardMarker renderObject,
  ) {
    renderObject.controller = controller;
    if (renderObject.stackOrder != stackOrder) {
      renderObject.stackOrder = stackOrder;
      renderObject._stack?._scheduleCheck();
    }
  }
}

class _RenderMapCardMarker extends RenderProxyBox {
  _RenderMapCardMarker(this.controller, this.stackOrder);

  bool controller;
  MapCardOrder? stackOrder;
  double recordedNaturalHeight = 0;

  double get naturalHeight => recordedNaturalHeight;
  Size recordedSize = Size.zero;
  Size contentSize = Size.zero;
  _RenderMapMenuLayerStack? _stack;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    RenderObject? ancestor = parent;
    while (ancestor != null && ancestor is! _RenderMapMenuLayerStack) {
      ancestor = ancestor.parent;
    }
    _stack = ancestor as _RenderMapMenuLayerStack?;
    _stack?._markers.add(this);
    _stack?._scheduleCheck();
  }

  @override
  void detach() {
    final stack = _stack;
    stack?._markers.remove(this);
    _stack = null;
    super.detach();
    if (stack != null && stack.attached) stack._scheduleCheck();
  }

  @override
  void performLayout() {
    super.performLayout();
    recordedSize = size;
    // A nested card, such as the good-wind bar, can change inside a
    // full-size overlay without the map stack laying out again.
    _stack?._scheduleCheck();
  }
}

/// Marks a direct render child of [MapMenuLayerStack] (inside its
/// [Positioned]) that is drawn above every other layer while a menu is open.
class MapMenuForeground extends SingleChildRenderObjectWidget {
  const MapMenuForeground({super.key, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMapMenuForeground();
}

class _RenderMapMenuForeground extends RenderProxyBox {}

/// The map's main stack. Hides bottom cards and raises the menus while a
/// map menu is open.
class MapMenuLayerStack extends StatelessWidget {
  const MapMenuLayerStack({
    super.key,
    required this.menuOpen,
    required this.children,
  });

  final bool menuOpen;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MapMenuScope(
    open: menuOpen,
    child: _MapMenuLayerInnerStack(
      menuOpen: menuOpen,
      topLimit: (MediaQuery.maybePaddingOf(context)?.top ?? 0) + 8,
      children: children,
    ),
  );
}

/// The map's main stack. While a menu is open, the menus and their dismiss
/// barrier are painted, and hit-tested, above every card and banner. Widgets
/// keep their place in the tree, so opening and closing a menu never resets
/// state, and when the menu is closed the usual order is unchanged.
class _MapMenuLayerInnerStack extends Stack {
  const _MapMenuLayerInnerStack({
    required this.menuOpen,
    required this.topLimit,
    required super.children,
  });

  final bool menuOpen;
  final double topLimit;

  @override
  RenderStack createRenderObject(BuildContext context) {
    return _RenderMapMenuLayerStack(
      alignment: alignment,
      textDirection: textDirection ?? Directionality.maybeOf(context),
      fit: fit,
      clipBehavior: clipBehavior,
      menuOpen: menuOpen,
      topLimit: topLimit,
    );
  }

  @override
  void updateRenderObject(BuildContext context, RenderStack renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderMapMenuLayerStack)
      ..menuOpen = menuOpen
      ..topLimit = topLimit;
  }
}

class _RenderMapMenuLayerStack extends RenderStack {
  _RenderMapMenuLayerStack({
    required super.alignment,
    required super.textDirection,
    required super.fit,
    required super.clipBehavior,
    required bool menuOpen,
    required double topLimit,
  }) : _menuOpen = menuOpen,
       _topLimit = topLimit;

  final Set<_RenderMapCardMarker> _markers = {};
  bool _checkScheduled = false;
  bool _wasNarrowed = false;
  static const double _gap = 8;

  double _topLimit;
  set topLimit(double value) {
    if (value == _topLimit) return;
    _topLimit = value;
    markNeedsLayout();
  }

  bool _menuOpen;
  set menuOpen(bool value) {
    if (_menuOpen == value) return;
    _menuOpen = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  void _scheduleCheck() {
    if (_checkScheduled) return;
    if (!_markers.any(
          (m) => m.controller || m.stackOrder == MapCardOrder.stand,
        ) &&
        _lastStackSignature.isEmpty) {
      return;
    }
    _checkScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (attached && _needsCheck()) markNeedsLayout();
    });
  }

  Rect _rectOf(_RenderMapCardMarker box) => MatrixUtils.transformRect(
    box.getTransformTo(this),
    Offset.zero & box.recordedSize,
  );

  RenderBox? _directChild(RenderBox box) {
    RenderBox current = box;
    while (current.parent != this) {
      final p = current.parent;
      if (p is! RenderBox) return null;
      current = p;
    }
    return current;
  }

  _RenderMapCardMarker? _controller() {
    for (final m in _markers) {
      if (m.controller && m.attached && m.hasSize) return m;
    }
    return null;
  }

  List<_RenderMapCardMarker> _visibleCards() => [
    for (final m in _markers)
      if (!m.controller &&
          m.attached &&
          m.hasSize &&
          !m.recordedSize.isEmpty &&
          !m.contentSize.isEmpty)
        m,
  ];

  double _topAboveCards(Rect controller, List<Rect> cards) {
    var y = controller.top;
    for (var pass = 0; pass <= cards.length; pass++) {
      final current = Rect.fromLTWH(
        controller.left,
        y,
        controller.width,
        controller.height,
      );
      var moved = false;
      for (final card in cards) {
        if (current.overlaps(card)) {
          y = card.top - _gap - controller.height;
          moved = true;
        }
      }
      if (!moved) break;
    }
    return y;
  }


  String _lastStackSignature = '';
  bool _stacked = false;

  List<_RenderMapCardMarker> _stackCards() {
    final visible = _visibleCards()
        .where(
          (m) =>
              m.stackOrder != null &&
              _directChild(m) == m &&
              (m.parentData as StackParentData).bottom != null,
        )
        .toList();
    if (!visible.any((m) => m.stackOrder == MapCardOrder.stand) ||
        visible.length < 2) {
      return [];
    }
    final order = getChildrenAsList();
    visible.sort((a, b) {
      final byRole = a.stackOrder!.index.compareTo(b.stackOrder!.index);
      if (byRole != 0) return byRole;
      return order.indexOf(a).compareTo(order.indexOf(b));
    });
    return visible;
  }

  String _stackSignature(List<_RenderMapCardMarker> cards) {
    if (cards.isEmpty) return '';
    return [
      for (final m in cards)
        '${identityHashCode(m)}:${m.naturalHeight.toStringAsFixed(1)}',
    ].join('|');
  }

  bool _needsStackCheck() {
    if (!hasSize) return false;
    final cards = _stackCards();
    if (_stackSignature(cards) != _lastStackSignature) {
      // Avoid repeating the layout if the only difference is one that the
      // layout itself settled on.
      return true;
    }
    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        final overlap = _rectOf(cards[i]).intersect(_rectOf(cards[j]));
        if (overlap.width > 0.5 && overlap.height > 0.5) return true;
      }
    }
    return false;
  }

  /// Gives small cards their full height and shares what remains between
  /// the taller ones.
  List<double> _fitHeights(List<double> heights, double available) {
    final result = List<double>.from(heights);
    final total = heights.fold<double>(0, (sum, h) => sum + h);
    if (total <= available) return result;
    final indices = List<int>.generate(heights.length, (i) => i)
      ..sort((a, b) => heights[a].compareTo(heights[b]));
    var remaining = available < 0 ? 0.0 : available;
    for (var i = 0; i < indices.length; i++) {
      final share = remaining / (indices.length - i);
      final index = indices[i];
      final h = heights[index] < share ? heights[index] : share;
      result[index] = h.floorToDouble();
      remaining -= result[index];
    }
    return result;
  }

  void _layoutStackedCards() {
    _stacked = false;
    final cards = _stackCards();
    if (cards.isEmpty) {
      _lastStackSignature = '';
      return;
    }
    _stacked = true;
    final bottom = _rectOf(cards.first).bottom;
    final heights = [for (final m in cards) m.naturalHeight];
    final gaps = _gap * (cards.length - 1);

    var top = _topLimit;
    final controller = _controller();
    if (controller != null) {
      final reserved = top + controller.recordedSize.height + _gap;
      final room = bottom - reserved - gaps;
      // Keep the 3D controller above the cards when every card can still
      // have a usable height. Otherwise the controller narrows the cards.
      if (room >= cards.length * 72) top = reserved;
    }

    final fitted = _fitHeights(heights, bottom - top - gaps);
    var cursor = bottom;
    for (var i = 0; i < cards.length; i++) {
      final m = cards[i];
      final data = m.parentData! as StackParentData;
      if (fitted[i] < m.size.height - 0.5) {
        final c = data.positionedChildConstraints(size);
        m.layout(
          BoxConstraints(
            minWidth: c.minWidth,
            maxWidth: c.maxWidth,
            maxHeight: fitted[i],
          ),
          parentUsesSize: true,
        );
      }
      final rect = _rectOf(m);
      data.offset = Offset(
        data.offset.dx,
        data.offset.dy + cursor - rect.bottom,
      );
      cursor = _rectOf(m).top - _gap;
    }
    _lastStackSignature = _stackSignature(cards);
    markNeedsSemanticsUpdate();
  }

  bool _needsCheck() {
    if (_needsStackCheck()) return true;
    final controller = _controller();
    if (controller == null || !hasSize) return false;
    final direct = _directChild(controller);
    if (direct == null || !direct.hasSize) return false;
    final data = direct.parentData! as StackParentData;
    if (data.bottom == null) return false;
    final c = _rectOf(controller);
    final cards = _visibleCards().map(_rectOf).toList();
    if (cards.any((card) => card.overlaps(c))) return true;
    final naturalY = size.height - data.bottom! - direct.size.height;
    final shift = data.offset.dy - naturalY;
    final natural = c.shift(Offset(0, -shift));
    final desired = _topAboveCards(natural, cards);
    if (desired < _topLimit && cards.any((card) => card.overlaps(natural))) {
      return !_wasNarrowed;
    }
    return (desired - c.top).abs() > 0.5;
  }

  @override
  void performLayout() {
    super.performLayout();
    _layoutStackedCards();
    _wasNarrowed = false;
    final controller = _controller();
    if (controller == null) return;
    final direct = _directChild(controller);
    if (direct == null) return;

    final c = _rectOf(controller);
    final cards = _visibleCards();
    final rects = cards.map(_rectOf).toList();
    if (!rects.any((card) => card.overlaps(c))) return;

    final desired = _topAboveCards(c, rects);
    if (desired >= _topLimit) {
      final data = direct.parentData! as StackParentData;
      data.offset = Offset(data.offset.dx, data.offset.dy + desired - c.top);
      markNeedsSemanticsUpdate();
      return;
    }

    // On a short screen a very tall card may leave no room above it. Keep
    // the controller in place and end the overlapping cards to its left.
    _wasNarrowed = true;
    final handled = <RenderBox>{};
    for (var i = 0; i < cards.length; i++) {
      if (!rects[i].overlaps(c)) continue;
      final child = _directChild(cards[i]);
      if (child == null || !handled.add(child)) continue;
      final data = child.parentData! as StackParentData;
      final left = data.offset.dx;
      final previousBottom = data.offset.dy + child.size.height;
      final width = c.left - _gap - left;
      if (width <= 0 || width >= child.size.width) continue;
      child.layout(
        BoxConstraints(
          minWidth: width,
          maxWidth: width,
          maxHeight: child.constraints.maxHeight,
        ),
        parentUsesSize: true,
      );
      if (data.bottom != null) {
        data.offset = Offset(
          left,
          _stacked && child is _RenderMapCardMarker && child.stackOrder != null
              ? previousBottom - child.size.height
              : size.height - data.bottom! - child.size.height,
        );
      }
    }
    markNeedsSemanticsUpdate();
  }

  List<RenderBox> _ordered() {
    final children = getChildrenAsList();
    if (!_menuOpen) return children;
    return [
      ...children.where((child) => child is! _RenderMapMenuForeground),
      ...children.whereType<_RenderMapMenuForeground>(),
    ];
  }

  @override
  void paintStack(PaintingContext context, Offset offset) {
    if (!_menuOpen) {
      super.paintStack(context, offset);
      return;
    }
    for (final child in _ordered()) {
      final data = child.parentData! as StackParentData;
      context.paintChild(child, data.offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (!_menuOpen) return super.hitTestChildren(result, position: position);
    final children = _ordered();
    for (var i = children.length - 1; i >= 0; i--) {
      final child = children[i];
      final data = child.parentData! as StackParentData;
      final hit = result.addWithPaintOffset(
        offset: data.offset,
        position: position,
        hitTest: (BoxHitTestResult result, Offset transformed) =>
            child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    for (final child in _ordered()) {
      visitor(child);
    }
  }
}
