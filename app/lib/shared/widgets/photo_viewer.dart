import 'dart:io';

import 'package:class2data/data/files/photo_gallery_saver.dart';
import 'package:flutter/material.dart';

class PhotoViewerDialog {
  static Future<void> show(
    BuildContext context, {
    required List<String> imagePaths,
    List<String>? labels,
    int initialIndex = 0,
    PhotoGallerySaver? gallerySaver,
  }) {
    if (imagePaths.isEmpty) return Future.value();
    final safeInitialIndex = initialIndex.clamp(0, imagePaths.length - 1);

    return showGeneralDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      barrierLabel: '照片查看器',
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, animation, secondaryAnimation) =>
          _PhotoViewerContent(
            imagePaths: imagePaths,
            labels: labels,
            initialIndex: safeInitialIndex,
            gallerySaver: gallerySaver ?? PhotoGallerySaver(),
          ),
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return FadeTransition(opacity: animation, child: child);
      },
    );
  }
}

class _PhotoViewerContent extends StatefulWidget {
  final List<String> imagePaths;
  final List<String>? labels;
  final int initialIndex;
  final PhotoGallerySaver gallerySaver;

  const _PhotoViewerContent({
    required this.imagePaths,
    this.labels,
    required this.initialIndex,
    required this.gallerySaver,
  });

  @override
  State<_PhotoViewerContent> createState() => _PhotoViewerContentState();
}

