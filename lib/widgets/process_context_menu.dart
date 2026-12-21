import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';

import '../providers/taskman_provider.dart';
import '../services/argus_process_service.dart';
import '../services/system_extended_service.dart';
import '../services/system_telemetry_service.dart';

/// Shared full right-click context menu used by both `ProcessesView` and `GpuInspectorView`.
void showProcessContextMenu(
  BuildContext context,
  Offset position,
  ProcessInfo proc,
  TaskManProvider provider,
) {
  showDialog(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.transparent,
    builder: (dialogContext) {
      final size = MediaQuery.of(dialogContext).size;
      const menuWidth = 232.0;
      const menuEstimatedHeight = 440.0;
      final left = position.dx.clamp(12.0, (size.width - menuWidth - 12.0).clamp(12.0, double.infinity));
      final top = position.dy.clamp(12.0, (size.height - menuEstimatedHeight - 12.0).clamp(12.0, double.infinity));

      return Stack(
        children: [
          // Transparent full-screen backdrop so left-click or right-click outside dismisses immediately
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.pop(dialogContext),
              onSecondaryTap: () => Navigator.pop(dialogContext),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: menuWidth,
                maxHeight: (size.height - 24.0).clamp(200.0, 560.0),
              ),
              child: Container(
                width: menuWidth,
                decoration: BoxDecoration(
                  color: provider.currentSkin.tileBackground,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: provider.currentSkin.tileStroke),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.45),
                      blurRadius: 12,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: SingleChildScrollView(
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
                        leading: Icon(
                          provider.isProcessSuspended(proc.pid) ? FluentIcons.play : FluentIcons.pause,
                          size: 12,
                        ),
                        title: Text(
                          provider.isProcessSuspended(proc.pid) ? 'Resume Process' : 'Suspend Process',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () {
                          Navigator.pop(dialogContext);
                          if (provider.isProcessSuspended(proc.pid)) {
                            provider.resumeProcess(proc.pid);
                          } else {
                            provider.suspendProcess(proc.pid);
                          }
                        },
                      ),
                      ListTile(
                        leading: const Icon(FluentIcons.lightning_bolt, size: 12),
                        title: Text(
                          provider.isProcessEfficiencyMode(proc.pid)
                              ? 'Disable Efficiency Mode'
                              : 'Enable Efficiency Mode (EcoQoS)',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () {
                          Navigator.pop(dialogContext);
                          provider.setEfficiencyMode(proc.pid, !provider.isProcessEfficiencyMode(proc.pid));
                        },
                      ),
                      ListTile(
                        leading: const Icon(FluentIcons.code, size: 12),
                        title: const Text('Inspect Modules (DLLs)', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          Navigator.pop(dialogContext);
                          showInspectModulesDialog(context, proc);
                        },
                      ),
                      ListTile(
                        leading: const Icon(FluentIcons.processing, size: 12),
                        title: const Text('Add Auto-Rule (Priority/Eco)', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          Navigator.pop(dialogContext);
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
                              title: const Text('Process Rule Saved'),
                              content: Text('Auto-rule created for ${proc.name}. Manage rules in Settings.'),
                              severity: InfoBarSeverity.success,
                              onClose: close,
                            ),
                          );
                        },
                      ),
                      ListTile(
                        leading: const Icon(FluentIcons.save, size: 12),
                        title: const Text('Create Memory Dump (.dmp)', style: TextStyle(fontSize: 12)),
                        onPressed: () async {
                          Navigator.pop(dialogContext);
                          final path = await provider.createMemoryDump(proc.pid, proc.name);
                          if (context.mounted) {
                            displayInfoBar(
                              context,
                              builder: (ctx, close) => InfoBar(
                                title: Text(path != null ? 'Memory Dump Created' : 'Dump Failed'),
                                content: Text(path ?? 'Unable to create dump (may require Administrator privileges).'),
                                severity: path != null ? InfoBarSeverity.success : InfoBarSeverity.warning,
                                onClose: close,
                              ),
                            );
                          }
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
                          showSignatureDialog(context, proc);
                        },
                      ),
                      ListTile(
                        leading: const Icon(FluentIcons.speed_high, size: 12),
                        title: const Text('Set CPU Affinity...', style: TextStyle(fontSize: 12)),
                        onPressed: () {
                          Navigator.pop(dialogContext);
                          showAffinityDialog(context, proc, provider);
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
            ),
          ),
        ],
      );
    },
  );
}

