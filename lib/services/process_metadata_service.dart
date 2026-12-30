import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

/// Native Win32 `PROCESSENTRY32W` (568 bytes on x64 Windows).
final class _ProcessEntry32W extends Struct {
  @Uint32()
  external int dwSize;
  @Uint32()
  external int cntUsage;
  @Uint32()
  external int th32ProcessID;
  @UintPtr()
  external int th32DefaultHeapID;
  @Uint32()
  external int th32ModuleID;
  @Uint32()
  external int cntThreads;
  @Uint32()
  external int th32ParentProcessID;
  @Int32()
  external int pcPriClassBase;
  @Uint32()
  external int dwFlags;
  @Array(260)
  external Array<Uint16> szExeFile;
}

/// Snapshot entry from `CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS)`.
class ToolhelpProcessEntry {
  final int pid;
  final int parentPid;
  final int threads;
  final String exeName;

  const ToolhelpProcessEntry({
    required this.pid,
    required this.parentPid,
    required this.threads,
    required this.exeName,
  });
}

/// PE Version Resource metadata extracted via `version.dll`.
class PeVersionInfo {
  final String fileDescription;
  final String productName;
  final String companyName;

  const PeVersionInfo({
    this.fileDescription = '',
    this.productName = '',
    this.companyName = '',
  });

  String get bestFriendlyName {
    if (fileDescription.isNotEmpty) return fileDescription;
    if (productName.isNotEmpty) return productName;
    return '';
  }
}

/// Enriched static metadata for a process, cached per `(pid, creationKey)`.
class ProcessRichMetadata {
  final int pid;
  final String friendlyName;
  final String companyName;
  final String commandLine;
  final String userName;
  final int sessionId;
  final int parentPid;
  final String parentName;
  final List<String> hostedServices;
  final String processType; // 'System / Kernel' | 'Protected' | 'UWP' | 'Service' | 'User'
  final bool isProtected;
  final String restrictionReason;
  final String signatureStatus;

  const ProcessRichMetadata({
    required this.pid,
    this.friendlyName = '',
    this.companyName = '',
    this.commandLine = '',
    this.userName = '',
    this.sessionId = 0,
    this.parentPid = 0,
    this.parentName = '',
    this.hostedServices = const [],
    this.processType = 'User',
    this.isProtected = false,
    this.restrictionReason = '',
    this.signatureStatus = '',
  });

  ProcessRichMetadata copyWith({
    String? friendlyName,
    String? companyName,
    String? commandLine,
    String? userName,
    int? sessionId,
    int? parentPid,
    String? parentName,
    List<String>? hostedServices,
    String? processType,
    bool? isProtected,
    String? restrictionReason,
    String? signatureStatus,
  }) {
    return ProcessRichMetadata(
      pid: pid,
      friendlyName: friendlyName ?? this.friendlyName,
      companyName: companyName ?? this.companyName,
      commandLine: commandLine ?? this.commandLine,
      userName: userName ?? this.userName,
      sessionId: sessionId ?? this.sessionId,
      parentPid: parentPid ?? this.parentPid,
      parentName: parentName ?? this.parentName,
      hostedServices: hostedServices ?? this.hostedServices,
      processType: processType ?? this.processType,
      isProtected: isProtected ?? this.isProtected,
      restrictionReason: restrictionReason ?? this.restrictionReason,
      signatureStatus: signatureStatus ?? this.signatureStatus,
    );
  }
}

/// Fast Win32 process name, PE version info, service-host mapping, and detail resolver
/// with lifetime caching so the 1-second refresh loop stays lag-free.
class ProcessMetadataService {
  static final ProcessMetadataService instance = ProcessMetadataService._internal();
  ProcessMetadataService._internal();

  static const int _th32csSnapProcess = 0x00000002;
  static const int _invalidHandleValue = -1;

