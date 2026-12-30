import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:fluent_ui/fluent_ui.dart';

// ============================================================================
// Color Palette & File Category Classification (Shared by Treemap & Extensions)
// ============================================================================

enum DiskFileCategory {
  system,
  media,
  executable,
  archive,
  document,
  temporary,
  other,
}

class DiskCategoryPalette {
  static const Color system = Color(0xFF38BDF8); // Cyber-blue
  static const Color media = Color(0xFFA855F7); // Neon violet
  static const Color executable = Color(0xFF14B8A6); // Teal / cyan
  static const Color archive = Color(0xFFF59E0B); // Amber / gold
  static const Color document = Color(0xFF10B981); // Emerald
  static const Color temporary = Color(0xFFFB7185); // Coral / red
  static const Color other = Color(0xFF64748B); // Cool slate

  static const Set<String> _systemExts = {
    '.sys', '.cab', '.cat', '.msi', '.msp', '.msu', '.etl', '.evtx', '.mui',
    '.winmd', '.inf', '.pnf', '.nls', '.dat', '.reg', '.hiv', '.pol', '.man',
    '.efi', '.rom', '.drv', '.vxd',
  };

  static const Set<String> _mediaExts = {
    '.mp4', '.mkv', '.avi', '.mov', '.wmv', '.webm', '.flv', '.m4v', '.ts',
    '.mpg', '.mpeg', '.mp3', '.flac', '.wav', '.aac', '.ogg', '.m4a', '.opus',
    '.wma', '.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.tiff', '.svg',
    '.ico', '.psd', '.raw', '.cr2', '.nef', '.heic', '.avif', '.exr', '.hdr',
    '.blend', '.fbx', '.obj', '.glb', '.gltf',
  };

  static const Set<String> _execExts = {
    '.exe', '.dll', '.so', '.dylib', '.lib', '.pdb', '.ocx', '.cpl', '.scr',
    '.pyd', '.wasm', '.jar', '.apk', '.aab', '.appx', '.msix', '.bat', '.cmd',
    '.ps1', '.sh', '.com', '.node', '.class',
  };

  static const Set<String> _archiveExts = {
    '.zip', '.rar', '.7z', '.tar', '.gz', '.bz2', '.xz', '.zst', '.lz4',
    '.iso', '.img', '.vhd', '.vhdx', '.vmdk', '.qcow2', '.wim', '.esd',
    '.pak', '.vpk', '.bsa', '.ba2', '.rpf', '.forge', '.ucas', '.utoc',
    '.upk', '.assets', '.bundle', '.nupkg', '.whl',
  };

  static const Set<String> _docExts = {
    '.pdf', '.doc', '.docx', '.xls', '.xlsx', '.ppt', '.pptx', '.txt', '.md',
    '.rtf', '.csv', '.tsv', '.json', '.yaml', '.yml', '.xml', '.html', '.htm',
    '.db', '.sqlite', '.sqlite3', '.mdb', '.accdb', '.sql', '.parquet',
    '.gguf', '.safetensors', '.bin', '.pt', '.pth', '.onnx', '.ckpt', '.pb',
    '.dart', '.cpp', '.c', '.h', '.hpp', '.cs', '.py', '.js', '.ts', '.rs',
    '.go', '.java', '.kt', '.swift',
  };

  static const Set<String> _tempExts = {
    '.tmp', '.temp', '.log', '.bak', '.old', '.cache', '.dmp', '.mdmp',
    '.hdmp', '.chk', '.gid', '.part', '.crdownload', '.download', '.swp',
    '.~lock', '.etl',
  };

  static DiskFileCategory classifyExtension(String ext) {
    final e = ext.toLowerCase();
    if (_tempExts.contains(e)) return DiskFileCategory.temporary;
    if (_systemExts.contains(e)) return DiskFileCategory.system;
    if (_mediaExts.contains(e)) return DiskFileCategory.media;
    if (_execExts.contains(e)) return DiskFileCategory.executable;
    if (_archiveExts.contains(e)) return DiskFileCategory.archive;
    if (_docExts.contains(e)) return DiskFileCategory.document;
    return DiskFileCategory.other;
  }

  static Color colorForCategory(DiskFileCategory category) {
    switch (category) {
      case DiskFileCategory.system:
        return system;
      case DiskFileCategory.media:
        return media;
      case DiskFileCategory.executable:
        return executable;
      case DiskFileCategory.archive:
        return archive;
      case DiskFileCategory.document:
        return document;
      case DiskFileCategory.temporary:
        return temporary;
      case DiskFileCategory.other:
        return other;
    }
  }

  static String labelForCategory(DiskFileCategory category) {
    switch (category) {
      case DiskFileCategory.system:
        return 'System';
      case DiskFileCategory.media:
        return 'Media';
      case DiskFileCategory.executable:
        return 'Executable / Lib';
      case DiskFileCategory.archive:
        return 'Archive / Package';
      case DiskFileCategory.document:
        return 'Docs / Data / AI';
      case DiskFileCategory.temporary:
        return 'Temp / Dump / Log';
      case DiskFileCategory.other:
        return 'Other';
    }
  }

  static Color colorForExtension(String ext) {
    final base = colorForCategory(classifyExtension(ext));
    if (ext.isEmpty || ext == '(no ext)') return base;
    // Slight deterministic hue/lightness variation per extension within the family
    final h = ext.hashCode;
    final hsl = HSLColor.fromColor(base);
    final hueShift = ((h % 17) - 8) * 1.1;
    final lightShift = (((h >> 4) % 9) - 4) * 0.012;
    return hsl
        .withHue((hsl.hue + hueShift) % 360.0)
        .withLightness((hsl.lightness + lightShift).clamp(0.32, 0.72))
        .toColor();
  }
}

// ============================================================================
// Data Models
// ============================================================================

class DiskNode {
  final int id;
  final int parentId;
  final String name;
  final String extension; // lowercase '.ext' or '(no ext)' for files; '' for dirs
  final bool isDirectory;
  int size;
  int allocated;
  int itemsCount;
  int filesCount;
  int foldersCount;
  final int modifiedMs;
  final int attributes;
  final List<DiskNode> children;

