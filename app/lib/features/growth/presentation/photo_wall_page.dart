import 'dart:io';

import 'package:class2data/features/growth/providers/photo_wall_providers.dart';
import 'package:class2data/shared/widgets/photo_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class PhotoWallPage extends ConsumerWidget {
  final int childId;

  const PhotoWallPage({super.key, required this.childId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photosAsync = ref.watch(childPhotosProvider(childId));

    return Scaffold(
      appBar: AppBar(title: const Text('照片墙')),
      body: photosAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('加载失败: $e')),
        data: (photos) {
          if (photos.isEmpty) {
            return const Center(child: Text('还没有照片'));
          }
          return GridView.builder(
            padding: const EdgeInsets.all(4),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
            ),
            itemCount: photos.length,
            itemBuilder: (context, index) {
              return _PhotoTile(
                photo: photos[index],
                onTap: () => _openViewer(context, photos, index),
              );
            },
          );
        },
      ),
    );
  }

  void _openViewer(
    BuildContext context,
    List<PhotoEntry> photos,
    int tappedIndex,
  ) {
    final validPaths = <String>[];
    final validLabels = <String>[];
    var mappedIndex = 0;

    for (var i = 0; i < photos.length; i++) {
      final path = photos[i].absolutePath;
      if (path == null || !File(path).existsSync()) continue;
      if (i == tappedIndex) {
        mappedIndex = validPaths.length;
      }
      validPaths.add(path);
      validLabels.add(photos[i].ownerLabel);
    }

    if (validPaths.isEmpty) return;

    PhotoViewerDialog.show(
      context,
      imagePaths: validPaths,
      labels: validLabels,
      initialIndex: mappedIndex,
    );
  }
}

class _PhotoTile extends StatelessWidget {
  final PhotoEntry photo;
  final VoidCallback onTap;

  const _PhotoTile({required this.photo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final path = photo.absolutePath;

    if (path == null || !File(path).existsSync()) {
      return Container(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: const Center(child: Icon(Icons.broken_image, size: 32)),
      );
    }

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.file(
          File(path),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const Center(child: Icon(Icons.broken_image, size: 32)),
          ),
        ),
      ),
    );
  }
}
