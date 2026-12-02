import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

class ImageManagerPage extends ConsumerWidget {
  const ImageManagerPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assetsAsync = ref.watch(sourceAssetsProvider);
    final refIdsAsync = ref.watch(referencedAssetIdsProvider);
    final storage = ref.read(privateAssetStorageProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('图片管理'),
        actions: [
          TextButton.icon(
            onPressed: () async {
              final count = await ref
                  .read(taskActionsProvider)
                  .pruneOrphanImages();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    count == 0
                        ? '没有未关联任务的孤立截图'
                        : '已清理 $count 张未关联任务的私有截图',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.cleaning_services_outlined, size: 18),
            label: const Text('清理孤立图'),
          ),
        ],
      ),
      body: SafeArea(
        child: assetsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (err, _) => Center(child: Text('读取失败: ${err.runtimeType}')),
          data: (assets) {
            final refIds = refIdsAsync.value ?? const <String>{};
            final totalBytes = assets.fold<int>(
              0,
              (sum, a) => sum + a.fileSizeBytes,
            );
            final totalKb = (totalBytes / 1024).toStringAsFixed(1);

            if (assets.isEmpty) {
              return const Center(child: Text('App 私有目录暂无保存的任务截图'));
            }

            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      '私有截图共 ${assets.length} 张，合计 $totalKb KB（仅保存在 App 私有目录，绝不修改系统相册原图）。',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ...assets.map((asset) {
                  final linked = refIds.contains(asset.id);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      child: ListTile(
                        leading: FutureBuilder<File>(
                          future: storage.resolvePrivateFile(asset.privatePath),
                          builder: (context, snap) {
                            final file = snap.data;
                            if (file == null || !file.existsSync()) {
                              return const Icon(Icons.broken_image_outlined);
                            }
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.file(
                                file,
                                width: 48,
                                height: 48,
                                fit: BoxFit.cover,
                              ),
                            );
                          },
                        ),
                        title: Text(
                          asset.privatePath.split('/').last,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        subtitle: Text(
                          '${(asset.fileSizeBytes / 1024).toStringAsFixed(1)} KB · '
                          '${linked ? "已关联任务" : "未关联任务（可清理）"}',
                          style: TextStyle(
                            fontSize: 12,
                            color: linked
                                ? TaskLensColors.brandPurple
                                : Colors.orange.shade800,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            );
          },
        ),
      ),
    );
  }
}