  DiskNode({
    required this.id,
    required this.parentId,
    required this.name,
    required this.extension,
    required this.isDirectory,
    this.size = 0,
    this.allocated = 0,
    this.itemsCount = 0,
    this.filesCount = 0,
    this.foldersCount = 0,
    this.modifiedMs = 0,
    this.attributes = 0,
    List<DiskNode>? children,
  }) : children = children ?? <DiskNode>[];

  String get attributesString {
    final sb = StringBuffer();
    if ((attributes & 0x01) != 0) sb.write('R');
    if ((attributes & 0x02) != 0) sb.write('H');
    if ((attributes & 0x04) != 0) sb.write('S');
    if ((attributes & 0x20) != 0) sb.write('A');
    if ((attributes & 0x800) != 0) sb.write('C');
    if ((attributes & 0x4000) != 0) sb.write('E');
    return sb.isEmpty ? '-' : sb.toString();
  }

  DateTime? get modifiedDate =>
      modifiedMs > 0 ? DateTime.fromMillisecondsSinceEpoch(modifiedMs) : null;
}

class FileTypeStat {
  final String extension;
  final DiskFileCategory category;
  final Color color;
  final int totalSize;
  final int totalAllocated;
  final int fileCount;
  final double percentOfTotal;

  const FileTypeStat({
    required this.extension,
    required this.category,
    required this.color,
    required this.totalSize,
    required this.totalAllocated,
    required this.fileCount,
    required this.percentOfTotal,
  });
}

class DiskScanProgress {
  final String stage;
  final double progress; // 0.0..1.0 or -1 for indeterminate
  final int filesScanned;
  final int bytesScanned;
  final Duration elapsed;

  const DiskScanProgress({
    required this.stage,
    required this.progress,
    required this.filesScanned,
    required this.bytesScanned,
    required this.elapsed,
  });
}

class DiskScanResult {
  final String driveRoot; // e.g. 'C:\'
  final String scanMethod; // 'NTFS MFT' or 'Fast Directory Walk'
  final Duration duration;
  final int totalCapacityBytes;
  final int usedBytes;
  final int freeBytes;
  final int reservedBytes;
  final DiskNode root;
  final Map<int, DiskNode> nodesById;
  final List<FileTypeStat> fileTypes;
  final int totalFiles;
  final int totalFolders;

  const DiskScanResult({
    required this.driveRoot,
    required this.scanMethod,
    required this.duration,
    required this.totalCapacityBytes,
    required this.usedBytes,
    required this.freeBytes,
    required this.reservedBytes,
    required this.root,
    required this.nodesById,
    required this.fileTypes,
    required this.totalFiles,
    required this.totalFolders,
  });

  /// Reconstructs the full Windows path for any [DiskNode].
  String fullPathOf(DiskNode node) {
    if (node.id == root.id) return driveRoot;
    final parts = <String>[];
    DiskNode? cur = node;
    int guard = 0;
    while (cur != null && cur.id != root.id && guard < 128) {
      parts.add(cur.name);
      cur = nodesById[cur.parentId];
      guard++;
    }
    final cleanRoot = driveRoot.endsWith(r'\')
        ? driveRoot.substring(0, driveRoot.length - 1)
        : driveRoot;
    return '$cleanRoot\\${parts.reversed.join('\\')}';
  }

  /// Returns ancestor chain from [root] down to [node].
  List<DiskNode> breadcrumbPathOf(DiskNode node) {
    final chain = <DiskNode>[];
    DiskNode? cur = node;
    int guard = 0;
    while (cur != null && guard < 128) {
      chain.add(cur);
      if (cur.id == root.id) break;
      cur = nodesById[cur.parentId];
      guard++;
    }
    return chain.reversed.toList();
  }
}

// ============================================================================
// Formatting Helpers
// ============================================================================

String formatDiskBytes(int bytes) {
  if (bytes < 0) return '0 B';
  if (bytes >= 1024 * 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024 * 1024)).toStringAsFixed(2)} TB';
  }
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}

String extractExtension(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '(no ext)';
  final ext = name.substring(dot).toLowerCase();
  if (ext.length > 16) return '(no ext)';
  return ext;
}

// ============================================================================
// Compact Wire Format for Fast Isolate Transfer
// ============================================================================

/// Packed record arrays avoid transferring 500k Dart objects individually across
/// Isolate boundaries, keeping main-thread deserialization under ~80ms.
class _PackedScanPayload {
  final String driveRoot;
  final String scanMethod;
  final int durationMs;
  final int totalCapacityBytes;
  final int freeBytes;
  final int rootId;
  final Int64List ids;
  final Int64List parentIds;
  final List<String> names;
  final Uint8List isDirs;
  final Int64List sizes;
  final Int64List allocateds;
  final Int64List modifiedMs;
  final Uint32List attributes;

  const _PackedScanPayload({
    required this.driveRoot,
    required this.scanMethod,
    required this.durationMs,
    required this.totalCapacityBytes,
    required this.freeBytes,
    required this.rootId,
    required this.ids,
    required this.parentIds,
    required this.names,
    required this.isDirs,
    required this.sizes,
    required this.allocateds,
    required this.modifiedMs,
    required this.attributes,
  });
}

// ============================================================================
// DiskScannerService (Public Facade + Cancellation + Win32 Shell Actions)
// ============================================================================

class DiskScannerService {
  DiskScannerService._();
  static final DiskScannerService instance = DiskScannerService._();

  Isolate? _activeIsolate;
  ReceivePort? _activeReceivePort;
  Completer<DiskScanResult?>? _activeCompleter;

  bool get isScanning => _activeIsolate != null;

  void cancelScan() {
    _activeIsolate?.kill(priority: Isolate.immediate);
    _activeIsolate = null;
    _activeReceivePort?.close();
    _activeReceivePort = null;
    if (_activeCompleter != null && !_activeCompleter!.isCompleted) {
      _activeCompleter!.complete(null);
    }
    _activeCompleter = null;
  }

