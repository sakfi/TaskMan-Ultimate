import 'package:flutter_test/flutter_test.dart';
import 'package:taskman_ultimate/services/app_updater_service.dart';
import 'package:taskman_ultimate/services/argus_process_service.dart';
import 'package:taskman_ultimate/services/system_telemetry_service.dart';

void main() {
  group('ArgusProcessService', () {
    test('detectMemoryLeak flags sustained monotonic growth >= 64 MB', () {
      final steady = List.generate(15, (i) => 120.0 + (i % 2) * 1.0);
      expect(ArgusProcessService.detectMemoryLeak(steady), isFalse);

      final leaking = List.generate(15, (i) => 100.0 + i * 8.0); // +112 MB monotonic
      expect(ArgusProcessService.detectMemoryLeak(leaking), isTrue);

      final tooShort = List.generate(8, (i) => 100.0 + i * 20.0);
      expect(ArgusProcessService.detectMemoryLeak(tooShort), isFalse);
    });

    test('ProcessRule serializes and formats priority/efficiency labels', () {
      const rule = ProcessRule(
        executableName: 'chrome.exe',
        priorityClass: priorityBelowNormal,
        efficiencyMode: true,
      );
      final roundTrip = ProcessRule.fromJson(rule.toJson());
      expect(roundTrip.executableName, 'chrome.exe');
      expect(roundTrip.priorityLabel, 'Below Normal');
      expect(roundTrip.efficiencyLabel, 'On');
      expect(roundTrip.enabled, isTrue);
    });

    test('suspend/resume and efficiency mode track active PIDs in test mode', () {
      final svc = ArgusProcessService.instance;
      expect(svc.suspendProcess(9999), isTrue);
      expect(svc.isSuspended(9999), isTrue);
      expect(svc.resumeProcess(9999), isTrue);
      expect(svc.isSuspended(9999), isFalse);

      expect(svc.setEfficiencyMode(9999, true), isTrue);
      expect(svc.isEfficiencyMode(9999), isTrue);
      expect(svc.setEfficiencyMode(9999, false), isTrue);
      expect(svc.isEfficiencyMode(9999), isFalse);
    });

    test('applyRulesToProcesses matches executable name case-insensitively and tracks stats', () {
      final svc = ArgusProcessService.instance;
      svc.rules.clear();
      svc.ruleStats.clear();

      svc.addOrUpdateRule(
        const ProcessRule(
          executableName: 'Chrome.EXE',
          priorityClass: priorityBelowNormal,
          efficiencyMode: true,
        ),
      );

      final appliedPids = <int>[];
      const procs = [
        ProcessInfo(
          pid: 2408,
          name: 'chrome.exe',
          fullPath: r'C:\chrome.exe',
          threadCount: 10,
          memoryBytes: 500 * 1024 * 1024,
          cpuPercent: 5.0,
        ),
      ];

      svc.applyRulesToProcesses(procs, (pid, prio) {
        appliedPids.add(pid);
        return prio == priorityBelowNormal;
      });

      expect(appliedPids, equals([2408]));
      expect(svc.isEfficiencyMode(2408), isTrue);
      expect(svc.ruleStats['chrome.exe']?.applied, 1);

      svc.removeRule('Chrome.EXE');
      expect(svc.rules, isEmpty);
    });
  });

  group('AppUpdaterService', () {
    test('compareSemVer accurately orders release tags', () {
      expect(AppUpdaterService.compareSemVer('v2.3.0', '2.2.0'), greaterThan(0));
      expect(AppUpdaterService.compareSemVer('v2.2.0', '2.2.0'), 0);
      expect(AppUpdaterService.compareSemVer('v2.1.9', '2.2.0'), lessThan(0));
      expect(AppUpdaterService.compareSemVer('v3.0.0', 'v2.9.9'), greaterThan(0));
    });

    test('parseReleaseJson extracts setup exe, portable zip, and isNewer flag', () {
      final info = AppUpdaterService.parseReleaseJson(
        {
          'tag_name': 'v2.4.0',
          'name': 'TaskMan Ultimate v2.4.0',
          'body': '• Auto-updater\n• Drag-and-drop File Lock Hunter',
          'html_url': 'https://github.com/sakfi/TaskMan-Ultimate/releases/tag/v2.4.0',
          'assets': [
            {
              'name': 'TaskMan-Ultimate-Setup-v2.4.0.exe',
              'browser_download_url': 'https://example.com/setup.exe',
            },
            {
              'name': 'TaskMan-Ultimate-Portable-v2.4.0.zip',
              'browser_download_url': 'https://example.com/portable.zip',
            },
          ],
        },
        localVersion: '2.2.0',
      );

      expect(info, isNotNull);
      expect(info!.isNewer, isTrue);
      expect(info.setupExeUrl, 'https://example.com/setup.exe');
      expect(info.portableZipUrl, 'https://example.com/portable.zip');
      expect(info.hasDownloadableAsset, isTrue);
    });
  });
}
