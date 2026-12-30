import 'dart:io';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taskman_ultimate/providers/taskman_provider.dart';
import 'package:taskman_ultimate/services/process_metadata_service.dart';
import 'package:taskman_ultimate/widgets/resizable_table.dart';

void main() {
  group('ProcessMetadataService', () {
    test('maps well-known Windows system/kernel PIDs', () {
      expect(ProcessMetadataService.wellKnownSystemName(0), 'System Idle Process');
      expect(ProcessMetadataService.wellKnownSystemName(4), 'System');
      expect(ProcessMetadataService.wellKnownSystemName(12345), isNull);
    });

    test('formats restricted fallback names clearly without generic Process <PID>', () {
      expect(
        ProcessMetadataService.formatRestrictedFallbackName(3484, accessDenied: true),
        'Protected Process (PID 3484)',
      );
      expect(
        ProcessMetadataService.formatRestrictedFallbackName(3484, accessDenied: false),
        'System Process (PID 3484)',
      );
    });

    test('classifies process types accurately', () {
      expect(
        ProcessMetadataService.classifyProcessType(
          pid: 4,
          name: 'System',
          fullPath: '',
          isProtected: true,
          hostedServices: const [],
        ),
        'System / Kernel',
      );
      expect(
        ProcessMetadataService.classifyProcessType(
          pid: 100,
          name: 'Registry',
          fullPath: '',
          isProtected: true,
          hostedServices: const [],
        ),
        'System / Kernel',
      );
      expect(
        ProcessMetadataService.classifyProcessType(
          pid: 900,
          name: 'svchost.exe',
          fullPath: r'C:\Windows\System32\svchost.exe',
          isProtected: false,
          hostedServices: const ['EventLog (Windows Event Log)'],
        ),
        'Service',
      );
      expect(
        ProcessMetadataService.classifyProcessType(
          pid: 1400,
          name: 'CalculatorApp.exe',
          fullPath: r'C:\Program Files\WindowsApps\Microsoft.WindowsCalculator\CalculatorApp.exe',
          isProtected: false,
          hostedServices: const [],
        ),
        'UWP',
      );
      expect(
        ProcessMetadataService.classifyProcessType(
          pid: 3484,
          name: 'Protected Process (PID 3484)',
          fullPath: '',
          isProtected: true,
          hostedServices: const [],
        ),
        'Protected',
      );
      expect(
        ProcessMetadataService.classifyProcessType(
          pid: 4200,
          name: 'chrome.exe',
          fullPath: r'C:\Program Files\Google\Chrome\Application\chrome.exe',
          isProtected: false,
          hostedServices: const [],
        ),
        'User',
      );
    });
  });

  group('Column width persistence in TaskManProvider', () {
    late TaskManProvider provider;

    setUp(() {
      final file = File('taskman_settings.json');
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } catch (_) {}
      }
      provider = TaskManProvider();
    });

    tearDown(() {
      provider.dispose();
    });

    test('returns default width, clamps resized values, and resets cleanly', () {
      expect(
        provider.getColumnWidth('processes', 'powerTrend', 138.0, minWidth: 114.0),
        138.0,
      );

      // Update within bounds
      provider.setColumnWidth('processes', 'powerTrend', 210.0, minWidth: 114.0);
      expect(
        provider.getColumnWidth('processes', 'powerTrend', 138.0, minWidth: 114.0),
        210.0,
      );

      // Clamp below minimum
      provider.setColumnWidth('processes', 'powerTrend', 20.0, minWidth: 114.0);
      expect(
        provider.getColumnWidth('processes', 'powerTrend', 138.0, minWidth: 114.0),
        114.0,
      );

      // Reset to default
      provider.resetColumnWidth('processes', 'powerTrend');
      expect(
        provider.getColumnWidth('processes', 'powerTrend', 138.0, minWidth: 114.0),
        138.0,
      );
    });
  });

  group('ResizableHeaderCell & ResizableTableViewport widget', () {
    testWidgets('0px slop drag tracks 1:1 across scroll threshold without firing onSort and double-click resets', (tester) async {
      double width = 120.0;
      int sortClicks = 0;
      int resets = 0;

      await tester.pumpWidget(
        FluentApp(
          home: Center(
            child: SizedBox(
              width: 140,
              height: 120,
              child: StatefulBuilder(
                builder: (context, setState) => ResizableTableViewport(
                  contentWidth: width + 20,
                  header: Row(
                    children: [
                      ResizableHeaderCell(
                        width: width,
                        minWidth: 80.0,
                        maxWidth: 400.0,
                        dividerColor: const Color(0xFF444444),
                        highlightColor: const Color(0xFF38BDF8),
                        onTap: () => sortClicks++,
                        onResize: (next) => setState(() => width = next),
                        onDoubleClickResize: () => setState(() {
                          resets++;
                          width = 120.0;
                        }),
                        child: const Text('Power usage trend'),
                      ),
                    ],
                  ),
                  body: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Power usage trend'), findsOneWidget);

      // Tap center of header -> triggers sort
      await tester.tap(find.text('Power usage trend'));
      await tester.pump();
      expect(sortClicks, 1);

      // Small 5px drag on right-edge handle -> immediate 1:1 resize (0px slop)
      final cellRect = tester.getRect(find.byType(ResizableHeaderCell));
      final handlePoint = Offset(cellRect.right - 3, cellRect.center.dy);
      final gesture = await tester.startGesture(handlePoint);
      await gesture.moveBy(const Offset(5, 0));
      await tester.pump();
      expect(width, closeTo(125.0, 0.5));

      // Continue same drag by +45px (crosses 140px viewport width into horizontal scroll!)
      await gesture.moveBy(const Offset(45, 0));
      await tester.pump();
      expect(width, closeTo(170.0, 0.5));

      // Shrink back inside viewport so handle is visible for double-click reset
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      expect(width, closeTo(110.0, 0.5));
      expect(sortClicks, 1);

      // Double-click the right-edge resize handle -> triggers reset
      final updatedRect = tester.getRect(find.byType(ResizableHeaderCell));
      final updatedHandle = Offset(updatedRect.right - 3, updatedRect.center.dy);
      await tester.tapAt(updatedHandle);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(updatedHandle);
      await tester.pump();

      expect(resets, 1);
      expect(width, 120.0);
      expect(sortClicks, 1);
    });
  });
}
