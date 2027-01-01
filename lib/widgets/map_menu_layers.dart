import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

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
  });

  final Widget child;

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
                child: _MapCardContent(child: child),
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
    }
  }
}

/// Reports the controller and the bottom cards to the map stack.
class _MapCardMarker extends SingleChildRenderObjectWidget {
  const _MapCardMarker({required this.controller, required super.child});

  final bool controller;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMapCardMarker(controller);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMapCardMarker renderObject,
  ) {
    renderObject.controller = controller;
  }
}

class _RenderMapCardMarker extends RenderProxyBox {
  _RenderMapCardMarker(this.controller);

  bool controller;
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
    if (_checkScheduled || !_markers.any((m) => m.controller)) return;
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

  bool _needsCheck() {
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
          size.height - data.bottom! - child.size.height,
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