  // Lazy-bound Win32 APIs
  DynamicLibrary? _kernel32;
  int Function(int, int)? _createToolhelp32Snapshot;
  int Function(int, Pointer<_ProcessEntry32W>)? _process32FirstW;
  int Function(int, Pointer<_ProcessEntry32W>)? _process32NextW;
  int Function(int)? _closeHandle;
  int Function(int, Pointer<Uint32>)? _processIdToSessionId;

  DynamicLibrary? _versionDll;
  int Function(Pointer<Utf16>, Pointer<Uint32>)? _getFileVersionInfoSizeW;
  int Function(Pointer<Utf16>, int, int, Pointer<Uint8>)? _getFileVersionInfoW;
  int Function(Pointer<Uint8>, Pointer<Utf16>, Pointer<Pointer<Void>>, Pointer<Uint32>)? _verQueryValueW;

  // Permanent caches (cleared only for exited PIDs)
  final Map<String, PeVersionInfo> _peCache = {};
  final Map<String, ProcessRichMetadata> _detailCache = {};
  final Map<int, List<String>> _hostedServicesByPid = {};
  bool _isRefreshingServices = false;
  DateTime _lastServicesRefresh = DateTime.fromMillisecondsSinceEpoch(0);
  final Set<String> _inFlightDetails = {};

  /// Maps well-known Windows system/kernel PIDs and pseudo-processes.
  static String? wellKnownSystemName(int pid, [String? rawName]) {
    if (pid == 0) return 'System Idle Process';
    if (pid == 4) return 'System';
    final lower = (rawName ?? '').trim().toLowerCase();
    if (lower == 'memory compression' || lower == 'memcompression') {
      return 'Memory Compression';
    }
    if (lower == 'secure system') return 'Secure System';
    if (lower == 'registry') return 'Registry';
    return null;
  }

  /// Classifies a process into a human-readable type badge.
  static String classifyProcessType({
    required int pid,
    required String name,
    required String fullPath,
    required bool isProtected,
    required List<String> hostedServices,
  }) {
    final lower = name.toLowerCase();
    final pathLower = fullPath.toLowerCase();
    if (pid <= 4 ||
        lower == 'registry' ||
        lower == 'memory compression' ||
        lower == 'secure system' ||
        lower == 'smss.exe' ||
        lower == 'csrss.exe' ||
        lower == 'wininit.exe' ||
        lower == 'lsass.exe' ||
        lower == 'services.exe') {
      return 'System / Kernel';
    }
    if (hostedServices.isNotEmpty || lower == 'svchost.exe') {
      return 'Service';
    }
    if (pathLower.contains(r'\windowsapps\') || pathLower.contains(r'\systemapps\')) {
      return 'UWP';
    }
    if (isProtected) {
      return 'Protected';
    }
    return 'User';
  }

  /// Formats a clear fallback label when a process image name cannot be retrieved.
  static String formatRestrictedFallbackName(int pid, {bool accessDenied = true}) {
    return accessDenied ? 'Protected Process (PID $pid)' : 'System Process (PID $pid)';
  }

  /// Fast native `CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS)` enumeration.
  /// Succeeds even on PPL/protected processes where `OpenProcess` returns Access Denied,
  /// providing exact exeName, parentPid, and thread count for every running process.
  Map<int, ToolhelpProcessEntry> snapshotToolhelpProcesses() {
    final map = <int, ToolhelpProcessEntry>{};
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return map;
    }
    try {
      _kernel32 ??= DynamicLibrary.open('kernel32.dll');
      _createToolhelp32Snapshot ??= _kernel32!.lookupFunction<
          IntPtr Function(Uint32, Uint32),
          int Function(int, int)>('CreateToolhelp32Snapshot');
      _process32FirstW ??= _kernel32!.lookupFunction<
          Int32 Function(IntPtr, Pointer<_ProcessEntry32W>),
          int Function(int, Pointer<_ProcessEntry32W>)>('Process32FirstW');
      _process32NextW ??= _kernel32!.lookupFunction<
          Int32 Function(IntPtr, Pointer<_ProcessEntry32W>),
          int Function(int, Pointer<_ProcessEntry32W>)>('Process32NextW');
      _closeHandle ??= _kernel32!.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

      final hSnap = _createToolhelp32Snapshot!(_th32csSnapProcess, 0);
      if (hSnap == 0 || hSnap == _invalidHandleValue) return map;

      final entry = calloc<_ProcessEntry32W>();
      try {
        entry.ref.dwSize = sizeOf<_ProcessEntry32W>();
        if (_process32FirstW!(hSnap, entry) != 0) {
          do {
            final pid = entry.ref.th32ProcessID;
            final chars = <int>[];
            for (int i = 0; i < 260; i++) {
              final ch = entry.ref.szExeFile[i];
              if (ch == 0) break;
              chars.add(ch);
            }
            final rawExe = String.fromCharCodes(chars).trim();
            final exeName = wellKnownSystemName(pid, rawExe) ?? rawExe;
            map[pid] = ToolhelpProcessEntry(
              pid: pid,
              parentPid: entry.ref.th32ParentProcessID,
              threads: entry.ref.cntThreads,
              exeName: exeName,
            );
          } while (_process32NextW!(hSnap, entry) != 0);
        }
      } finally {
        calloc.free(entry);
        _closeHandle!(hSnap);
      }
    } catch (_) {}
    return map;
  }

