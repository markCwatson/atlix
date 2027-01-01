import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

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
  const MapMenuCard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hidden = MapMenuScope.isOpen(context);
    final duration = MediaQuery.maybeDisableAnimationsOf(context) == true
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return IgnorePointer(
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
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Marks a direct render child of [_MapMenuLayerInnerStack] (inside its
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
    child: _MapMenuLayerInnerStack(menuOpen: menuOpen, children: children),
  );
}

/// The map's main stack. While a menu is open, the menus and their dismiss
/// barrier are painted, and hit-tested, above every card and banner. Widgets
/// keep their place in the tree, so opening and closing a menu never resets
/// state, and when the menu is closed the usual order is unchanged.
class _MapMenuLayerInnerStack extends Stack {
  const _MapMenuLayerInnerStack({
    super.key,
    required this.menuOpen,
    required super.children,
  });

  final bool menuOpen;

  @override
  RenderStack createRenderObject(BuildContext context) {
    return _RenderMapMenuLayerStack(
      alignment: alignment,
      textDirection: textDirection ?? Directionality.maybeOf(context),
      fit: fit,
      clipBehavior: clipBehavior,
      menuOpen: menuOpen,
    );
  }

  @override
  void updateRenderObject(BuildContext context, RenderStack renderObject) {
    super.updateRenderObject(context, renderObject);
    (renderObject as _RenderMapMenuLayerStack).menuOpen = menuOpen;
  }
}

class _RenderMapMenuLayerStack extends RenderStack {
  _RenderMapMenuLayerStack({
    required super.alignment,
    required super.textDirection,
    required super.fit,
    required super.clipBehavior,
    required bool menuOpen,
  }) : _menuOpen = menuOpen;

  bool _menuOpen;
  set menuOpen(bool value) {
    if (_menuOpen == value) return;
    _menuOpen = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  List<RenderBox> _ordered() {
    final children = getChildrenAsList();
    if (!_menuOpen) return children;
    return [
      ...children.where((child) => child is! _RenderMapMenuForeground),
      ...children.where((child) => child is _RenderMapMenuForeground),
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
