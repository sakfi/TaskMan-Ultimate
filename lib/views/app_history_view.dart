import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';

import '../providers/taskman_provider.dart';
import '../services/system_extended_service.dart';
import '../widgets/resizable_table.dart';

class AppHistoryView extends StatefulWidget {
  const AppHistoryView({super.key});

  @override
  State<AppHistoryView> createState() => _AppHistoryViewState();
}

class _AppHistoryViewState extends State<AppHistoryView> {
  List<AppHistoryInfo> _history = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await SystemExtendedService.instance.getAppHistory();
    if (mounted) {
      setState(() {
        _history = list;
        _loading = false;
      });
    }
  }

  void _clearHistory() {
    setState(() => _history = []);
    displayInfoBar(
      context,
      builder: (context, close) => InfoBar(
        title: const Text('History Reset'),
        content: const Text('Application resource usage history cleared.'),
        severity: InfoBarSeverity.info,
        onClose: close,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TaskManProvider>();
    final skin = provider.currentSkin;

    return ScaffoldPage(
      header: PageHeader(
        title: Row(
          children: [
            Icon(FluentIcons.history, size: 22, color: skin.textAccent),
            const SizedBox(width: 10),
            Text('App History', style: TextStyle(color: skin.textPrimary, fontWeight: FontWeight.bold)),
            const Spacer(),
            Button(
              onPressed: _clearHistory,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(FluentIcons.delete, size: 14),
                  SizedBox(width: 6),
                  Text('Delete usage history'),
                ],
              ),
            ),
          ],
        ),
      ),
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        child: Column(
          children: [
            // Resizable Header + List
            Expanded(
              child: Builder(
                builder: (context) {
                  const tableId = 'app_history';
                  final wName = provider.getColumnWidth(tableId, 'name', 260, minWidth: 120);
                  final wCpu = provider.getColumnWidth(tableId, 'cpuTime', 120, minWidth: 80);
                  final wNet = provider.getColumnWidth(tableId, 'network', 120, minWidth: 80);
                  final wMetered = provider.getColumnWidth(tableId, 'metered', 140, minWidth: 96);
                  final wTiles = provider.getColumnWidth(tableId, 'tiles', 110, minWidth: 80);
                  final totalW = wName + wCpu + wNet + wMetered + wTiles + 28;

                  Widget hdr(String label, String key, double w, double minW) => ResizableHeaderCell(
                        width: w,
                        minWidth: minW,
                        dividerColor: skin.windowStroke,
                        highlightColor: skin.textAccent,
                        onResize: (nw) => provider.setColumnWidth(tableId, key, nw, minWidth: minW),
                        onDoubleClickResize: () => provider.resetColumnWidth(tableId, key),
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: skin.textSecondary, fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                      );

                  return ResizableTableViewport(
                    contentWidth: totalW,
                    header: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: skin.tileBackground,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                        border: Border.all(color: skin.windowStroke),
                      ),
                      child: Row(
                        children: [
                          hdr('Name', 'name', wName, 120),
                          hdr('CPU Time', 'cpuTime', wCpu, 80),
                          hdr('Network', 'network', wNet, 80),
                          hdr('Metered Network', 'metered', wMetered, 96),
                          hdr('Tile Updates', 'tiles', wTiles, 80),
                        ],
                      ),
                    ),
                    body: _loading
                        ? const Center(child: ProgressRing())
                        : Container(
                            decoration: BoxDecoration(
                              color: skin.tileBackground,
                              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(6)),
                              border: Border(
                                left: BorderSide(color: skin.windowStroke),
                                right: BorderSide(color: skin.windowStroke),
                                bottom: BorderSide(color: skin.windowStroke),
                              ),
                            ),
                            child: ListView.separated(
                              padding: const EdgeInsets.only(bottom: 8),
                              itemCount: _history.length,
                              separatorBuilder: (_, index) => Divider(style: DividerThemeData(horizontalMargin: EdgeInsets.zero)),
                              itemBuilder: (context, idx) {
                                final h = _history[idx];

                                return Container(
                                  color: idx.isEven ? skin.tileBackground : skin.tileBackground.withValues(alpha: 0.7),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: wName,
                                        child: Padding(
                                          padding: const EdgeInsets.only(right: 6),
                                          child: Row(
                                            children: [
                                              Icon(FluentIcons.app_icon_default, size: 16, color: skin.textAccent),
                                              const SizedBox(width: 8),
                                              Expanded(
                                                child: Text(
                                                  h.name,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(color: skin.textPrimary, fontWeight: FontWeight.w600, fontSize: 12),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: wCpu,
                                        child: Text(
                                          h.cpuTime,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: skin.textSecondary, fontSize: 12),
                                        ),
                                      ),
                                      SizedBox(
                                        width: wNet,
                                        child: Text(
                                          '${h.networkMB.toStringAsFixed(1)} MB',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: skin.textSecondary, fontSize: 12),
                                        ),
                                      ),
                                      SizedBox(
                                        width: wMetered,
                                        child: Text(
                                          '${h.meteredNetworkMB.toStringAsFixed(1)} MB',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: skin.textSecondary, fontSize: 12),
                                        ),
                                      ),
                                      SizedBox(
                                        width: wTiles,
                                        child: Text(
                                          '${h.tileUpdates}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(color: skin.textSecondary, fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