  /// Scans [driveRoot] (e.g. `C:\`) in a background Isolate.
  /// Uses direct Win32 NTFS Master File Table (MFT) reading when available
  /// (typically 2–4 seconds), falling back to fast Win32 `FindFirstFileExW`
  /// directory traversal on non-NTFS or non-elevated sessions.
  Future<DiskScanResult?> scanDrive({
    required String driveRoot,
    required int totalCapacityBytes,
    required int freeBytes,
    void Function(DiskScanProgress progress)? onProgress,
  }) async {
    cancelScan();

    final normalizedRoot = driveRoot.endsWith(r'\') ? driveRoot : '$driveRoot\\';
    final receivePort = ReceivePort();
    final completer = Completer<DiskScanResult?>();
    _activeReceivePort = receivePort;
    _activeCompleter = completer;

    receivePort.listen((message) {
      if (message is DiskScanProgress) {
        onProgress?.call(message);
      } else if (message is _PackedScanPayload) {
        final result = _buildScanResultFromPayload(message);
        _cleanupActive();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } else if (message is String && message.startsWith('ERROR:')) {
        _cleanupActive();
        if (!completer.isCompleted) {
          completer.completeError(Exception(message.substring(6)));
        }
      }
    });

    try {
      _activeIsolate = await Isolate.spawn<_ScanRequest>(
        _scanIsolateEntry,
        _ScanRequest(
          sendPort: receivePort.sendPort,
          driveRoot: normalizedRoot,
          totalCapacityBytes: totalCapacityBytes,
          freeBytes: freeBytes,
        ),
        debugName: 'DiskScannerIsolate',
      );
    } catch (e) {
      _cleanupActive();
      if (!completer.isCompleted) completer.completeError(e);
    }

    return completer.future;
  }

  void _cleanupActive() {
    _activeIsolate?.kill(priority: Isolate.immediate);
    _activeIsolate = null;
    _activeReceivePort?.close();
    _activeReceivePort = null;
    _activeCompleter = null;
  }

  /// Builds the full hierarchical [DiskScanResult] from packed arrays.
  static DiskScanResult _buildScanResultFromPayload(_PackedScanPayload p) {
    final count = p.ids.length;
    final nodesById = <int, DiskNode>{};

    // 1. Instantiate root + all nodes
    final rootNode = DiskNode(
      id: p.rootId,
      parentId: p.rootId,
      name: p.driveRoot,
      extension: '',
      isDirectory: true,
    );
    nodesById[p.rootId] = rootNode;

    for (int i = 0; i < count; i++) {
      final id = p.ids[i];
      if (id == p.rootId) continue;
      final isDir = p.isDirs[i] != 0;
      final name = p.names[i];
      nodesById[id] = DiskNode(
        id: id,
        parentId: p.parentIds[i],
        name: name,
        extension: isDir ? '' : extractExtension(name),
        isDirectory: isDir,
        size: isDir ? 0 : p.sizes[i],
        allocated: isDir ? 0 : p.allocateds[i],
        modifiedMs: p.modifiedMs[i],
        attributes: p.attributes[i],
      );
    }

    // 2. Link children to parents (skip disconnected NTFS system metadata orphans)
    final extSize = <String, int>{};
    final extAlloc = <String, int>{};
    final extCount = <String, int>{};
    int totalFiles = 0;
    int totalFolders = 0;

    for (final node in nodesById.values) {
      if (node.id == p.rootId) continue;
      final parent = nodesById[node.parentId];
      if (parent != null && parent.isDirectory && parent.id != node.id) {
        parent.children.add(node);
      }
    }

    // 3. Iterative post-order traversal from root (safe against cycles & deep paths)
    final order = <DiskNode>[];
    final stack = <DiskNode>[rootNode];
    final visited = <int>{rootNode.id};

    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      order.add(cur);
      for (final child in cur.children) {
        if (visited.add(child.id)) {
          stack.add(child);
        }
      }
    }

    // Aggregate bottom-up
    for (int i = order.length - 1; i >= 0; i--) {
      final node = order[i];
      if (!node.isDirectory) {
        totalFiles++;
        final ext = node.extension;
        extSize[ext] = (extSize[ext] ?? 0) + node.size;
        extAlloc[ext] = (extAlloc[ext] ?? 0) + node.allocated;
        extCount[ext] = (extCount[ext] ?? 0) + 1;
        continue;
      }

      if (node.id != p.rootId) {
        totalFolders++;
      }

      int sumSize = 0;
      int sumAlloc = 0;
      int sumFiles = 0;
      int sumFolders = 0;

      for (final child in node.children) {
        sumSize += child.size;
        sumAlloc += child.allocated;
        if (child.isDirectory) {
          sumFolders += 1 + child.foldersCount;
          sumFiles += child.filesCount;
        } else {
          sumFiles += 1;
        }
      }

      node.size = sumSize;
      node.allocated = sumAlloc;
      node.filesCount = sumFiles;
      node.foldersCount = sumFolders;
      node.itemsCount = sumFiles + sumFolders;

      if (node.children.length > 1) {
        node.children.sort((a, b) => b.size.compareTo(a.size));
      }
    }

    // 4. Build FileTypeStat breakdown sorted descending by totalSize
    final denom = max(1, rootNode.size);
    final fileTypes = extSize.entries.map((e) {
      final ext = e.key;
      final cat = DiskCategoryPalette.classifyExtension(ext);
      return FileTypeStat(
        extension: ext,
        category: cat,
        color: DiskCategoryPalette.colorForExtension(ext),
        totalSize: e.value,
        totalAllocated: extAlloc[ext] ?? 0,
        fileCount: extCount[ext] ?? 0,
        percentOfTotal: (e.value / denom) * 100.0,
      );
    }).toList()
      ..sort((a, b) => b.totalSize.compareTo(a.totalSize));

    final usedBytes = max(0, p.totalCapacityBytes - p.freeBytes);
    final scannedFootprint = rootNode.allocated > 0 ? rootNode.allocated : rootNode.size;
    final reservedBytes = max(0, usedBytes - scannedFootprint);

    return DiskScanResult(
      driveRoot: p.driveRoot,
      scanMethod: p.scanMethod,
      duration: Duration(milliseconds: p.durationMs),
      totalCapacityBytes: p.totalCapacityBytes,
      usedBytes: usedBytes,
      freeBytes: p.freeBytes,
      reservedBytes: reservedBytes,
      root: rootNode,
      nodesById: nodesById,
      fileTypes: fileTypes,
      totalFiles: totalFiles,
      totalFolders: totalFolders,
    );
  }

