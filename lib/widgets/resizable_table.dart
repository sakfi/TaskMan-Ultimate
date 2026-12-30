import 'dart:math';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/gestures.dart';

/// Column specification for any resizable table in TaskMan Ultimate.
class TableColumnSpec {
  final String key;
  final double defaultWidth;
  final double minWidth;
  final double maxWidth;

  const TableColumnSpec({
    required this.key,
    required this.defaultWidth,
    this.minWidth = 60.0,
    this.maxWidth = 900.0,
  });
}

/// Coordinates active column resize state with [ResizableTableViewport] so
/// horizontal scrolling is locked while dragging a column border.
class _ResizableTableScope extends InheritedWidget {
  final ValueNotifier<bool> isResizingColumn;

  const _ResizableTableScope({
    required this.isResizingColumn,
    required super.child,
  });

  static _ResizableTableScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_ResizableTableScope>();
  }

  @override
  bool updateShouldNotify(_ResizableTableScope oldWidget) {
    return isResizingColumn != oldWidget.isResizingColumn;
  }
}

/// Interactive column header wrapper with a zero-slop raw-pointer right-edge
/// resize handle, `col-resize` hover cursor, hover/drag divider highlight,
/// and double-click reset. Dragging or double-clicking the handle never
/// triggers [onTap] and never competes with horizontal scrolling.
class ResizableHeaderCell extends StatefulWidget {
  final double width;
  final double minWidth;
  final double maxWidth;
  final Color dividerColor;
  final Color highlightColor;
  final Widget child;
  final VoidCallback? onTap;
  final ValueChanged<double> onResize;
  final VoidCallback? onDoubleClickResize;

  const ResizableHeaderCell({
    super.key,
    required this.width,
    required this.minWidth,
    this.maxWidth = 900.0,
    required this.dividerColor,
    required this.highlightColor,
    required this.child,
    this.onTap,
    required this.onResize,
    this.onDoubleClickResize,
  });

  @override
  State<ResizableHeaderCell> createState() => _ResizableHeaderCellState();
}

class _ResizableHeaderCellState extends State<ResizableHeaderCell> {
  static const double _handleWidth = 12.0;

  bool _hoveringHandle = false;
  bool _dragging = false;
  int? _activePointer;
  double _dragStartGlobalX = 0.0;
  double _dragStartWidth = 0.0;
  double _maxDragDelta = 0.0;
  DateTime? _lastClickAt;
  ValueNotifier<bool>? _scopeLock;

  void _setScrollLocked(bool locked) {
    if (locked) {
      _scopeLock = _ResizableTableScope.maybeOf(context)?.isResizingColumn;
      _scopeLock?.value = true;
    } else {
      _scopeLock?.value = false;
      _scopeLock = null;
    }
  }

  @override
  void dispose() {
    if (_dragging) {
      _scopeLock?.value = false;
      _scopeLock = null;
    }
    super.dispose();
  }

  void _handlePointerDown(PointerDownEvent event) {
    // Only respond to primary mouse button or touch/stylus
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryMouseButton) == 0) {
      return;
    }
    _activePointer = event.pointer;
    _dragStartGlobalX = event.position.dx;
    _dragStartWidth = widget.width;
    _maxDragDelta = 0.0;
    _setScrollLocked(true);
    setState(() => _dragging = true);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_dragging || event.pointer != _activePointer) return;
    final delta = event.position.dx - _dragStartGlobalX;
    if (delta.abs() > _maxDragDelta) {
      _maxDragDelta = delta.abs();
    }
    final next = (_dragStartWidth + delta).clamp(
      widget.minWidth,
      widget.maxWidth,
    );
    if ((next - widget.width).abs() >= 0.5) {
      widget.onResize(next);
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) return;
    final wasClick = _maxDragDelta < 4.0;
    _activePointer = null;
    _setScrollLocked(false);
    setState(() => _dragging = false);

    if (wasClick && widget.onDoubleClickResize != null) {
      final now = DateTime.now();
      final prev = _lastClickAt;
      if (prev != null && now.difference(prev).inMilliseconds <= 380) {
        _lastClickAt = null;
        widget.onDoubleClickResize?.call();
      } else {
        _lastClickAt = now;
      }
    } else {
      _lastClickAt = null;
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _lastClickAt = null;
    _setScrollLocked(false);
    setState(() => _dragging = false);
  }

  @override
  Widget build(BuildContext context) {
    final active = _hoveringHandle || _dragging;

    return SizedBox(
      width: widget.width,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Main header area (clickable to sort, leaves room on the right for the grabber)
          Padding(
            padding: const EdgeInsets.only(right: _handleWidth),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: widget.child,
            ),
          ),

          // Right-edge draggable splitter / grabber handle (raw pointer tracking = 0px slop)
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            width: _handleWidth,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              onEnter: (_) => setState(() => _hoveringHandle = true),
              onExit: (_) => setState(() => _hoveringHandle = false),
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _handlePointerDown,
                onPointerMove: _handlePointerMove,
                onPointerUp: _handlePointerUp,
                onPointerCancel: _handlePointerCancel,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 90),
                    width: active ? 2.5 : 1.0,
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    color: active
                        ? widget.highlightColor.withValues(alpha: 0.95)
                        : widget.dividerColor.withValues(alpha: 0.5),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wraps a table header + expanded body inside a permanently mounted horizontal
/// scroll container so resizing columns never unmounts the widget subtree mid-drag
/// and smoothly scrolls when columns exceed the viewport width.
class ResizableTableViewport extends StatefulWidget {
  final double contentWidth;
  final Widget header;
  final Widget body;

  const ResizableTableViewport({
    super.key,
    required this.contentWidth,
    required this.header,
    required this.body,
  });

  @override
  State<ResizableTableViewport> createState() => _ResizableTableViewportState();
}

class _ResizableTableViewportState extends State<ResizableTableViewport> {
  final ScrollController _hController = ScrollController();
  final ValueNotifier<bool> _isResizingColumn = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _hController.dispose();
    _isResizingColumn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _ResizableTableScope(
      isResizingColumn: _isResizingColumn,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final effectiveWidth = max(constraints.maxWidth, widget.contentWidth);
          final needsHScroll = effectiveWidth > constraints.maxWidth + 0.5;

          final tableColumn = SizedBox(
            width: effectiveWidth,
            height: constraints.maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.header,
                Expanded(child: widget.body),
              ],
            ),
          );

          return ValueListenableBuilder<bool>(
            valueListenable: _isResizingColumn,
            builder: (context, isResizing, child) {
              return Scrollbar(
                controller: _hController,
                thumbVisibility: needsHScroll,
                child: SingleChildScrollView(
                  controller: _hController,
                  scrollDirection: Axis.horizontal,
                  physics: isResizing
                      ? const NeverScrollableScrollPhysics()
                      : const ClampingScrollPhysics(),
                  child: child,
                ),
              );
            },
            child: tableColumn,
          );
        },
      ),
    );
  }
}
