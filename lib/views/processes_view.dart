import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/taskman_provider.dart';
import '../services/argus_process_service.dart';
import '../services/process_metadata_service.dart';
import '../services/system_telemetry_service.dart';
import '../widgets/overview_sparkline_band.dart';
import '../widgets/process_context_menu.dart';
import '../widgets/resizable_table.dart';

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
        // Argus-inspired 5-Card Live Overview Sparkline Band
        if (provider.showOverviewBand) const OverviewSparklineBand(),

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
                      // View Mode Switcher (Apps / Tree / List)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: DropDownButton(
                          title: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                provider.processViewMode == ProcessViewMode.tree
                                    ? FluentIcons.branch_fork2
                                    : (provider.processViewMode == ProcessViewMode.apps
                                        ? FluentIcons.grid_view_medium
                                        : FluentIcons.bulleted_list),
                                size: 12,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                provider.processViewMode == ProcessViewMode.tree
                                    ? 'Tree'
                                    : (provider.processViewMode == ProcessViewMode.apps ? 'Apps' : 'List'),
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                          items: [
                            MenuFlyoutItem(
                              leading: const Icon(FluentIcons.grid_view_medium, size: 12),
                              text: const Text('Apps View'),
                              onPressed: () => provider.setProcessViewMode(ProcessViewMode.apps),
                            ),
                            MenuFlyoutItem(
                              leading: const Icon(FluentIcons.branch_fork2, size: 12),
                              text: const Text('Tree View'),
                              onPressed: () => provider.setProcessViewMode(ProcessViewMode.tree),
                            ),
                            MenuFlyoutItem(
                              leading: const Icon(FluentIcons.bulleted_list, size: 12),
                              text: const Text('Flat List'),
                              onPressed: () => provider.setProcessViewMode(ProcessViewMode.list),
                            ),
                            const MenuFlyoutSeparator(),
                            MenuFlyoutItem(
                              leading: Icon(
                                provider.hideSystemProcesses
                                    ? FluentIcons.checkbox_composite
                                    : FluentIcons.checkbox,
                                size: 12,
                              ),
                              text: const Text('Hide System Processes'),
                              onPressed: () => provider.toggleHideSystemProcesses(),
                            ),
                            MenuFlyoutItem(
                              leading: Icon(
                                provider.showOverviewBand
                                    ? FluentIcons.checkbox_composite
                                    : FluentIcons.checkbox,
                                size: 12,
                              ),
                              text: const Text('Overview Sparklines'),
                              onPressed: () => provider.toggleOverviewBand(),
                            ),
                            MenuFlyoutItem(
                              leading: Icon(
                                provider.showProcessDetailsPane
                                    ? FluentIcons.checkbox_composite
                                    : FluentIcons.checkbox,
                                size: 12,
                              ),
                              text: const Text('Details Pane'),
                              onPressed: () => provider.toggleProcessDetailsPane(),
                            ),
                          ],
                        ),
                      ),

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
                  onPressed: () => showFileLockHunterDialog(context, provider),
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

        // Multi-Select Batch Action Strip (when 2+ processes are Ctrl-selected)
        if (provider.selectedPids.length > 1)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: skin.textAccent.withValues(alpha: 0.14),
              border: Border(bottom: BorderSide(color: skin.textAccent.withValues(alpha: 0.35))),
            ),
            child: Row(
              children: [
                Icon(FluentIcons.multi_select, size: 13, color: skin.textAccent),
                const SizedBox(width: 8),
                Text(
                  '${provider.selectedPids.length} processes selected',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: skin.textPrimary),
                ),
                const Spacer(),
                Button(
                  onPressed: () {
                    final n = provider.batchSetEfficiencyMode(provider.selectedPids, true);
                    displayInfoBar(
                      context,
                      builder: (ctx, close) => InfoBar(
                        title: const Text('Efficiency Mode Applied'),
                        content: Text('Enabled EcoQoS on $n selected process(es).'),
                        severity: InfoBarSeverity.success,
                        onClose: close,
                      ),
                    );
                  },
                  child: const Text('Batch Eco Mode', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 6),
                Button(
                  onPressed: () {
                    final n = provider.batchSetPriority(provider.selectedPids, PRIORITY_BELOW_NORMAL);
                    displayInfoBar(
                      context,
                      builder: (ctx, close) => InfoBar(
                        title: const Text('Batch Priority Updated'),
                        content: Text('Set Below Normal priority on $n process(es).'),
                        severity: InfoBarSeverity.success,
                        onClose: close,
                      ),
                    );
                  },
                  child: const Text('Set Low Priority', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  style: ButtonStyle(backgroundColor: WidgetStateProperty.all(Colors.red)),
                  onPressed: () {
                    final n = provider.batchTerminate(provider.selectedPids);
                    displayInfoBar(
                      context,
                      builder: (ctx, close) => InfoBar(
                        title: const Text('Batch End Task'),
                        content: Text('Terminated $n process(es).'),
                        severity: InfoBarSeverity.warning,
                        onClose: close,
                      ),
                    );
                  },
                  child: const Text('End Selected', style: TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 6),
                Button(
                  onPressed: () => provider.clearMultiSelect(),
                  child: const Text('Clear', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),

        // Main Split Area: Process Table + Collapsible Right Details Pane
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final showRightPane = provider.showProcessDetailsPane && constraints.maxWidth >= 960;
              const tableId = 'processes';
              final wName = provider.getColumnWidth(tableId, 'name', 210, minWidth: 120);
              final wPid = provider.getColumnWidth(tableId, 'pid', 74, minWidth: 58);
              final wCpu = provider.getColumnWidth(tableId, 'cpu', 82, minWidth: 64);
              final wMem = provider.getColumnWidth(tableId, 'memory', 108, minWidth: 84);
              final wDisk = provider.getColumnWidth(tableId, 'disk', 88, minWidth: 72);
              final wNet = provider.getColumnWidth(tableId, 'network', 92, minWidth: 74);
              final wGpu = provider.getColumnWidth(tableId, 'gpu', 76, minWidth: 60);
              final wVram = provider.getColumnWidth(tableId, 'vram', 92, minWidth: 72);
              final wPower = provider.getColumnWidth(tableId, 'power', 106, minWidth: 88);
              final wPowerTrend = provider.getColumnWidth(tableId, 'powerTrend', 138, minWidth: 114);
              final wPrio = provider.getColumnWidth(tableId, 'priority', 98, minWidth: 74);

              double totalColsWidth = wName + 24;
              if (provider.isProcessColumnVisible('pid')) totalColsWidth += wPid;
              if (provider.isProcessColumnVisible('cpu')) totalColsWidth += wCpu;
              if (provider.isProcessColumnVisible('memory')) totalColsWidth += wMem;
              if (provider.isProcessColumnVisible('disk')) totalColsWidth += wDisk;
              if (provider.isProcessColumnVisible('network')) totalColsWidth += wNet;
              if (provider.isProcessColumnVisible('gpu')) totalColsWidth += wGpu;
              if (provider.isProcessColumnVisible('vram')) totalColsWidth += wVram;
              if (provider.isProcessColumnVisible('power')) totalColsWidth += wPower;
              if (provider.isProcessColumnVisible('powerTrend')) totalColsWidth += wPowerTrend;
              if (provider.isProcessColumnVisible('priority')) totalColsWidth += wPrio;

              final headerWidget = Container(
                padding: const EdgeInsets.only(left: 16, right: 8),
                decoration: BoxDecoration(
                  color: skin.headerBackground.withValues(alpha: 0.65),
                  border: Border(bottom: BorderSide(color: skin.tileStroke)),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ResizableHeaderCell(
                        width: wName,
                        minWidth: 120,
                        dividerColor: skin.tileStroke,
                        highlightColor: skin.textAccent,
                        onTap: () => provider.setSort(ProcessSortField.name),
                        onResize: (w) => provider.setColumnWidth(tableId, 'name', w, minWidth: 120),
                        onDoubleClickResize: () => provider.resetColumnWidth(tableId, 'name'),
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
                      if (provider.isProcessColumnVisible('pid'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'pid',
                          width: wPid,
                          minWidth: 58,
                          label: 'PID',
                          sortField: ProcessSortField.pid,
                        ),
                      if (provider.isProcessColumnVisible('cpu'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'cpu',
                          width: wCpu,
                          minWidth: 64,
                          topStat: '${(metrics?.cpuPercent ?? 0.0).round()}%',
                          label: 'CPU',
                          sortField: ProcessSortField.cpu,
                        ),
                      if (provider.isProcessColumnVisible('memory'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'memory',
                          width: wMem,
                          minWidth: 84,
                          topStat: '${(metrics?.memoryPercent ?? 0.0).round()}%',
                          label: 'Memory',
                          sortField: ProcessSortField.memory,
                        ),
                      if (provider.isProcessColumnVisible('disk'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'disk',
                          width: wDisk,
                          minWidth: 72,
                          topStat: '${(metrics?.diskPercent ?? 0.0).round()}%',
                          label: 'Disk',
                          sortField: ProcessSortField.disk,
                        ),
                      if (provider.isProcessColumnVisible('network'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'network',
                          width: wNet,
                          minWidth: 74,
                          topStat: '${(metrics?.networkPercent ?? 0.0).round()}%',
                          label: 'Network',
                          sortField: ProcessSortField.network,
                        ),
                      if (provider.isProcessColumnVisible('gpu'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'gpu',
                          width: wGpu,
                          minWidth: 60,
                          topStat: '${activeGpuUtil.round()}%',
                          label: 'GPU',
                          sortField: ProcessSortField.gpu,
                        ),
                      if (provider.isProcessColumnVisible('vram'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'vram',
                          width: wVram,
                          minWidth: 72,
                          topStat: '${activeVramPct.round()}%',
                          label: 'VRAM',
                          sortField: ProcessSortField.vram,
                        ),
                      if (provider.isProcessColumnVisible('power'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'power',
                          width: wPower,
                          minWidth: 88,
                          label: 'Power usage',
                          sortField: ProcessSortField.powerUsage,
                          alignLeft: true,
                        ),
                      if (provider.isProcessColumnVisible('powerTrend'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'powerTrend',
                          width: wPowerTrend,
                          minWidth: 114,
                          label: 'Power usage trend',
                          sortField: ProcessSortField.powerUsageTrend,
                          alignLeft: true,
                        ),
                      if (provider.isProcessColumnVisible('priority'))
                        _metricHeaderCell(
                          provider: provider,
                          skin: skin,
                          tableId: tableId,
                          colKey: 'priority',
                          width: wPrio,
                          minWidth: 74,
                          label: 'Priority',
                        ),
                    ],
                  ),
                ),
              );

              final bodyWidget = processes.isEmpty
                  ? Center(
                      child: Text(
                        'No processes found',
                        style: TextStyle(color: skin.textSecondary),
                      ),
                    )
                  : MouseRegion(
                      onEnter: (_) => provider.setHoverSortPaused(true),
                      onExit: (_) => provider.setHoverSortPaused(false),
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 10),
                        itemCount: processes.length,
                        itemExtent: 34,
                        itemBuilder: (context, index) {
                          final proc = processes[index];
                          final isSelected = proc.pid == selectedPid || provider.selectedPids.contains(proc.pid);
                          final memRatio = totalMemBytes > 0 ? (proc.memoryBytes / totalMemBytes) : 0.0;
                          final isSuspended = provider.isProcessSuspended(proc.pid);
                          final isEco = provider.isProcessEfficiencyMode(proc.pid);
                          final leakAlert = provider.activeLeakAlerts[proc.pid];
                          final isTreeChild = provider.processViewMode == ProcessViewMode.tree &&
                              provider.parentPidMap[proc.pid] != null &&
                              provider.parentPidMap[proc.pid]! > 4;

                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              if (HardwareKeyboard.instance.isControlPressed) {
                                provider.toggleMultiSelectPid(proc.pid);
                              } else {
                                provider.clearMultiSelect();
                                provider.selectPid(proc.pid == selectedPid ? null : proc.pid);
                              }
                            },
                            onSecondaryTapDown: (details) {
                              provider.selectPid(proc.pid);
                              showProcessContextMenu(context, details.globalPosition, proc, provider);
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
                                  // Icon + Name + Argus Status Pills
                                  SizedBox(
                                    width: wName,
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Row(
                                        children: [
                                          if (isTreeChild) ...[
                                            const SizedBox(width: 12),
                                            Icon(
                                              FluentIcons.return_key,
                                              size: 9,
                                              color: skin.textSecondary.withValues(alpha: 0.6),
                                            ),
                                            const SizedBox(width: 4),
                                          ],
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
                                          if (isSuspended)
                                            _statusPill('Suspended', const Color(0xFFF59E0B)),
                                          if (isEco)
                                            _statusPill('Eco', const Color(0xFF34D399)),
                                          if (leakAlert != null)
                                            _statusPill('Leak ${leakAlert.growthLabel}', const Color(0xFFFB7185)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  // PID (optional)
                                  if (provider.isProcessColumnVisible('pid'))
                                    SizedBox(
                                      width: wPid,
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
                                      width: wCpu,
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
                                      width: wMem,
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
                                      width: wDisk,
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
                                      width: wNet,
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
                                      width: wGpu,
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
                                      width: wVram,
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
                                      width: wPower,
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
                                      width: wPowerTrend,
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
                                    SizedBox(
                                      width: wPrio,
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
                    );

              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ResizableTableViewport(
                      contentWidth: totalColsWidth,
                      header: headerWidget,
                      body: bodyWidget,
                    ),
                  ),
                  if (showRightPane)
                    _buildDetailsPane(context, provider, selectedProc, metrics, skin),
                ],
              );
            },
          ),
        ),

        // Argus-Style Bottom Status Bar
        _buildBottomStatusBar(context, provider, metrics, processes, skin),
      ],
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
    required String tableId,
    required String colKey,
    required double width,
    required double minWidth,
    required String label,
    String? topStat,
    ProcessSortField? sortField,
    bool alignLeft = false,
  }) {
    final isSorted = sortField != null && provider.sortField == sortField;
    return ResizableHeaderCell(
      width: width,
      minWidth: minWidth,
      dividerColor: skin.tileStroke,
      highlightColor: skin.textAccent,
      onTap: sortField != null ? () => provider.setSort(sortField) : null,
      onResize: (w) => provider.setColumnWidth(tableId, colKey, w, minWidth: minWidth),
      onDoubleClickResize: () => provider.resetColumnWidth(tableId, colKey),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
    );
  }

  Widget _heatmapCell({
    required double width,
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

    return SizedBox(
      width: width,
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

  Widget _statusPill(String text, Color color) {
    return Container(
      margin: const EdgeInsets.only(left: 5),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: color.withValues(alpha: 0.45), width: 0.7),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: color),
      ),
    );
  }

  Widget _buildDetailsPane(
    BuildContext context,
    TaskManProvider provider,
    ProcessInfo? proc,
    SystemMetrics? metrics,
    dynamic skin,
  ) {
    final thermals = metrics?.thermals;
    final activeGpu = provider.activeGpuAdapter;
    final totalGb = (metrics?.totalMemoryBytes ?? 0) / (1024 * 1024 * 1024);

    return Container(
      width: 268,
      decoration: BoxDecoration(
        color: skin.tileBackground,
        border: Border(left: BorderSide(color: skin.tileStroke)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: proc == null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(FluentIcons.this_p_c, size: 16, color: skin.textAccent),
                      const SizedBox(width: 8),
                      Text(
                        'This PC',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: skin.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: skin.windowBackground.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: skin.tileStroke),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Tips', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: skin.textPrimary)),
                        const SizedBox(height: 4),
                        Text(
                          '\u2022 Click a process to inspect curves & controls.\n'
                          '\u2022 Hold Ctrl + Click to multi-select for batch actions.\n'
                          '\u2022 Hovering the list pauses sorting automatically.',
                          style: TextStyle(fontSize: 10.5, color: skin.textSecondary, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _specItem(
                    FluentIcons.speed_high,
                    OverviewSparklineBand.cpuCyan,
                    'Processor',
                    thermals?.cpuModel ?? 'CPU Processor',
                    '${provider.coreCount} logical cores \u00B7 ${(thermals?.cpuBaseClockGhz ?? 0).toStringAsFixed(2)} GHz base',
                    skin,
                  ),
                  const SizedBox(height: 10),
                  _specItem(
                    FluentIcons.database,
                    OverviewSparklineBand.memPurple,
                    'Memory',
                    '${totalGb.toStringAsFixed(1)} GB Physical RAM',
                    '${(metrics?.memoryPercent ?? 0).toStringAsFixed(0)}% currently allocated',
                    skin,
                  ),
                  const SizedBox(height: 10),
                  _specItem(
                    FluentIcons.processing,
                    OverviewSparklineBand.gpuRose,
                    'Graphics',
                    activeGpu?.adapter.name ?? thermals?.gpuModel ?? 'Display Adapter',
                    activeGpu != null
                        ? 'VRAM: ${(activeGpu.adapter.dedicatedVramBytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB \u00B7 ${activeGpu.adapter.vendorName}'
                        : '${(thermals?.gpuTemperature ?? 0).toStringAsFixed(0)}\u00B0C',
                    skin,
                  ),
                ],
              )
            : _buildSelectedProcessDetails(context, provider, proc, metrics, skin),
      ),
    );
  }

  Color _processTypeColor(String type, dynamic skin) {
    switch (type) {
      case 'System / Kernel':
        return const Color(0xFFF59E0B);
      case 'Protected':
        return const Color(0xFFFB7185);
      case 'Service':
        return const Color(0xFF38BDF8);
      case 'UWP':
        return const Color(0xFFA78BFA);
      default:
        return skin.textSecondary;
    }
  }

  Widget _buildSelectedProcessDetails(
    BuildContext context,
    TaskManProvider provider,
    ProcessInfo proc,
    SystemMetrics? metrics,
    dynamic skin,
  ) {
    String parentName = '';
    if (proc.parentPid > 0 && metrics != null) {
      for (final p in metrics.processes) {
        if (p.pid == proc.parentPid) {
          parentName = p.name;
          break;
        }
      }
      if (parentName.isEmpty) {
        parentName = ProcessMetadataService.wellKnownSystemName(proc.parentPid) ?? '';
      }
    }

    final rich = ProcessMetadataService.instance.getOrFetchRichMetadata(
      pid: proc.pid,
      creationTimeKey: proc.creationTimeKey,
      name: proc.name,
      fullPath: proc.fullPath,
      parentPid: proc.parentPid,
      parentName: parentName,
      isProtected: proc.isProtected,
      onEnriched: provider.notifyMetadataUpdated,
    );

    final friendlyName = rich.friendlyName.isNotEmpty ? rich.friendlyName : proc.friendlyName;
    final companyName = rich.companyName.isNotEmpty ? rich.companyName : proc.companyName;
    final hostedServices = rich.hostedServices.isNotEmpty ? rich.hostedServices : proc.hostedServices;
    final showFriendlySubtitle = friendlyName.isNotEmpty &&
        friendlyName.toLowerCase() != proc.name.toLowerCase();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(FluentIcons.app_icon_default, size: 16, color: skin.textAccent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                proc.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: skin.textPrimary),
              ),
            ),
          ],
        ),
        if (showFriendlySubtitle) ...[
          const SizedBox(height: 2),
          Text(
            friendlyName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: skin.textSecondary),
          ),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            _statusPill('PID ${proc.pid}', skin.textSecondary),
            _statusPill(rich.processType, _processTypeColor(rich.processType, skin)),
            _statusPill(proc.priorityName, skin.textAccent),
            if (provider.isProcessSuspended(proc.pid))
              _statusPill('Suspended', const Color(0xFFF59E0B)),
            if (provider.isProcessEfficiencyMode(proc.pid))
              _statusPill('Efficiency Mode', const Color(0xFF34D399)),
          ],
        ),
        if (provider.activeLeakAlerts[proc.pid] case final leak?) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: const Color(0xFFFB7185).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: const Color(0xFFFB7185).withValues(alpha: 0.45)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Suspected leak (${leak.growthLabel} over ${leak.samplesObserved}s)',
                    style: const TextStyle(fontSize: 10.5, color: Color(0xFFFB7185), fontWeight: FontWeight.w600),
                  ),
                ),
                Button(
                  onPressed: () => provider.ignoreLeakAlert(proc.pid),
                  child: const Text('Ignore', style: TextStyle(fontSize: 10)),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Text('CPU ACTIVITY (${proc.formattedCpu})', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: skin.textSecondary)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: skin.windowBackground.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: skin.tileStroke),
          ),
          child: MiniSparklineChart(
            values: provider.getProcessCpuHistory(proc.pid),
            maxY: 100.0,
            color: OverviewSparklineBand.cpuCyan,
            height: 36,
          ),
        ),
        const SizedBox(height: 10),
        Text('MEMORY (${proc.formattedMemoryMB})', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: skin.textSecondary)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: skin.windowBackground.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: skin.tileStroke),
          ),
          child: MiniSparklineChart(
            values: provider.getProcessMemoryHistory(proc.pid),
            maxY: (proc.memoryBytes / (1024 * 1024)) * 1.3 + 50.0,
            color: OverviewSparklineBand.memPurple,
            height: 36,
          ),
        ),
        const SizedBox(height: 12),
        _detailKv('Disk I/O', proc.formattedDisk, skin),
        _detailKv('Network', proc.formattedNetwork, skin),
        _detailKv('GPU / VRAM', '${proc.gpuPercent.toStringAsFixed(1)}% \u00B7 ${proc.formattedGpuVram}', skin),
        _detailKv('Power / Trend', '${proc.powerUsageLevel} / ${proc.powerUsageTrendLevel}', skin),
        if (proc.gpuRuntimes.isNotEmpty)
          _detailKv('Runtimes', proc.gpuRuntimes.take(3).join(', '), skin),
        const SizedBox(height: 12),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            Button(
              onPressed: () {
                if (provider.isProcessSuspended(proc.pid)) {
                  provider.resumeProcess(proc.pid);
                } else {
                  provider.suspendProcess(proc.pid);
                }
              },
              child: Text(
                provider.isProcessSuspended(proc.pid) ? 'Resume' : 'Suspend',
                style: const TextStyle(fontSize: 11),
              ),
            ),
            Button(
              onPressed: () => provider.setEfficiencyMode(
                proc.pid,
                !provider.isProcessEfficiencyMode(proc.pid),
              ),
              child: Text(
                provider.isProcessEfficiencyMode(proc.pid) ? 'Eco: ON' : 'Eco Mode',
                style: const TextStyle(fontSize: 11),
              ),
            ),
            Button(
              onPressed: () => showInspectModulesDialog(context, proc),
              child: const Text('Modules', style: TextStyle(fontSize: 11)),
            ),
            Button(
              onPressed: () {
                provider.addOrUpdateProcessRule(
                  ProcessRule(
                    executableName: proc.name,
                    priorityClass: proc.priorityClass,
                    efficiencyMode: provider.isProcessEfficiencyMode(proc.pid),
                  ),
                );
                displayInfoBar(
                  context,
                  builder: (ctx, close) => InfoBar(
                    title: const Text('Rule Created'),
                    content: Text('Saved auto-rule for ${proc.name}.'),
                    severity: InfoBarSeverity.success,
                    onClose: close,
                  ),
                );
              },
              child: const Text('Add Rule', style: TextStyle(fontSize: 11)),
            ),
            Button(
              onPressed: () async {
                final path = await provider.createMemoryDump(proc.pid, proc.name);
                if (context.mounted) {
                  displayInfoBar(
                    context,
                    builder: (ctx, close) => InfoBar(
                      title: Text(path != null ? 'Dump Saved' : 'Dump Failed'),
                      content: Text(path ?? 'Access denied creating minidump.'),
                      severity: path != null ? InfoBarSeverity.success : InfoBarSeverity.warning,
                      onClose: close,
                    ),
                  );
                }
              },
              child: const Text('Dump .dmp', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: skin.windowBackground.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: skin.tileStroke),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PROCESS DETAILS',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                  color: skin.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              if (friendlyName.isNotEmpty)
                _detailKv('Friendly Name', friendlyName, skin),
              _detailKv('Executable', proc.name, skin),
              if (companyName.isNotEmpty)
                _detailKv('Company', companyName, skin),
              if (rich.parentPid > 0)
                _detailKv(
                  'Parent Process',
                  rich.parentName.isNotEmpty
                      ? '${rich.parentName} (${rich.parentPid})'
                      : 'PID ${rich.parentPid}',
                  skin,
                ),
              _detailKv(
                'User / Session',
                rich.userName.isNotEmpty
                    ? '${rich.userName} \u00B7 Session ${rich.sessionId}'
                    : 'Session ${rich.sessionId}',
                skin,
              ),
              if (hostedServices.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'HOSTED SERVICES (${hostedServices.length})',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: skin.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                ...hostedServices.take(6).map(
                  (svc) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '\u2022 $svc',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: skin.textPrimary),
                    ),
                  ),
                ),
                if (hostedServices.length > 6)
                  Text(
                    '+ ${hostedServices.length - 6} more services',
                    style: TextStyle(fontSize: 9.5, color: skin.textSecondary),
                  ),
              ],
              if (proc.fullPath.isNotEmpty) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'EXECUTABLE PATH',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: skin.textSecondary,
                        ),
                      ),
                    ),
                    Tooltip(
                      message: 'Copy full path',
                      child: IconButton(
                        icon: Icon(FluentIcons.copy, size: 11, color: skin.textSecondary),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: proc.fullPath));
                          displayInfoBar(
                            context,
                            builder: (ctx, close) => InfoBar(
                              title: const Text('Copied'),
                              content: const Text('Executable path copied to clipboard.'),
                              severity: InfoBarSeverity.info,
                              onClose: close,
                            ),
                          );
                        },
                      ),
                    ),
                    Tooltip(
                      message: 'Open file location',
                      child: IconButton(
                        icon: Icon(FluentIcons.folder_open, size: 11, color: skin.textAccent),
                        onPressed: () => provider.openProcessLocation(proc),
                      ),
                    ),
                  ],
                ),
                SelectableText(
                  proc.fullPath,
                  style: TextStyle(fontSize: 10, fontFamily: 'Consolas', color: skin.textSecondary),
                ),
              ],
              if (rich.commandLine.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'COMMAND LINE',
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: skin.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                SelectableText(
                  rich.commandLine,
                  style: TextStyle(fontSize: 9.5, fontFamily: 'Consolas', color: skin.textSecondary),
                ),
              ],
              if (rich.restrictionReason.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 1),
                        child: Icon(FluentIcons.shield, size: 12, color: Color(0xFFF59E0B)),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          rich.restrictionReason,
                          style: TextStyle(fontSize: 10, color: skin.textSecondary, height: 1.3),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _specItem(IconData icon, Color color, String label, String title, String sub, dynamic skin) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 10, color: skin.textSecondary)),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: skin.textPrimary),
              ),
              Text(
                sub,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: skin.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _detailKv(String k, String v, dynamic skin) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(fontSize: 11, color: skin.textSecondary)),
          Flexible(
            child: Text(
              v,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11, fontFamily: 'Consolas', fontWeight: FontWeight.w600, color: skin.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomStatusBar(
    BuildContext context,
    TaskManProvider provider,
    SystemMetrics? metrics,
    List<ProcessInfo> processes,
    dynamic skin,
  ) {
    final totalThreads = processes.fold<int>(0, (sum, p) => sum + p.threadCount);
    final availGb = (metrics?.availableMemoryBytes ?? 0) / (1024 * 1024 * 1024);
    final uptime = SystemTelemetryService.getSystemUptime();
    final upStr = '${uptime.inDays}d ${uptime.inHours % 24}h ${uptime.inMinutes % 60}m';
    final secLabel = provider.refreshInterval.inMilliseconds == 500
        ? '0.5 s'
        : '${provider.refreshInterval.inSeconds} s';

    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: skin.headerBackground.withValues(alpha: 0.75),
        border: Border(top: BorderSide(color: skin.tileStroke)),
      ),
      child: Row(
        children: [
          Text(
            'Processes ${processes.length}   Threads $totalThreads   Available ${availGb.toStringAsFixed(1)} GB   Uptime $upStr',
            style: TextStyle(fontSize: 10.5, fontFamily: 'Consolas', color: skin.textSecondary),
          ),
          if (provider.isHoverSortPaused) ...[
            const SizedBox(width: 10),
            _statusPill('Sort paused', OverviewSparklineBand.diskAmber),
          ],
          const Spacer(),
          DropDownButton(
            title: Text(
              provider.isPaused ? 'Paused' : 'Updates every $secLabel',
              style: TextStyle(fontSize: 10.5, color: skin.textSecondary),
            ),
            items: [
              MenuFlyoutItem(
                text: const Text('0.5 seconds (Fast)'),
                onPressed: () => provider.setRefreshInterval(const Duration(milliseconds: 500)),
              ),
              MenuFlyoutItem(
                text: const Text('1 second (Normal)'),
                onPressed: () => provider.setRefreshInterval(const Duration(seconds: 1)),
              ),
              MenuFlyoutItem(
                text: const Text('2 seconds (Low CPU)'),
                onPressed: () => provider.setRefreshInterval(const Duration(seconds: 2)),
              ),
              MenuFlyoutItem(
                text: const Text('5 seconds (Background)'),
                onPressed: () => provider.setRefreshInterval(const Duration(seconds: 5)),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: (provider.isRunningAsAdmin ? const Color(0xFF00E676) : skin.textSecondary)
                  .withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FluentIcons.shield,
                  size: 10,
                  color: provider.isRunningAsAdmin ? const Color(0xFF00E676) : skin.textSecondary,
                ),
                const SizedBox(width: 4),
                Text(
                  provider.isRunningAsAdmin ? 'Administrator' : 'Standard user',
                  style: TextStyle(
                    fontSize: 10,
                    color: provider.isRunningAsAdmin ? const Color(0xFF00E676) : skin.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