  /// Helper to build a [DiskScanResult] directly from raw records (for unit tests).
  static DiskScanResult buildFromRecordsForTest({
    required String driveRoot,
    required int totalCapacityBytes,
    required int freeBytes,
    required int rootId,
    required List<DiskNode> rawNodes,
  }) {
    final n = rawNodes.length;
    final ids = Int64List(n);
    final parentIds = Int64List(n);
    final names = List<String>.filled(n, '');
    final isDirs = Uint8List(n);
    final sizes = Int64List(n);
    final allocateds = Int64List(n);
    final modifiedMs = Int64List(n);
    final attrs = Uint32List(n);

    for (int i = 0; i < n; i++) {
      final r = rawNodes[i];
      ids[i] = r.id;
      parentIds[i] = r.parentId;
      names[i] = r.name;
      isDirs[i] = r.isDirectory ? 1 : 0;
      sizes[i] = r.size;
      allocateds[i] = r.allocated;
      modifiedMs[i] = r.modifiedMs;
      attrs[i] = r.attributes;
    }

    return _buildScanResultFromPayload(_PackedScanPayload(
      driveRoot: driveRoot,
      scanMethod: 'NTFS MFT',
      durationMs: 1200,
      totalCapacityBytes: totalCapacityBytes,
      freeBytes: freeBytes,
      rootId: rootId,
      ids: ids,
      parentIds: parentIds,
      names: names,
      isDirs: isDirs,
      sizes: sizes,
      allocateds: allocateds,
      modifiedMs: modifiedMs,
      attributes: attrs,
    ));
  }

  // --------------------------------------------------------------------------
  // Win32 Shell Actions (Explorer, Properties, Recycle Bin, Permanent Delete)
  // --------------------------------------------------------------------------

  Future<void> openInExplorer(String path, {bool isDirectory = false}) async {
    if (!Platform.isWindows) return;
    try {
      if (isDirectory) {
        await Process.start('explorer.exe', [path]);
      } else {
        await Process.start('explorer.exe', ['/select,', path]);
      }
    } catch (_) {}
  }

