import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';
import '../models/skin_theme.dart';
import '../services/argus_process_service.dart';
import '../services/gpu_taskman_service.dart';
import '../services/skin_loader_service.dart';
import '../services/system_extended_service.dart';
import '../services/system_telemetry_service.dart';

enum ProcessViewMode {
  list,
  apps,
  tree,
}

enum ProcessSortField {
  name,
  pid,
  cpu,
  memory,
  disk,
  network,
  powerUsage,
  powerUsageTrend,
  threads,
  gpu,
  vram,
}

class TaskManProvider extends ChangeNotifier {
  final SystemTelemetryService _service = SystemTelemetryService();
  Timer? _timer;

  // Available skins (built-in + local imported)
  List<SkinTheme> _availableSkins = [];
  List<SkinTheme> get availableSkins => _availableSkins;

  SkinTheme _currentSkin = SkinTheme.builtInSkins[0];
  SkinTheme get currentSkin => _currentSkin;

  // Metrics
  SystemMetrics? _latestMetrics;
  SystemMetrics? get latestMetrics => _latestMetrics;

  // History buffers (last 60 samples)
  final List<double> cpuHistory = List.filled(60, 0.0, growable: true);
  final List<double> kernelCpuHistory = List.filled(60, 0.0, growable: true);
  final List<double> memoryHistory = List.filled(60, 0.0, growable: true);
  final List<double> diskHistory = List.filled(60, 0.0, growable: true);
  final List<double> networkHistory = List.filled(60, 0.0, growable: true);
  final List<double> cpuThermalHistory = List.filled(60, 40.0, growable: true);
  final List<double> gpuThermalHistory = List.filled(60, 42.0, growable: true);
  final List<double> gpuUtilizationHistory = List.filled(60, 0.0, growable: true);
  final List<double> gpuVramHistory = List.filled(60, 0.0, growable: true);
  final List<double> gpu3dHistory = List.filled(60, 0.0, growable: true);
  final List<double> gpuComputeHistory = List.filled(60, 0.0, growable: true);
  final List<double> gpuCopyHistory = List.filled(60, 0.0, growable: true);
  final List<double> gpuVideoHistory = List.filled(60, 0.0, growable: true);

  // Per-core history buffers
  late final List<List<double>> coreHistories;

  // GPU Inspector state
  int _selectedGpuIndex = 0;
  int get selectedGpuIndex => _selectedGpuIndex;

  bool _gpuSlimMode = false;
  bool get gpuSlimMode => _gpuSlimMode;

  AdapterGpuTelemetry? get activeGpuAdapter {
    final adapters = _latestMetrics?.gpuSnapshot?.adapters;
    if (adapters == null || adapters.isEmpty) return null;
    final idx = _selectedGpuIndex.clamp(0, adapters.length - 1);
    return adapters[idx];
  }

  // Visual toggles
  bool _showPerCoreCpu = false;
  bool get showPerCoreCpu => _showPerCoreCpu;

  bool _showKernelTimes = false;
  bool get showKernelTimes => _showKernelTimes;

  bool _isMiniHudMode = false;
  bool get isMiniHudMode => _isMiniHudMode;

  // Settings preferences
  bool _confirmKill = true;
  bool get confirmKill => _confirmKill;

  bool _hideWhenMinimized = false;
  bool get hideWhenMinimized => _hideWhenMinimized;

  bool _soundAlerts = false;
  bool get soundAlerts => _soundAlerts;

  bool _alertOnHighTemp = true;
  bool get alertOnHighTemp => _alertOnHighTemp;

  bool _alertOnHighRam = true;
  bool get alertOnHighRam => _alertOnHighRam;

  bool _alertOnHighCpu = false;
  bool get alertOnHighCpu => _alertOnHighCpu;

  String? _activeAlertMessage;
  String? get activeAlertMessage => _activeAlertMessage;

  // Enthusiast & Power state
  bool _isTurboMode = false;
  bool get isTurboMode => _isTurboMode;

  bool _isCleaningRam = false;
  bool get isCleaningRam => _isCleaningRam;

  String? _lastRamCleanResult;
  String? get lastRamCleanResult => _lastRamCleanResult;

  bool _isTreeView = false;
  bool get isTreeView => _isTreeView;

  // Process list state
  String _searchQuery = '';
  String get searchQuery => _searchQuery;

