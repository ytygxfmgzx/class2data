import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// 保存照片到系统相册的错误类型。
enum PhotoGallerySaveErrorCode {
  fileNotFound,
  permissionDenied,
  cancelled,
  unsupportedPlatform,
  saveFailed,
}

/// 保存照片到系统相册异常。
class PhotoGallerySaveException implements Exception {
  final PhotoGallerySaveErrorCode code;
  final String message;

  const PhotoGallerySaveException(this.code, this.message);

  @override
  String toString() => message;
}

/// 将 App 私有目录中的照片复制一份导出到系统相册（不修改或删除原图）。
class PhotoGallerySaver {
  static const _channel = MethodChannel(
    'com.class2data.class2data/photo_gallery',
  );

  /// 复制 [sourcePath] 指向的照片到系统相册。
  ///
  /// - Android：通过 MediaStore 写入 `Pictures/课小记`（Android 10+ 无需存储权限）
  /// - iOS：通过 PHPhotoLibrary 申请仅添加权限并写入系统“照片”
  /// - 桌面端：弹出系统另存为对话框，将副本复制到用户选择的路径
  Future<void> saveImageCopy(String sourcePath) async {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      throw const PhotoGallerySaveException(
        PhotoGallerySaveErrorCode.fileNotFound,
        '照片文件不存在，无法保存',
      );
    }

    final exportName = buildExportFileName(sourcePath);

    if (Platform.isAndroid || Platform.isIOS) {
      try {
        await _channel.invokeMethod<void>('saveImageToGallery', {
          'sourceFilePath': sourcePath,
          'fileName': exportName,
        });
        return;
      } on PlatformException catch (e) {
        throw _mapPlatformException(e);
      }
    }

    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      final targetPath = await FilePicker.platform.saveFile(
        dialogTitle: '保存照片副本',
        fileName: exportName,
      );
      if (targetPath == null || targetPath.isEmpty) {
        throw const PhotoGallerySaveException(
          PhotoGallerySaveErrorCode.cancelled,
          '已取消保存',
        );
      }
      await sourceFile.copy(targetPath);
      return;
    }

    throw const PhotoGallerySaveException(
      PhotoGallerySaveErrorCode.unsupportedPlatform,
      '当前平台暂不支持保存到相册',
    );
  }

  /// 生成可读且不易冲突的导出文件名，保留原始图片扩展名。
  static String buildExportFileName(String sourcePath, {DateTime? now}) {
    final ext = p.extension(sourcePath).toLowerCase();
    final safeExt = _allowedExtensions.contains(ext) ? ext : '.jpg';
    final t = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    String three(int v) => v.toString().padLeft(3, '0');
    final stamp =
        '${t.year}${two(t.month)}${two(t.day)}_'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}_${three(t.millisecond)}';
    return 'kexiaoji_$stamp$safeExt';
  }

  static const _allowedExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.heic',
    '.heif',
  };

  static PhotoGallerySaveException _mapPlatformException(PlatformException e) {
    switch (e.code) {
      case 'FILE_NOT_FOUND':
        return PhotoGallerySaveException(
          PhotoGallerySaveErrorCode.fileNotFound,
          e.message ?? '照片文件不存在，无法保存',
        );
      case 'PERMISSION_DENIED':
        return PhotoGallerySaveException(
          PhotoGallerySaveErrorCode.permissionDenied,
          e.message ?? '未获得相册写入权限，请在系统设置中开启',
        );
      default:
        return PhotoGallerySaveException(
          PhotoGallerySaveErrorCode.saveFailed,
          e.message ?? '保存到相册失败',
        );
    }
  }
}
