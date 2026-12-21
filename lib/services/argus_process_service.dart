import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart'
    show
        CloseHandle,
        OpenProcess,
        PROCESS_QUERY_INFORMATION,
        PROCESS_SET_INFORMATION,
        PROCESS_SUSPEND_RESUME,
        PROCESS_VM_READ;

import 'system_telemetry_service.dart';

/// Native Win32 `PROCESS_POWER_THROTTLING_STATE` struct for Efficiency Mode (EcoQoS).
final class _ProcessPowerThrottlingState extends Struct {
  @Uint32()
  external int version;
  @Uint32()
  external int controlMask;
  @Uint32()
  external int stateMask;
}

/// Auto-applied process rule matching executable name (`Ray-lea/Argus` Rules).
class ProcessRule {
  final String executableName; // e.g., "chrome.exe" (case-insensitive)
  final int? priorityClass; // null = keep priority
  final bool? efficiencyMode; // null = keep, true = on, false = off
  final bool enabled;

  const ProcessRule({
    required this.executableName,
    this.priorityClass,
    this.efficiencyMode,
    this.enabled = true,
  });

  ProcessRule copyWith({
    String? executableName,
    int? priorityClass,
    bool clearPriority = false,
    bool? efficiencyMode,
    bool clearEfficiency = false,
    bool? enabled,
  }) {
    return ProcessRule(
      executableName: executableName ?? this.executableName,
      priorityClass: clearPriority ? null : (priorityClass ?? this.priorityClass),
      efficiencyMode: clearEfficiency ? null : (efficiencyMode ?? this.efficiencyMode),
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'executableName': executableName,
        'priorityClass': priorityClass,
        'efficiencyMode': efficiencyMode,
        'enabled': enabled,
      };

  factory ProcessRule.fromJson(Map<String, dynamic> json) {
    return ProcessRule(
      executableName: (json['executableName'] ?? '').toString().trim(),
      priorityClass: json['priorityClass'] as int?,
      efficiencyMode: json['efficiencyMode'] as bool?,
      enabled: json['enabled'] as bool? ?? true,
    );
  }

  String get priorityLabel {
    if (priorityClass == null) return 'Keep';
    switch (priorityClass) {
      case priorityRealtime:
        return 'Realtime';
      case priorityHigh:
        return 'High';
      case priorityAboveNormal:
        return 'Above Normal';
      case priorityNormal:
        return 'Normal';
      case priorityBelowNormal:
        return 'Below Normal';
      case priorityIdle:
        return 'Low';
      default:
        return 'Normal';
    }
  }

  String get efficiencyLabel {
    if (efficiencyMode == null) return 'Keep';
    return efficiencyMode! ? 'On' : 'Off';
  }
}

/// Suspected memory leak alert for a process (`Ray-lea/Argus` Leak Alerts).
class ProcessLeakAlert {
  final int pid;
  final String name;
  final int growthBytes;
  final int samplesObserved;

  const ProcessLeakAlert({
    required this.pid,
    required this.name,
    required this.growthBytes,
    required this.samplesObserved,
  });

  String get growthLabel {
    final mb = growthBytes / (1024 * 1024);
    return '+${mb.toStringAsFixed(0)} MB';
  }
}

/// Native Win32 process control, forensics, rules, and leak detection inspired by Ray-lea/Argus.
class ArgusProcessService {
  static final ArgusProcessService instance = ArgusProcessService._internal();
  ArgusProcessService._internal();

  static const int _processPowerThrottling = 4;
  static const int _powerThrottlingCurrentVersion = 1;
  static const int _powerThrottlingExecutionSpeed = 0x1;
  static const int _listModulesAll = 0x03;

  // Lazy-bound Win32 functions
  DynamicLibrary? _ntdll;
  int Function(int)? _ntSuspendProcess;
  int Function(int)? _ntResumeProcess;

