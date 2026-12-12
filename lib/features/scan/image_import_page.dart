import 'package:tasklens/features/settings/vision_settings.dart';
import 'package:tasklens/services/vision.dart';
import 'package:tasklens/features/scan/share_import.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/services/batch_parser.dart';
import 'package:tasklens/features/scan/batch_review.dart';
import 'package:tasklens/domain/services/task_text_parser.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_editor_page.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

class ImageImportPage extends ConsumerStatefulWidget {
  const ImageImportPage({super.key});

  @override
  ConsumerState<ImageImportPage> createState() => _ImageImportPageState();
}

class _ImageImportPageState extends ConsumerState<ImageImportPage> {
  final ImagePicker _picker = ImagePicker();

  String? _selectedAssetId;
  String? _selectedRelativePath;
  File? _originalPrivateFile;
  File? _activeOcrFile;
  bool _busy = false;
  String? _errorText;

  Future<void> _share() async {
    final file = _activeOcrFile;
    if (file == null || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('分享给手机里的 AI'),
        scrollable: true,
        content: const Text(
          '将当前图片和提示词交给你选择的应用。请先裁掉敏感信息。若只收到图片，请粘贴提示词。将文字回复分享给 TaskLens，或回到本页粘贴以保留原图。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('复制提示词并分享'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => _busy = true);
    try {
      await Clipboard.setData(const ClipboardData(text: sharePrompt));
      await shareImage(file);
    } catch (_) {
      if (mounted) {
        setState(() => _errorText = '分享失败，请在 AI 应用里手动选择图片并粘贴提示词');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Widget _pasteButton() => TextButton.icon(
    onPressed: _busy
        ? null
        : () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => ShareImport(
                image: _activeOcrFile,
                assetId: _activeOcrFile == null ? null : _selectedAssetId,
              ),
            ),
          ),
    icon: const Icon(Icons.content_paste),
    label: const Text('粘贴 AI 回复并导入'),
  );
  Future<void> _analyze() async {
    final image = _activeOcrFile;
    if (_busy || image == null) return;
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      var config = await VisionConfig.load();
      if (!mounted) return;
      if (config == null) {
        final saved = await Navigator.of(
          context,
        ).push<bool>(MaterialPageRoute(builder: (_) => const VisionSettings()));
        if (!mounted || saved != true) return;
        config = await VisionConfig.load();
      }
      if (!mounted || config == null) return;
      final provider = config.provider.label;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('发送给 $provider 识别？'),
          content: Text(
            '将把上方当前图片和本地时间发给 $provider，可能产生 API 费用。请先裁掉敏感信息。未识别到截止日期时默认 1 天后，可逐条修改。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('发送并识别'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final response = await config.analyze(image);
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => BatchReview(
            ai: true,
            summary: response.summary,
            entries: response.entries,
            assetId: _selectedAssetId,
            image: image,
          ),
        ),
      );
    } on FormatException catch (e) {
      if (mounted) setState(() => _errorText = e.message);
    } catch (_) {
      if (mounted) setState(() => _errorText = 'AI 识别失败，请检查网络和模型配置，或使用离线识别');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorText = null;
    });

    try {
      final picked = await _picker.pickImage(source: source);
      if (picked == null) {
        if (!mounted) return;
        setState(() => _busy = false);
        return;
      }

      final storage = ref.read(privateAssetStorageProvider);
      final db = ref.read(appDatabaseProvider);
      final copied = await storage.copyOriginalToPrivateStorage(
        File(picked.path),
      );
      final ext = p.extension(copied.privateFile.path).toLowerCase();
      final mime = ext == '.png' ? 'image/png' : 'image/jpeg';

      await db.upsertSourceAsset(
        id: copied.id,
        privatePath: copied.relativePath,
        sourceType: source == ImageSource.camera ? 'camera' : 'gallery',
        originalSha256: copied.originalSha256,
        mimeType: mime,
        fileSizeBytes: copied.fileSizeBytes,
      );
      ref.invalidate(sourceAssetsProvider);

      if (!mounted) return;
      setState(() {
        _selectedAssetId = copied.id;
        _selectedRelativePath = copied.relativePath;
        _originalPrivateFile = copied.privateFile;
        _activeOcrFile = copied.privateFile;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorText = '导入图片失败: ${e.runtimeType}';
      });
    }
  }

