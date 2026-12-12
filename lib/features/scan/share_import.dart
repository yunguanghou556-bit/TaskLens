import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:tasklens/domain/services/batch_parser.dart';
import 'package:tasklens/features/scan/batch_review.dart';
import 'package:tasklens/services/vision.dart';

const sharePrompt =
    '请逐项提取图片中的考试、作业和待办。只输出纯文本，每行一条，格式为 任务名 | YYYY-MM-DD HH:mm | 备注。考试用开考时间，备注包含考场与结束时间。忽略剩余天数，不补全被截断的名称。没有截止日期填“待定”，只有日期填 YYYY-MM-DD。不要表头、编号或说明。';
const shareBridge = MethodChannel('tasklens/share');

Future<void> shareImage(File image) async {
  final dir = await Directory(
    p.join((await getTemporaryDirectory()).path, 'ai-images'),
  ).create(recursive: true);
  await for (final file in dir.list(followLinks: false)) {
    if (file is File &&
        DateTime.now().difference(await file.lastModified()) >
            const Duration(hours: 1)) {
      await file.delete();
    }
  }
  final copy = await image.copy(
    p.join(
      dir.path,
      'task-${DateTime.now().microsecondsSinceEpoch}${p.extension(image.path)}',
    ),
  );
  await shareBridge.invokeMethod<void>('send', {
    'path': copy.path,
    'prompt': sharePrompt,
  });
}

List<BatchEntry> parseShared(String text, DateTime now) {
  if (text.trimLeft().startsWith('{') || text.contains('"tasks"')) {
    try {
      return parseTasks(text, now);
    } on Object {
      return [];
    }
  }
  final entries = <BatchEntry>[];
  for (final line in text.split('\n')) {
    final parts = line
        .replaceAll('｜', '|')
        .replaceAll('**', '')
        .replaceAll(RegExp(r'^\s*\||\|\s*$'), '')
        .split('|')
        .map((s) => s.trim())
        .toList();
    if (parts.length < 2 ||
        parts.first.isEmpty ||
        parts.first == '任务名' ||
        parts[1].contains('截止时间') ||
        RegExp(r'^[-: ]+$').hasMatch(parts.first)) {
      continue;
    }
    final raw = parts[1].replaceAll('：', ':');
    final match = RegExp(
      r'^(20\d\d)[年/.-](\d{1,2})[月/.-](\d{1,2})日?(?:[ T（(]*(\d{1,2}):(\d{2}))?',
    ).firstMatch(raw);
    DateTime? date;
    String? hint;
    if (match != null) {
      int n(int i) => int.parse(match[i]!);
      final d = DateTime(
        n(1),
        n(2),
        n(3),
        match[4] == null ? 23 : n(4),
        match[5] == null ? 59 : n(5),
      );
      if (d.month == n(2) &&
          d.day == n(3) &&
          (match[4] == null || d.hour == n(4) && d.minute == n(5))) {
        date = d;
        if (match[4] == null) hint = '仅有日期，默认 23:59';
      }
    }
    if (date == null) hint = '未识别截止时间，默认 1 天后';
    entries.add(
      BatchEntry(
        parts.first,
        date ?? now.add(const Duration(days: 1)),
        parts.skip(2).join(' · '),
        line,
        timeHint: hint,
      ),
    );
  }
  return entries;
}

class ShareImport extends StatefulWidget {
  const ShareImport({super.key, this.text = '', this.image, this.assetId});
  final String text;
  final File? image;
  final String? assetId;
  @override
  State<ShareImport> createState() => _ShareImportState();
}

class _ShareImportState extends State<ShareImport> {
  late final input = TextEditingController(text: widget.text);
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> _review() async {
    final entries = parseShared(input.text, DateTime.now());
    if (entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('未识别到任务行，请按下方示例整理，或复制提示词让 AI 重新输出。')),
      );
      return;
    }
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BatchReview(
          entries: entries,
          assetId: widget.assetId,
          image: widget.image,
          ai: true,
        ),
      ),
    );
    if (mounted && result == false) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('导入 AI 回复')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('一行一个任务，用竖线分隔。时间不明时填“待定”，默认 1 天后。'),
        const SizedBox(height: 8),
        const SelectableText(
          '大学物理 | 2027-01-09 19:00 | 博2-B203\n实验报告 | 待定 | 提交电子版',
        ),
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(const ClipboardData(text: sharePrompt));
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('已复制识别提示词')));
            }
          },
          icon: const Icon(Icons.copy),
          label: const Text('复制识别提示词'),
        ),
        TextField(
          controller: input,
          minLines: 6,
          maxLines: 12,
          maxLength: 30000,
          decoration: const InputDecoration(
            labelText: 'AI 回复',
            alignLabelWithHint: true,
          ),
        ),
        OutlinedButton.icon(
          onPressed: () async {
            final data = await Clipboard.getData(Clipboard.kTextPlain);
            if (mounted && data?.text != null) {
              input.text = data!.text!.split('').take(30000).join();
            }
          },
          icon: const Icon(Icons.content_paste),
          label: const Text('粘贴回复'),
        ),
        FilledButton(onPressed: _review, child: const Text('解析并核对任务')),
      ],
    ),
  );
}