  DynamicLibrary? _kernel32;
  int Function(int, int, Pointer<Void>, int)? _setProcessInformation;
  int Function(int, Pointer<IntPtr>, int, Pointer<Uint32>, int)? _k32EnumProcessModulesEx;
  int Function(int, int, Pointer<Utf16>, int)? _k32GetModuleFileNameExW;

  // Session state tracking
  final Set<int> suspendedPids = {};
  final Set<int> efficiencyModePids = {};
  final Set<int> ignoredLeakPids = {};

  // Per-PID rolling memory history for leak detection & mini sparklines (up to 30 samples)
  final Map<int, List<double>> _pidCpuHistory = {};
  final Map<int, List<double>> _pidMemMbHistory = {};
  final Map<int, ProcessLeakAlert> _activeLeakAlerts = {};

  // Persisted auto-rules
  final List<ProcessRule> rules = [];
  final Map<String, ({int applied, int failed})> ruleStats = {};
  final Set<String> _appliedRulePidKeys = {};

  static const String _rulesFileName = 'taskman_rules.json';

  List<double> getCpuHistory(int pid) => _pidCpuHistory[pid] ?? const [];
  List<double> getMemoryHistory(int pid) => _pidMemMbHistory[pid] ?? const [];
  Map<int, ProcessLeakAlert> get activeLeakAlerts => Map.unmodifiable(_activeLeakAlerts);

  bool isSuspended(int pid) => suspendedPids.contains(pid);
  bool isEfficiencyMode(int pid) => efficiencyModePids.contains(pid);

  /// Updates per-PID sparkline history and runs heuristic memory leak detection.
  void recordProcessSamples(List<ProcessInfo> processes) {
    final activePids = <int>{};
    for (final p in processes) {
      activePids.add(p.pid);

      final cpuHist = _pidCpuHistory.putIfAbsent(p.pid, () => <double>[]);
      if (cpuHist.length >= 30) cpuHist.removeAt(0);
      cpuHist.add(p.cpuPercent);

      final memMb = p.memoryBytes / (1024 * 1024);
      final memHist = _pidMemMbHistory.putIfAbsent(p.pid, () => <double>[]);
      if (memHist.length >= 30) memHist.removeAt(0);
      memHist.add(memMb);

      // Leak heuristic: >= 12 samples with mostly monotonic growth >= 64 MB
      if (!ignoredLeakPids.contains(p.pid) && memHist.length >= 12) {
        final growthMb = memHist.last - memHist.first;
        if (growthMb >= 64.0) {
          int risingSteps = 0;
          for (int i = 1; i < memHist.length; i++) {
            if (memHist[i] >= memHist[i - 1] - 0.5) risingSteps++;
          }
          if (risingSteps >= (memHist.length * 0.8).floor()) {
            _activeLeakAlerts[p.pid] = ProcessLeakAlert(
              pid: p.pid,
              name: p.name,
              growthBytes: (growthMb * 1024 * 1024).round(),
              samplesObserved: memHist.length,
            );
          }
        }
      }
    }

    // Prune exited PIDs
    _pidCpuHistory.removeWhere((pid, _) => !activePids.contains(pid));
    _pidMemMbHistory.removeWhere((pid, _) => !activePids.contains(pid));
    _activeLeakAlerts.removeWhere((pid, _) => !activePids.contains(pid));
    suspendedPids.removeWhere((pid) => !activePids.contains(pid));
    efficiencyModePids.removeWhere((pid) => !activePids.contains(pid));
  }

  void ignoreLeakAlert(int pid) {
    ignoredLeakPids.add(pid);
    _activeLeakAlerts.remove(pid);
  }

  /// Pure leak-detection helper for unit testing.
  static bool detectMemoryLeak(List<double> memMbSamples, {double thresholdMb = 64.0}) {
    if (memMbSamples.length < 12) return false;
    final growth = memMbSamples.last - memMbSamples.first;
    if (growth < thresholdMb) return false;
    int rising = 0;
    for (int i = 1; i < memMbSamples.length; i++) {
      if (memMbSamples[i] >= memMbSamples[i - 1] - 0.5) rising++;
    }
    return rising >= (memMbSamples.length * 0.8).floor();
  }

