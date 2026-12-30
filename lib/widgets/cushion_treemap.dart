import 'dart:math';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../services/disk_scanner_service.dart';

/// A single rendered leaf rectangle inside the Squarified Cushion Treemap.
class TreemapLeafRect {
  final DiskNode node;
  final DiskNode? parentFolder;
  final Rect rect;
  final Color baseColor;
  final String extension;

  const TreemapLeafRect({
    required this.node,
    required this.parentFolder,
    required this.rect,
    required this.baseColor,
    required this.extension,
  });
}

/// An outer containment frame for a top-level folder inside the zoomed view.
class TreemapGroupRect {
  final DiskNode folder;
  final Rect rect;
  final bool showHeader;

  const TreemapGroupRect({
    required this.folder,
    required this.rect,
    required this.showHeader,
  });
}

class TreemapLayoutResult {
  final List<TreemapGroupRect> groups;
  final List<TreemapLeafRect> leaves;

  const TreemapLayoutResult({
    required this.groups,
    required this.leaves,
  });
}

/// Computes a high-performance Squarified Treemap layout (Bruls, Huizing, van Wijk)
/// with 2-level hierarchical folder containment, capped to [maxLeaves] visible
/// chunks so 60fps interaction is guaranteed even on 500k+ file drives.
TreemapLayoutResult computeSquarifiedTreemap({
  required DiskNode root,
  required Rect bounds,
  int maxTopItems = 85,
  int maxLeaves = 1100,
}) {
  if (bounds.width < 4 || bounds.height < 4 || root.children.isEmpty) {
    return const TreemapLayoutResult(groups: [], leaves: []);
  }

  final topCandidates = root.children
      .where((c) => c.size > 0)
      .take(maxTopItems)
      .toList(growable: false);
  if (topCandidates.isEmpty) {
    return const TreemapLayoutResult(groups: [], leaves: []);
  }

  final topRects = _squarify(topCandidates, bounds);
  final groups = <TreemapGroupRect>[];
  final leaves = <TreemapLeafRect>[];

  for (int i = 0; i < topCandidates.length && i < topRects.length; i++) {
    final child = topCandidates[i];
    final rect = topRects[i];
    if (rect.width < 2 || rect.height < 2) continue;

    if (!child.isDirectory || child.children.isEmpty || rect.width < 24 || rect.height < 24) {
      final color = child.isDirectory
          ? _dominantFolderColor(child)
          : DiskCategoryPalette.colorForExtension(child.extension);
      leaves.add(TreemapLeafRect(
        node: child,
        parentFolder: root,
        rect: rect,
        baseColor: color,
        extension: child.isDirectory ? '' : child.extension,
      ));
      continue;
    }

    // Outer hierarchical containment frame for this folder
    final showHeader = rect.width >= 96 && rect.height >= 44;
    groups.add(TreemapGroupRect(
      folder: child,
      rect: rect,
      showHeader: showHeader,
    ));

    final innerRect = Rect.fromLTRB(
      rect.left + 2.5,
      rect.top + (showHeader ? 16.0 : 2.5),
      rect.right - 2.5,
      rect.bottom - 2.5,
    );
    if (innerRect.width < 4 || innerRect.height < 4) continue;

    final remainingBudget = maxLeaves - leaves.length;
    if (remainingBudget <= 0) break;

    final subBudget = max(4, min(remainingBudget, (rect.width * rect.height / 420).round().clamp(4, 48)));
    final subItems = child.children
        .where((c) => c.size > 0)
        .take(subBudget)
        .toList(growable: false);

    if (subItems.isEmpty) {
      leaves.add(TreemapLeafRect(
        node: child,
        parentFolder: root,
        rect: innerRect,
        baseColor: _dominantFolderColor(child),
        extension: '',
      ));
      continue;
    }

    final subRects = _squarify(subItems, innerRect);
    for (int j = 0; j < subItems.length && j < subRects.length; j++) {
      final sub = subItems[j];
      final sRect = subRects[j];
      if (sRect.width < 2 || sRect.height < 2) continue;
      final color = sub.isDirectory
          ? _dominantFolderColor(sub)
          : DiskCategoryPalette.colorForExtension(sub.extension);
      leaves.add(TreemapLeafRect(
        node: sub,
        parentFolder: child,
        rect: sRect,
        baseColor: color,
        extension: sub.isDirectory ? '' : sub.extension,
      ));
    }
  }

  return TreemapLayoutResult(groups: groups, leaves: leaves);
}

