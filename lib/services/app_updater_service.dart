import 'dart:convert';
import 'dart:io';

/// Metadata for a GitHub Release returned by `AppUpdaterService`.
class ReleaseInfo {
  final String tagName;
  final String title;
  final String notes;
  final String htmlUrl;
  final String? setupExeUrl;
  final String? setupExeName;
  final String? portableZipUrl;
  final String? portableZipName;
  final bool isNewer;

  const ReleaseInfo({
    required this.tagName,
    required this.title,
    required this.notes,
    required this.htmlUrl,
    this.setupExeUrl,
    this.setupExeName,
    this.portableZipUrl,
    this.portableZipName,
    required this.isNewer,
  });

  bool get hasDownloadableAsset => setupExeUrl != null || portableZipUrl != null;
}

/// Checks GitHub Releases for `sakfi/TaskMan-Ultimate`, downloads the latest
/// Windows installer or portable package, and applies the update automatically.
class AppUpdaterService {
  static final AppUpdaterService instance = AppUpdaterService._internal();
  AppUpdaterService._internal();

  static const String currentVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '2.3.0',
  );
  static String get displayVersion =>
      currentVersion.startsWith('v') ? currentVersion : 'v$currentVersion';
  static const String repoOwner = 'sakfi';
  static const String repoName = 'TaskMan-Ultimate';
  static const String latestReleaseApi =
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';

  /// Compares two semantic version strings (e.g., `v2.2.0` vs `2.1.0`).
  /// Returns `> 0` if [a] is newer than [b], `0` if equal, `< 0` if older.
  static int compareSemVer(String a, String b) {
    List<int> parse(String v) {
      final cleaned = v.trim().toLowerCase().replaceFirst(RegExp(r'^v'), '').split('-').first;
      final parts = cleaned.split('.');
      return List<int>.generate(3, (i) {
        if (i >= parts.length) return 0;
        return int.tryParse(parts[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      });
    }

    final pa = parse(a);
    final pb = parse(b);
    for (int i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  /// Parses a GitHub Releases API JSON payload into a [ReleaseInfo].
  static ReleaseInfo? parseReleaseJson(Map<String, dynamic> json, {String localVersion = currentVersion}) {
    final tag = (json['tag_name'] ?? '').toString().trim();
    if (tag.isEmpty) return null;

    final title = (json['name'] ?? tag).toString().trim();
    final notes = (json['body'] ?? '').toString().trim();
    final htmlUrl = (json['html_url'] ?? 'https://github.com/$repoOwner/$repoName/releases').toString();

    String? setupUrl;
    String? setupName;
    String? portableUrl;
    String? portableName;

    final assets = json['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is! Map) continue;
        final name = (a['name'] ?? '').toString();
        final url = (a['browser_download_url'] ?? '').toString();
        final lower = name.toLowerCase();
        if (lower.endsWith('.exe') && url.isNotEmpty) {
          setupUrl ??= url;
          setupName ??= name;
        } else if (lower.endsWith('.zip') && url.isNotEmpty) {
          portableUrl ??= url;
          portableName ??= name;
        }
      }
    }

    return ReleaseInfo(
      tagName: tag,
      title: title.isEmpty ? 'TaskMan Ultimate $tag' : title,
      notes: notes,
      htmlUrl: htmlUrl,
      setupExeUrl: setupUrl,
      setupExeName: setupName,
      portableZipUrl: portableUrl,
      portableZipName: portableName,
      isNewer: compareSemVer(tag, localVersion) > 0,
    );
  }

  /// Fetches the latest GitHub Release metadata.
  Future<ReleaseInfo?> checkForUpdate() async {
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return const ReleaseInfo(
        tagName: 'v$currentVersion',
        title: 'TaskMan Ultimate v$currentVersion',
        notes: 'Test environment release check.',
        htmlUrl: 'https://github.com/$repoOwner/$repoName/releases',
        isNewer: false,
      );
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(latestReleaseApi));
      req.headers.set(HttpHeaders.userAgentHeader, 'TaskMan-Ultimate/$currentVersion');
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;

      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        return parseReleaseJson(decoded);
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
    return null;
  }

  /// Downloads a release asset URL to `%TEMP%` with optional progress callback (`0.0..1.0`).
  Future<File?> downloadAsset(
    String url,
    String fileName, {
    void Function(double progress)? onProgress,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, 'TaskMan-Ultimate/$currentVersion');
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) return null;

      final total = res.contentLength;
      final tempDir = Platform.environment['TEMP'] ?? Directory.systemTemp.path;
      final outFile = File('$tempDir\\$fileName');
      final sink = outFile.openWrite();
      int received = 0;

      try {
        await for (final chunk in res) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0 && onProgress != null) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      return outFile;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads and applies [release] automatically (Inno Setup installer or Portable zip),
  /// then exits the current instance so the new version can relaunch cleanly.
  Future<String?> downloadAndInstallUpdate(
    ReleaseInfo release, {
    void Function(String status, double? progress)? onStatus,
  }) async {
    if (!Platform.isWindows || Platform.environment['FLUTTER_TEST'] == 'true') {
      return 'Auto-update is only supported on Windows desktop builds.';
    }

    final exePath = Platform.resolvedExecutable;
    final exeDir = File(exePath).parent.path;
    final isInstalledCopy = exePath.toLowerCase().contains(r'\program files');

    // Prefer Inno Setup .exe when installed (or when portable zip isn't present)
    if ((isInstalledCopy || release.portableZipUrl == null) && release.setupExeUrl != null) {
      onStatus?.call('Downloading ${release.setupExeName ?? 'installer'}...', 0.0);
      final installer = await downloadAsset(
        release.setupExeUrl!,
        release.setupExeName ?? 'TaskMan-Ultimate-Setup-${release.tagName}.exe',
        onProgress: (p) => onStatus?.call('Downloading installer (${(p * 100).round()}%)...', p),
      );
      if (installer == null || !installer.existsSync()) {
        return 'Failed to download installer from GitHub.';
      }

      onStatus?.call('Launching installer and restarting...', 1.0);
      await Process.start(
        installer.path,
        ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    // Portable zip self-update flow
    if (release.portableZipUrl != null) {
      onStatus?.call('Downloading ${release.portableZipName ?? 'portable package'}...', 0.0);
      final zipFile = await downloadAsset(
        release.portableZipUrl!,
        release.portableZipName ?? 'TaskMan-Ultimate-Portable-${release.tagName}.zip',
        onProgress: (p) => onStatus?.call('Downloading update (${(p * 100).round()}%)...', p),
      );
      if (zipFile == null || !zipFile.existsSync()) {
        return 'Failed to download portable update archive from GitHub.';
      }

      onStatus?.call('Applying portable update and restarting...', 1.0);
      final tempDir = Platform.environment['TEMP'] ?? Directory.systemTemp.path;
      final scriptFile = File('$tempDir\\taskman_ultimate_updater.ps1');
      final safeZip = zipFile.path.replaceAll("'", "''");
      final safeDest = exeDir.replaceAll("'", "''");
      final safeExe = exePath.replaceAll("'", "''");

      scriptFile.writeAsStringSync('''
\$ErrorActionPreference = 'SilentlyContinue'
Wait-Process -Id $pid -Timeout 15
Start-Sleep -Milliseconds 600
Expand-Archive -LiteralPath '$safeZip' -DestinationPath '$safeDest' -Force
Remove-Item -LiteralPath '$safeZip' -Force
Start-Process -FilePath '$safeExe'
''');

      await Process.start(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', scriptFile.path],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    return 'No downloadable Windows installer or portable zip found in release ${release.tagName}.';
  }
}