  Future<void> _cropCurrentImage() async {
    final sourceFile = _activeOcrFile ?? _originalPrivateFile;
    if (sourceFile == null || _busy) return;
    final theme = Theme.of(context);
    final cropped = await ImageCropper().cropImage(
      sourcePath: sourceFile.path,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: '裁剪与调整',
          toolbarColor: theme.colorScheme.surface,
          toolbarWidgetColor: theme.colorScheme.onSurface,
          statusBarLight: theme.brightness == Brightness.light,
          navBarLight: theme.brightness == Brightness.light,
          initAspectRatio: CropAspectRatioPreset.original,
          lockAspectRatio: false,
          freeStyleCropEnabled: true,
        ),
      ],
    );
    if (cropped != null && mounted) {
      setState(() {
        _activeOcrFile = File(cropped.path);
      });
    }
  }

  void _restoreOriginalImage() {
    if (_originalPrivateFile == null) return;
    setState(() {
      _activeOcrFile = _originalPrivateFile;
    });
  }

  Future<void> _runOcrAndNavigate({bool batch = false}) async {
    final ocrTarget = _activeOcrFile;
    if (ocrTarget == null || _busy) return;
    setState(() {
      _busy = true;
      _errorText = null;
    });

    try {
      final doc = await ref.read(ocrEngineProvider).recognize(ocrTarget);
      if (!mounted) return;
      if (!doc.isSuccess) {
        setState(() {
          _busy = false;
          _errorText =
              'OCR 识别失败 (${doc.errorCode})：${doc.errorMessage ?? "请重试或手动创建"}';
        });
        return;
      }

      final draft = TaskTextParser.parse(doc);
      setState(() => _busy = false);
      if (!mounted) return;
      final entries = BatchParser.parse(doc);
      if (batch ||
          entries.length >= 2 ||
          (entries.isNotEmpty && entries.first.notes.isNotEmpty)) {
        final single = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => BatchReview(
              entries: entries,
              assetId: _selectedAssetId,
              image: ocrTarget,
            ),
          ),
        );
        if (!mounted || single != true) return;
      }
      await context.push(
        '/task/new',
        extra: TaskEditorArgs(
          parsedDraft: draft,
          sourceAssetId: _selectedAssetId,
          sourceRelativePath: _selectedRelativePath,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorText = '识别过程异常: ${e.runtimeType}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final recentAssetsAsync = ref.watch(sourceAssetsProvider);
    final storage = ref.read(privateAssetStorageProvider);

    return Scaffold(
      appBar: AppBar(title: Text(_activeOcrFile == null ? '上传任务截图' : '裁剪与调整')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (_busy) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
            ],
            if (_errorText != null) ...[
              Card(
                color: const Color(0xFFFEE2E2),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _errorText!,
                    style: const TextStyle(
                      color: Color(0xFFB91C1C),
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (_activeOcrFile != null) ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 340),
                          child: Image.file(
                            _activeOcrFile!,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          TextButton.icon(
                            onPressed: _busy ? null : _cropCurrentImage,
                            icon: const Icon(Icons.crop_rotate_rounded),
                            label: const Text('裁剪与旋转'),
                          ),
                          TextButton.icon(
                            onPressed: _busy ? null : _restoreOriginalImage,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('还原原图'),
                          ),
                          TextButton.icon(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _activeOcrFile = null;
                                    _originalPrivateFile = null;
                                  }),
                            icon: const Icon(Icons.swap_horiz_rounded),
                            label: const Text('换图'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : _analyze,
                icon: const Icon(Icons.auto_awesome),
                label: const Text('AI 识别任务与截止时间 · API'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _share,
                icon: const Icon(Icons.share_outlined),
                label: const Text('分享给手机 AI · 免密钥'),
              ),
              _pasteButton(),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed: _busy ? null : _runOcrAndNavigate,
                icon: const Icon(Icons.document_scanner_rounded),
                label: const Text('下一步：离线中文识别并核对'),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => _runOcrAndNavigate(batch: true),
                icon: const Icon(Icons.playlist_add),
                label: const Text('一图多任务 · 批量核对与补录'),
              ),
            ] else ...[
              _ImportActionCard(
                icon: Icons.camera_alt_rounded,
                title: '拍照识别',
                subtitle: '直接拍摄学习通、雨课堂或黑板通知',
                onTap: () => _pickImage(ImageSource.camera),
              ),
              const SizedBox(height: 12),
              _ImportActionCard(
                icon: Icons.photo_library_rounded,
                title: '从相册选择',
                subtitle: '选择已有的课程作业或微信/QQ群任务截图',
                onTap: () => _pickImage(ImageSource.gallery),
              ),
              _pasteButton(),
              const SizedBox(height: 20),
              const Text(
                '最近导入',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              recentAssetsAsync.when(
                loading: () => const LinearProgressIndicator(),
                error: (_, __) => const SizedBox.shrink(),
                data: (assets) {
                  if (assets.isEmpty) {
                    return Text(
                      '暂无历史导入截图',
                      style: TextStyle(
                        fontSize: 13,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    );
                  }
                  final recent = assets.take(6).toList();
                  return SizedBox(
                    height: 96,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: recent.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (context, index) {
                        final asset = recent[index];
                        return FutureBuilder<File>(
                          future: storage.resolvePrivateFile(asset.privatePath),
                          builder: (context, snap) {
                            final file = snap.data;
                            if (file == null || !file.existsSync()) {
                              return const SizedBox.shrink();
                            }
                            return InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                setState(() {
                                  _selectedAssetId = asset.id;
                                  _selectedRelativePath = asset.privatePath;
                                  _originalPrivateFile = file;
                                  _activeOcrFile = file;
                                });
                              },
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.file(
                                  file,
                                  width: 88,
                                  height: 96,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  );
                },
              ),
              const SizedBox(height: 20),
              Card(
                color: TaskLensColors.brandPurpleSoft.withValues(alpha: 0.65),
                child: const Padding(
                  padding: EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.tips_and_updates_outlined,
                            size: 18,
                            color: TaskLensColors.brandPurple,
                          ),
                          SizedBox(width: 6),
                          Text(
                            '识别提示',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: TaskLensColors.brandPurpleDeep,
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 8),
                      Text(
                        '• 支持学习通、雨课堂、教务系统、微信/QQ群通知截图；\n'
                        '• 建议保留任务名称与截止日期完整文字，避免过小字号；\n'
                        '• AI 识别需确认后发送图片，离线识别无需联网。',
                        style: TextStyle(fontSize: 12, height: 1.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ImportActionCard extends StatelessWidget {
  const _ImportActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: TaskLensColors.brandPurpleSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: TaskLensColors.brandPurple, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}
