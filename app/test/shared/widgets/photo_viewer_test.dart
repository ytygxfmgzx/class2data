import 'dart:io';

import 'package:class2data/data/files/photo_gallery_saver.dart';
import 'package:class2data/shared/widgets/photo_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 最小合法 1x1 PNG 字节（用于测试横向/真实图片文件加载）
const _tinyPngBytes = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG header
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, // IDAT
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, // IEND
  0x42, 0x60, 0x82,
];

class _FakePhotoGallerySaver extends PhotoGallerySaver {
  final List<String> savedPaths = [];
  PhotoGallerySaveException? errorToThrow;

  @override
  Future<void> saveImageCopy(String sourcePath) async {
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    savedPaths.add(sourcePath);
  }
}

void main() {
  group('PhotoGallerySaver', () {
    test('buildExportFileName 保留合法扩展名并格式化时间戳', () {
      final name = PhotoGallerySaver.buildExportFileName(
        '/data/attachments/abc.PNG',
        now: DateTime(2026, 12, 10, 9, 5, 3, 42),
      );
      expect(name, 'kexiaoji_20261210_090503_042.png');
    });

    test('buildExportFileName 对未知扩展名回退为 .jpg', () {
      final name = PhotoGallerySaver.buildExportFileName(
        '/data/attachments/no_ext',
        now: DateTime(2026, 12, 10, 9, 5, 3, 42),
      );
      expect(name, 'kexiaoji_20261210_090503_042.jpg');
    });

    test('saveImageCopy 源文件不存在时抛出 fileNotFound', () async {
      final saver = PhotoGallerySaver();
      await expectLater(
        () => saver.saveImageCopy('non_existent_photo_12345.jpg'),
        throwsA(
          isA<PhotoGallerySaveException>().having(
            (e) => e.code,
            'code',
            PhotoGallerySaveErrorCode.fileNotFound,
          ),
        ),
      );
    });
  });

  group('PhotoViewerDialog', () {
    late Directory testDir;
    late File samplePhoto;

    setUp(() async {
      testDir = await Directory(
        '${Directory.current.path}/build/photo_viewer_test_fixture',
      ).create(recursive: true);
      samplePhoto = File('${testDir.path}/sample.png');
      await samplePhoto.writeAsBytes(_tinyPngBytes);
    });

    tearDown(() async {
      if (await testDir.exists()) {
        await testDir.delete(recursive: true);
      }
    });

    testWidgets('InteractiveViewer 铺满整个屏幕且双击可放大还原', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeSaver = _FakePhotoGallerySaver();

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => PhotoViewerDialog.show(
                  context,
                  imagePaths: [samplePhoto.path],
                  labels: const ['上课记录'],
                  gallerySaver: fakeSaver,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      // 验证 InteractiveViewer 视口撑满全屏（400x800），不再缩成图片原始范围
      final viewerFinder = find.byType(InteractiveViewer);
      expect(viewerFinder, findsOneWidget);
      final viewerRect = tester.getRect(viewerFinder);
      expect(viewerRect.width, 400);
      expect(viewerRect.height, 800);

      // 验证标签与页码展示
      expect(find.text('1 / 1'), findsOneWidget);
      expect(find.text('上课记录'), findsOneWidget);
      expect(find.text('保存到相册'), findsOneWidget);

      // 双击放大
      final viewerWidget = tester.widget<InteractiveViewer>(viewerFinder);
      final controller = viewerWidget.transformationController!;
      expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));

      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(200, 400));
      await tester.pumpAndSettle();

      expect(controller.value.getMaxScaleOnAxis(), greaterThan(2.0));

      // 再次双击还原
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(200, 400));
      await tester.pumpAndSettle();

      expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));
    });

    testWidgets('点击保存到相册会复制保存且保留原文件', (tester) async {
      final fakeSaver = _FakePhotoGallerySaver();

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => PhotoViewerDialog.show(
                  context,
                  imagePaths: [samplePhoto.path],
                  gallerySaver: fakeSaver,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存到相册'));
      await tester.pumpAndSettle();

      expect(fakeSaver.savedPaths, [samplePhoto.path]);
      expect(find.text('已保存副本到系统相册'), findsOneWidget);
      expect(samplePhoto.existsSync(), isTrue);
    });

    testWidgets('相册权限被拒时显示明确错误提示', (tester) async {
      final fakeSaver = _FakePhotoGallerySaver()
        ..errorToThrow = const PhotoGallerySaveException(
          PhotoGallerySaveErrorCode.permissionDenied,
          '未获得相册写入权限，请在系统设置中开启',
        );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => PhotoViewerDialog.show(
                  context,
                  imagePaths: [samplePhoto.path],
                  gallerySaver: fakeSaver,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存到相册'));
      await tester.pumpAndSettle();

      expect(find.text('未获得相册写入权限，请在系统设置中开启'), findsOneWidget);
    });
  });
}