Color _dominantFolderColor(DiskNode folder) {
  // Sample top children to pick a representative family color for collapsed folders
  for (final c in folder.children.take(6)) {
    if (!c.isDirectory && c.extension.isNotEmpty) {
      return DiskCategoryPalette.colorForExtension(c.extension);
    }
  }
  final lower = folder.name.toLowerCase();
  if (lower.contains('windows') || lower.contains('system') || lower.contains('driver')) {
    return DiskCategoryPalette.system;
  }
  if (lower.contains('program') || lower.contains('app') || lower.contains('bin')) {
    return DiskCategoryPalette.executable;
  }
  if (lower.contains('video') || lower.contains('media') || lower.contains('photo') || lower.contains('music')) {
    return DiskCategoryPalette.media;
  }
  if (lower.contains('temp') || lower.contains('cache') || lower.contains('log')) {
    return DiskCategoryPalette.temporary;
  }
  if (lower.contains('game') || lower.contains('steam') || lower.contains('archive')) {
    return DiskCategoryPalette.archive;
  }
  return DiskCategoryPalette.document;
}

/// Core Bruls-Huizing-van Wijk Squarified Treemap subdivision.
List<Rect> _squarify(List<DiskNode> items, Rect bounds) {
  final totalValue = items.fold<double>(0.0, (acc, n) => acc + n.size.toDouble());
  if (totalValue <= 0 || bounds.width <= 0 || bounds.height <= 0) {
    return const [];
  }

  final totalArea = bounds.width * bounds.height;
  final areas = items.map((n) => (n.size / totalValue) * totalArea).toList(growable: false);

  final results = List<Rect>.filled(items.length, Rect.zero);
  Rect remaining = bounds;
  int idx = 0;

  while (idx < items.length && remaining.width > 0.5 && remaining.height > 0.5) {
    final shortSide = min(remaining.width, remaining.height);
    final rowIndices = <int>[idx];
    double rowSum = areas[idx];
    idx++;

    while (idx < items.length) {
      final candidateArea = areas[idx];
      final currentWorst = _worstAspectRatio(rowIndices, areas, rowSum, shortSide);
      final nextWorst = _worstAspectRatioWith(rowIndices, areas, rowSum + candidateArea, candidateArea, shortSide);
      if (nextWorst <= currentWorst) {
        rowIndices.add(idx);
        rowSum += candidateArea;
        idx++;
      } else {
        break;
      }
    }

    // Lay out this row along the short side of [remaining]
    final horizontalStrip = remaining.width >= remaining.height;
    if (horizontalStrip) {
      final stripWidth = min(remaining.width, rowSum / max(1.0, remaining.height));
      double y = remaining.top;
      for (final rIdx in rowIndices) {
        final h = rowSum > 0 ? (areas[rIdx] / rowSum) * remaining.height : 0.0;
        results[rIdx] = Rect.fromLTWH(remaining.left, y, stripWidth, h);
        y += h;
      }
      remaining = Rect.fromLTRB(
        remaining.left + stripWidth,
        remaining.top,
        remaining.right,
        remaining.bottom,
      );
    } else {
      final stripHeight = min(remaining.height, rowSum / max(1.0, remaining.width));
      double x = remaining.left;
      for (final rIdx in rowIndices) {
        final w = rowSum > 0 ? (areas[rIdx] / rowSum) * remaining.width : 0.0;
        results[rIdx] = Rect.fromLTWH(x, remaining.top, w, stripHeight);
        x += w;
      }
      remaining = Rect.fromLTRB(
        remaining.left,
        remaining.top + stripHeight,
        remaining.right,
        remaining.bottom,
      );
    }
  }

  return results;
}