  /// Suspends a running process using `ntdll.dll!NtSuspendProcess`.
  bool suspendProcess(int pid) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      suspendedPids.add(pid);
      return true;
    }
    try {
      _ntdll ??= DynamicLibrary.open('ntdll.dll');
      _ntSuspendProcess ??= _ntdll!.lookupFunction<Int32 Function(IntPtr), int Function(int)>('NtSuspendProcess');
      final openRes = OpenProcess(PROCESS_SUSPEND_RESUME, false, pid);
      if (openRes.value == nullptr) return false;
      final hProcess = openRes.value;
      try {
        final status = _ntSuspendProcess!(hProcess.address);
        if (status == 0) {
          suspendedPids.add(pid);
          return true;
        }
      } finally {
        CloseHandle(hProcess);
      }
    } catch (_) {}
    return false;
  }

  /// Resumes a suspended process using `ntdll.dll!NtResumeProcess`.
  bool resumeProcess(int pid) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      suspendedPids.remove(pid);
      return true;
    }
    try {
      _ntdll ??= DynamicLibrary.open('ntdll.dll');
      _ntResumeProcess ??= _ntdll!.lookupFunction<Int32 Function(IntPtr), int Function(int)>('NtResumeProcess');
      final openRes = OpenProcess(PROCESS_SUSPEND_RESUME, false, pid);
      if (openRes.value == nullptr) return false;
      final hProcess = openRes.value;
      try {
        final status = _ntResumeProcess!(hProcess.address);
        if (status == 0) {
          suspendedPids.remove(pid);
          return true;
        }
      } finally {
        CloseHandle(hProcess);
      }
    } catch (_) {}
    return false;
  }

  /// Enables or disables Windows 11 Efficiency Mode (EcoQoS) via
  /// `SetProcessInformation(ProcessPowerThrottling)`.
  bool setEfficiencyMode(int pid, bool enable) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      if (enable) {
        efficiencyModePids.add(pid);
      } else {
        efficiencyModePids.remove(pid);
      }
      return true;
    }
    try {
      _kernel32 ??= DynamicLibrary.open('kernel32.dll');
      _setProcessInformation ??= _kernel32!.lookupFunction<
          Int32 Function(IntPtr, Uint32, Pointer<Void>, Uint32),
          int Function(int, int, Pointer<Void>, int)>('SetProcessInformation');

      final openRes = OpenProcess(PROCESS_SET_INFORMATION, false, pid);
      if (openRes.value == nullptr) return false;
      final hProcess = openRes.value;
      final state = calloc<_ProcessPowerThrottlingState>();
      try {
        state.ref.version = _powerThrottlingCurrentVersion;
        state.ref.controlMask = _powerThrottlingExecutionSpeed;
        state.ref.stateMask = enable ? _powerThrottlingExecutionSpeed : 0;
        final ok = _setProcessInformation!(
          hProcess.address,
          _processPowerThrottling,
          state.cast<Void>(),
          sizeOf<_ProcessPowerThrottlingState>(),
        );
        if (ok != 0) {
          if (enable) {
            efficiencyModePids.add(pid);
          } else {
            efficiencyModePids.remove(pid);
          }
          return true;
        }
      } finally {
        calloc.free(state);
        CloseHandle(hProcess);
      }
    } catch (_) {}
    return false;
  }

  /// Enumerates loaded DLLs / modules for [pid] (`Inspect Process` in Argus).
  List<String> getLoadedModules(int pid) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return [
        r'C:\Windows\System32\ntdll.dll',
        r'C:\Windows\System32\kernel32.dll',
        r'C:\Windows\System32\user32.dll',
        r'C:\Windows\System32\dxgi.dll',
      ];
    }

    try {
      _kernel32 ??= DynamicLibrary.open('kernel32.dll');
      _k32EnumProcessModulesEx ??= _kernel32!.lookupFunction<
          Int32 Function(IntPtr, Pointer<IntPtr>, Uint32, Pointer<Uint32>, Uint32),
          int Function(int, Pointer<IntPtr>, int, Pointer<Uint32>, int)>('K32EnumProcessModulesEx');
      _k32GetModuleFileNameExW ??= _kernel32!.lookupFunction<
          Uint32 Function(IntPtr, IntPtr, Pointer<Utf16>, Uint32),
          int Function(int, int, Pointer<Utf16>, int)>('K32GetModuleFileNameExW');
    } catch (_) {
      return const [];
    }

    final openRes = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, false, pid);
    final hProcess = openRes.value;
    if (hProcess == nullptr) return const [];

    final modulesOut = <String>[];
    const maxModules = 256;
    final mods = calloc<IntPtr>(maxModules);
    final needed = calloc<Uint32>();
    final pathBuf = calloc<Uint16>(520).cast<Utf16>();
    try {
      final ok = _k32EnumProcessModulesEx!(
        hProcess.address,
        mods,
        maxModules * sizeOf<IntPtr>(),
        needed,
        _listModulesAll,
      );
      if (ok != 0) {
        final count = min(maxModules, needed.value ~/ sizeOf<IntPtr>());
        for (int i = 0; i < count; i++) {
          final mod = mods[i];
          if (mod == 0) continue;
          final len = _k32GetModuleFileNameExW!(hProcess.address, mod, pathBuf, 520);
          if (len > 0) {
            modulesOut.add(pathBuf.toDartString());
          }
        }
      }
    } finally {
      calloc.free(mods);
      calloc.free(needed);
      calloc.free(pathBuf);
      CloseHandle(hProcess);
    }
    return modulesOut;
  }

  /// Creates a Windows minidump (`.dmp`) for [pid] in `%TEMP%` using `comsvcs.dll` / `rundll32`
  /// or returns the dump path on success.
  Future<String?> createMemoryDump(int pid, String processName) async {
    final safeName = processName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final ts = DateTime.now().millisecondsSinceEpoch;
    final tempDir = Platform.environment['TEMP'] ?? Directory.systemTemp.path;
    final outPath = '$tempDir\\${safeName}_${pid}_$ts.dmp';

    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return outPath;
    }
    try {
      final res = await Process.run('rundll32.exe', [
        r'C:\Windows\System32\comsvcs.dll,',
        'MiniDump',
        '$pid',
        outPath,
        'full',
      ]);
      if (File(outPath).existsSync() && File(outPath).lengthSync() > 0) {
        return outPath;
      }
      if (res.exitCode == 0 && File(outPath).existsSync()) {
        return outPath;
      }
    } catch (_) {}
    return null;
  }

  /// Launches a new command/task (optionally elevated via UAC `runas`).
  Future<bool> runNewTask(String commandLine, {bool asAdmin = false}) async {
    final trimmed = commandLine.trim();
    if (trimmed.isEmpty) return false;
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') return true;
    try {
      if (asAdmin) {
        final escaped = trimmed.replaceAll("'", "''");
        final res = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          "Start-Process -FilePath 'cmd.exe' -ArgumentList '/c start \"\" $escaped' -Verb RunAs",
        ]);
        return res.exitCode == 0;
      } else {
        await Process.start('cmd.exe', ['/c', 'start', '', trimmed], mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {
      return false;
    }
  }

  /// Restarts Windows Explorer (`explorer.exe`) cleanly (`Ray-lea/Argus` feature).
  Future<bool> restartWindowsExplorer() async {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') return true;
    try {
      await Process.run('taskkill', ['/F', '/IM', 'explorer.exe']);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      await Process.start('explorer.exe', [], mode: ProcessStartMode.detached);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Queries parent PIDs and user names via `Get-CimInstance Win32_Process` when needed.
  Future<Map<int, int>> fetchParentPidMap() async {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return const {1024: 4, 1420: 1024, 2408: 1024, 3100: 1024, 4520: 1024, 5124: 1024};
    }
    try {
      final res = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        'Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId | ConvertTo-Json -Compress',
      ]).timeout(const Duration(seconds: 4));
      if (res.exitCode == 0) {
        final raw = res.stdout.toString().trim();
        if (raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          final items = decoded is List ? decoded : [decoded];
          final map = <int, int>{};
          for (final item in items) {
            if (item is Map) {
              final pid = (item['ProcessId'] as num?)?.toInt();
              final ppid = (item['ParentProcessId'] as num?)?.toInt();
              if (pid != null && ppid != null) {
                map[pid] = ppid;
              }
            }
          }
          return map;
        }
      }
    } catch (_) {}
    return const {};
  }

  /// Loads persisted auto-rules from `taskman_rules.json`.
  void loadRules() {
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    try {
      final file = File(_rulesFileName);
      if (!file.existsSync()) return;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is List) {
        rules
          ..clear()
          ..addAll(decoded.whereType<Map<String, dynamic>>().map(ProcessRule.fromJson));
      }
    } catch (_) {}
  }

  /// Saves auto-rules to `taskman_rules.json`.
  void saveRules() {
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    try {
      final file = File(_rulesFileName);
      file.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(rules.map((r) => r.toJson()).toList()),
      );
    } catch (_) {}
  }

  void addOrUpdateRule(ProcessRule rule) {
    final key = rule.executableName.toLowerCase().trim();
    if (key.isEmpty) return;
    final idx = rules.indexWhere((r) => r.executableName.toLowerCase() == key);
    if (idx >= 0) {
      rules[idx] = rule;
    } else {
      rules.add(rule);
    }
    ruleStats.remove(key);
    _appliedRulePidKeys.removeWhere((k) => k.startsWith('$key:'));
    saveRules();
  }

  void removeRule(String executableName) {
    final key = executableName.toLowerCase().trim();
    rules.removeWhere((r) => r.executableName.toLowerCase() == key);
    ruleStats.remove(key);
    _appliedRulePidKeys.removeWhere((k) => k.startsWith('$key:'));
    saveRules();
  }

  /// Applies enabled auto-rules to any newly matched running processes.
  void applyRulesToProcesses(
    List<ProcessInfo> processes,
    bool Function(int pid, int priorityClass) setPriorityFn,
  ) {
    if (rules.isEmpty) return;
    final activeByLower = <String, List<ProcessInfo>>{};
    for (final p in processes) {
      activeByLower.putIfAbsent(p.name.toLowerCase(), () => []).add(p);
    }

    for (final rule in rules) {
      if (!rule.enabled) continue;
      final key = rule.executableName.toLowerCase();
      final matches = activeByLower[key];
      if (matches == null || matches.isEmpty) continue;

      int applied = ruleStats[key]?.applied ?? 0;
      int failed = ruleStats[key]?.failed ?? 0;

      for (final p in matches) {
        final pairKey = '$key:${p.pid}';
        if (_appliedRulePidKeys.contains(pairKey)) continue;
        _appliedRulePidKeys.add(pairKey);

        bool ok = true;
        if (rule.priorityClass != null) {
          ok = setPriorityFn(p.pid, rule.priorityClass!) && ok;
        }
        if (rule.efficiencyMode != null) {
          ok = setEfficiencyMode(p.pid, rule.efficiencyMode!) && ok;
        }
        if (ok) {
          applied++;
        } else {
          failed++;
        }
      }
      ruleStats[key] = (applied: applied, failed: failed);
    }
  }

  /// Checks whether the current process is running elevated (Administrator).
  bool isRunningAsAdmin() {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') return false;
    try {
      final res = Process.runSync('net', ['session']);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