  ProcessSortField _sortField = ProcessSortField.memory;
  ProcessSortField get sortField => _sortField;

  bool _sortAscending = false;

  // Visible columns in Processes tab (Windows Task Manager + GPU/VRAM defaults)
  final Set<String> _visibleProcessColumns = {
    'cpu',
    'memory',
    'disk',
    'network',
    'gpu',
    'vram',
    'power',
    'powerTrend',
  };
  Set<String> get visibleProcessColumns => _visibleProcessColumns;

  bool _showProcessHeatmap = true;
  bool get showProcessHeatmap => _showProcessHeatmap;

  bool isProcessColumnVisible(String key) => _visibleProcessColumns.contains(key);

  void toggleProcessColumn(String key) {
    if (_visibleProcessColumns.contains(key)) {
      if (_visibleProcessColumns.length > 1) {
        _visibleProcessColumns.remove(key);
      }
    } else {
      _visibleProcessColumns.add(key);
    }
    notifyListeners();
  }

  void toggleProcessHeatmap() {
    _showProcessHeatmap = !_showProcessHeatmap;
    notifyListeners();
  }

  // Persisted per-table column widths: tableId -> (columnKey -> width)
  final Map<String, Map<String, double>> _tableColumnWidths = {};
  Timer? _columnSaveDebounce;

  double getColumnWidth(
    String tableId,
    String columnKey,
    double defaultWidth, {
    double minWidth = 56.0,
    double maxWidth = 900.0,
  }) {
    final saved = _tableColumnWidths[tableId]?[columnKey];
    if (saved == null || saved.isNaN || saved.isInfinite) {
      return defaultWidth.clamp(minWidth, maxWidth);
    }
    return saved.clamp(minWidth, maxWidth);
  }

  void setColumnWidth(
    String tableId,
    String columnKey,
    double width, {
    double minWidth = 56.0,
    double maxWidth = 900.0,
  }) {
    final clamped = width.clamp(minWidth, maxWidth);
    final tableMap = _tableColumnWidths.putIfAbsent(tableId, () => <String, double>{});
    if (tableMap[columnKey] == clamped) return;
    tableMap[columnKey] = clamped;
    notifyListeners();

    _columnSaveDebounce?.cancel();
    _columnSaveDebounce = Timer(const Duration(milliseconds: 350), _saveSettings);
  }

  void resetColumnWidth(String tableId, String columnKey) {
    final tableMap = _tableColumnWidths[tableId];
    if (tableMap == null) return;
    if (tableMap.remove(columnKey) != null) {
      notifyListeners();
      _saveSettings();
    }
  }

  // Argus-inspired UI & Process controls
  ProcessViewMode _processViewMode = ProcessViewMode.apps;
  ProcessViewMode get processViewMode => _processViewMode;

  bool _showOverviewBand = true;
  bool get showOverviewBand => _showOverviewBand;

  bool _showProcessDetailsPane = true;
  bool get showProcessDetailsPane => _showProcessDetailsPane;

  bool _hideSystemProcesses = false;
  bool get hideSystemProcesses => _hideSystemProcesses;

  bool _useTopNavigation = false;
  bool get useTopNavigation => _useTopNavigation;

  bool _isAlwaysOnTop = false;
  bool get isAlwaysOnTop => _isAlwaysOnTop;

  bool _isHoverSortPaused = false;
  bool get isHoverSortPaused => _isHoverSortPaused;
  List<int> _frozenPidOrder = const [];

  final Set<int> _selectedPids = {};
  Set<int> get selectedPids => _selectedPids;

  bool _isRunningAsAdmin = false;
  bool get isRunningAsAdmin => _isRunningAsAdmin;

  Map<int, int> _parentPidMap = const {};
  Map<int, int> get parentPidMap => _parentPidMap;

  List<ProcessRule> get processRules => ArgusProcessService.instance.rules;
  Map<String, ({int applied, int failed})> get processRuleStats => ArgusProcessService.instance.ruleStats;
  Map<int, ProcessLeakAlert> get activeLeakAlerts => ArgusProcessService.instance.activeLeakAlerts;

  bool isProcessSuspended(int pid) => ArgusProcessService.instance.isSuspended(pid);
  bool isProcessEfficiencyMode(int pid) => ArgusProcessService.instance.isEfficiencyMode(pid);
  List<double> getProcessCpuHistory(int pid) => ArgusProcessService.instance.getCpuHistory(pid);
  List<double> getProcessMemoryHistory(int pid) => ArgusProcessService.instance.getMemoryHistory(pid);