  /// Queries Windows Session ID for [pid] via `ProcessIdToSessionId`.
  int getSessionId(int pid) {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') return 1;
    try {
      _kernel32 ??= DynamicLibrary.open('kernel32.dll');
      _processIdToSessionId ??= _kernel32!.lookupFunction<
          Int32 Function(Uint32, Pointer<Uint32>),
          int Function(int, Pointer<Uint32>)>('ProcessIdToSessionId');
      final out = calloc<Uint32>();
      try {
        if (_processIdToSessionId!(pid, out) != 0) {
          return out.value;
        }
      } finally {
        calloc.free(out);
      }
    } catch (_) {}
    return 0;
  }

  /// Reads PE version info (`FileDescription`, `ProductName`, `CompanyName`) using `version.dll`,
  /// cached permanently per lowercase executable path.
  PeVersionInfo getPeVersionInfo(String filePath) {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return const PeVersionInfo();
    final key = trimmed.toLowerCase();
    final cached = _peCache[key];
    if (cached != null) return cached;

    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      const empty = PeVersionInfo();
      _peCache[key] = empty;
      return empty;
    }

    try {
      _versionDll ??= DynamicLibrary.open('version.dll');
      _getFileVersionInfoSizeW ??= _versionDll!.lookupFunction<
          Uint32 Function(Pointer<Utf16>, Pointer<Uint32>),
          int Function(Pointer<Utf16>, Pointer<Uint32>)>('GetFileVersionInfoSizeW');
      _getFileVersionInfoW ??= _versionDll!.lookupFunction<
          Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Uint8>),
          int Function(Pointer<Utf16>, int, int, Pointer<Uint8>)>('GetFileVersionInfoW');
      _verQueryValueW ??= _versionDll!.lookupFunction<
          Int32 Function(Pointer<Uint8>, Pointer<Utf16>, Pointer<Pointer<Void>>, Pointer<Uint32>),
          int Function(Pointer<Uint8>, Pointer<Utf16>, Pointer<Pointer<Void>>, Pointer<Uint32>)>('VerQueryValueW');