void showInspectModulesDialog(BuildContext context, ProcessInfo proc) {
  final modules = ArgusProcessService.instance.getLoadedModules(proc.pid);
  showDialog(
    context: context,
    builder: (dialogCtx) => ContentDialog(
      constraints: const BoxConstraints(maxWidth: 680, maxHeight: 500),
      title: Text('Loaded Modules — ${proc.name} (PID ${proc.pid})'),
      content: modules.isEmpty
          ? const Text('No modules could be enumerated (process may be protected or require Administrator).')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${modules.length} loaded module(s):', style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: modules.length,
                    itemBuilder: (ctx, i) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: SelectableText(
                        modules[i],
                        style: const TextStyle(fontSize: 11, fontFamily: 'Consolas'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
      actions: [
        Button(
          onPressed: () => Navigator.pop(dialogCtx),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

Future<void> showAffinityDialog(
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
                        content: Text(
                          ok ? 'Set CPU affinity mask 0x${selectedMask.toRadixString(16).toUpperCase()}' : 'Access denied',
                        ),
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

Future<void> showSignatureDialog(BuildContext context, ProcessInfo proc) async {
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
          Text(
            'Path: ${proc.fullPath.isNotEmpty ? proc.fullPath : "N/A"}',
            style: const TextStyle(fontSize: 11, fontFamily: 'Consolas'),
          ),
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

/// Shared Drag-and-Drop / Manual File Lock Hunter dialog.
void showFileLockHunterDialog(
  BuildContext context,
  TaskManProvider provider, {
  String? initialPath,
  bool autoScan = false,
}) {
  final controller = TextEditingController(text: initialPath ?? '');
  List<Map<String, dynamic>> results = [];
  bool isSearching = false;
  bool didInitialScan = false;

  showDialog(
    context: context,
    builder: (dialogCtx) {
      return StatefulBuilder(
        builder: (ctx, setState) {
          Future<void> runScan() async {
            final target = controller.text.trim().replaceAll('"', '');
            if (target.isEmpty) return;
            setState(() => isSearching = true);
            final found = await SystemExtendedService.instance.searchLockingProcesses(target);
            if (ctx.mounted) {
              setState(() {
                results = found;
                isSearching = false;
              });
            }
          }

          if (autoScan && !didInitialScan && (initialPath?.trim().isNotEmpty ?? false)) {
            didInitialScan = true;
            Future.microtask(runScan);
          }

          return ContentDialog(
            constraints: const BoxConstraints(maxWidth: 540),
            title: const Row(
              children: [
                Icon(FluentIcons.lock, size: 16),
                SizedBox(width: 8),
                Text('File Lock Hunter'),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Drop any file or folder onto TaskMan Ultimate, or enter a path below to find locking processes:',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextBox(
                          controller: controller,
                          placeholder: r'e.g. C:\Users\You\Documents\report.xlsx',
                          onSubmitted: (_) => runScan(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: isSearching ? null : runScan,
                        child: const Text('Scan'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (isSearching)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(14),
                        child: ProgressRing(),
                      ),
                    )
                  else if (results.isEmpty)
                    const Text(
                      'No locking processes found (or click Scan to search).',
                      style: TextStyle(fontSize: 12),
                    )
                  else
                    SizedBox(
                      height: 220,
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: results.length,
                        itemBuilder: (c, i) {
                          final item = results[i];
                          final pid = item['Id'] as int? ?? 0;
                          final name = item['ProcessName']?.toString() ?? 'Process';
                          final source = item['Source']?.toString() ?? '';
                          return ListTile(
                            title: Text('$name (PID: $pid)', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                            subtitle: source.isNotEmpty
                                ? Text(source, style: const TextStyle(fontSize: 10.5))
                                : null,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Button(
                                  child: Text('End Tree', style: TextStyle(color: Colors.orange, fontSize: 11)),
                                  onPressed: () async {
                                    await provider.killProcessTree(pid);
                                    if (ctx.mounted) setState(() => results.removeAt(i));
                                  },
                                ),
                                const SizedBox(width: 6),
                                Button(
                                  child: Text('End Process', style: TextStyle(color: Colors.red, fontSize: 11)),
                                  onPressed: () {
                                    provider.terminateProcess(pid);
                                    setState(() => results.removeAt(i));
                                  },
                                ),
                              ],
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
