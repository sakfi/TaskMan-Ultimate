import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import '../providers/taskman_provider.dart';
import '../services/system_extended_service.dart';
import '../services/system_telemetry_service.dart';

class ProcessesView extends StatelessWidget {
  const ProcessesView({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TaskManProvider>();
    final skin = provider.currentSkin;
    final metrics = provider.latestMetrics;
    final processes = provider.filteredProcesses;
    final selectedPid = provider.selectedPid;
    final isLightSkin = skin.windowBackground.computeLuminance() > 0.5;
    final showHeatmap = provider.showProcessHeatmap;
    final totalMemBytes = metrics?.totalMemoryBytes ?? (16 * 1024 * 1024 * 1024);
    final activeGpuAdapter = provider.activeGpuAdapter;
    final activeGpuUtil = activeGpuAdapter?.gpuUtilizationPercent ?? metrics?.thermals.gpuUtilization ?? 0.0;
    final activeVramPct = activeGpuAdapter?.vramUsagePercent ?? 0.0;
    final totalVramBytes = activeGpuAdapter?.adapter.dedicatedVramBytes ?? (8 * 1024 * 1024 * 1024);

    ProcessInfo? selectedProc;
    if (selectedPid != null) {
      try {
        selectedProc = processes.firstWhere((p) => p.pid == selectedPid);
      } catch (_) {}
    }

    return Column(
      children: [
        // Top Action Bar: Search, Stats, Always-Visible Action Buttons
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: skin.tileBackground,
            border: Border(bottom: BorderSide(color: skin.tileStroke)),
          ),
          child: Row(
            children: [
              // Search input
              SizedBox(
                width: 200,
                child: TextBox(
                  placeholder: 'Search processes...',
                  prefix: const Padding(
                    padding: EdgeInsets.only(left: 8.0),
                    child: Icon(FluentIcons.search, size: 14),
                  ),
                  onChanged: (text) => provider.setSearchQuery(text),
                ),
              ),
              const SizedBox(width: 14),
              Text(
                '${processes.length} Processes',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: skin.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Columns & Heatmap Picker
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: DropDownButton(
                          title: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(FluentIcons.column_options, size: 12),
                              SizedBox(width: 5),
                              Text('Columns', style: TextStyle(fontSize: 12)),
                            ],
                          ),
                          items: [
                            _columnToggleItem('CPU', 'cpu', provider),
                            _columnToggleItem('Memory', 'memory', provider),
                            _columnToggleItem('Disk', 'disk', provider),
                            _columnToggleItem('Network', 'network', provider),
                            _columnToggleItem('Power usage', 'power', provider),
                            _columnToggleItem('Power usage trend', 'powerTrend', provider),
                            const MenuFlyoutSeparator(),
                            _columnToggleItem('GPU %', 'gpu', provider),
                            _columnToggleItem('VRAM', 'vram', provider),
                            _columnToggleItem('PID', 'pid', provider),
                            _columnToggleItem('Priority', 'priority', provider),
                            const MenuFlyoutSeparator(),
                            MenuFlyoutItem(
                              leading: Icon(
                                provider.showProcessHeatmap ? FluentIcons.checkbox_composite : FluentIcons.checkbox,
                                size: 12,
                              ),
                              text: const Text('Heatmap Shading'),
                              onPressed: () => provider.toggleProcessHeatmap(),
                            ),
                          ],
                        ),
                      ),

                      // Open File Location Button (Always Visible)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Button(
                  onPressed: (selectedProc != null && selectedProc.fullPath.isNotEmpty)
                      ? () => provider.openProcessLocation(selectedProc!)
                      : null,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.open_folder_horizontal, size: 12),
                      SizedBox(width: 5),
                      Text('Open Location'),
                    ],
                  ),
                ),
              ),

              // Search Online Button (Always Visible)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Button(
                  onPressed: selectedProc != null
                      ? () => provider.searchProcessOnline(selectedProc!)
                      : null,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.globe, size: 12),
                      SizedBox(width: 5),
                      Text('Search Online'),
                    ],
                  ),
                ),
              ),

              // Unlock File / Find Locks Button
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Button(
                  onPressed: () => _showFileUnlockDialog(context, provider),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(FluentIcons.lock, size: 12),
                      SizedBox(width: 5),
                      Text('Unlock File'),
                    ],
                  ),
                ),
              ),

              // Priority Selector (Always Visible)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: DropDownButton(
                  disabled: selectedProc == null,
                  title: Text(
                    selectedProc != null ? 'Priority: ${selectedProc.priorityName}' : 'Set Priority',
                    style: const TextStyle(fontSize: 12),
                  ),
                  items: [
                    MenuFlyoutItem(
                      text: const Text('Realtime'),
                      onPressed: selectedProc != null
                          ? () => provider.setPriority(selectedProc!.pid, PRIORITY_REALTIME)
                          : null,
                    ),
                    MenuFlyoutItem(
                      text: const Text('High'),
                      onPressed: selectedProc != null
                          ? () => provider.setPriority(selectedProc!.pid, PRIORITY_HIGH)
                          : null,
                    ),
                    MenuFlyoutItem(
                      text: const Text('Above Normal'),
                      onPressed: selectedProc != null
                          ? () => provider.setPriority(selectedProc!.pid, PRIORITY_ABOVE_NORMAL)
                          : null,
                    ),
                    MenuFlyoutItem(
                      text: const Text('Normal'),
                      onPressed: selectedProc != null
                          ? () => provider.setPriority(selectedProc!.pid, PRIORITY_NORMAL)
                          : null,
                    ),
                    MenuFlyoutItem(
                      text: const Text('Below Normal'),
                      onPressed: selectedProc != null
                          ? () => provider.setPriority(selectedProc!.pid, PRIORITY_BELOW_NORMAL)
                          : null,
                    ),
                    MenuFlyoutItem(
                      text: const Text('Low (Idle)'),
                      onPressed: selectedProc != null
                          ? () => provider.setPriority(selectedProc!.pid, PRIORITY_IDLE)
                          : null,
                    ),
                  ],
                ),
              ),

              // End Process Tree Button (If process selected)
              if (selectedProc != null)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Button(
                    onPressed: () async {
                      final pid = selectedProc!.pid;
                      final name = selectedProc.name;
                      final ok = await provider.killProcessTree(pid);
                      if (context.mounted) {
                        displayInfoBar(
                          context,
                          builder: (ctx, close) => InfoBar(
                            title: Text(ok ? 'Process Tree Ended' : 'Action Failed'),
                            content: Text(ok ? 'Terminated $name and all child processes' : 'Access denied'),
                            severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
                            onClose: close,
                          ),
                        );
                      }
                    },
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(FluentIcons.branch_fork2, size: 12),
                        SizedBox(width: 5),
                        Text('End Tree'),
                      ],
                    ),
                  ),
                ),

              // End Task Button (Always Visible)
              FilledButton(
                onPressed: selectedProc != null
                    ? () {
                        final pidToKill = selectedProc!.pid;
                        final name = selectedProc.name;
                        void doKill() {
                          final ok = provider.terminateProcess(pidToKill);
                          displayInfoBar(
                            context,
                            builder: (context, close) {
                              return InfoBar(
                                title: Text(ok ? 'Process Ended' : 'Action Failed'),
                                content: Text(
                                  ok
                                      ? 'Successfully terminated $name ($pidToKill)'
                                      : 'Access denied or unable to terminate $name',
                                ),
                                severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
                                onClose: close,
                              );
                            },
                          );
                        }

                        if (provider.confirmKill) {
                          showDialog(
                            context: context,
                            builder: (dialogCtx) => ContentDialog(
                              title: const Text('End Process?'),
                              content: Text('Are you sure you want to terminate "$name" (PID: $pidToKill)?\nUnsaved data may be lost.'),
                              actions: [
                                Button(
                                  child: const Text('Cancel'),
                                  onPressed: () => Navigator.pop(dialogCtx),
                                ),
                                FilledButton(
                                  style: ButtonStyle(
                                    backgroundColor: WidgetStateProperty.all(Colors.red),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(dialogCtx);
                                    doKill();
                                  },
                                  child: const Text('End Task'),
                                ),
                              ],
                            ),
                          );
                        } else {
                          doKill();
                        }
                      }
                    : null,
                style: ButtonStyle(
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    if (states.isDisabled) return null;
                    return Colors.red;
                  }),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(FluentIcons.delete, size: 12),
                    SizedBox(width: 5),
                    Text('End Task'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  ),
),

        // Process Table Header (Windows Task Manager style with live totals)
        Container(
          padding: const EdgeInsets.only(left: 16, right: 8),
          decoration: BoxDecoration(
            color: skin.headerBackground.withValues(alpha: 0.65),
            border: Border(bottom: BorderSide(color: skin.tileStroke)),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 4,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => provider.setSort(ProcessSortField.name),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('Name', style: _headerStyle(skin)),
                          _sortIcon(provider, ProcessSortField.name),
                        ],
                      ),
                    ),
                  ),
                ),
                if (provider.isProcessColumnVisible('pid'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    label: 'PID',
                    sortField: ProcessSortField.pid,
                  ),
                if (provider.isProcessColumnVisible('cpu'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    topStat: '${(metrics?.cpuPercent ?? 0.0).round()}%',
                    label: 'CPU',
                    sortField: ProcessSortField.cpu,
                  ),
                if (provider.isProcessColumnVisible('memory'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    topStat: '${(metrics?.memoryPercent ?? 0.0).round()}%',
                    label: 'Memory',
                    sortField: ProcessSortField.memory,
                  ),
                if (provider.isProcessColumnVisible('disk'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    topStat: '${(metrics?.diskPercent ?? 0.0).round()}%',
                    label: 'Disk',
                    sortField: ProcessSortField.disk,
                  ),
                if (provider.isProcessColumnVisible('network'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    topStat: '${(metrics?.networkPercent ?? 0.0).round()}%',
                    label: 'Network',
                    sortField: ProcessSortField.network,
                  ),
                if (provider.isProcessColumnVisible('gpu'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    topStat: '${activeGpuUtil.round()}%',
                    label: 'GPU',
                    sortField: ProcessSortField.gpu,
                  ),
                if (provider.isProcessColumnVisible('vram'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    topStat: '${activeVramPct.round()}%',
                    label: 'VRAM',
                    sortField: ProcessSortField.vram,
                  ),
                if (provider.isProcessColumnVisible('power'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    label: 'Power usage',
                    sortField: ProcessSortField.powerUsage,
                    alignLeft: true,
                  ),
                if (provider.isProcessColumnVisible('powerTrend'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    label: 'Power usage trend',
                    sortField: ProcessSortField.powerUsageTrend,
                    alignLeft: true,
                  ),
                if (provider.isProcessColumnVisible('priority'))
                  _metricHeaderCell(
                    provider: provider,
                    skin: skin,
                    flex: 2,
                    label: 'Priority',
                  ),
              ],
            ),
          ),
        ),

        // Process List
        Expanded(
          child: processes.isEmpty
              ? Center(
                  child: Text(
                    'No processes found',
                    style: TextStyle(color: skin.textSecondary),
                  ),
                )
              : ListView.builder(
                  itemCount: processes.length,
                  itemExtent: 34,
                  itemBuilder: (context, index) {
                    final proc = processes[index];
                    final isSelected = proc.pid == selectedPid;
                    final memRatio = totalMemBytes > 0 ? (proc.memoryBytes / totalMemBytes) : 0.0;

                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => provider.selectPid(proc.pid),
                      onSecondaryTapDown: (details) {
                        provider.selectPid(proc.pid);
                        _showRowContextMenu(context, details.globalPosition, proc, provider);
                      },
                      child: Container(
                        padding: const EdgeInsets.only(left: 16, right: 8),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? skin.textAccent.withValues(alpha: 0.22)
                              : (index.isEven
                                  ? skin.tileBackground.withValues(alpha: 0.35)
                                  : Colors.transparent),
                          border: Border(
                            left: isSelected
                                ? BorderSide(color: skin.textAccent, width: 3.0)
                                : BorderSide.none,
                            bottom: BorderSide(
                              color: skin.tileStroke.withValues(alpha: 0.25),
                              width: 0.5,
                            ),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Icon + Name
                            Expanded(
                              flex: 4,
                              child: Row(
                                children: [
                                  Icon(
                                    proc.name.endsWith('.exe')
                                        ? FluentIcons.app_icon_default
                                        : FluentIcons.page,
                                    size: 14,
                                    color: isSelected ? skin.textAccent : skin.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      proc.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                        color: isSelected ? skin.textAccent : skin.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // PID (optional)
                            if (provider.isProcessColumnVisible('pid'))
                              Expanded(
                                flex: 2,
                                child: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Text(
                                    proc.pid.toString(),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontFamily: 'Consolas',
                                      color: isSelected ? skin.textPrimary : skin.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            // CPU %
                            if (provider.isProcessColumnVisible('cpu'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.formattedCpu,
                                tier: _cpuHeatTier(proc.cpuPercent),
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                bold: proc.cpuPercent >= 15.0,
                              ),
                            // Memory
                            if (provider.isProcessColumnVisible('memory'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.formattedMemoryMB,
                                tier: _memoryHeatTier(memRatio, proc.memoryBytes),
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                bold: memRatio >= 0.15,
                              ),
                            // Disk
                            if (provider.isProcessColumnVisible('disk'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.formattedDisk,
                                tier: _diskHeatTier(proc.diskMBs),
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                bold: proc.diskMBs >= 5.0,
                              ),
                            // Network
                            if (provider.isProcessColumnVisible('network'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.formattedNetwork,
                                tier: _networkHeatTier(proc.networkMbps),
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                bold: proc.networkMbps >= 5.0,
                              ),
                            // GPU %
                            if (provider.isProcessColumnVisible('gpu'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.gpuPercent > 0 ? '${proc.gpuPercent.toStringAsFixed(1)}%' : '0%',
                                tier: _cpuHeatTier(proc.gpuPercent),
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                bold: proc.gpuPercent >= 15.0,
                              ),
                            // VRAM (WDDM Local Usage)
                            if (provider.isProcessColumnVisible('vram'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.gpuDedicatedBytes > 0 ? proc.formattedGpuVram : '0 MB',
                                tier: _memoryHeatTier(
                                  totalVramBytes > 0 ? (proc.gpuDedicatedBytes / totalVramBytes) : 0.0,
                                  proc.gpuDedicatedBytes,
                                ),
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                bold: proc.gpuDedicatedBytes >= 1024 * 1024 * 1024,
                              ),
                            // Power usage
                            if (provider.isProcessColumnVisible('power'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.powerUsageLevel,
                                tier: proc.powerUsageTier,
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                alignLeft: true,
                                bold: proc.powerUsageTier >= 3,
                              ),
                            // Power usage trend
                            if (provider.isProcessColumnVisible('powerTrend'))
                              _heatmapCell(
                                flex: 2,
                                text: proc.powerUsageTrendLevel,
                                tier: proc.powerUsageTrendTier,
                                showHeatmap: showHeatmap && !isSelected,
                                isLightSkin: isLightSkin,
                                skin: skin,
                                isSelected: isSelected,
                                alignLeft: true,
                                bold: proc.powerUsageTrendTier >= 3,
                              ),
                            // Priority (optional)
                            if (provider.isProcessColumnVisible('priority'))
                              Expanded(
                                flex: 2,
                                child: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                  child: Text(
                                    proc.priorityName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontFamily: 'Consolas',
                                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                      color: proc.priorityClass == PRIORITY_HIGH ||
                                              proc.priorityClass == PRIORITY_REALTIME
                                          ? Colors.warningPrimaryColor
                                          : skin.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),

        // Selected Process Detail Status Bar at Bottom
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: skin.tileBackground,
            border: Border(top: BorderSide(color: skin.tileStroke)),
          ),
          child: Row(
            children: [
              if (selectedProc != null) ...[
                Icon(FluentIcons.info, size: 13, color: skin.textAccent),
                const SizedBox(width: 8),
                Text(
                  '${selectedProc.name} (PID: ${selectedProc.pid})',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: skin.textPrimary,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  'CPU: ${selectedProc.formattedCpu}  |  RAM: ${selectedProc.formattedMemoryMB}  |  Disk: ${selectedProc.formattedDisk}  |  Net: ${selectedProc.formattedNetwork}  |  GPU: ${selectedProc.gpuPercent.toStringAsFixed(1)}%  |  VRAM: ${selectedProc.formattedGpuVram}  |  Power: ${selectedProc.powerUsageLevel}',
                  style: TextStyle(fontSize: 11, color: skin.textSecondary),
                ),
                if (selectedProc.gpuRuntimes.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  ...selectedProc.gpuRuntimes.take(3).map(
                        (rt) => Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color: skin.getChannel('gpu').accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            rt,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                              color: skin.getChannel('gpu').accent,
                            ),
                          ),
                        ),
                      ),
                ],
                if (selectedProc.fullPath.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      selectedProc.fullPath,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontFamily: 'Consolas',
                        color: skin.textSecondary.withValues(alpha: 0.7),
                      ),
                    ),
                  ),
                ],
              ] else ...[
                Icon(FluentIcons.touch, size: 13, color: skin.textSecondary),
                const SizedBox(width: 8),
                Text(
                  'Click or right-click any process in the list to inspect, change priority, open location, or end task.',
                  style: TextStyle(fontSize: 11, color: skin.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  void _showRowContextMenu(
    BuildContext context,
    Offset position,
    ProcessInfo proc,
    TaskManProvider provider,
  ) {
    showDialog(
      context: context,
      barrierColor: Colors.transparent,
      builder: (dialogContext) {
        return Stack(
          children: [
            Positioned(
              left: position.dx.clamp(20.0, MediaQuery.of(dialogContext).size.width - 240),
              top: position.dy.clamp(20.0, MediaQuery.of(dialogContext).size.height - 220),
              child: Container(
                width: 220,
                decoration: BoxDecoration(
                  color: provider.currentSkin.tileBackground,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: provider.currentSkin.tileStroke),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.4),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(FluentIcons.open_folder_horizontal, size: 12),
                      title: const Text('Open File Location', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        provider.openProcessLocation(proc);
                        Navigator.pop(dialogContext);
                      },
                    ),
                    ListTile(
                      leading: const Icon(FluentIcons.globe, size: 12),
                      title: const Text('Search Online', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        provider.searchProcessOnline(proc);
                        Navigator.pop(dialogContext);
                      },
                    ),
                    ListTile(
                      leading: const Icon(FluentIcons.shield, size: 12),
                      title: const Text('Check VirusTotal', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        provider.searchVirusTotal(proc);
                        Navigator.pop(dialogContext);
                      },
                    ),
                    ListTile(
                      leading: const Icon(FluentIcons.certificate, size: 12),
                      title: const Text('Verify Signature', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        _showSignatureDialog(context, proc);
                      },
                    ),
                    ListTile(
                      leading: const Icon(FluentIcons.speed_high, size: 12),
                      title: const Text('Set CPU Affinity...', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        _showAffinityDialog(context, proc, provider);
                      },
                    ),
                    ListTile(
                      leading: Icon(FluentIcons.branch_fork2, size: 12, color: Colors.orange),
                      title: Text('End Process Tree', style: TextStyle(fontSize: 12, color: Colors.orange)),
                      onPressed: () async {
                        Navigator.pop(dialogContext);
                        final ok = await provider.killProcessTree(proc.pid);
                        if (context.mounted) {
                          displayInfoBar(
                            context,
                            builder: (ctx, close) => InfoBar(
                              title: Text(ok ? 'Process Tree Ended' : 'Action Failed'),
                              content: Text(ok ? 'Terminated ${proc.name} and children' : 'Access denied'),
                              severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
                              onClose: close,
                            ),
                          );
                        }
                      },
                    ),
                    ListTile(
                      leading: Icon(FluentIcons.delete, size: 12, color: Colors.red),
                      title: Text('End Task', style: TextStyle(fontSize: 12, color: Colors.red)),
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        final pidToKill = proc.pid;
                        final name = proc.name;
                        void doKill() {
                          final ok = provider.terminateProcess(pidToKill);
                          displayInfoBar(
                            context,
                            builder: (ctx, close) => InfoBar(
                              title: Text(ok ? 'Process Ended' : 'Action Failed'),
                              content: Text(ok ? 'Successfully terminated $name ($pidToKill)' : 'Access denied for $name'),
                              severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
                              onClose: close,
                            ),
                          );
                        }

                        if (provider.confirmKill) {
                          showDialog(
                            context: context,
                            builder: (confirmCtx) => ContentDialog(
                              title: const Text('End Process?'),
                              content: Text('Are you sure you want to terminate "$name" (PID: $pidToKill)?\nUnsaved data may be lost.'),
                              actions: [
                                Button(
                                  child: const Text('Cancel'),
                                  onPressed: () => Navigator.pop(confirmCtx),
                                ),
                                FilledButton(
                                  style: ButtonStyle(
                                    backgroundColor: WidgetStateProperty.all(Colors.red),
                                  ),
                                  onPressed: () {
                                    Navigator.pop(confirmCtx);
                                    doKill();
                                  },
                                  child: const Text('End Task'),
                                ),
                              ],
                            ),
                          );
                        } else {
                          doKill();
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _showAffinityDialog(
    BuildContext context,
    ProcessInfo proc,
    TaskManProvider provider,
  ) async {
    final currentMask = await provider.getProcessAffinity(proc.pid);
    final coreCount = provider.coreCount;
    int selectedMask = currentMask;

    if (!context.mounted) return;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setState) {
            return ContentDialog(
              title: Text('CPU Affinity - ${proc.name} (PID: ${proc.pid})'),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Select CPU cores this process is allowed to run on:'),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: List.generate(coreCount, (i) {
                        final isSet = (selectedMask & (1 << i)) != 0;
                        return Checkbox(
                          checked: isSet,
                          content: Text('Core $i'),
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                selectedMask |= (1 << i);
                              } else {
                                if ((selectedMask & ~(1 << i)) != 0) {
                                  selectedMask &= ~(1 << i);
                                }
                              }
                            });
                          },
                        );
                      }),
                    ),
                  ],
                ),
              ),
              actions: [
                Button(
                  child: const Text('Cancel'),
                  onPressed: () => Navigator.pop(dialogCtx),
                ),
                FilledButton(
                  child: const Text('Apply'),
                  onPressed: () async {
                    Navigator.pop(dialogCtx);
                    final ok = await provider.setProcessAffinity(proc.pid, selectedMask);
                    if (context.mounted) {
                      displayInfoBar(
                        context,
                        builder: (c, close) => InfoBar(
                          title: Text(ok ? 'Affinity Applied' : 'Failed'),
                          content: Text(ok ? 'Set CPU affinity mask 0x${selectedMask.toRadixString(16).toUpperCase()}' : 'Access denied'),
                          severity: ok ? InfoBarSeverity.success : InfoBarSeverity.error,
                          onClose: close,
                        ),
                      );
                    }
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showSignatureDialog(BuildContext context, ProcessInfo proc) async {
    final info = await SystemExtendedService.instance.verifyAuthenticodeSignature(proc.fullPath);
    if (!context.mounted) return;

    final isValid = info['status'] == 'Valid';

    showDialog(
      context: context,
      builder: (dialogCtx) => ContentDialog(
        title: Row(
          children: [
            Icon(
              isValid ? FluentIcons.completed_solid : FluentIcons.warning,
              color: isValid ? Colors.green : Colors.orange,
              size: 18,
            ),
            const SizedBox(width: 8),
            Text('Digital Signature: ${proc.name}'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Status: ${info['status']}', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('Signer: ${info['signer']}'),
            const SizedBox(height: 6),
            Text('Path: ${proc.fullPath.isNotEmpty ? proc.fullPath : "N/A"}', style: const TextStyle(fontSize: 11, fontFamily: 'Consolas')),
          ],
        ),
        actions: [
          Button(
            child: const Text('Close'),
            onPressed: () => Navigator.pop(dialogCtx),
          ),
          FilledButton(
            child: const Text('Check VirusTotal'),
            onPressed: () {
              Navigator.pop(dialogCtx);
              context.read<TaskManProvider>().searchVirusTotal(proc);
            },
          ),
        ],
      ),
    );
  }

  void _showFileUnlockDialog(BuildContext context, TaskManProvider provider) {
    final controller = TextEditingController();
    List<Map<String, dynamic>> results = [];
    bool isSearching = false;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setState) {
            return ContentDialog(
              title: const Row(
                children: [
                  Icon(FluentIcons.lock, size: 16),
                  SizedBox(width: 8),
                  Text('Find Locking Processes (Handle Search)'),
                ],
              ),
              content: SizedBox(
                width: 480,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Enter file or directory path to see what process is locking it:'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextBox(
                            controller: controller,
                            placeholder: r'e.g. C:\MyFolder\locked_file.dll',
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: isSearching
                              ? null
                              : () async {
                                  if (controller.text.trim().isEmpty) return;
                                  setState(() => isSearching = true);
                                  final res = await SystemExtendedService.instance.searchLockingProcesses(controller.text.trim());
                                  setState(() {
                                    results = res;
                                    isSearching = false;
                                  });
                                },
                          child: isSearching
                              ? const SizedBox(width: 14, height: 14, child: ProgressRing(strokeWidth: 2))
                              : const Text('Search'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (results.isEmpty && !isSearching)
                      const Text('No locking processes found.', style: TextStyle(color: Colors.grey))
                    else
                      SizedBox(
                        height: 150,
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: results.length,
                          itemBuilder: (c, i) {
                            final item = results[i];
                            final pid = item['Id'] as int? ?? 0;
                            final name = item['ProcessName']?.toString() ?? 'Process';
                            return ListTile(
                              title: Text('$name (PID: $pid)'),
                              trailing: Button(
                                child: Text('End Process', style: TextStyle(color: Colors.red)),
                                onPressed: () {
                                  provider.terminateProcess(pid);
                                  setState(() => results.removeAt(i));
                                },
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                Button(
                  child: const Text('Done'),
                  onPressed: () => Navigator.pop(dialogCtx),
                ),
              ],
            );
          },
        );
      },
    );
  }

  MenuFlyoutItem _columnToggleItem(String label, String key, TaskManProvider provider) {
    final visible = provider.isProcessColumnVisible(key);
    return MenuFlyoutItem(
      leading: Icon(
        visible ? FluentIcons.checkbox_composite : FluentIcons.checkbox,
        size: 12,
      ),
      text: Text(label),
      onPressed: () => provider.toggleProcessColumn(key),
    );
  }

  Widget _metricHeaderCell({
    required TaskManProvider provider,
    required dynamic skin,
    required int flex,
    required String label,
    String? topStat,
    ProcessSortField? sortField,
    bool alignLeft = false,
  }) {
    final isSorted = sortField != null && provider.sortField == sortField;
    return Expanded(
      flex: flex,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: sortField != null ? () => provider.setSort(sortField) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: skin.tileStroke.withValues(alpha: 0.55),
                width: 0.75,
              ),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: alignLeft ? CrossAxisAlignment.start : CrossAxisAlignment.end,
            children: [
              if (topStat != null)
                Row(
                  mainAxisAlignment: alignLeft ? MainAxisAlignment.start : MainAxisAlignment.end,
                  children: [
                    if (isSorted)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          provider.sortAscending
                              ? FluentIcons.chevron_up_small
                              : FluentIcons.chevron_down_small,
                          size: 10,
                          color: skin.textAccent,
                        ),
                      ),
                    Text(
                      topStat,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        fontFamily: 'Consolas',
                        color: skin.textPrimary,
                      ),
                    ),
                  ],
                )
              else if (isSorted)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Icon(
                    provider.sortAscending
                        ? FluentIcons.chevron_up_small
                        : FluentIcons.chevron_down_small,
                    size: 10,
                    color: skin.textAccent,
                  ),
                ),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isSorted ? FontWeight.bold : FontWeight.w500,
                  color: isSorted ? skin.textAccent : skin.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heatmapCell({
    required int flex,
    required String text,
    required int tier,
    required bool showHeatmap,
    required bool isLightSkin,
    required dynamic skin,
    required bool isSelected,
    bool alignLeft = false,
    bool bold = false,
  }) {
    final bgColor = showHeatmap ? _heatmapBgColor(tier, isLightSkin) : Colors.transparent;
    final textColor = isSelected
        ? skin.textAccent
        : (showHeatmap && tier >= 4
            ? (isLightSkin ? const Color(0xFF1A1A1A) : Colors.white)
            : skin.textPrimary);

    return Expanded(
      flex: flex,
      child: Container(
        alignment: alignLeft ? Alignment.centerLeft : Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: bgColor,
          border: Border(
            left: BorderSide(
              color: skin.tileStroke.withValues(alpha: 0.35),
              width: 0.75,
            ),
          ),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: alignLeft ? TextAlign.left : TextAlign.right,
          style: TextStyle(
            fontSize: 11.5,
            fontFamily: alignLeft ? null : 'Consolas',
            fontWeight: (bold || isSelected) ? FontWeight.w600 : FontWeight.normal,
            color: textColor,
          ),
        ),
      ),
    );
  }

  int _cpuHeatTier(double pct) {
    if (pct >= 40.0) return 4;
    if (pct >= 15.0) return 3;
    if (pct >= 4.0) return 2;
    if (pct >= 0.3) return 1;
    return 0;
  }

  int _memoryHeatTier(double ratio, int bytes) {
    if (ratio >= 0.25 || bytes >= 4 * 1024 * 1024 * 1024) return 3;
    if (ratio >= 0.08 || bytes >= 1024 * 1024 * 1024) return 2;
    if (ratio >= 0.015 || bytes >= 150 * 1024 * 1024) return 1;
    return 0;
  }

  int _diskHeatTier(double mbs) {
    if (mbs >= 30.0) return 4;
    if (mbs >= 10.0) return 3;
    if (mbs >= 1.5) return 2;
    if (mbs >= 0.05) return 1;
    return 0;
  }

  int _networkHeatTier(double mbps) {
    if (mbps >= 50.0) return 4;
    if (mbps >= 15.0) return 3;
    if (mbps >= 2.0) return 2;
    if (mbps >= 0.05) return 1;
    return 0;
  }

  Color _heatmapBgColor(int tier, bool isLightSkin) {
    if (isLightSkin) {
      switch (tier) {
        case 4:
          return const Color(0xFFF06030);
        case 3:
          return const Color(0xFFFFB74D);
        case 2:
          return const Color(0xFFFFD97D);
        case 1:
          return const Color(0xFFFFEBB3);
        default:
          return const Color(0xFFFFF6D6);
      }
    } else {
      switch (tier) {
        case 4:
          return const Color(0xFFE65100).withValues(alpha: 0.65);
        case 3:
          return const Color(0xFFFF8F00).withValues(alpha: 0.42);
        case 2:
          return const Color(0xFFFFB300).withValues(alpha: 0.26);
        case 1:
          return const Color(0xFFFFD54F).withValues(alpha: 0.14);
        default:
          return const Color(0xFFFFF3C4).withValues(alpha: 0.06);
      }
    }
  }

  TextStyle _headerStyle(dynamic skin) {
    return TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.bold,
      color: skin.textSecondary,
      letterSpacing: 0.5,
    );
  }

  Widget _sortIcon(TaskManProvider provider, ProcessSortField field) {
    if (provider.sortField != field) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Icon(
        provider.sortAscending ? FluentIcons.chevron_up_small : FluentIcons.chevron_down_small,
        size: 10,
      ),
    );
  }
}