      final pathPtr = trimmed.toNativeUtf16();
      final handlePtr = calloc<Uint32>();
      try {
        final size = _getFileVersionInfoSizeW!(pathPtr, handlePtr);
        if (size == 0) {
          const empty = PeVersionInfo();
          _peCache[key] = empty;
          return empty;
        }

        final buf = calloc<Uint8>(size);
        final valPtr = calloc<Pointer<Void>>();
        final valLen = calloc<Uint32>();
        try {
          if (_getFileVersionInfoW!(pathPtr, 0, size, buf) == 0) {
            const empty = PeVersionInfo();
            _peCache[key] = empty;
            return empty;
          }

          // Determine language/codepage translation
          String langCodePage = '040904B0';
          final transQuery = r'\VarFileInfo\Translation'.toNativeUtf16();
          try {
            if (_verQueryValueW!(buf, transQuery, valPtr, valLen) != 0 &&
                valLen.value >= 4 &&
                valPtr.value != nullptr) {
              final pair = valPtr.value.cast<Uint16>();
              final lang = pair[0].toRadixString(16).padLeft(4, '0').toUpperCase();
              final cp = pair[1].toRadixString(16).padLeft(4, '0').toUpperCase();
              langCodePage = '$lang$cp';
            }
          } finally {
            calloc.free(transQuery);
          }

          String queryField(String field) {
            for (final lcp in [langCodePage, '040904B0', '040904E4']) {
              final sub = '\\StringFileInfo\\$lcp\\$field'.toNativeUtf16();
              try {
                valPtr.value = nullptr;
                valLen.value = 0;
                if (_verQueryValueW!(buf, sub, valPtr, valLen) != 0 &&
                    valLen.value > 0 &&
                    valPtr.value != nullptr) {
                  final str = valPtr.value.cast<Utf16>().toDartString().trim();
                  if (str.isNotEmpty) return str;
                }
              } finally {
                calloc.free(sub);
              }
            }
            return '';
          }

          final info = PeVersionInfo(
            fileDescription: queryField('FileDescription'),
            productName: queryField('ProductName'),
            companyName: queryField('CompanyName'),
          );
          _peCache[key] = info;
          return info;
        } finally {
          calloc.free(buf);
          calloc.free(valPtr);
          calloc.free(valLen);
        }
      } finally {
        calloc.free(pathPtr);
        calloc.free(handlePtr);
      }
    } catch (_) {
      const empty = PeVersionInfo();
      _peCache[key] = empty;
      return empty;
    }
  }

  /// Periodically refreshes the `PID -> hosted Windows services` map asynchronously
  /// without blocking the 1-second telemetry loop.
  void refreshHostedServicesIfStale() {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') return;
    if (_isRefreshingServices) return;
    if (DateTime.now().difference(_lastServicesRefresh).inSeconds < 15) return;
    _isRefreshingServices = true;
    _lastServicesRefresh = DateTime.now();

    Process.run('powershell', [
      '-NoProfile',
      '-Command',
      'Get-CimInstance Win32_Service -Filter "ProcessId > 0" | Select-Object ProcessId, Name, DisplayName | ConvertTo-Json -Compress',
    ]).timeout(const Duration(seconds: 4)).then((res) {
      if (res.exitCode == 0) {
        final raw = res.stdout.toString().trim();
        if (raw.isNotEmpty && raw != 'null') {
          final decoded = jsonDecode(raw);
          final items = decoded is List ? decoded : [decoded];
          final next = <int, List<String>>{};
          for (final item in items) {
            if (item is! Map) continue;
            final pid = (item['ProcessId'] as num?)?.toInt() ?? 0;
            if (pid <= 0) continue;
            final name = (item['Name'] ?? '').toString().trim();
            final display = (item['DisplayName'] ?? '').toString().trim();
            final label = display.isNotEmpty && display != name ? '$name ($display)' : name;
            if (label.isNotEmpty) {
              next.putIfAbsent(pid, () => <String>[]).add(label);
            }
          }
          _hostedServicesByPid
            ..clear()
            ..addAll(next);
        }
      }
    }).catchError((_) {}).whenComplete(() {
      _isRefreshingServices = false;
    });
  }

  List<String> getHostedServices(int pid) => _hostedServicesByPid[pid] ?? const [];

  /// Returns cached rich details for a process, or builds a fast baseline immediately
  /// and asynchronously enriches CommandLine + User/Owner once per `(pid, creationTime)`.
  ProcessRichMetadata getOrFetchRichMetadata({
    required int pid,
    required int creationTimeKey,
    required String name,
    required String fullPath,
    required int parentPid,
    required String parentName,
    required bool isProtected,
    void Function()? onEnriched,
  }) {
    final cacheKey = '$pid:$creationTimeKey';
    final hosted = getHostedServices(pid);
    final pe = fullPath.isNotEmpty ? getPeVersionInfo(fullPath) : const PeVersionInfo();
    final procType = classifyProcessType(
      pid: pid,
      name: name,
      fullPath: fullPath,
      isProtected: isProtected,
      hostedServices: hosted,
    );

    final existing = _detailCache[cacheKey];
    if (existing != null) {
      // Refresh hosted services / parent name if newly available
      if (hosted.isNotEmpty && existing.hostedServices.isEmpty) {
        final updated = existing.copyWith(hostedServices: hosted, processType: procType);
        _detailCache[cacheKey] = updated;
        return updated;
      }
      return existing;
    }

    final restriction = isProtected || fullPath.isEmpty
        ? 'Protected system process — path/command line restricted by Windows'
        : '';

    final baseline = ProcessRichMetadata(
      pid: pid,
      friendlyName: pe.bestFriendlyName,
      companyName: pe.companyName,
      sessionId: getSessionId(pid),
      parentPid: parentPid,
      parentName: parentName,
      hostedServices: hosted,
      processType: procType,
      isProtected: isProtected,
      restrictionReason: restriction,
    );
    _detailCache[cacheKey] = baseline;

    // Kick off one-time async enrichment for CommandLine & Owner (never blocks 1s loop)
    if (Platform.isWindows &&
        Platform.environment['FLUTTER_TEST'] != 'true' &&
        pid > 4 &&
        !_inFlightDetails.contains(cacheKey)) {
      _inFlightDetails.add(cacheKey);
      _enrichCommandLineAndOwnerAsync(cacheKey, pid, onEnriched);
    }

    return baseline;
  }

  Future<void> _enrichCommandLineAndOwnerAsync(
    String cacheKey,
    int pid,
    void Function()? onEnriched,
  ) async {
    try {
      final script = '''
\$p = Get-CimInstance Win32_Process -Filter "ProcessId=$pid" -ErrorAction SilentlyContinue
if (\$p) {
  \$owner = ""
  try {
    \$o = Invoke-CimMethod -InputObject \$p -MethodName GetOwner -ErrorAction SilentlyContinue
    if (\$o -and \$o.User) {
      \$owner = if (\$o.Domain) { "\$(\$o.Domain)\\\$(\$o.User)" } else { \$o.User }
    }
  } catch {}
  @{
    CommandLine = [string]\$p.CommandLine
    Owner = \$owner
    SessionId = [int]\$p.SessionId
    ParentPid = [int]\$p.ParentProcessId
  } | ConvertTo-Json -Compress
}
''';
      final res = await Process.run('powershell', ['-NoProfile', '-Command', script])
          .timeout(const Duration(seconds: 3));
      if (res.exitCode == 0) {
        final raw = res.stdout.toString().trim();
        if (raw.isNotEmpty && raw != 'null') {
          final data = jsonDecode(raw) as Map<String, dynamic>;
          final cmd = (data['CommandLine'] ?? '').toString().trim();
          final owner = (data['Owner'] ?? '').toString().trim();
          final sess = (data['SessionId'] as num?)?.toInt();
          final cur = _detailCache[cacheKey];
          if (cur != null) {
            _detailCache[cacheKey] = cur.copyWith(
              commandLine: cmd,
              userName: owner,
              sessionId: sess ?? cur.sessionId,
            );
            onEnriched?.call();
          }
        }
      }
    } catch (_) {
    } finally {
      _inFlightDetails.remove(cacheKey);
    }
  }

  /// Removes exited PIDs from the detail cache so memory never grows unboundedly.
  void pruneExitedPids(Set<int> activePids) {
    _detailCache.removeWhere((key, _) {
      final pid = int.tryParse(key.split(':').first) ?? -1;
      return !activePids.contains(pid);
    });
  }
}