double _worstAspectRatio(List<int> row, List<double> areas, double sum, double side) {
  if (row.isEmpty || sum <= 0 || side <= 0) return double.infinity;
  double maxA = 0.0;
  double minA = double.infinity;
  for (final i in row) {
    final a = areas[i];
    if (a > maxA) maxA = a;
    if (a < minA) minA = a;
  }
  if (minA <= 0) return double.infinity;
  final s2 = side * side;
  final sum2 = sum * sum;
  return max((s2 * maxA) / sum2, sum2 / (s2 * minA));
}

double _worstAspectRatioWith(
  List<int> row,
  List<double> areas,
  double nextSum,
  double nextArea,
  double side,
) {
  if (nextSum <= 0 || side <= 0) return double.infinity;
  double maxA = nextArea;
  double minA = nextArea;
  for (final i in row) {
    final a = areas[i];
    if (a > maxA) maxA = a;
    if (a < minA) minA = a;
  }
  if (minA <= 0) return double.infinity;
  final s2 = side * side;
  final sum2 = nextSum * nextSum;
  return max((s2 * maxA) / sum2, sum2 / (s2 * minA));
}

// ============================================================================
// Interactive Cushion Treemap Widget
// ============================================================================

class CushionTreemap extends StatefulWidget {
  final DiskScanResult scanResult;
  final DiskNode zoomRoot;
  final int? selectedNodeId;
  final String? highlightedExtension;
  final Color surfaceColor;
  final Color borderColor;
  final Color accentColor;
  final ValueChanged<DiskNode> onSelectNode;
  final ValueChanged<DiskNode> onZoomFolder;
  final void Function(DiskNode node, Offset globalPosition) onContextMenu;

  const CushionTreemap({
    super.key,
    required this.scanResult,
    required this.zoomRoot,
    required this.selectedNodeId,
    required this.highlightedExtension,
    required this.surfaceColor,
    required this.borderColor,
    required this.accentColor,
    required this.onSelectNode,
    required this.onZoomFolder,
    required this.onContextMenu,
  });

  @override
  State<CushionTreemap> createState() => _CushionTreemapState();
}

class _CushionTreemapState extends State<CushionTreemap> {
  TreemapLayoutResult? _cachedLayout;
  int? _cachedZoomId;
  Size? _cachedSize;

  TreemapLeafRect? _hoveredLeaf;
  Offset _hoverPos = Offset.zero;
  DateTime? _lastTapAt;
  int? _lastTapNodeId;

  TreemapLayoutResult _getLayout(Size size) {
    if (_cachedLayout != null &&
        _cachedZoomId == widget.zoomRoot.id &&
        _cachedSize == size) {
      return _cachedLayout!;
    }
    _cachedZoomId = widget.zoomRoot.id;
    _cachedSize = size;
    _cachedLayout = computeSquarifiedTreemap(
      root: widget.zoomRoot,
      bounds: Offset.zero & size,
    );
    return _cachedLayout!;
  }

  TreemapLeafRect? _hitTest(Offset localPos) {
    final layout = _cachedLayout;
    if (layout == null) return null;
    for (int i = layout.leaves.length - 1; i >= 0; i--) {
      final leaf = layout.leaves[i];
      if (leaf.rect.contains(localPos)) {
        return leaf;
      }
    }
    return null;
  }