  Future<void> showWindowsProperties(String path) async {
    if (!Platform.isWindows) return;
    try {
      final escaped = path.replaceAll("'", "''");
      await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        "(New-Object -ComObject Shell.Application).NameSpace((Split-Path '$escaped')).ParseName((Split-Path '$escaped' -Leaf)).InvokeVerb('properties')",
      ]);
    } catch (_) {}
  }

  Future<bool> deleteToRecycleBin(String path, {bool isDirectory = false}) async {
    if (!Platform.isWindows) return false;
    try {
      final escaped = path.replaceAll("'", "''");
      final cmd = isDirectory
          ? "Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory('$escaped','OnlyErrorDialogs','SendToRecycleBin')"
          : "Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile('$escaped','OnlyErrorDialogs','SendToRecycleBin')";
      final res = await Process.run('powershell', ['-NoProfile', '-Command', cmd]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<bool> permanentlyDelete(String path, {bool isDirectory = false}) async {
    try {
      if (isDirectory) {
        final dir = Directory(path);
        if (await dir.exists()) {
          await dir.delete(recursive: true);
          return true;
        }
      } else {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }
}

// ============================================================================
// Background Isolate: Win32 NTFS MFT Reader + Fast FindFirstFileExW Fallback
// ============================================================================

class _ScanRequest {
  final SendPort sendPort;
  final String driveRoot;
  final int totalCapacityBytes;
  final int freeBytes;

  const _ScanRequest({
    required this.sendPort,
    required this.driveRoot,
    required this.totalCapacityBytes,
    required this.freeBytes,
  });
}

void _scanIsolateEntry(_ScanRequest req) {
  final sw = Stopwatch()..start();
  try {
    // 1. Try ultra-fast NTFS MFT direct read (2-4s on full SSD/NVMe)
    final mftPayload = _tryNtfsMftScan(req, sw);
    if (mftPayload != null) {
      req.sendPort.send(mftPayload);
      return;
    }

    // 2. Smooth fallback: Win32 FindFirstFileExW (LARGE_FETCH) directory walk
    final walkPayload = _fastDirectoryWalkScan(req, sw);
    req.sendPort.send(walkPayload);
  } catch (e) {
    req.sendPort.send('ERROR:$e');
  }
}

// --- Win32 FFI bindings inside the scan isolate ---

const int _invalidHandleValue = -1;
const int _genericRead = 0x80000000;
const int _fileShareRead = 0x00000001;
const int _fileShareWrite = 0x00000002;
const int _openExisting = 3;
const int _fileFlagBackupSemantics = 0x02000000;
const int _fsctlGetNtfsVolumeData = 0x00090064;
const int _fileBegin = 0;

typedef _CreateFileWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwDesiredAccess,
  Uint32 dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  Uint32 dwCreationDisposition,
  Uint32 dwFlagsAndAttributes,
  IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  Pointer<Utf16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  int hTemplateFile,
);

typedef _DeviceIoControlNative = Int32 Function(
  IntPtr hDevice,
  Uint32 dwIoControlCode,
  Pointer<Void> lpInBuffer,
  Uint32 nInBufferSize,
  Pointer<Void> lpOutBuffer,
  Uint32 nOutBufferSize,
  Pointer<Uint32> lpBytesReturned,
  Pointer<Void> lpOverlapped,
);
typedef _DeviceIoControlDart = int Function(
  int hDevice,
  int dwIoControlCode,
  Pointer<Void> lpInBuffer,
  int nInBufferSize,
  Pointer<Void> lpOutBuffer,
  int nOutBufferSize,
  Pointer<Uint32> lpBytesReturned,
  Pointer<Void> lpOverlapped,
);

typedef _SetFilePointerExNative = Int32 Function(
  IntPtr hFile,
  Int64 liDistanceToMove,
  Pointer<Int64> lpNewFilePointer,
  Uint32 dwMoveMethod,
);
typedef _SetFilePointerExDart = int Function(
  int hFile,
  int liDistanceToMove,
  Pointer<Int64> lpNewFilePointer,
  int dwMoveMethod,
);

typedef _ReadFileNative = Int32 Function(
  IntPtr hFile,
  Pointer<Uint8> lpBuffer,
  Uint32 nNumberOfBytesToRead,
  Pointer<Uint32> lpNumberOfBytesRead,
  Pointer<Void> lpOverlapped,
);
typedef _ReadFileDart = int Function(
  int hFile,
  Pointer<Uint8> lpBuffer,
  int nNumberOfBytesToRead,
  Pointer<Uint32> lpNumberOfBytesRead,
  Pointer<Void> lpOverlapped,
);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _FindFirstFileExWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Int32 fInfoLevelId,
  Pointer<Void> lpFindFileData,
  Int32 fSearchOp,
  Pointer<Void> lpSearchFilter,
  Uint32 dwAdditionalFlags,
);
typedef _FindFirstFileExWDart = int Function(
  Pointer<Utf16> lpFileName,
  int fInfoLevelId,
  Pointer<Void> lpFindFileData,
  int fSearchOp,
  Pointer<Void> lpSearchFilter,
  int dwAdditionalFlags,
);

typedef _FindNextFileWNative = Int32 Function(
  IntPtr hFindFile,
  Pointer<Void> lpFindFileData,
);
typedef _FindNextFileWDart = int Function(
  int hFindFile,
  Pointer<Void> lpFindFileData,
);

typedef _FindCloseNative = Int32 Function(IntPtr hFindFile);
typedef _FindCloseDart = int Function(int hFindFile);

class _DataRun {
  final int lcn; // -1 for sparse run
  final int clusterCount;
  const _DataRun(this.lcn, this.clusterCount);
}

int _fileTimeToEpochMs(int fileTime) {
  if (fileTime <= 116444736000000000) return 0;
  return (fileTime - 116444736000000000) ~/ 10000;
}

/// Decodes an NTFS non-resident `$DATA` runlist into `(lcn, clusterCount)` runs.
List<_DataRun> _parseNtfsDataRuns(Uint8List buf, int offset, int maxEnd) {
  final runs = <_DataRun>[];
  int pos = offset;
  int currentLcn = 0;

  while (pos < maxEnd) {
    final header = buf[pos++];
    if (header == 0) break;
    final lenBytes = header & 0x0F;
    final offBytes = (header >> 4) & 0x0F;
    if (lenBytes == 0 || pos + lenBytes + offBytes > maxEnd) break;

    int clusterCount = 0;
    for (int i = 0; i < lenBytes; i++) {
      clusterCount |= (buf[pos + i] << (8 * i));
    }
    pos += lenBytes;

    if (offBytes == 0) {
      // Sparse run
      runs.add(_DataRun(-1, clusterCount));
    } else {
      int lcnDelta = 0;
      for (int i = 0; i < offBytes; i++) {
        lcnDelta |= (buf[pos + i] << (8 * i));
      }
      // Sign-extend negative delta
      if ((buf[pos + offBytes - 1] & 0x80) != 0) {
        lcnDelta -= (1 << (8 * offBytes));
      }
      pos += offBytes;
      currentLcn += lcnDelta;
      runs.add(_DataRun(currentLcn, clusterCount));
    }
  }
  return runs;
}

/// Applies NTFS Update Sequence Array (USA) fixups to a single MFT FILE record.
bool _applyUsaFixup(Uint8List buf, int recOffset, int recSize, int bytesPerSector) {
  if (bytesPerSector <= 0 || recSize < 48) return false;
  final bd = ByteData.sublistView(buf, recOffset, recOffset + recSize);
  final usaOffset = bd.getUint16(4, Endian.little);
  final usaCount = bd.getUint16(6, Endian.little);
  if (usaOffset + usaCount * 2 > recSize || usaCount < 2) return false;

  final usn0 = buf[recOffset + usaOffset];
  final usn1 = buf[recOffset + usaOffset + 1];

  for (int i = 1; i < usaCount; i++) {
    final sectorEnd = i * bytesPerSector - 2;
    if (sectorEnd + 1 >= recSize) break;
    if (buf[recOffset + sectorEnd] != usn0 ||
        buf[recOffset + sectorEnd + 1] != usn1) {
      return false;
    }
    buf[recOffset + sectorEnd] = buf[recOffset + usaOffset + i * 2];
    buf[recOffset + sectorEnd + 1] = buf[recOffset + usaOffset + i * 2 + 1];
  }
  return true;
}

/// Attempts direct NTFS MFT scanning on `\\.\X:`. Returns `null` if not NTFS or
/// access is denied so the caller can seamlessly fall back to directory walking.
_PackedScanPayload? _tryNtfsMftScan(_ScanRequest req, Stopwatch sw) {
  if (!Platform.isWindows) return null;
  if (req.driveRoot.length < 2 || req.driveRoot[1] != ':') return null;

  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final createFileW =
      kernel32.lookupFunction<_CreateFileWNative, _CreateFileWDart>('CreateFileW');
  final deviceIoControl =
      kernel32.lookupFunction<_DeviceIoControlNative, _DeviceIoControlDart>('DeviceIoControl');
  final setFilePointerEx =
      kernel32.lookupFunction<_SetFilePointerExNative, _SetFilePointerExDart>('SetFilePointerEx');
  final readFile =
      kernel32.lookupFunction<_ReadFileNative, _ReadFileDart>('ReadFile');
  final closeHandle =
      kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');

  final volPath = r'\\.\' + req.driveRoot.substring(0, 2);
  final volPathPtr = volPath.toNativeUtf16();
  int hVol = _invalidHandleValue;

  try {
    hVol = createFileW(
      volPathPtr,
      _genericRead,
      _fileShareRead | _fileShareWrite,
      nullptr,
      _openExisting,
      _fileFlagBackupSemantics,
      0,
    );
  } finally {
    calloc.free(volPathPtr);
  }

  if (hVol == _invalidHandleValue || hVol == 0) {
    return null;
  }

  final volDataBuf = calloc<Uint8>(96);
  final bytesReturned = calloc<Uint32>(1);

  try {
    final ok = deviceIoControl(
      hVol,
      _fsctlGetNtfsVolumeData,
      nullptr,
      0,
      volDataBuf.cast<Void>(),
      96,
      bytesReturned,
      nullptr,
    );
    if (ok == 0 || bytesReturned.value < 80) {
      return null;
    }

    final vd = ByteData.sublistView(volDataBuf.asTypedList(96));
    final bytesPerSector = vd.getUint32(40, Endian.little);
    final bytesPerCluster = vd.getUint32(44, Endian.little);
    final bytesPerRecord = vd.getUint32(48, Endian.little);
    final mftValidDataLength = vd.getInt64(56, Endian.little);
    final mftStartLcn = vd.getInt64(64, Endian.little);

    if (bytesPerRecord < 512 ||
        bytesPerRecord > 4096 ||
        bytesPerCluster <= 0 ||
        mftValidDataLength <= 0) {
      return null;
    }

    req.sendPort.send(DiskScanProgress(
      stage: 'Reading NTFS Master File Table...',
      progress: 0.02,
      filesScanned: 0,
      bytesScanned: 0,
      elapsed: sw.elapsed,
    ));

    // Read MFT Record #0 ($MFT itself) to extract all fragmented $MFT data runs
    final rec0Buf = calloc<Uint8>(bytesPerRecord);
    final bytesReadPtr = calloc<Uint32>(1);
    List<_DataRun> mftRuns = [];
    try {
      final startByte = mftStartLcn * bytesPerCluster;
      if (setFilePointerEx(hVol, startByte, nullptr, _fileBegin) != 0 &&
          readFile(hVol, rec0Buf, bytesPerRecord, bytesReadPtr, nullptr) != 0 &&
          bytesReadPtr.value == bytesPerRecord) {
        final rec0Bytes = Uint8List.fromList(rec0Buf.asTypedList(bytesPerRecord));
        if (rec0Bytes[0] == 0x46 &&
            rec0Bytes[1] == 0x49 &&
            rec0Bytes[2] == 0x4C &&
            rec0Bytes[3] == 0x45) {
          _applyUsaFixup(rec0Bytes, 0, bytesPerRecord, bytesPerSector);
          final bd0 = ByteData.sublistView(rec0Bytes);
          int attrOff = bd0.getUint16(20, Endian.little);
          while (attrOff + 16 <= bytesPerRecord) {
            final attrType = bd0.getUint32(attrOff, Endian.little);
            if (attrType == 0xFFFFFFFF || attrType == 0) break;
            final attrLen = bd0.getUint32(attrOff + 4, Endian.little);
            if (attrLen < 16 || attrOff + attrLen > bytesPerRecord) break;
            if (attrType == 0x80 && rec0Bytes[attrOff + 8] == 1 && rec0Bytes[attrOff + 9] == 0) {
              final runOff = bd0.getUint16(attrOff + 32, Endian.little);
              mftRuns = _parseNtfsDataRuns(rec0Bytes, attrOff + runOff, attrOff + attrLen);
              break;
            }
            attrOff += attrLen;
          }
        }
      }
    } finally {
      calloc.free(rec0Buf);
    }

    if (mftRuns.isEmpty) {
      // Fallback to single contiguous run if record #0 had attribute list
      final totalClusters = (mftValidDataLength + bytesPerCluster - 1) ~/ bytesPerCluster;
      mftRuns = [_DataRun(mftStartLcn, totalClusters)];
    }

    // Stream all MFT runs in 4 MB aligned chunks
    final chunkSize = (4 * 1024 * 1024 ~/ bytesPerRecord) * bytesPerRecord;
    final chunkPtr = calloc<Uint8>(chunkSize);

    // Pre-size builders based on estimated record count
    final estRecords = (mftValidDataLength ~/ bytesPerRecord).clamp(1024, 4000000);
    final idsList = <int>[];
    final parentsList = <int>[];
    final namesList = <String>[];
    final isDirsList = <int>[];
    final sizesList = <int>[];
    final allocList = <int>[];
    final modList = <int>[];
    final attrList = <int>[];

    // Track extension-record $DATA sizes keyed by base FRN
    final extExtraSize = <int, int>{};
    final extExtraAlloc = <int, int>{};

    int totalMftBytesRead = 0;
    int recordIndex = 0;
    int totalFileBytes = 0;
    int lastProgressBytes = 0;

    try {
      for (final run in mftRuns) {
        if (totalMftBytesRead >= mftValidDataLength) break;
        final runBytes = run.clusterCount * bytesPerCluster;
        if (run.lcn < 0) {
          // Sparse run
          final skip = min(runBytes, mftValidDataLength - totalMftBytesRead);
          totalMftBytesRead += skip;
          recordIndex += skip ~/ bytesPerRecord;
          continue;
        }

        int runOffset = 0;
        final runDiskStart = run.lcn * bytesPerCluster;
        if (setFilePointerEx(hVol, runDiskStart, nullptr, _fileBegin) == 0) {
          break;
        }

        while (runOffset < runBytes && totalMftBytesRead < mftValidDataLength) {
          final remainingRun = runBytes - runOffset;
          final remainingMft = mftValidDataLength - totalMftBytesRead;
          int toRead = min(chunkSize, min(remainingRun, remainingMft));
          // Align to sector/record boundary
          toRead = (toRead ~/ bytesPerRecord) * bytesPerRecord;
          if (toRead <= 0) break;

          if (readFile(hVol, chunkPtr, toRead, bytesReadPtr, nullptr) == 0) {
            break;
          }
          final actuallyRead = bytesReadPtr.value;
          if (actuallyRead < bytesPerRecord) break;

          final buf = chunkPtr.asTypedList(actuallyRead);
          final recCount = actuallyRead ~/ bytesPerRecord;

          for (int r = 0; r < recCount; r++) {
            final frn = recordIndex++;
            final off = r * bytesPerRecord;

            // Check 'FILE' signature
            if (buf[off] != 0x46 ||
                buf[off + 1] != 0x49 ||
                buf[off + 2] != 0x4C ||
                buf[off + 3] != 0x45) {
              continue;
            }

            final flags = buf[off + 22] | (buf[off + 23] << 8);
            if ((flags & 0x01) == 0) continue; // Not in use

            if (!_applyUsaFixup(buf, off, bytesPerRecord, bytesPerSector)) {
              continue;
            }

            final bd = ByteData.sublistView(buf, off, off + bytesPerRecord);
            final baseRef = bd.getUint64(32, Endian.little) & 0x0000FFFFFFFFFFFF;
            final isDir = (flags & 0x02) != 0;

            int attrOff = bd.getUint16(20, Endian.little);
            int parentFrn = -1;
            String bestName = '';
            int bestNamespace = -1; // prefer 1 (Win32) or 3 (Win32&DOS) over 2 (DOS)
            int fileSize = 0;
            int allocSize = 0;
            int modMs = 0;
            int dosAttrs = 0;

            while (attrOff + 16 <= bytesPerRecord) {
              final attrType = bd.getUint32(attrOff, Endian.little);
              if (attrType == 0xFFFFFFFF || attrType == 0) break;
              final attrLen = bd.getUint32(attrOff + 4, Endian.little);
              if (attrLen < 16 || attrOff + attrLen > bytesPerRecord) break;

              final nonResident = buf[off + attrOff + 8];
              final nameLen = buf[off + attrOff + 9];

              if (attrType == 0x10 && nonResident == 0) {
                // $STANDARD_INFORMATION
                final contentOff = bd.getUint16(attrOff + 20, Endian.little);
                final cPos = attrOff + contentOff;
                if (cPos + 36 <= bytesPerRecord) {
                  final modFt = bd.getInt64(cPos + 8, Endian.little);
                  modMs = _fileTimeToEpochMs(modFt);
                  dosAttrs = bd.getUint32(cPos + 32, Endian.little);
                }
              } else if (attrType == 0x30 && nonResident == 0 && baseRef == 0) {
                // $FILE_NAME
                final contentOff = bd.getUint16(attrOff + 20, Endian.little);
                final cPos = attrOff + contentOff;
                if (cPos + 66 <= bytesPerRecord) {
                  final ns = buf[off + cPos + 65];
                  final fnLen = buf[off + cPos + 64];
                  final shouldTake = bestName.isEmpty ||
                      (bestNamespace == 2 && ns != 2) ||
                      (ns == 1 || ns == 3);
                  if (shouldTake && cPos + 66 + fnLen * 2 <= bytesPerRecord) {
                    parentFrn = bd.getUint64(cPos, Endian.little) & 0x0000FFFFFFFFFFFF;
                    bestNamespace = ns;
                    final units = Uint16List(fnLen);
                    for (int k = 0; k < fnLen; k++) {
                      units[k] = bd.getUint16(cPos + 66 + k * 2, Endian.little);
                    }
                    bestName = String.fromCharCodes(units);
                    if (modMs == 0) {
                      modMs = _fileTimeToEpochMs(bd.getInt64(cPos + 16, Endian.little));
                    }
                  }
                }
              } else if (attrType == 0x80 && nameLen == 0) {
                // Unnamed $DATA stream
                if (nonResident == 0) {
                  final contentLen = bd.getUint32(attrOff + 16, Endian.little);
                  fileSize += contentLen;
                } else if (attrOff + 56 <= bytesPerRecord) {
                  final lowestVcn = bd.getInt64(attrOff + 16, Endian.little);
                  if (lowestVcn == 0) {
                    final aSize = bd.getInt64(attrOff + 40, Endian.little);
                    final rSize = bd.getInt64(attrOff + 48, Endian.little);
                    if (rSize > 0) fileSize += rSize;
                    if (aSize > 0) allocSize += aSize;
                  }
                }
              }

              attrOff += attrLen;
            }

            if (baseRef != 0) {
              // Extension record: accumulate any unnamed $DATA onto base FRN
              if (fileSize > 0) {
                extExtraSize[baseRef] = (extExtraSize[baseRef] ?? 0) + fileSize;
              }
              if (allocSize > 0) {
                extExtraAlloc[baseRef] = (extExtraAlloc[baseRef] ?? 0) + allocSize;
              }
              continue;
            }

            // Skip internal NTFS metadata records (0..15) except root (5)
            if (frn < 16 && frn != 5) continue;
            if (frn != 5 && (bestName.isEmpty || parentFrn < 0)) continue;

            idsList.add(frn);
            parentsList.add(parentFrn);
            namesList.add(bestName);
            isDirsList.add(isDir ? 1 : 0);
            sizesList.add(fileSize);
            allocList.add(allocSize);
            modList.add(modMs);
            attrList.add(dosAttrs);
            if (!isDir) totalFileBytes += fileSize;
          }

          runOffset += actuallyRead;
          totalMftBytesRead += actuallyRead;

          if (totalMftBytesRead - lastProgressBytes >= 8 * 1024 * 1024) {
            lastProgressBytes = totalMftBytesRead;
            req.sendPort.send(DiskScanProgress(
              stage: 'Reading NTFS MFT...',
              progress: (totalMftBytesRead / mftValidDataLength).clamp(0.02, 0.92),
              filesScanned: idsList.length,
              bytesScanned: totalFileBytes,
              elapsed: sw.elapsed,
            ));
          }
        }
      }

      // Merge any extension record sizes back into base records
      if (extExtraSize.isNotEmpty || extExtraAlloc.isNotEmpty) {
        for (int i = 0; i < idsList.length; i++) {
          final id = idsList[i];
          final extraS = extExtraSize[id];
          if (extraS != null) sizesList[i] += extraS;
          final extraA = extExtraAlloc[id];
          if (extraA != null) allocList[i] += extraA;
        }
      }

      req.sendPort.send(DiskScanProgress(
        stage: 'Building directory tree...',
        progress: 0.96,
        filesScanned: idsList.length,
        bytesScanned: totalFileBytes,
        elapsed: sw.elapsed,
      ));

      final n = idsList.length;
      if (n == 0 || estRecords < 0) return null;

      return _PackedScanPayload(
        driveRoot: req.driveRoot,
        scanMethod: 'NTFS MFT',
        durationMs: sw.elapsedMilliseconds,
        totalCapacityBytes: req.totalCapacityBytes,
        freeBytes: req.freeBytes,
        rootId: 5,
        ids: Int64List.fromList(idsList),
        parentIds: Int64List.fromList(parentsList),
        names: namesList,
        isDirs: Uint8List.fromList(isDirsList),
        sizes: Int64List.fromList(sizesList),
        allocateds: Int64List.fromList(allocList),
        modifiedMs: Int64List.fromList(modList),
        attributes: Uint32List.fromList(attrList),
      );
    } finally {
      calloc.free(chunkPtr);
      calloc.free(bytesReadPtr);
    }
  } finally {
    calloc.free(volDataBuf);
    calloc.free(bytesReturned);
    closeHandle(hVol);
  }
}

/// Fast Win32 `FindFirstFileExW` (`FIND_FIRST_EX_LARGE_FETCH`) directory walk
/// fallback when NTFS MFT direct access is unavailable (non-Admin or non-NTFS).
_PackedScanPayload _fastDirectoryWalkScan(_ScanRequest req, Stopwatch sw) {
  final kernel32 = DynamicLibrary.open('kernel32.dll');
  final findFirstExW = kernel32.lookupFunction<_FindFirstFileExWNative, _FindFirstFileExWDart>(
    'FindFirstFileExW',
  );
  final findNextW = kernel32.lookupFunction<_FindNextFileWNative, _FindNextFileWDart>(
    'FindNextFileW',
  );
  final findClose = kernel32.lookupFunction<_FindCloseNative, _FindCloseDart>('FindClose');

  // WIN32_FIND_DATAW is 592 bytes
  final findData = calloc<Uint8>(592);
  final findBd = ByteData.sublistView(findData.asTypedList(592));

  final idsList = <int>[];
  final parentsList = <int>[];
  final namesList = <String>[];
  final isDirsList = <int>[];
  final sizesList = <int>[];
  final allocList = <int>[];
  final modList = <int>[];
  final attrList = <int>[];

  int nextId = 1;
  int totalBytes = 0;
  int lastProgressAt = 0;

  final rootClean = req.driveRoot.endsWith(r'\')
      ? req.driveRoot.substring(0, req.driveRoot.length - 1)
      : req.driveRoot;

  final dirStack = <(int, String)>[(0, rootClean)];
  const int findExInfoBasic = 1;
  const int findExSearchNameMatch = 0;
  const int findFirstExLargeFetch = 2;
  const int attrDir = 0x10;
  const int attrReparsePoint = 0x400;

  try {
    while (dirStack.isNotEmpty) {
      final (parentId, dirPath) = dirStack.removeLast();
      final pattern = '$dirPath\\*';
      final patternPtr = pattern.toNativeUtf16();
      int hFind = _invalidHandleValue;
      try {
        hFind = findFirstExW(
          patternPtr,
          findExInfoBasic,
          findData.cast<Void>(),
          findExSearchNameMatch,
          nullptr,
          findFirstExLargeFetch,
        );
      } finally {
        calloc.free(patternPtr);
      }

      if (hFind == _invalidHandleValue || hFind == 0) continue;

      try {
        while (true) {
          final attrs = findBd.getUint32(0, Endian.little);
          final modLow = findBd.getUint32(20, Endian.little);
          final modHigh = findBd.getUint32(24, Endian.little);
          final sizeHigh = findBd.getUint32(28, Endian.little);
          final sizeLow = findBd.getUint32(32, Endian.little);

          // cFileName starts at offset 44 (UTF-16LE null-terminated)
          final units = <int>[];
          for (int off = 44; off < 564; off += 2) {
            final u = findBd.getUint16(off, Endian.little);
            if (u == 0) break;
            units.add(u);
          }
          final name = String.fromCharCodes(units);

          if (name != '.' && name != '..' && name.isNotEmpty) {
            final isDir = (attrs & attrDir) != 0;
            final isReparse = (attrs & attrReparsePoint) != 0;
            final id = nextId++;
            final size = isDir ? 0 : ((sizeHigh << 32) | sizeLow);
            final alloc = isDir ? 0 : ((size + 4095) & ~4095);
            final ft = (modHigh << 32) | modLow;

            idsList.add(id);
            parentsList.add(parentId);
            namesList.add(name);
            isDirsList.add(isDir ? 1 : 0);
            sizesList.add(size);
            allocList.add(alloc);
            modList.add(_fileTimeToEpochMs(ft));
            attrList.add(attrs);

            if (isDir && !isReparse) {
              dirStack.add((id, '$dirPath\\$name'));
            } else if (!isDir) {
              totalBytes += size;
            }
          }

          if (findNextW(hFind, findData.cast<Void>()) == 0) break;
        }
      } finally {
        findClose(hFind);
      }

      if (idsList.length - lastProgressAt >= 4000) {
        lastProgressAt = idsList.length;
        req.sendPort.send(DiskScanProgress(
          stage: 'Scanning folders...',
          progress: -1,
          filesScanned: idsList.length,
          bytesScanned: totalBytes,
          elapsed: sw.elapsed,
        ));
      }
    }
  } finally {
    calloc.free(findData);
  }

  return _PackedScanPayload(
    driveRoot: req.driveRoot,
    scanMethod: 'Fast Directory Walk',
    durationMs: sw.elapsedMilliseconds,
    totalCapacityBytes: req.totalCapacityBytes,
    freeBytes: req.freeBytes,
    rootId: 0,
    ids: Int64List.fromList(idsList),
    parentIds: Int64List.fromList(parentsList),
    names: namesList,
    isDirs: Uint8List.fromList(isDirsList),
    sizes: Int64List.fromList(sizesList),
    allocateds: Int64List.fromList(allocList),
    modifiedMs: Int64List.fromList(modList),
    attributes: Uint32List.fromList(attrList),
  );
}