  void setProcessViewMode(ProcessViewMode mode) {
    if (_processViewMode == mode) return;
    _processViewMode = mode;
    if (mode == ProcessViewMode.tree) {
      ArgusProcessService.instance.fetchParentPidMap().then((m) {
        _parentPidMap = m;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void toggleOverviewBand() {
    _showOverviewBand = !_showOverviewBand;
    _saveSettings();
    notifyListeners();
  }

  void toggleProcessDetailsPane() {
    _showProcessDetailsPane = !_showProcessDetailsPane;
    _saveSettings();
    notifyListeners();
  }

  void toggleHideSystemProcesses() {
    _hideSystemProcesses = !_hideSystemProcesses;
    notifyListeners();
  }

  void toggleTopNavigation() {
    _useTopNavigation = !_useTopNavigation;
    _saveSettings();
    notifyListeners();
  }

  Future<void> toggleAlwaysOnTop() async {
    _isAlwaysOnTop = !_isAlwaysOnTop;
    notifyListeners();
    if (Platform.isWindows && Platform.environment['FLUTTER_TEST'] != 'true') {
      try {
        await windowManager.setAlwaysOnTop(_isAlwaysOnTop);
      } catch (_) {}
    }
  }

  void setHoverSortPaused(bool paused) {
    if (_isHoverSortPaused == paused) return;
    _isHoverSortPaused = paused;
    if (paused && _latestMetrics != null) {
      _frozenPidOrder = filteredProcesses.map((p) => p.pid).toList();
    } else {
      _frozenPidOrder = const [];
    }
    notifyListeners();
  }

  void toggleMultiSelectPid(int pid) {
    if (_selectedPids.contains(pid)) {
      _selectedPids.remove(pid);
    } else {
      _selectedPids.add(pid);
    }
    _selectedPid = pid;
    notifyListeners();
  }

  void clearMultiSelect() {
    if (_selectedPids.isEmpty) return;
    _selectedPids.clear();
    notifyListeners();
  }

  bool suspendProcess(int pid) {
    final ok = ArgusProcessService.instance.suspendProcess(pid);
    if (ok) notifyListeners();
    return ok;
  }

  bool resumeProcess(int pid) {
    final ok = ArgusProcessService.instance.resumeProcess(pid);
    if (ok) notifyListeners();
    return ok;
  }

  bool setEfficiencyMode(int pid, bool enable) {
    final ok = ArgusProcessService.instance.setEfficiencyMode(pid, enable);
    if (ok && enable) {
      _service.setProcessPriority(pid, priorityBelowNormal);
    }
    if (ok) notifyListeners();
    return ok;
  }

  int batchTerminate(Iterable<int> pids) {
    int count = 0;
    for (final pid in pids.toList()) {
      if (_service.terminateProcess(pid)) {
        count++;
        _selectedPids.remove(pid);
        if (_selectedPid == pid) _selectedPid = null;
      }
    }
    _fetchMetrics();
    return count;
  }

  int batchSetPriority(Iterable<int> pids, int priorityClass) {
    int count = 0;
    for (final pid in pids.toList()) {
      if (_service.setProcessPriority(pid, priorityClass)) count++;
    }
    _fetchMetrics();
    return count;
  }

  int batchSetEfficiencyMode(Iterable<int> pids, bool enable) {
    int count = 0;
    for (final pid in pids.toList()) {
      if (setEfficiencyMode(pid, enable)) count++;
    }
    return count;
  }

  void ignoreLeakAlert(int pid) {
    ArgusProcessService.instance.ignoreLeakAlert(pid);
    notifyListeners();
  }

  void addOrUpdateProcessRule(ProcessRule rule) {
    ArgusProcessService.instance.addOrUpdateRule(rule);
    if (_latestMetrics != null) {
      ArgusProcessService.instance.applyRulesToProcesses(
        _latestMetrics!.processes,
        _service.setProcessPriority,
      );
    }
    notifyListeners();
  }

  void removeProcessRule(String executableName) {
    ArgusProcessService.instance.removeRule(executableName);
    notifyListeners();
  }

  Future<String?> createMemoryDump(int pid, String name) =>
      ArgusProcessService.instance.createMemoryDump(pid, name);

  Future<bool> runNewTask(String cmd, {bool asAdmin = false}) =>
      ArgusProcessService.instance.runNewTask(cmd, asAdmin: asAdmin);

  Future<bool> restartWindowsExplorer() =>
      ArgusProcessService.instance.restartWindowsExplorer();

  bool get sortAscending => _sortAscending;

  int? _selectedPid;
  int? get selectedPid => _selectedPid;

  Duration _refreshInterval = const Duration(seconds: 1);
  Duration get refreshInterval => _refreshInterval;

  bool _isPaused = false;
  bool get isPaused => _isPaused;

  int get coreCount => _service.logicalCoreCount;

  TaskManProvider() {
    coreHistories = List.generate(
      _service.logicalCoreCount,
      (_) => List.filled(60, 0.0, growable: true),
    );
    _loadSkins();
    _loadSettings();
    ArgusProcessService.instance.loadRules();
    _isRunningAsAdmin = ArgusProcessService.instance.isRunningAsAdmin();
    _startPolling();
  }

  void _loadSettings() {
    try {
      final file = File('taskman_settings.json');
      if (file.existsSync()) {
        final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
        _confirmKill = data['confirmKill'] as bool? ?? true;
        _hideWhenMinimized = data['hideWhenMinimized'] as bool? ?? false;
        _soundAlerts = data['soundAlerts'] as bool? ?? false;
        _alertOnHighTemp = data['alertOnHighTemp'] as bool? ?? true;
        _alertOnHighRam = data['alertOnHighRam'] as bool? ?? true;
        _alertOnHighCpu = data['alertOnHighCpu'] as bool? ?? false;
        _showOverviewBand = data['showOverviewBand'] as bool? ?? true;
        _showProcessDetailsPane = data['showProcessDetailsPane'] as bool? ?? true;
        _useTopNavigation = data['useTopNavigation'] as bool? ?? false;
        if (data['skinId'] != null) {
          final skin = _availableSkins.firstWhere(
            (s) => s.id == data['skinId'],
            orElse: () => _currentSkin,
          );
          _currentSkin = skin;
        }
        if (data['intervalMs'] != null) {
          _refreshInterval = Duration(milliseconds: data['intervalMs'] as int);
        }
        final rawCols = data['tableColumnWidths'];
        if (rawCols is Map) {
          _tableColumnWidths.clear();
          rawCols.forEach((tableId, cols) {
            if (cols is Map) {
              final parsed = <String, double>{};
              cols.forEach((colKey, val) {
                if (val is num && val.isFinite && val > 20) {
                  parsed[colKey.toString()] = val.toDouble();
                }
              });
              if (parsed.isNotEmpty) {
                _tableColumnWidths[tableId.toString()] = parsed;
              }
            }
          });
        }
      }
    } catch (_) {}
  }

  void _saveSettings() {
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    try {
      final file = File('taskman_settings.json');
      final data = {
        'confirmKill': _confirmKill,
        'hideWhenMinimized': _hideWhenMinimized,
        'soundAlerts': _soundAlerts,
        'alertOnHighTemp': _alertOnHighTemp,
        'alertOnHighRam': _alertOnHighRam,
        'alertOnHighCpu': _alertOnHighCpu,
        'showOverviewBand': _showOverviewBand,
        'showProcessDetailsPane': _showProcessDetailsPane,
        'useTopNavigation': _useTopNavigation,
        'skinId': _currentSkin.id,
        'intervalMs': _refreshInterval.inMilliseconds,
        'tableColumnWidths': _tableColumnWidths,
      };
      file.writeAsStringSync(jsonEncode(data));
    } catch (_) {}
  }

  void setConfirmKill(bool val) {
    _confirmKill = val;
    _saveSettings();
    notifyListeners();
  }

  void setHideWhenMinimized(bool val) {
    _hideWhenMinimized = val;
    _saveSettings();
    notifyListeners();
  }

  void setSoundAlerts(bool val) {
    _soundAlerts = val;
    _saveSettings();
    notifyListeners();
  }

  void setAlertOnHighTemp(bool val) {
    _alertOnHighTemp = val;
    _saveSettings();
    notifyListeners();
  }

  void setAlertOnHighRam(bool val) {
    _alertOnHighRam = val;
    _saveSettings();
    notifyListeners();
  }

  void setAlertOnHighCpu(bool val) {
    _alertOnHighCpu = val;
    _saveSettings();
    notifyListeners();
  }

  void dismissAlert() {
    _activeAlertMessage = null;
    notifyListeners();
  }

  void dismissRamCleanResult() {
    _lastRamCleanResult = null;
    notifyListeners();
  }

  void toggleTreeView() {
    _isTreeView = !_isTreeView;
    notifyListeners();
  }

  Future<void> cleanRam() async {
    _isCleaningRam = true;
    notifyListeners();
    try {
      final count = await SystemExtendedService.instance.cleanMemoryWorkingSets();
      _lastRamCleanResult = 'Cleaned $count processes';
      _fetchMetrics();
      // Auto-dismiss notification after 6 seconds
      Future.delayed(const Duration(seconds: 6), () {
        if (_lastRamCleanResult != null) {
          _lastRamCleanResult = null;
          notifyListeners();
        }
      });
    } finally {
      _isCleaningRam = false;
      notifyListeners();
    }
  }

  Future<void> toggleTurboMode() async {
    _isTurboMode = !_isTurboMode;
    await SystemExtendedService.instance.setTurboPowerPlan(_isTurboMode);
    notifyListeners();
  }

  Future<bool> killProcessTree(int pid) async {
    final success = await SystemExtendedService.instance.killProcessTree(pid);
    refreshNow();
    return success;
  }

  Future<int> getProcessAffinity(int pid) => SystemExtendedService.instance.getProcessAffinity(pid);

  Future<bool> setProcessAffinity(int pid, int mask) => SystemExtendedService.instance.setProcessAffinity(pid, mask);

  void _loadSkins() {
    final local = SkinLoaderService.loadLocalSkins();
    final combined = <String, SkinTheme>{};

    for (final s in SkinTheme.builtInSkins) {
      combined[s.id] = s;
    }
    for (final s in local) {
      combined[s.id] = s;
    }

    _availableSkins = combined.values.toList();
    if (_availableSkins.isNotEmpty) {
      _currentSkin = _availableSkins[0];
    }
    notifyListeners();
  }

  void _startPolling() {
    _timer?.cancel();
    _fetchMetrics();
    _timer = Timer.periodic(_refreshInterval, (timer) {
      if (!_isPaused) {
        _fetchMetrics();
      }
    });
  }

  void refreshNow() {
    _fetchMetrics();
  }

  void notifyMetadataUpdated() {
    notifyListeners();
  }

  void selectGpuIndex(int index) {
    if (_selectedGpuIndex == index) return;
    _selectedGpuIndex = index;
    _fetchMetrics();
  }

  void toggleGpuSlimMode() {
    _gpuSlimMode = !_gpuSlimMode;
    notifyListeners();
  }

  void _fetchMetrics() {
    final metrics = _service.collectMetrics(selectedGpuIndex: _selectedGpuIndex);
    _latestMetrics = metrics;

    _pushHistory(cpuHistory, metrics.cpuPercent);
    _pushHistory(kernelCpuHistory, metrics.kernelCpuPercent);
    _pushHistory(memoryHistory, metrics.memoryPercent);
    _pushHistory(diskHistory, metrics.diskUsageMBs);
    _pushHistory(networkHistory, metrics.networkUsageKbps);
    _pushHistory(cpuThermalHistory, metrics.thermals.cpuTemperature);
    _pushHistory(gpuThermalHistory, metrics.thermals.gpuTemperature);

    final gpuSnap = metrics.gpuSnapshot;
    if (gpuSnap != null && gpuSnap.adapters.isNotEmpty) {
      final idx = _selectedGpuIndex.clamp(0, gpuSnap.adapters.length - 1);
      final active = gpuSnap.adapters[idx];
      _pushHistory(gpuUtilizationHistory, active.gpuUtilizationPercent);
      _pushHistory(gpuVramHistory, active.vramUsagePercent);
      _pushHistory(gpu3dHistory, active.engineUtilization['3d'] ?? 0.0);
      _pushHistory(gpuComputeHistory, active.engineUtilization['compute'] ?? 0.0);
      _pushHistory(gpuCopyHistory, active.engineUtilization['copy'] ?? 0.0);
      final vidMax = [
        active.engineUtilization['decode'] ?? 0.0,
        active.engineUtilization['encode'] ?? 0.0,
      ].reduce((a, b) => a > b ? a : b);
      _pushHistory(gpuVideoHistory, vidMax);
    } else {
      _pushHistory(gpuUtilizationHistory, metrics.thermals.gpuUtilization);
      _pushHistory(gpuVramHistory, 0.0);
      _pushHistory(gpu3dHistory, 0.0);
      _pushHistory(gpuComputeHistory, 0.0);
      _pushHistory(gpuCopyHistory, 0.0);
      _pushHistory(gpuVideoHistory, 0.0);
    }

    for (int i = 0; i < metrics.perCoreCpu.length && i < coreHistories.length; i++) {
      _pushHistory(coreHistories[i], metrics.perCoreCpu[i]);
    }

    // Argus per-PID sparkline history, leak detection, and auto-rules
    final argus = ArgusProcessService.instance;
    argus.recordProcessSamples(metrics.processes);
    argus.applyRulesToProcesses(metrics.processes, _service.setProcessPriority);

    // Continuous Flight Recorder snapshot in background
    final extService = SystemExtendedService.instance;
    if (extService.isRecordingFlight) {
      String topProc = 'System';
      double topCpu = 0.0;
      if (metrics.processes.isNotEmpty) {
        topProc = metrics.processes.first.name;
        topCpu = metrics.processes.first.cpuPercent;
      }
      final activeGpu = activeGpuAdapter;
      extService.recordSnapshot(
        cpu: metrics.cpuPercent,
        mem: metrics.memoryPercent,
        disk: metrics.diskUsageMBs,
        gpu: activeGpu?.gpuUtilizationPercent ?? metrics.thermals.gpuUtilization,
        gpuVramMB: (activeGpu?.dedicatedUsedBytes ?? 0) / (1024 * 1024),
        topProc: topProc,
        topProcCpu: topCpu,
      );
    }

    // Anomaly & Threshold Alert checks
    if (_alertOnHighTemp && metrics.thermals.cpuTemperature >= 85.0) {
      _activeAlertMessage = 'Thermal Warning: CPU package reached ${metrics.thermals.cpuTemperature.toStringAsFixed(1)}°C';
    } else if (_alertOnHighRam && metrics.memoryPercent >= 90.0) {
      _activeAlertMessage = 'High Memory Alert: System RAM is at ${metrics.memoryPercent.toStringAsFixed(1)}%';
    } else if (_alertOnHighCpu && metrics.cpuPercent >= 95.0) {
      _activeAlertMessage = 'High Load Warning: CPU utilization reached ${metrics.cpuPercent.toStringAsFixed(1)}%';
    }

    notifyListeners();
  }

  void _pushHistory(List<double> buffer, double value) {
    if (buffer.length >= 60) {
      buffer.removeAt(0);
    }
    buffer.add(value);
  }

  void setSkin(SkinTheme skin) {
    _currentSkin = skin;
    _saveSettings();
    notifyListeners();
  }

  void togglePerCoreCpu() {
    _showPerCoreCpu = !_showPerCoreCpu;
    notifyListeners();
  }

  void toggleKernelTimes() {
    _showKernelTimes = !_showKernelTimes;
    notifyListeners();
  }

  Future<void> toggleMiniHudMode() async {
    _isMiniHudMode = !_isMiniHudMode;
    notifyListeners();

    if (Platform.isWindows && Platform.environment['FLUTTER_TEST'] != 'true') {
      if (_isMiniHudMode) {
        await windowManager.setSize(const Size(340, 220));
        await windowManager.setAlwaysOnTop(true);
      } else {
        await windowManager.setSize(const Size(1050, 720));
        await windowManager.setAlwaysOnTop(false);
      }
    }
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  void setSort(ProcessSortField field) {
    if (_sortField == field) {
      _sortAscending = !_sortAscending;
    } else {
      _sortField = field;
      _sortAscending = false;
    }
    notifyListeners();
  }

  void selectPid(int? pid) {
    _selectedPid = pid;
    notifyListeners();
  }

  void togglePause() {
    _isPaused = !_isPaused;
    notifyListeners();
  }

  void setRefreshInterval(Duration duration) {
    _refreshInterval = duration;
    _saveSettings();
    _startPolling();
  }

  bool terminateProcess(int pid) {
    final success = _service.terminateProcess(pid);
    if (success) {
      if (_selectedPid == pid) {
        _selectedPid = null;
      }
      _fetchMetrics();
    }
    return success;
  }

  bool setPriority(int pid, int priorityClass) {
    final ok = _service.setProcessPriority(pid, priorityClass);
    if (ok) {
      _fetchMetrics();
    }
    return ok;
  }

  void openProcessLocation(ProcessInfo proc) {
    if (proc.fullPath.isNotEmpty) {
      Process.run('explorer.exe', ['/select,${proc.fullPath}']);
    }
  }

  void searchProcessOnline(ProcessInfo proc) {
    final query = Uri.encodeComponent('${proc.name} process windows');
    Process.run('cmd.exe', ['/c', 'start', 'https://www.google.com/search?q=$query']);
  }

  void searchVirusTotal(ProcessInfo proc) {
    Process.run('cmd.exe', ['/c', 'start', 'https://www.virustotal.com/gui/search/${proc.name}']);
  }

  static const Set<String> _systemProcessNames = {
    'system',
    'registry',
    'smss.exe',
    'csrss.exe',
    'wininit.exe',
    'services.exe',
    'lsass.exe',
    'svchost.exe',
    'fontdrvhost.exe',
    'dwm.exe',
    'memory compression',
    'ntoskrnl.exe',
    'sihost.exe',
    'ctfmon.exe',
    'runtimebroker.exe',
    'taskhostw.exe',
    'conhost.exe',
    'searchindexer.exe',
  };

  bool isSystemProcess(ProcessInfo p) {
    final lower = p.name.toLowerCase();
    if (_systemProcessNames.contains(lower) || p.pid <= 4) return true;
    final pathLower = p.fullPath.toLowerCase();
    return pathLower.startsWith(r'c:\windows\system32\') &&
        !lower.contains('cmd') &&
        !lower.contains('powershell') &&
        !lower.contains('notepad') &&
        !lower.contains('mspaint');
  }

  List<ProcessInfo> get filteredProcesses {
    if (_latestMetrics == null) return [];
    var list = List<ProcessInfo>.from(_latestMetrics!.processes);

    if (_hideSystemProcesses) {
      list = list.where((p) => !isSystemProcess(p)).toList();
    }

    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      list = list.where((p) {
        return p.name.toLowerCase().contains(q) ||
            p.pid.toString().contains(q) ||
            p.fullPath.toLowerCase().contains(q);
      }).toList();
    }

    if (_isHoverSortPaused && _frozenPidOrder.isNotEmpty) {
      final orderMap = <int, int>{};
      for (int i = 0; i < _frozenPidOrder.length; i++) {
        orderMap[_frozenPidOrder[i]] = i;
      }
      list.sort((a, b) {
        final ai = orderMap[a.pid] ?? 999999;
        final bi = orderMap[b.pid] ?? 999999;
        return ai.compareTo(bi);
      });
      return list;
    }

    list.sort((a, b) {
      int cmp;
      switch (_sortField) {
        case ProcessSortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case ProcessSortField.pid:
          cmp = a.pid.compareTo(b.pid);
          break;
        case ProcessSortField.cpu:
          cmp = a.cpuPercent.compareTo(b.cpuPercent);
          break;
        case ProcessSortField.memory:
          cmp = a.memoryBytes.compareTo(b.memoryBytes);
          break;
        case ProcessSortField.disk:
          cmp = a.diskMBs.compareTo(b.diskMBs);
          break;
        case ProcessSortField.network:
          cmp = a.networkMbps.compareTo(b.networkMbps);
          break;
        case ProcessSortField.powerUsage:
          cmp = a.powerUsageScore.compareTo(b.powerUsageScore);
          break;
        case ProcessSortField.powerUsageTrend:
          cmp = a.powerUsageTrendScore.compareTo(b.powerUsageTrendScore);
          break;
        case ProcessSortField.threads:
          cmp = a.threadCount.compareTo(b.threadCount);
          break;
        case ProcessSortField.gpu:
          cmp = a.gpuPercent.compareTo(b.gpuPercent);
          break;
        case ProcessSortField.vram:
          cmp = a.gpuDedicatedBytes.compareTo(b.gpuDedicatedBytes);
          break;
      }
      return _sortAscending ? cmp : -cmp;
    });

    return list;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _columnSaveDebounce?.cancel();
    _service.dispose();
    super.dispose();
  }
}