  bool _isSelectedOrDescendant(TreemapLeafRect leaf) {
    final selId = widget.selectedNodeId;
    if (selId == null) return false;
    if (leaf.node.id == selId || leaf.parentFolder?.id == selId) return true;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final layout = _getLayout(size);

        return MouseRegion(
          cursor: _hoveredLeaf != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onHover: (event) {
            final hit = _hitTest(event.localPosition);
            if (hit?.node.id != _hoveredLeaf?.node.id ||
                (hit != null && (event.localPosition - _hoverPos).distance > 3)) {
              setState(() {
                _hoveredLeaf = hit;
                _hoverPos = event.localPosition;
              });
            }
          },
          onExit: (_) {
            if (_hoveredLeaf != null) {
              setState(() => _hoveredLeaf = null);
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final hit = _hitTest(details.localPosition);
              if (hit == null) return;

              final now = DateTime.now();
              final isDoubleTap = _lastTapNodeId == hit.node.id &&
                  _lastTapAt != null &&
                  now.difference(_lastTapAt!).inMilliseconds <= 380;

              if (isDoubleTap) {
                _lastTapAt = null;
                _lastTapNodeId = null;
                if (hit.node.isDirectory) {
                  widget.onZoomFolder(hit.node);
                } else if (hit.parentFolder != null &&
                    hit.parentFolder!.id != widget.zoomRoot.id) {
                  widget.onZoomFolder(hit.parentFolder!);
                }
              } else {
                _lastTapAt = now;
                _lastTapNodeId = hit.node.id;
                widget.onSelectNode(hit.node);
              }
            },
            onSecondaryTapUp: (details) {
              final hit = _hitTest(details.localPosition);
              if (hit != null) {
                widget.onSelectNode(hit.node);
                widget.onContextMenu(hit.node, details.globalPosition);
              }
            },
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    size: size,
                    painter: _CushionTreemapPainter(
                      layout: layout,
                      hoveredNodeId: _hoveredLeaf?.node.id,
                      selectedNodeId: widget.selectedNodeId,
                      highlightedExtension: widget.highlightedExtension,
                      surfaceColor: widget.surfaceColor,
                      accentColor: widget.accentColor,
                      isSelectedPredicate: _isSelectedOrDescendant,
                    ),
                  ),
                ),

                // Frosted-glass floating hover tooltip
                if (_hoveredLeaf != null)
                  _buildHoverTooltip(context, _hoveredLeaf!, size),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHoverTooltip(
    BuildContext context,
    TreemapLeafRect leaf,
    Size bounds,
  ) {
    final node = leaf.node;
    final fullPath = widget.scanResult.fullPathOf(node);
    final totalDrive = max(1, widget.scanResult.root.size);
    final pct = (node.size / totalDrive) * 100.0;
    final modStr = node.modifiedDate != null
        ? DateFormat('yyyy-MM-dd HH:mm').format(node.modifiedDate!)
        : '-';

    const tooltipW = 310.0;
    const tooltipH = 88.0;
    double left = _hoverPos.dx + 14;
    double top = _hoverPos.dy + 14;
    if (left + tooltipW > bounds.width - 8) {
      left = max(8, _hoverPos.dx - tooltipW - 14);
    }
    if (top + tooltipH > bounds.height - 8) {
      top = max(8, _hoverPos.dy - tooltipH - 14);
    }

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        child: Container(
          width: tooltipW,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xE810141E),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: leaf.baseColor.withValues(alpha: 0.75),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: leaf.baseColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      node.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  Text(
                    formatDiskBytes(node.size),
                    style: TextStyle(
                      color: leaf.baseColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                fullPath,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.68),
                  fontSize: 10,
                  fontFamily: 'Consolas',
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    '${pct.toStringAsFixed(2)}% of scanned',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.8),
                      fontSize: 10,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'Modified: $modStr',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.62),
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CushionTreemapPainter extends CustomPainter {
  final TreemapLayoutResult layout;
  final int? hoveredNodeId;
  final int? selectedNodeId;
  final String? highlightedExtension;
  final Color surfaceColor;
  final Color accentColor;
  final bool Function(TreemapLeafRect leaf) isSelectedPredicate;

  _CushionTreemapPainter({
    required this.layout,
    required this.hoveredNodeId,
    required this.selectedNodeId,
    required this.highlightedExtension,
    required this.surfaceColor,
    required this.accentColor,
    required this.isSelectedPredicate,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Deep dark canvas background
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = surfaceColor,
    );

    final extFilter = highlightedExtension?.toLowerCase();

    // 1. Paint parent folder outer containment frames
    for (final group in layout.groups) {
      final isSelGroup = selectedNodeId == group.folder.id;
      final rrect = RRect.fromRectAndRadius(
        group.rect.deflate(0.75),
        const Radius.circular(5),
      );
      canvas.drawRRect(
        rrect,
        Paint()..color = const Color(0xFF141925).withValues(alpha: 0.72),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelGroup ? 1.8 : 0.9
          ..color = isSelGroup
              ? accentColor.withValues(alpha: 0.95)
              : Colors.white.withValues(alpha: 0.14),
      );

      if (group.showHeader) {
        final label = '${group.folder.name} (${formatDiskBytes(group.folder.size)})';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.82),
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
          maxLines: 1,
          ellipsis: '...',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: max(0, group.rect.width - 10));
        tp.paint(canvas, Offset(group.rect.left + 5, group.rect.top + 2.5));
      }
    }

    // 2. Paint 2.5D cushion-shaded file/folder chunks
    for (final leaf in layout.leaves) {
      final inset = leaf.rect.width > 8 && leaf.rect.height > 8 ? 1.0 : 0.4;
      final r = leaf.rect.deflate(inset);
      if (r.width <= 0.5 || r.height <= 0.5) continue;

      final isHovered = hoveredNodeId == leaf.node.id;
      final isSelected = isSelectedPredicate(leaf);
      final matchesExt = extFilter == null ||
          (leaf.extension.isNotEmpty && leaf.extension.toLowerCase() == extFilter);
      final alphaScale = matchesExt ? 1.0 : 0.24;

      final base = leaf.baseColor;
      final hsl = HSLColor.fromColor(base);
      final topLight = hsl
          .withLightness((hsl.lightness + (isHovered ? 0.14 : 0.08)).clamp(0.18, 0.78))
          .toColor()
          .withValues(alpha: 0.92 * alphaScale);
      final bottomDark = hsl
          .withLightness((hsl.lightness - 0.18).clamp(0.10, 0.55))
          .toColor()
          .withValues(alpha: 0.95 * alphaScale);

      final rrect = RRect.fromRectAndRadius(
        r,
        Radius.circular(r.width > 12 && r.height > 12 ? 4.0 : 2.0),
      );

      // 2.5D cushion gradient fill
      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [topLight, base.withValues(alpha: 0.88 * alphaScale), bottomDark],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(r);
      canvas.drawRRect(rrect, fillPaint);

      // Subtle inner glass highlight on larger blocks
      if (r.width >= 18 && r.height >= 14 && matchesExt) {
        final glowPaint = Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.55, -0.6),
            radius: 1.15,
            colors: [
              Colors.white.withValues(alpha: isHovered ? 0.26 : 0.14),
              Colors.transparent,
            ],
          ).createShader(r);
        canvas.drawRRect(rrect, glowPaint);
      }

