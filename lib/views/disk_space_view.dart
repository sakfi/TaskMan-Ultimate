import 'dart:io';
import 'dart:math';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../providers/taskman_provider.dart';
import '../services/disk_scanner_service.dart';
import '../services/system_extended_service.dart';
import '../widgets/cushion_treemap.dart';
import '../widgets/resizable_table.dart';

enum _TreeSortField {
  name,
  percent,
  size,
  allocated,
  items,
  files,
  folders,
  modified,
}

class _FlattenedTreeRow {
  final DiskNode node;
  final int depth;
  final int parentSize;
  final bool isExpanded;

  const _FlattenedTreeRow({
    required this.node,
    required this.depth,
    required this.parentSize,
    required this.isExpanded,
  });
}

class DiskSpaceView extends StatefulWidget {
  const DiskSpaceView({super.key});

  @override
  State<DiskSpaceView> createState() => _DiskSpaceViewState();
}

class _DiskSpaceViewState extends State<DiskSpaceView>
    with SingleTickerProviderStateMixin {
  static final NumberFormat _intFmt = NumberFormat('#,##0');
  static final DateFormat _dateFmt = DateFormat('yyyy-MM-dd HH:mm');

  List<DiskDriveInfo> _drives = [];
  String? _selectedDriveName;
  bool _loadingDrives = true;

  bool _isScanning = false;
  DiskScanProgress? _scanProgress;
  DiskScanResult? _scanResult;
  String? _scanError;

  // Tree state
  final Set<int> _expandedIds = <int>{};
  List<_FlattenedTreeRow> _visibleRows = const [];
  final ScrollController _treeScrollController = ScrollController();
  _TreeSortField _treeSortField = _TreeSortField.size;
  bool _treeSortAsc = false;

  // Selection, zoom & cross-highlighting
  int? _selectedNodeId;
  int? _zoomRootId;
  String? _highlightedExtension;

  // Splitters
  double _treeWidthFraction = 0.68; // Left Tree vs Right Extensions
  double _treemapHeightFraction = 0.40; // Bottom Treemap vs Middle Tables

  // Animated scan glow
  late final AnimationController _scanGlowController;
  OverlayEntry? _contextMenuEntry;

  @override
  void initState() {
    super.initState();
    _scanGlowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _loadDrives();
  }

  @override
  void dispose() {
    _dismissContextMenu();
    if (_isScanning) {
      DiskScannerService.instance.cancelScan();
    }
    _scanGlowController.dispose();
    _treeScrollController.dispose();
    super.dispose();
  }

  DiskDriveInfo? get _selectedDrive {
    if (_drives.isEmpty) return null;
    for (final d in _drives) {
      if (d.name == _selectedDriveName) return d;
    }
    return _drives.first;
  }

  DiskNode? get _zoomRootNode {
    final res = _scanResult;
    if (res == null) return null;
    if (_zoomRootId != null) {
      final candidate = res.nodesById[_zoomRootId!];
      if (candidate != null && candidate.isDirectory) return candidate;
    }
    return res.root;
  }

  Future<void> _loadDrives({bool force = false}) async {
    setState(() => _loadingDrives = true);
    final list = await SystemExtendedService.instance.getDrives(force: force);
    if (!mounted) return;
    setState(() {
      _drives = list;
      _loadingDrives = false;
      if (_selectedDriveName == null ||
          !list.any((d) => d.name == _selectedDriveName)) {
        _selectedDriveName = list.isNotEmpty ? list.first.name : null;
      }
    });
  }

  Future<void> _startScan() async {
    final drive = _selectedDrive;
    if (drive == null) return;

    _dismissContextMenu();
    setState(() {
      _isScanning = true;
      _scanError = null;
      _scanProgress = const DiskScanProgress(
        stage: 'Initializing scanner...',
        progress: 0.01,
        filesScanned: 0,
        bytesScanned: 0,
        elapsed: Duration.zero,
      );
    });
    _scanGlowController.repeat(reverse: true);

    try {
      final result = await DiskScannerService.instance.scanDrive(
        driveRoot: drive.name,
        totalCapacityBytes: drive.totalBytes,
        freeBytes: drive.freeBytes,
        onProgress: (p) {
          if (mounted) {
            setState(() => _scanProgress = p);
          }
        },
      );
      if (!mounted) return;
      _scanGlowController.stop();
      _scanGlowController.reset();

      if (result == null) {
        // Cancelled
        setState(() {
          _isScanning = false;
          _scanProgress = null;
        });
        return;
      }

      setState(() {
        _isScanning = false;
        _scanProgress = null;
        _scanResult = result;
        _expandedIds
          ..clear()
          ..add(result.root.id);
        _selectedNodeId = result.root.id;
        _zoomRootId = result.root.id;
        _highlightedExtension = null;
        _rebuildVisibleRows();
      });
    } catch (e) {
      if (!mounted) return;
      _scanGlowController.stop();
      _scanGlowController.reset();
      setState(() {
        _isScanning = false;
        _scanProgress = null;
        _scanError = e.toString();
      });
    }
  }

  void _cancelScan() {
    DiskScannerService.instance.cancelScan();
    _scanGlowController.stop();
    _scanGlowController.reset();
    setState(() {
      _isScanning = false;
      _scanProgress = null;
    });
  }

  void _rebuildVisibleRows() {
    final res = _scanResult;
    if (res == null) {
      _visibleRows = const [];
      return;
    }

    final rows = <_FlattenedTreeRow>[];
    void visit(DiskNode node, int depth, int parentSize) {
      final expanded = _expandedIds.contains(node.id);
      rows.add(_FlattenedTreeRow(
        node: node,
        depth: depth,
        parentSize: parentSize,
        isExpanded: expanded,
      ));
      if (!node.isDirectory || !expanded || node.children.isEmpty) return;

      final sorted = _sortedChildren(node.children, node.size);
      // Guard ultra-large folders in the tree view to keep expansion instantaneous
      final limit = sorted.length > 2500 ? 2500 : sorted.length;
      for (int i = 0; i < limit; i++) {
        visit(sorted[i], depth + 1, node.size);
      }
    }

    visit(res.root, 0, res.root.size);
    _visibleRows = rows;
  }

  List<DiskNode> _sortedChildren(List<DiskNode> children, int parentSize) {
    if (_treeSortField == _TreeSortField.size && !_treeSortAsc) {
      return children; // Already pre-sorted descending by size
    }
    final list = List<DiskNode>.from(children);
    list.sort((a, b) {
      int cmp;
      switch (_treeSortField) {
        case _TreeSortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case _TreeSortField.percent:
        case _TreeSortField.size:
          cmp = a.size.compareTo(b.size);
          break;
        case _TreeSortField.allocated:
          cmp = a.allocated.compareTo(b.allocated);
          break;
        case _TreeSortField.items:
          cmp = a.itemsCount.compareTo(b.itemsCount);
          break;
        case _TreeSortField.files:
          cmp = a.filesCount.compareTo(b.filesCount);
          break;
        case _TreeSortField.folders:
          cmp = a.foldersCount.compareTo(b.foldersCount);
          break;
        case _TreeSortField.modified:
          cmp = a.modifiedMs.compareTo(b.modifiedMs);
          break;
      }
      return _treeSortAsc ? cmp : -cmp;
    });
    return list;
  }

  void _setTreeSort(_TreeSortField field) {
    setState(() {
      if (_treeSortField == field) {
        _treeSortAsc = !_treeSortAsc;
      } else {
        _treeSortField = field;
        _treeSortAsc = field == _TreeSortField.name;
      }
      _rebuildVisibleRows();
    });
  }

  void _toggleExpand(DiskNode node) {
    if (!node.isDirectory) return;
    setState(() {
      if (_expandedIds.contains(node.id)) {
        _expandedIds.remove(node.id);
      } else {
        _expandedIds.add(node.id);
      }
      _rebuildVisibleRows();
    });
  }

  void _selectAndRevealNode(DiskNode node, {bool scrollTree = true}) {
    final res = _scanResult;
    if (res == null) return;

    // Expand all ancestors so the node is visible in the Tree View
    final chain = res.breadcrumbPathOf(node);
    for (int i = 0; i < chain.length - 1; i++) {
      _expandedIds.add(chain[i].id);
    }

    setState(() {
      _selectedNodeId = node.id;
      _rebuildVisibleRows();
    });

    if (scrollTree && _treeScrollController.hasClients) {
      final rowIdx = _visibleRows.indexWhere((r) => r.node.id == node.id);
      if (rowIdx >= 0) {
        const rowH = 29.0;
        final target = (rowIdx * rowH - 60).clamp(
          0.0,
          _treeScrollController.position.maxScrollExtent,
        );
        _treeScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  void _zoomToFolder(DiskNode folder) {
    if (!folder.isDirectory) return;
    setState(() {
      _zoomRootId = folder.id;
      _selectedNodeId = folder.id;
      _expandedIds.add(folder.id);
      _rebuildVisibleRows();
    });
  }

  // --------------------------------------------------------------------------
  // Context Menu (Shared by Tree Rows & Treemap Chunks)
  // --------------------------------------------------------------------------

  void _dismissContextMenu() {
    _contextMenuEntry?.remove();
    _contextMenuEntry = null;
  }

  void _showNodeContextMenu(DiskNode node, Offset globalPos, dynamic skin) {
    _dismissContextMenu();
    final res = _scanResult;
    if (res == null) return;
    final fullPath = res.fullPathOf(node);
    final isRoot = node.id == res.root.id;

    final overlay = Overlay.of(context);
    final screen = MediaQuery.of(context).size;
    const menuW = 225.0;
    const menuH = 230.0;
    final left = min(globalPos.dx, max(8.0, screen.width - menuW - 8));
    final top = min(globalPos.dy, max(8.0, screen.height - menuH - 8));

    _contextMenuEntry = OverlayEntry(
      builder: (ctx) => Stack(
        children: [
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => _dismissContextMenu(),
              child: const SizedBox.expand(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  _dismissContextMenu();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Container(
                width: menuW,
                padding: const EdgeInsets.symmetric(vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF1A1F2B),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: skin.windowStroke),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.55),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                      child: Text(
                        '${node.name} (${formatDiskBytes(node.size)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: skin.textAccent,
                        ),
                      ),
                    ),
                    Divider(
                      style: DividerThemeData(
                        decoration: BoxDecoration(color: skin.tileStroke),
                      ),
                    ),
                    if (node.isDirectory)
                      _ctxMenuItem(
                        icon: FluentIcons.search,
                        label: 'Zoom Treemap Here',
                        color: skin.textPrimary,
                        onTap: () {
                          _dismissContextMenu();
                          _zoomToFolder(node);
                        },
                      ),
                    _ctxMenuItem(
                      icon: FluentIcons.folder_open,
                      label: 'Open in Explorer',
                      color: skin.textPrimary,
                      onTap: () {
                        _dismissContextMenu();
                        DiskScannerService.instance.openInExplorer(
                          fullPath,
                          isDirectory: node.isDirectory,
                        );
                      },
                    ),
                    _ctxMenuItem(
                      icon: FluentIcons.copy,
                      label: 'Copy Path',
                      color: skin.textPrimary,
                      onTap: () {
                        _dismissContextMenu();
                        Clipboard.setData(ClipboardData(text: fullPath));
                        _showToast('Path Copied', fullPath, InfoBarSeverity.info);
                      },
                    ),
                    _ctxMenuItem(
                      icon: FluentIcons.info,
                      label: 'Properties',
                      color: skin.textPrimary,
                      onTap: () {
                        _dismissContextMenu();
                        DiskScannerService.instance.showWindowsProperties(fullPath);
                      },
                    ),
                    if (!isRoot) ...[
                      Divider(
                        style: DividerThemeData(
                          decoration: BoxDecoration(color: skin.tileStroke),
                        ),
                      ),
                      _ctxMenuItem(
                        icon: FluentIcons.recycle_bin,
                        label: 'Delete to Recycle Bin',
                        color: const Color(0xFFF59E0B),
                        onTap: () async {
                          _dismissContextMenu();
                          final ok = await DiskScannerService.instance
                              .deleteToRecycleBin(fullPath, isDirectory: node.isDirectory);
                          if (!mounted) return;
                          if (ok) {
                            _removeNodeAfterDelete(node);
                            _showToast('Moved to Recycle Bin', node.name, InfoBarSeverity.success);
                          } else {
                            _showToast('Delete Failed', 'Access denied or item in use.', InfoBarSeverity.warning);
                          }
                        },
                      ),
                      _ctxMenuItem(
                        icon: FluentIcons.delete,
                        label: 'Permanently Delete...',
                        color: const Color(0xFFFB7185),
                        onTap: () {
                          _dismissContextMenu();
                          _confirmPermanentDelete(node, fullPath);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    overlay.insert(_contextMenuEntry!);
  }

  Widget _ctxMenuItem({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return HoverButton(
      onPressed: onTap,
      builder: (context, states) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          color: states.isHovered
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.transparent,
          child: Row(
            children: [
              Icon(icon, size: 13, color: color),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(fontSize: 12, color: color),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _confirmPermanentDelete(DiskNode node, String fullPath) {
    showDialog(
      context: context,
      builder: (ctx) => ContentDialog(
        title: const Text('Permanently Delete Item?'),
        content: Text(
          'This will permanently remove:\n\n$fullPath\n\n'
          'Size: ${formatDiskBytes(node.size)}\nThis action cannot be undone.',
          style: const TextStyle(fontSize: 12.5),
        ),
        actions: [
          Button(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.all(const Color(0xFFE11D48)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final ok = await DiskScannerService.instance.permanentlyDelete(
                fullPath,
                isDirectory: node.isDirectory,
              );
              if (!mounted) return;
              if (ok) {
                _removeNodeAfterDelete(node);
                _showToast('Permanently Deleted', node.name, InfoBarSeverity.success);
              } else {
                _showToast('Delete Failed', 'Access denied or item locked.', InfoBarSeverity.error);
              }
            },
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );
  }

  void _removeNodeAfterDelete(DiskNode node) {
    final res = _scanResult;
    if (res == null) return;
    final parent = res.nodesById[node.parentId];
    if (parent != null) {
      parent.children.removeWhere((c) => c.id == node.id);
      // Propagate size deduction up the ancestor chain
      DiskNode? cur = parent;
      int guard = 0;
      while (cur != null && guard < 128) {
        cur.size = max(0, cur.size - node.size);
        cur.allocated = max(0, cur.allocated - node.allocated);
        if (cur.id == res.root.id) break;
        cur = res.nodesById[cur.parentId];
        guard++;
      }
    }
    setState(() {
      if (_selectedNodeId == node.id) _selectedNodeId = parent?.id ?? res.root.id;
      if (_zoomRootId == node.id) _zoomRootId = parent?.id ?? res.root.id;
      _rebuildVisibleRows();
    });
  }

  void _showToast(String title, String content, InfoBarSeverity severity) {
    if (!mounted) return;
    displayInfoBar(
      context,
      builder: (ctx, close) => InfoBar(
        title: Text(title),
        content: Text(content, maxLines: 2, overflow: TextOverflow.ellipsis),
        severity: severity,
        onClose: close,
      ),
    );
  }

  // --------------------------------------------------------------------------
  // UI Building
  // --------------------------------------------------------------------------

  Color _healthColor(double usedPct) {
    if (usedPct >= 90.0) return const Color(0xFFFB7185);
    if (usedPct >= 75.0) return const Color(0xFFF59E0B);
    return const Color(0xFF10B981);
  }

  String _healthLabel(double usedPct) {
    if (usedPct >= 90.0) return 'Critical';
    if (usedPct >= 75.0) return 'High Usage';
    return 'Healthy';
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TaskManProvider>();
    final skin = provider.currentSkin;
    final drive = _selectedDrive;

    return Container(
      color: skin.windowBackground,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ==================================================================
          // TOP ZONE: Drive Selector, Animated Scan Button & Summary Cards
          // ==================================================================
          _buildTopToolbar(skin, drive),
          const SizedBox(height: 8),
          if (drive != null) _buildSummaryCards(skin, drive),
          if (_isScanning && _scanProgress != null) ...[
            const SizedBox(height: 8),
            _buildProgressStrip(skin, _scanProgress!),
          ],
          if (_scanError != null) ...[
            const SizedBox(height: 6),
            InfoBar(
              title: const Text('Scan Notice'),
              content: Text(_scanError!),
              severity: InfoBarSeverity.warning,
              onClose: () => setState(() => _scanError = null),
            ),
          ],
          const SizedBox(height: 8),

          // ==================================================================
          // MIDDLE + BOTTOM ZONES (Split vertically with draggable divider)
          // ==================================================================
          Expanded(
            child: _loadingDrives
                ? const Center(child: ProgressRing())
                : _scanResult == null
                    ? _buildEmptyScanHero(skin, drive)
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final totalH = constraints.maxHeight;
                          final bottomH = (totalH * _treemapHeightFraction)
                              .clamp(150.0, max(160.0, totalH - 180.0));
                          final middleH = max(140.0, totalH - bottomH - 8.0);

                          return Column(
                            children: [
                              // MIDDLE ZONE: Tree View + Splitter + File Types
                              SizedBox(
                                height: middleH,
                                child: LayoutBuilder(
                                  builder: (ctx, midBox) {
                                    final totalW = midBox.maxWidth;
                                    final leftW = (totalW * _treeWidthFraction)
                                        .clamp(280.0, max(290.0, totalW - 240.0))
                                        .toDouble();
                                    final rightW = max(220.0, totalW - leftW - 8.0);

                                    return Row(
                                      children: [
                                        SizedBox(
                                          width: leftW,
                                          child: _buildTreePanel(provider, skin),
                                        ),
                                        _buildVerticalSplitter(totalW, skin),
                                        SizedBox(
                                          width: rightW,
                                          child: _buildFileTypesPanel(provider, skin),
                                        ),
                                      ],
                                    );
                                  },
                                ),
                              ),

                              // HORIZONTAL SPLITTER
                              _buildHorizontalSplitter(totalH, skin),

                              // BOTTOM ZONE: Cushion-Treemap Visualizer
                              Expanded(
                                child: _buildTreemapPanel(skin),
                              ),
                            ],
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Top Toolbar & Frosted-Glass Summary Cards
  // --------------------------------------------------------------------------

  Widget _buildTopToolbar(dynamic skin, DiskDriveInfo? drive) {
    final res = _scanResult;

    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(FluentIcons.hard_drive_group, size: 19, color: skin.textAccent),
                const SizedBox(width: 8),
                Text(
                  'Disk Space Visualizer',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: skin.textPrimary,
                  ),
                ),
                const SizedBox(width: 14),

                // Modern Drive Selector Dropdown with health badge + inline capacity bar
                SizedBox(
                  width: 300,
                  child: ComboBox<String>(
            isExpanded: true,
            value: _selectedDriveName,
            placeholder: const Text('Select a drive...'),
            items: _drives.map((d) {
              final hc = _healthColor(d.usedPercent);
              return ComboBoxItem<String>(
                value: d.name,
                child: Row(
                  children: [
                    Icon(FluentIcons.hard_drive, size: 13, color: hc),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        '${d.label} (${d.name})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: skin.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: hc.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: hc.withValues(alpha: 0.45)),
                      ),
                      child: Text(
                        _healthLabel(d.usedPercent),
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.bold,
                          color: hc,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // Inline storage capacity bar
                    SizedBox(
                      width: 48,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: SizedBox(
                          height: 6,
                          child: Stack(
                            children: [
                              Container(color: skin.tileStroke),
                              FractionallySizedBox(
                                widthFactor: (d.usedPercent / 100.0).clamp(0.0, 1.0),
                                child: Container(color: hc),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
            onChanged: (val) {
              if (val == null || val == _selectedDriveName) return;
              if (_isScanning) _cancelScan();
              setState(() {
                _selectedDriveName = val;
                _scanResult = null;
                _visibleRows = const [];
                _highlightedExtension = null;
              });
              _startScan();
            },
          ),
        ),

        const SizedBox(width: 10),

        // Animated Scan / Cancel Button with glowing pulse
        AnimatedBuilder(
          animation: _scanGlowController,
          builder: (context, child) {
            final glow = _isScanning ? (0.35 + _scanGlowController.value * 0.55) : 0.0;
            return Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                boxShadow: _isScanning
                    ? [
                        BoxShadow(
                          color: const Color(0xFF38BDF8).withValues(alpha: glow),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: FilledButton(
                onPressed: _isScanning ? _cancelScan : _startScan,
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.all(
                    _isScanning ? const Color(0xFFE11D48) : const Color(0xFF0EA5E9),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_isScanning)
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: ProgressRing(strokeWidth: 2, activeColor: Colors.white),
                      )
                    else
                      const Icon(FluentIcons.search, size: 13, color: Colors.white),
                    const SizedBox(width: 6),
                    Text(
                      _isScanning ? 'Cancel' : 'Scan',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),

        const SizedBox(width: 10),

        // Scan duration & engine badge
        if (res != null && !_isScanning)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(FluentIcons.completed_solid, size: 11, color: Color(0xFF10B981)),
                const SizedBox(width: 5),
                Text(
                  'Scan complete in ${(res.duration.inMilliseconds / 1000.0).toStringAsFixed(1)}s \u00B7 ${res.scanMethod} \u00B7 ${_intFmt.format(res.totalFiles)} files',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF34D399),
                  ),
                ),
              ],
            ),
          ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),

        Tooltip(
          message: 'Refresh Drive List',
          child: IconButton(
            icon: Icon(FluentIcons.refresh, size: 14, color: skin.textSecondary),
            onPressed: () => _loadDrives(force: true),
          ),
        ),
        const SizedBox(width: 4),
        Button(
          onPressed: () => Process.run('cleanmgr.exe', []),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(FluentIcons.broom, size: 13),
              SizedBox(width: 6),
              Text('Disk Cleanup', style: TextStyle(fontSize: 11.5)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCards(dynamic skin, DiskDriveInfo drive) {
    final res = _scanResult;
    final total = res?.totalCapacityBytes ?? drive.totalBytes;
    final used = res?.usedBytes ?? drive.usedBytes;
    final free = res?.freeBytes ?? drive.freeBytes;
    final reserved = res?.reservedBytes ?? 0;

    final usedPct = total > 0 ? (used / total) * 100.0 : 0.0;
    final freePct = total > 0 ? (free / total) * 100.0 : 0.0;
    final usedColor = _healthColor(usedPct);

    return Row(
      children: [
        Expanded(
          child: _frostedSummaryCard(
            skin: skin,
            icon: FluentIcons.hard_drive,
            accent: const Color(0xFF38BDF8),
            label: 'TOTAL CAPACITY',
            value: formatDiskBytes(total),
            subtitle: '${drive.fileSystem} \u00B7 ${drive.name}',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: _frostedSummaryCard(
            skin: skin,
            icon: FluentIcons.pie_double,
            accent: usedColor,
            label: 'SPACE USED',
            value: '${formatDiskBytes(used)}  \u2014  ${usedPct.toStringAsFixed(1)}%',
            progressFraction: (usedPct / 100.0).clamp(0.0, 1.0),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _frostedSummaryCard(
            skin: skin,
            icon: FluentIcons.check_mark,
            accent: const Color(0xFF10B981),
            label: 'SPACE FREE',
            value: formatDiskBytes(free),
            subtitle: '${freePct.toStringAsFixed(1)}% available',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _frostedSummaryCard(
            skin: skin,
            icon: FluentIcons.shield,
            accent: const Color(0xFFA855F7),
            label: 'RESERVED / SYSTEM',
            value: res != null ? formatDiskBytes(reserved) : 'Scan to calculate',
            subtitle: res != null ? 'MFT, Shadow & OS' : 'Unallocated overhead',
          ),
        ),
      ],
    );
  }

  Widget _frostedSummaryCard({
    required dynamic skin,
    required IconData icon,
    required Color accent,
    required String label,
    required String value,
    String? subtitle,
    double? progressFraction,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            skin.tileBackground.withValues(alpha: 0.92),
            accent.withValues(alpha: 0.08),
          ],
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 12, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.6,
                    color: skin.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.bold,
              color: skin.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          if (progressFraction != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 6,
                child: Stack(
                  children: [
                    Container(color: skin.tileStroke),
                    FractionallySizedBox(
                      widthFactor: progressFraction,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              accent.withValues(alpha: 0.78),
                              accent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (subtitle != null)
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: skin.textSecondary),
            ),
        ],
      ),
    );
  }

  Widget _buildProgressStrip(dynamic skin, DiskScanProgress p) {
    final sec = (p.elapsed.inMilliseconds / 1000.0).toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xFF0EA5E9).withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: ProgressRing(strokeWidth: 2),
          ),
          const SizedBox(width: 10),
          Text(
            p.stage,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: skin.textPrimary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ProgressBar(
              value: p.progress >= 0 ? (p.progress * 100.0).clamp(0.0, 100.0) : null,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${_intFmt.format(p.filesScanned)} entries \u00B7 ${formatDiskBytes(p.bytesScanned)} \u00B7 ${sec}s',
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'Consolas',
              color: skin.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyScanHero(dynamic skin, DiskDriveInfo? drive) {
    return Container(
      decoration: BoxDecoration(
        color: skin.tileBackground.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: skin.windowStroke),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: const Color(0xFF38BDF8).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF38BDF8).withValues(alpha: 0.4)),
              ),
              child: const Icon(
                FluentIcons.hard_drive_group,
                size: 30,
                color: Color(0xFF38BDF8),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              drive != null
                  ? 'Ready to analyze ${drive.label} (${drive.name})'
                  : 'Select a drive to analyze disk space',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: skin.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Direct NTFS Master File Table (MFT) scanning maps hundreds of thousands of files in seconds,\n'
              'with an interactive folder tree, file-type breakdown, and 2.5D cushion treemap.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: skin.textSecondary, height: 1.45),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: drive == null || _isScanning ? null : _startScan,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(FluentIcons.search, size: 14),
                    const SizedBox(width: 8),
                    Text(
                      drive != null ? 'Scan ${drive.name} Now' : 'Scan Drive',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Middle Left: Folder Tree Table (with Global Resizable Columns)
  // --------------------------------------------------------------------------

  Widget _buildTreePanel(TaskManProvider provider, dynamic skin) {
    const tableId = 'disk_space_tree';
    final wName = provider.getColumnWidth(tableId, 'name', 260, minWidth: 140);
    final wPct = provider.getColumnWidth(tableId, 'percent', 112, minWidth: 84);
    final wSize = provider.getColumnWidth(tableId, 'size', 92, minWidth: 70);
    final wAlloc = provider.getColumnWidth(tableId, 'allocated', 92, minWidth: 70);
    final wItems = provider.getColumnWidth(tableId, 'items', 74, minWidth: 56);
    final wFiles = provider.getColumnWidth(tableId, 'files', 74, minWidth: 56);
    final wFolders = provider.getColumnWidth(tableId, 'folders', 74, minWidth: 56);
    final wMod = provider.getColumnWidth(tableId, 'modified', 124, minWidth: 96);
    final wAttr = provider.getColumnWidth(tableId, 'attributes', 74, minWidth: 56);

    final totalW =
        wName + wPct + wSize + wAlloc + wItems + wFiles + wFolders + wMod + wAttr + 16;

    Widget headerCell(
      String key,
      String title,
      double width,
      double minW,
      _TreeSortField? field, {
      bool alignRight = false,
    }) {
      final isSorted = field != null && _treeSortField == field;
      return ResizableHeaderCell(
        width: width,
        minWidth: minW,
        dividerColor: skin.tileStroke,
        highlightColor: skin.textAccent,
        onTap: field == null ? null : () => _setTreeSort(field),
        onResize: (w) => provider.setColumnWidth(tableId, key, w, minWidth: minW),
        onDoubleClickResize: () => provider.resetColumnWidth(tableId, key),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: Row(
            mainAxisAlignment:
                alignRight ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isSorted ? skin.textAccent : skin.textSecondary,
                  ),
                ),
              ),
              if (isSorted) ...[
                const SizedBox(width: 3),
                Icon(
                  _treeSortAsc ? FluentIcons.chevron_up : FluentIcons.chevron_down,
                  size: 9,
                  color: skin.textAccent,
                ),
              ],
            ],
          ),
        ),
      );
    }

    final header = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: skin.headerBackground.withValues(alpha: 0.7),
        border: Border(bottom: BorderSide(color: skin.tileStroke)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            headerCell('name', 'Folder / Name', wName, 140, _TreeSortField.name),
            headerCell('percent', '% of Parent', wPct, 84, _TreeSortField.percent),
            headerCell('size', 'Size', wSize, 70, _TreeSortField.size, alignRight: true),
            headerCell('allocated', 'Allocated', wAlloc, 70, _TreeSortField.allocated, alignRight: true),
            headerCell('items', 'Items', wItems, 56, _TreeSortField.items, alignRight: true),
            headerCell('files', 'Files', wFiles, 56, _TreeSortField.files, alignRight: true),
            headerCell('folders', 'Folders', wFolders, 56, _TreeSortField.folders, alignRight: true),
            headerCell('modified', 'Modified Date', wMod, 96, _TreeSortField.modified),
            headerCell('attributes', 'Attributes', wAttr, 56, null),
          ],
        ),
      ),
    );

    final body = ListView.builder(
      controller: _treeScrollController,
      itemCount: _visibleRows.length,
      itemExtent: 29.0,
      padding: const EdgeInsets.only(bottom: 6),
      itemBuilder: (context, idx) {
        final row = _visibleRows[idx];
        final node = row.node;
        final isSelected = _selectedNodeId == node.id;
        final pct = row.parentSize > 0
            ? (node.size / row.parentSize * 100.0).clamp(0.0, 100.0)
            : 0.0;
        final barColor = node.isDirectory
            ? const Color(0xFF38BDF8)
            : DiskCategoryPalette.colorForExtension(node.extension);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() => _selectedNodeId = node.id);
          },
          onDoubleTap: () {
            if (node.isDirectory) {
              _toggleExpand(node);
              _zoomToFolder(node);
            }
          },
          onSecondaryTapUp: (details) {
            setState(() => _selectedNodeId = node.id);
            _showNodeContextMenu(node, details.globalPosition, skin);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: isSelected
                  ? skin.textAccent.withValues(alpha: 0.20)
                  : (idx.isEven
                      ? Colors.transparent
                      : skin.tileStroke.withValues(alpha: 0.14)),
              border: Border(
                bottom: BorderSide(color: skin.tileStroke.withValues(alpha: 0.25)),
              ),
            ),
            child: Row(
              children: [
                // Folder / Name with indentation guide + chevron
                SizedBox(
                  width: wName,
                  child: Row(
                    children: [
                      if (row.depth > 0)
                        SizedBox(
                          width: min(row.depth * 14.0, 112.0),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              width: 1,
                              height: 29,
                              margin: const EdgeInsets.only(right: 6),
                              color: skin.tileStroke.withValues(alpha: 0.45),
                            ),
                          ),
                        ),
                      if (node.isDirectory && node.children.isNotEmpty)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _toggleExpand(node),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
                            child: Icon(
                              row.isExpanded
                                  ? FluentIcons.chevron_down
                                  : FluentIcons.chevron_right,
                              size: 9,
                              color: skin.textSecondary,
                            ),
                          ),
                        )
                      else
                        const SizedBox(width: 15),
                      Icon(
                        node.isDirectory
                            ? (row.isExpanded ? FluentIcons.fabric_open_folder_horizontal : FluentIcons.fabric_folder)
                            : FluentIcons.document,
                        size: 13,
                        color: node.isDirectory
                            ? const Color(0xFF38BDF8)
                            : DiskCategoryPalette.colorForExtension(node.extension),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: node.isDirectory ? FontWeight.w600 : FontWeight.normal,
                            color: isSelected ? skin.textPrimary : skin.textPrimary.withValues(alpha: 0.92),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // % of Parent with smooth inline bar
                SizedBox(
                  width: wPct,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: 14,
                          decoration: BoxDecoration(
                            color: skin.tileStroke.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: (pct / 100.0).clamp(0.0, 1.0),
                          child: Container(
                            height: 14,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  barColor.withValues(alpha: 0.45),
                                  barColor.withValues(alpha: 0.85),
                                ],
                              ),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Text(
                            '${pct.toStringAsFixed(1)}%',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Size
                _treeNumCell(formatDiskBytes(node.size), wSize, skin.textPrimary, bold: true),
                // Allocated
                _treeNumCell(formatDiskBytes(node.allocated), wAlloc, skin.textSecondary),
                // Items
                _treeNumCell(node.isDirectory ? _intFmt.format(node.itemsCount) : '-', wItems, skin.textSecondary),
                // Files
                _treeNumCell(node.isDirectory ? _intFmt.format(node.filesCount) : '-', wFiles, skin.textSecondary),
                // Folders
                _treeNumCell(node.isDirectory ? _intFmt.format(node.foldersCount) : '-', wFolders, skin.textSecondary),
                // Modified Date
                SizedBox(
                  width: wMod,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      node.modifiedDate != null ? _dateFmt.format(node.modifiedDate!) : '-',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, fontFamily: 'Consolas', color: skin.textSecondary),
                    ),
                  ),
                ),
                // Attributes
                SizedBox(
                  width: wAttr,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      node.attributesString,
                      maxLines: 1,
                      style: TextStyle(fontSize: 10.5, fontFamily: 'Consolas', color: skin.textSecondary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    return Container(
      decoration: BoxDecoration(
        color: skin.tileBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: skin.windowStroke),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ResizableTableViewport(
          contentWidth: totalW,
          header: header,
          body: body,
        ),
      ),
    );
  }

  Widget _treeNumCell(String text, double width, Color color, {bool bold = false}) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(
            fontSize: 11,
            fontFamily: 'Consolas',
            fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
            color: color,
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Middle Right: File Types Breakdown (Cross-highlights Treemap)
  // --------------------------------------------------------------------------

  Widget _buildFileTypesPanel(TaskManProvider provider, dynamic skin) {
    final types = _scanResult?.fileTypes ?? const <FileTypeStat>[];
    const tableId = 'disk_space_types';
    final wExt = provider.getColumnWidth(tableId, 'ext', 96, minWidth: 68);
    final wPct = provider.getColumnWidth(tableId, 'pct', 82, minWidth: 64);
    final wSize = provider.getColumnWidth(tableId, 'size', 78, minWidth: 60);
    final wAlloc = provider.getColumnWidth(tableId, 'alloc', 78, minWidth: 60);
    final wFiles = provider.getColumnWidth(tableId, 'files', 68, minWidth: 52);

    final totalW = wExt + wPct + wSize + wAlloc + wFiles + 12;

    Widget hdr(String key, String label, double w, double minW, {bool right = false}) {
      return ResizableHeaderCell(
        width: w,
        minWidth: minW,
        dividerColor: skin.tileStroke,
        highlightColor: skin.textAccent,
        onResize: (next) => provider.setColumnWidth(tableId, key, next, minWidth: minW),
        onDoubleClickResize: () => provider.resetColumnWidth(tableId, key),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: right ? TextAlign.right : TextAlign.left,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: skin.textSecondary,
            ),
          ),
        ),
      );
    }

    final header = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: skin.headerBackground.withValues(alpha: 0.7),
        border: Border(bottom: BorderSide(color: skin.tileStroke)),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            hdr('ext', 'File Type', wExt, 68),
            hdr('pct', '%', wPct, 64),
            hdr('size', 'Size', wSize, 60, right: true),
            hdr('alloc', 'Allocated', wAlloc, 60, right: true),
            hdr('files', 'Files', wFiles, 52, right: true),
          ],
        ),
      ),
    );

    final body = ListView.builder(
      itemCount: min(types.length, 300),
      itemExtent: 27.0,
      padding: const EdgeInsets.only(bottom: 6),
      itemBuilder: (context, idx) {
        final stat = types[idx];
        final isActive = _highlightedExtension == stat.extension;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            setState(() {
              _highlightedExtension = isActive ? null : stat.extension;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: isActive
                  ? stat.color.withValues(alpha: 0.24)
                  : (idx.isEven
                      ? Colors.transparent
                      : skin.tileStroke.withValues(alpha: 0.14)),
              border: Border(
                bottom: BorderSide(color: skin.tileStroke.withValues(alpha: 0.22)),
              ),
            ),
            child: Row(
              children: [
                // Extension + matching treemap swatch
                SizedBox(
                  width: wExt,
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: stat.color,
                          borderRadius: BorderRadius.circular(3),
                          boxShadow: [
                            BoxShadow(
                              color: stat.color.withValues(alpha: 0.45),
                              blurRadius: 4,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          stat.extension,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: isActive ? FontWeight.bold : FontWeight.w600,
                            fontFamily: 'Consolas',
                            color: skin.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Percentage bar
                SizedBox(
                  width: wPct,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        Container(
                          height: 12,
                          decoration: BoxDecoration(
                            color: skin.tileStroke.withValues(alpha: 0.35),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor: (stat.percentOfTotal / 100.0).clamp(0.0, 1.0),
                          child: Container(
                            height: 12,
                            decoration: BoxDecoration(
                              color: stat.color.withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            '${stat.percentOfTotal.toStringAsFixed(1)}%',
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                _treeNumCell(formatDiskBytes(stat.totalSize), wSize, skin.textPrimary, bold: true),
                _treeNumCell(formatDiskBytes(stat.totalAllocated), wAlloc, skin.textSecondary),
                _treeNumCell(_intFmt.format(stat.fileCount), wFiles, skin.textSecondary),
              ],
            ),
          ),
        );
      },
    );

    return Container(
      decoration: BoxDecoration(
        color: skin.tileBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: skin.windowStroke),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ResizableTableViewport(
          contentWidth: totalW,
          header: header,
          body: body,
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Bottom Zone: Breadcrumb Bar + 2.5D Cushion Treemap
  // --------------------------------------------------------------------------

  Widget _buildTreemapPanel(dynamic skin) {
    final res = _scanResult!;
    final zoomNode = _zoomRootNode ?? res.root;
    final breadcrumbs = res.breadcrumbPathOf(zoomNode);

    return Container(
      decoration: BoxDecoration(
        color: skin.tileBackground,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: skin.windowStroke),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Column(
          children: [
            // Breadcrumb & Legend Bar
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: skin.headerBackground.withValues(alpha: 0.72),
                border: Border(bottom: BorderSide(color: skin.tileStroke)),
              ),
              child: Row(
                children: [
                  Icon(FluentIcons.view_all, size: 12, color: skin.textAccent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (int i = 0; i < breadcrumbs.length; i++) ...[
                            if (i > 0)
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Icon(
                                  FluentIcons.chevron_right,
                                  size: 8,
                                  color: skin.textSecondary,
                                ),
                              ),
                            GestureDetector(
                              onTap: () => _zoomToFolder(breadcrumbs[i]),
                              child: MouseRegion(
                                cursor: SystemMouseCursors.click,
                                child: Text(
                                  breadcrumbs[i].name,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: i == breadcrumbs.length - 1
                                        ? FontWeight.bold
                                        : FontWeight.w500,
                                    color: i == breadcrumbs.length - 1
                                        ? skin.textAccent
                                        : skin.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_highlightedExtension != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: DiskCategoryPalette.colorForExtension(_highlightedExtension!)
                            .withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: DiskCategoryPalette.colorForExtension(_highlightedExtension!),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Highlight: $_highlightedExtension',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: skin.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          GestureDetector(
                            onTap: () => setState(() => _highlightedExtension = null),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: Icon(FluentIcons.chrome_close, size: 8, color: skin.textPrimary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (zoomNode.id != res.root.id)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () => _zoomToFolder(res.root),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: Text(
                            'Reset Zoom',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: skin.textAccent,
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Compact color category legend
                  _legendDot(DiskCategoryPalette.system, 'System', skin),
                  _legendDot(DiskCategoryPalette.media, 'Media', skin),
                  _legendDot(DiskCategoryPalette.executable, 'Exec', skin),
                  _legendDot(DiskCategoryPalette.archive, 'Archive', skin),
                  _legendDot(DiskCategoryPalette.document, 'Docs/AI', skin),
                  _legendDot(DiskCategoryPalette.temporary, 'Temp', skin),
                ],
              ),
            ),

            // Squarified 2.5D Cushion Treemap Canvas
            Expanded(
              child: CushionTreemap(
                scanResult: res,
                zoomRoot: zoomNode,
                selectedNodeId: _selectedNodeId,
                highlightedExtension: _highlightedExtension,
                surfaceColor: const Color(0xFF0D111A),
                borderColor: skin.tileStroke,
                accentColor: skin.textAccent,
                onSelectNode: (node) => _selectAndRevealNode(node),
                onZoomFolder: _zoomToFolder,
                onContextMenu: (node, pos) => _showNodeContextMenu(node, pos, skin),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _legendDot(Color color, String label, dynamic skin) {
    return Padding(
      padding: const EdgeInsets.only(left: 7),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 3),
          Text(label, style: TextStyle(fontSize: 9.5, color: skin.textSecondary)),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Zero-Slop Draggable Splitters (Vertical & Horizontal)
  // --------------------------------------------------------------------------

  Widget _buildVerticalSplitter(double totalWidth, dynamic skin) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerMove: (e) {
          if (e.buttons == 0) return;
          setState(() {
            _treeWidthFraction =
                (_treeWidthFraction + e.delta.dx / max(1.0, totalWidth)).clamp(0.42, 0.82);
          });
        },
        child: SizedBox(
          width: 8,
          child: Center(
            child: Container(
              width: 2,
              height: 36,
              decoration: BoxDecoration(
                color: skin.tileStroke,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHorizontalSplitter(double totalHeight, dynamic skin) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerMove: (e) {
          if (e.buttons == 0) return;
          setState(() {
            _treemapHeightFraction =
                (_treemapHeightFraction - e.delta.dy / max(1.0, totalHeight)).clamp(0.22, 0.68);
          });
        },
        child: SizedBox(
          height: 8,
          child: Center(
            child: Container(
              height: 2,
              width: 44,
              decoration: BoxDecoration(
                color: skin.tileStroke,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
