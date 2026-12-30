import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:taskman_ultimate/providers/taskman_provider.dart';
import 'package:taskman_ultimate/services/disk_scanner_service.dart';
import 'package:taskman_ultimate/views/disk_space_view.dart';
import 'package:taskman_ultimate/widgets/cushion_treemap.dart';

void main() {
  group('DiskScannerService tree aggregation & categorization', () {
    test('aggregates folder sizes, item counts, extension stats, and paths bottom-up', () {
      final result = DiskScannerService.buildFromRecordsForTest(
        driveRoot: r'C:\',
        totalCapacityBytes: 500 * 1024 * 1024 * 1024,
        freeBytes: 100 * 1024 * 1024 * 1024,
        rootId: 5,
        rawNodes: [
          DiskNode(id: 10, parentId: 5, name: 'Windows', extension: '', isDirectory: true),
          DiskNode(id: 11, parentId: 10, name: 'System32', extension: '', isDirectory: true),
          DiskNode(
            id: 12,
            parentId: 11,
            name: 'ntoskrnl.exe',
            extension: '.exe',
            isDirectory: false,
            size: 12 * 1024 * 1024,
            allocated: 12 * 1024 * 1024,
            attributes: 0x20,
          ),
          DiskNode(
            id: 13,
            parentId: 11,
            name: 'dxgkrnl.sys',
            extension: '.sys',
            isDirectory: false,
            size: 8 * 1024 * 1024,
            allocated: 8 * 1024 * 1024,
          ),
          DiskNode(id: 20, parentId: 5, name: 'Videos', extension: '', isDirectory: true),
          DiskNode(
            id: 21,
            parentId: 20,
            name: 'capture.mp4',
            extension: '.mp4',
            isDirectory: false,
            size: 80 * 1024 * 1024,
            allocated: 80 * 1024 * 1024,
          ),
        ],
      );

      expect(result.root.size, 100 * 1024 * 1024);
      expect(result.totalFiles, 3);
      expect(result.totalFolders, 3);
      // Children sorted descending by size -> Videos (80 MB) before Windows (20 MB)
      expect(result.root.children.first.name, 'Videos');
      expect(result.root.children.last.name, 'Windows');
      expect(result.root.children.last.filesCount, 2);
      expect(result.root.children.last.foldersCount, 1);
      expect(result.root.children.last.itemsCount, 3);

      // Full path reconstruction
      final kernelNode = result.nodesById[12]!;
      expect(result.fullPathOf(kernelNode), r'C:\Windows\System32\ntoskrnl.exe');
      expect(result.breadcrumbPathOf(kernelNode).map((n) => n.name).toList(), [
        r'C:\',
        'Windows',
        'System32',
        'ntoskrnl.exe',
      ]);

      // File types sorted descending by size
      expect(result.fileTypes.first.extension, '.mp4');
      expect(result.fileTypes.first.category, DiskFileCategory.media);
      expect(result.fileTypes[1].extension, '.exe');
      expect(result.fileTypes[1].category, DiskFileCategory.executable);
      expect(result.fileTypes[2].extension, '.sys');
      expect(result.fileTypes[2].category, DiskFileCategory.system);
    });

    test('computes Squarified Treemap layout with folder containment & leaf rects', () {
      final result = DiskScannerService.buildFromRecordsForTest(
        driveRoot: r'C:\',
        totalCapacityBytes: 100 * 1024 * 1024,
        freeBytes: 20 * 1024 * 1024,
        rootId: 5,
        rawNodes: [
          DiskNode(id: 10, parentId: 5, name: 'Program Files', extension: '', isDirectory: true),
          DiskNode(id: 11, parentId: 10, name: 'app.exe', extension: '.exe', isDirectory: false, size: 50 * 1024 * 1024),
          DiskNode(id: 12, parentId: 10, name: 'core.dll', extension: '.dll', isDirectory: false, size: 20 * 1024 * 1024),
          DiskNode(id: 20, parentId: 5, name: 'archive.zip', extension: '.zip', isDirectory: false, size: 10 * 1024 * 1024),
        ],
      );

      final layout = computeSquarifiedTreemap(
        root: result.root,
        bounds: const Rect.fromLTWH(0, 0, 800, 400),
      );

      expect(layout.groups.length, 1);
      expect(layout.groups.first.folder.name, 'Program Files');
      expect(layout.leaves.length, 3);
      for (final leaf in layout.leaves) {
        expect(leaf.rect.width, greaterThan(0));
        expect(leaf.rect.height, greaterThan(0));
      }
    });
  });

  group('DiskSpaceView & CushionTreemap widgets', () {
    testWidgets('DiskSpaceView renders upgraded header, drive selector, and Scan button', (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<TaskManProvider>(
          create: (_) => TaskManProvider(),
          child: const FluentApp(
            home: SizedBox(
              width: 1280,
              height: 800,
              child: DiskSpaceView(),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Disk Space Visualizer'), findsOneWidget);
      expect(find.text('Scan'), findsOneWidget);
      expect(find.text('Disk Cleanup'), findsOneWidget);

      // Unmount cleanly so TaskManProvider's polling timer is disposed before test end
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