      // Micro-border / active highlight border
      final borderPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isHovered
            ? 2.0
            : (isSelected ? 1.8 : 0.75)
        ..color = isHovered
            ? Colors.white.withValues(alpha: 0.95)
            : (isSelected
                ? accentColor
                : (extFilter != null && matchesExt
                    ? Colors.white.withValues(alpha: 0.72)
                    : Colors.black.withValues(alpha: 0.42)));
      canvas.drawRRect(rrect, borderPaint);

      // Legible label inside larger chunks
      if (r.width >= 66 && r.height >= 22 && alphaScale > 0.5) {
        final title = '${leaf.node.name} (${formatDiskBytes(leaf.node.size)})';
        final tp = TextPainter(
          text: TextSpan(
            text: title,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: r.width >= 130 && r.height >= 36 ? 11.0 : 9.8,
              fontWeight: FontWeight.w600,
              shadows: const [
                Shadow(color: Color(0xCC000000), blurRadius: 3, offset: Offset(0, 1)),
              ],
            ),
          ),
          maxLines: r.height >= 40 ? 2 : 1,
          ellipsis: '...',
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: max(0, r.width - 10));
        tp.paint(canvas, Offset(r.left + 5, r.top + 4));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CushionTreemapPainter oldDelegate) {
    return oldDelegate.layout != layout ||
        oldDelegate.hoveredNodeId != hoveredNodeId ||
        oldDelegate.selectedNodeId != selectedNodeId ||
        oldDelegate.highlightedExtension != highlightedExtension ||
        oldDelegate.surfaceColor != surfaceColor;
  }
}
