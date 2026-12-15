import 'package:tasklens/features/widgets/time_wheel.dart';
import 'package:tasklens/features/habits/editor.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/domain/services/batch_parser.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

class BatchReview extends ConsumerStatefulWidget {
  const BatchReview({
    this.summary,
    this.ai = false,
    required this.entries,
    required this.assetId,
    required this.image,
    super.key,
  });
  final List<BatchEntry> entries;
  final String? assetId;
  final File? image;
  final String? summary;
  final bool ai;
  @override
  ConsumerState<BatchReview> createState() => _BatchReviewState();
}

class _BatchReviewState extends ConsumerState<BatchReview> {
  bool saving = false;
  @override
  void initState() {
    super.initState();
    for (final item in widget.entries) {
      item.selected =
          item.habit == null && item.deadline.isAfter(DateTime.now());
    }
  }

  Future<void> _pick(BatchEntry item) async {
    final date = await showDatePicker(
      context: context,
      initialDate: item.deadline,
      firstDate: DateTime(2000),
      lastDate: DateTime(2101),
    );
    if (!mounted || date == null) return;
    final time = await pickClock(
      context: context,
      initialTime: TimeOfDay.fromDateTime(item.deadline),
      title: '选择截止时间',
    );
    if (!mounted || time == null) return;
    item.timeHint = null;
    setState(
      () => item.deadline = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _save(List<BatchEntry> selected) async {
    if (selected.any(
      (e) => e.title.trim().isEmpty || !e.deadline.isAfter(DateTime.now()),
    )) {
      _message('请填写勾选任务的名称，并选择未来的截止时间');
      return;
    }
    setState(() => saving = true);
    try {
      final ok = await ref
          .read(taskActionsProvider)
          .createBatch(selected, widget.assetId);
      if (!mounted) return;
      _message(ok ? '已创建 ${selected.length} 个任务' : '任务已保存，部分提醒排期失败，请检查提醒设置');
      Navigator.pop(context, false);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      _message('批量保存失败，请检查日期后重试');
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.entries.where((e) => e.selected).toList();
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('核对识别结果'),
          actions: [
            if (!widget.ai)
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(context, true),
                child: const Text('单条编辑'),
              ),
          ],
        ),
        body: AbsorbPointer(
          absorbing: saving,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.summary != null)
                ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: const Text('识别结果'),
                  subtitle: Text(widget.summary!),
                ),
              if (widget.image != null)
                ExpansionTile(
                  title: const Text('展开截图对照'),
                  children: [
                    InteractiveViewer(child: Image.file(widget.image!)),
                  ],
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '勾选要创建的任务，点击时间可修改。考试按开考时间提醒，使用默认提醒设置。请核对截断的课程名和考场。',
                ),
              ),
              for (final item in widget.entries)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Checkbox(
                              value: item.selected,
                              onChanged: (value) =>
                                  setState(() => item.selected = value == true),
                            ),
                            Expanded(
                              child: TextFormField(
                                initialValue: item.title,
                                onChanged: (v) => item.title = v,
                                decoration: const InputDecoration(
                                  labelText: '任务名称',
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (item.habit != null)
                          TextButton.icon(
                            icon: const Icon(Icons.repeat),
                            label: Text(
                              item.created ? '已创建打卡计划' : '核对并创建打卡计划（勾选可另建普通任务）',
                            ),
                            onPressed: item.created
                                ? null
                                : () async {
                                    final saved = await page<bool>(
                                      context,
                                      PlanEditor(
                                        seed: {
                                          ...item.habit!,
                                          'name': item.title,
                                          'description': item.notes,
                                        },
                                      ),
                                    );
                                    if (mounted && saved == true) {
                                      setState(() => item.created = true);
                                    }
                                  },
                          ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.event),
                          subtitle: item.timeHint == null
                              ? null
                              : Text(item.timeHint!),
                          title: Text(
                            item.deadline.toString().substring(0, 16),
                          ),
                          trailing: const Icon(Icons.edit_calendar),
                          onTap: () => _pick(item),
                        ),
                        TextFormField(
                          initialValue: item.notes,
                          onChanged: (v) => item.notes = v,
                          decoration: const InputDecoration(
                            labelText: '考场、结束时间或备注',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (widget.entries.isEmpty)
                const Text('未匹配到完整的名称和日期时间，可对照截图手动补录。'),
              OutlinedButton.icon(
                onPressed: () {
                  final now = DateTime.now();
                  setState(
                    () => widget.entries.add(
                      BatchEntry('', now.add(const Duration(days: 1)), '', ''),
                    ),
                  );
                },
                icon: const Icon(Icons.add),
                label: const Text('补录一条任务'),
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: saving || selected.isEmpty
                ? null
                : () => _save(selected),
            child: Text(saving ? '保存中…' : '创建 ${selected.length} 个任务'),
          ),
        ),
      ),
    );
  }
}
