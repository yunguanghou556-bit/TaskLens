import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'editor.dart';
import 'plans.dart';

Future<Directory> _folder(String id) async {
  if (!RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(id)) {
    throw const FormatException('无效计划');
  }
  final base = await getApplicationSupportDirectory();
  return Directory('${base.path}/habit_photos/$id');
}

Future<void> deletePlanPhotos(String id) async {
  final dir = await _folder(id);
  if (await dir.exists()) {
    await dir.delete(recursive: true);
  }
}

class DayPhotos extends ConsumerStatefulWidget {
  const DayPhotos(this.plan, this.day, {required this.allowAdd, super.key});
  final Plan plan;
  final int day;
  final bool allowAdd;
  @override
  ConsumerState<DayPhotos> createState() => _DayPhotosState();
}

class _DayPhotosState extends ConsumerState<DayPhotos> {
  late final folder = _folder(widget.plan.id);
  bool busy = false;
  Future<void> add(bool camera) async {
    if (busy) return;
    final id = widget.plan.id;
    final day = widget.day;
    final store = ref.read(storeProvider);
    setState(() => busy = true);
    final copied = <File>[];
    try {
      final picker = ImagePicker();
      final images = camera
          ? <XFile>[
              ?await picker.pickImage(
                source: ImageSource.camera,
                maxWidth: 1920,
                maxHeight: 1920,
                imageQuality: 85,
              ),
            ]
          : await picker.pickMultiImage(
              maxWidth: 1920,
              maxHeight: 1920,
              imageQuality: 85,
            );
      if (images.isEmpty || !mounted) return;
      final dir = await folder;
      await dir.create(recursive: true);
      final names = <String>[];
      for (final image in images) {
        final name = const Uuid().v4();
        final file = File('${dir.path}/$name');
        copied.add(file);
        await image.saveTo(file.path);
        if (await file.length() == 0) {
          throw const FormatException('无效图片');
        }
        names.add(name);
      }
      await store.change((b) {
        final p = b.find(id)!;
        p.addPictures(day, names);
      }, syncReminders: false);
      copied.clear();
      if (mounted) tell(context, '已添加 ${names.length} 张照片');
    } catch (_) {
      for (final f in copied) {
        if (await f.exists()) await f.delete();
      }
      if (mounted) tell(context, '未能保存照片，请检查相机权限和可用空间');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> remove(String name, File file) async {
    final store = ref.read(storeProvider);
    final id = widget.plan.id;
    final day = widget.day;
    if (!await confirm(context, '删除这张打卡照片？打卡进度会保留。', yes: '删除')) {
      return;
    }
    try {
      await store.change(
        (b) => b.find(id)!.removePicture(day, name),
        syncReminders: false,
      );
      if (await file.exists()) await file.delete();
    } catch (_) {
      if (mounted) tell(context, '照片清理失败，请检查存储空间');
    }
  }

  @override
  Widget build(BuildContext context) {
    final names = widget.plan.photosOn(widget.day);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.allowAdd)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: busy ? null : () => add(true),
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(names.isEmpty ? '拍照记录' : '继续拍照'),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => add(false),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('相册多选'),
              ),
            ],
          ),
        if (busy) const LinearProgressIndicator(),
        if (names.isNotEmpty)
          FutureBuilder<Directory>(
            future: folder,
            builder: (ctx, snap) {
              if (!snap.hasData) return const Text('读取照片中…');
              final files = [
                for (final name in names) File('${snap.data!.path}/$name'),
              ];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '共 ${files.length} 张 · 点击放大，左右滑动查看',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  SizedBox(
                    height: 108,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      itemCount: files.length,
                      itemBuilder: (ctx, i) => Padding(
                        padding: const EdgeInsets.fromLTRB(0, 6, 8, 6),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            children: [
                              InkWell(
                                onTap: () => page<void>(ctx, _Viewer(files, i)),
                                child: Image.file(
                                  files[i],
                                  width: 96,
                                  height: 96,
                                  fit: BoxFit.cover,
                                  cacheWidth: 256,
                                  errorBuilder: (_, e, s) => Container(
                                    width: 96,
                                    height: 96,
                                    color: Theme.of(
                                      ctx,
                                    ).colorScheme.surfaceContainerHighest,
                                    padding: const EdgeInsets.all(6),
                                    child: const Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.photo_outlined,
                                          size: 22,
                                        ),
                                        SizedBox(height: 4),
                                        Text(
                                          '仅存原设备',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontSize: 11),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                right: 0,
                                child: IconButton.filled(
                                  tooltip: '删除照片',
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.black54,
                                    foregroundColor: Colors.white,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () => remove(names[i], files[i]),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _Viewer extends StatefulWidget {
  const _Viewer(this.files, this.index);
  final List<File> files;
  final int index;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late int index = widget.index;
  late final controller = PageController(initialPage: index);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text('${index + 1} / ${widget.files.length}'),
    ),
    body: PageView.builder(
      controller: controller,
      onPageChanged: (i) => setState(() => index = i),
      itemCount: widget.files.length,
      itemBuilder: (ctx, i) => InteractiveViewer(
        maxScale: 6,
        child: Image.file(
          widget.files[i],
          fit: BoxFit.contain,
          errorBuilder: (_, e, s) => const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '此照片未同步到云端，仅保存在原设备本机',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