class _PhotoViewerContentState extends State<_PhotoViewerContent> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  late final PageController _pageController;
  late int _currentIndex;
  bool _isZoomed = false;
  bool _showControls = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  String? get _currentLabel {
    final labels = widget.labels;
    if (labels == null || _currentIndex >= labels.length) return null;
    final label = labels[_currentIndex].trim();
    return label.isEmpty ? null : label;
  }

  Future<void> _saveCurrentPhoto() async {
    if (_isSaving) return;
    final currentPath = widget.imagePaths[_currentIndex];
    setState(() => _isSaving = true);

    try {
      await widget.gallerySaver.saveImageCopy(currentPath);
      if (!mounted) return;
      _showFeedback('已保存副本到系统相册');
    } on PhotoGallerySaveException catch (e) {
      if (!mounted) return;
      if (e.code == PhotoGallerySaveErrorCode.cancelled) return;
      _showFeedback(e.message, isError: true);
    } catch (e) {
      if (!mounted) return;
      _showFeedback('保存失败: $e', isError: true);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  void _showFeedback(String message, {bool isError = false}) {
    final messenger = _messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: isError ? Colors.red.shade700 : null,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 84),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.imagePaths.length;
    final currentLabel = _currentLabel;

    return ScaffoldMessenger(
      key: _messengerKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // 全屏照片区域：InteractiveViewer 占满整个屏幕，放大时不再被照片原始尺寸裁切
            PageView.builder(
              controller: _pageController,
              physics: _isZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const BouncingScrollPhysics(),
              itemCount: total,
              onPageChanged: (i) {
                setState(() {
                  _currentIndex = i;
                  _isZoomed = false;
                });
              },
              itemBuilder: (context, index) {
                return _ZoomablePhotoPage(
                  key: ValueKey('photo_${index}_${widget.imagePaths[index]}'),
                  imagePath: widget.imagePaths[index],
                  onTap: () => setState(() => _showControls = !_showControls),
                  onZoomChanged: (zoomed) {
                    if (index == _currentIndex && _isZoomed != zoomed) {
                      setState(() => _isZoomed = zoomed);
                    }
                  },
                );
              },
            ),

            // 顶部悬浮栏：页码 + 关闭
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xB3000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 4),
                            Text(
                              '${_currentIndex + 1} / $total',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: '关闭',
                              icon: const Icon(
                                Icons.close,
                                color: Colors.white,
                              ),
                              onPressed: () => Navigator.of(context).pop(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 底部悬浮栏：照片来源标签 + 保存到相册
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: !_showControls,
                child: AnimatedOpacity(
                  opacity: _showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Color(0xCC000000), Color(0x00000000)],
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                        child: Row(
                          children: [
                            if (currentLabel != null)
                              Expanded(
                                child: Text(
                                  currentLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13,
                                  ),
                                ),
                              )
                            else
                              const Spacer(),
                            const SizedBox(width: 12),
                            _SaveToGalleryButton(
                              isSaving: _isSaving,
                              onPressed: _saveCurrentPhoto,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaveToGalleryButton extends StatelessWidget {
  final bool isSaving;
  final VoidCallback onPressed;

  const _SaveToGalleryButton({required this.isSaving, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x991F1F1F),
      shape: StadiumBorder(
        side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isSaving ? null : onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isSaving)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else
                const Icon(
                  Icons.download_rounded,
                  size: 18,
                  color: Colors.white,
                ),
              const SizedBox(width: 6),
              Text(
                isSaving ? '保存中...' : '保存到相册',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ZoomablePhotoPage extends StatefulWidget {
  final String imagePath;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomablePhotoPage({
    super.key,
    required this.imagePath,
    required this.onTap,
    required this.onZoomChanged,
  });

  @override
  State<_ZoomablePhotoPage> createState() => _ZoomablePhotoPageState();
}

class _ZoomablePhotoPageState extends State<_ZoomablePhotoPage>
    with SingleTickerProviderStateMixin {
  static const double _minScale = 1.0;
  static const double _maxScale = 5.0;
  static const double _doubleTapScale = 2.5;

  late final TransformationController _transformationController;
  late final AnimationController _animationController;
  Animation<Matrix4>? _matrixAnimation;
  Offset? _doubleTapPosition;
  Size _viewportSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _transformationController = TransformationController()
      ..addListener(_handleTransformChanged);
    _animationController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          final animation = _matrixAnimation;
          if (animation != null) {
            _transformationController.value = animation.value;
          }
        });
  }

  @override
  void dispose() {
    _animationController.dispose();
    _transformationController
      ..removeListener(_handleTransformChanged)
      ..dispose();
    super.dispose();
  }

  void _handleTransformChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    widget.onZoomChanged(scale > 1.01);
  }

  void _handleDoubleTap() {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final Matrix4 targetMatrix;

    if (currentScale > 1.05) {
      targetMatrix = Matrix4.identity();
    } else {
      final tapPos =
          _doubleTapPosition ??
          Offset(_viewportSize.width / 2, _viewportSize.height / 2);
      final rawDx = -tapPos.dx * (_doubleTapScale - 1);
      final rawDy = -tapPos.dy * (_doubleTapScale - 1);
      final minDx = -_viewportSize.width * (_doubleTapScale - 1);
      final minDy = -_viewportSize.height * (_doubleTapScale - 1);
      final clampedDx = rawDx.clamp(minDx, 0.0);
      final clampedDy = rawDy.clamp(minDy, 0.0);

      targetMatrix = Matrix4.diagonal3Values(
        _doubleTapScale,
        _doubleTapScale,
        1.0,
      )..setTranslationRaw(clampedDx, clampedDy, 0.0);
    }

    _matrixAnimation =
        Matrix4Tween(
          begin: _transformationController.value,
          end: targetMatrix,
        ).animate(
          CurvedAnimation(
            parent: _animationController,
            curve: Curves.easeOutCubic,
          ),
        );
    _animationController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportSize = Size(constraints.maxWidth, constraints.maxHeight);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTapDown: (details) =>
              _doubleTapPosition = details.localPosition,
          onDoubleTap: _handleDoubleTap,
          child: InteractiveViewer(
            transformationController: _transformationController,
            minScale: _minScale,
            maxScale: _maxScale,
            clipBehavior: Clip.none,
            child: SizedBox(
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              child: Image.file(
                File(widget.imagePath),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.broken_image, color: Colors.white38, size: 48),
                      SizedBox(height: 8),
                      Text(
                        '照片文件找不到了',
                        style: TextStyle(color: Colors.white54, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
