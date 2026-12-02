import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/domain/services/reminder_planner.dart';
import 'package:tasklens/domain/services/task_text_parser.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

class TaskEditorArgs {
  const TaskEditorArgs({
    this.existingTask,
    this.parsedDraft,
    this.sourceAssetId,
    this.sourceRelativePath,
  });

  final TaskItem? existingTask;
  final ParsedTaskDraft? parsedDraft;
  final String? sourceAssetId;
  final String? sourceRelativePath;
}

class TaskEditorPage extends ConsumerStatefulWidget {
  const TaskEditorPage({this.args, super.key});

  final TaskEditorArgs? args;

  @override
  ConsumerState<TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends ConsumerState<TaskEditorPage> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _courseController = TextEditingController();
  final TextEditingController _descController = TextEditingController();

  late DateTime _startAt;
  late String _startTimeOrigin;
  DateTime? _deadlineAt;
  TaskQuadrant? _quadrant;
  bool _remindersEnabled = true;
  List<int> _reminderOffsets = [1440, 60, 30];
  bool _saving = false;
  bool _showRawOcr = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.args?.existingTask;
    final draft = widget.args?.parsedDraft;

    if (existing != null) {
      _titleController.text = existing.title;
      _courseController.text = existing.courseName ?? '';
      _descController.text = existing.description ?? '';
      _startAt = existing.startAtLocal;
      _startTimeOrigin = existing.row.startTimeOrigin;
      _deadlineAt = existing.deadlineAtLocal;
      _quadrant = existing.quadrant;
      if (existing.reminders.isNotEmpty) {
        _reminderOffsets = existing.reminders
            .map((r) => r.offsetMinutes)
            .toSet()
            .toList()
          ..sort((a, b) => b.compareTo(a));
      }
    } else if (draft != null) {
      _titleController.text = draft.titleCandidate.value ?? '';
      _startAt = draft.startTimeCandidate.value ?? DateTime.now();
      _startTimeOrigin =
          draft.startTimeCandidate.origin == FieldOrigin.defaultNow
          ? 'default_now'
          : 'ocr';
      _deadlineAt = draft.deadlineCandidate.value;
      _quadrant = null; // 严格默认不分类
      _loadDefaultReminderPrefs();
    } else {
      _startAt = DateTime.now();
      _startTimeOrigin = 'user';
      _deadlineAt = null;
      _quadrant = null;
      _loadDefaultReminderPrefs();
    }
  }

  Future<void> _loadDefaultReminderPrefs() async {
    try {
      final prefs = await ref.read(reminderPreferencesProvider.future);
      if (!mounted) return;
      setState(() {
        _remindersEnabled = prefs.remindersEnabled;
        _reminderOffsets = [...prefs.defaultOffsetsMinutes];
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _titleController.dispose();
    _courseController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<DateTime?> _pickDateTime(DateTime initial) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) {
      return DateTime(date.year, date.month, date.day, 23, 59);
    }
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      _showMsg('请输入任务名称');
      return;
    }
    final deadline = _deadlineAt;
    if (deadline == null) {
      _showMsg('未填写截止时间，请手动选择截止日期与时间');
      return;
    }
    if (deadline.isBefore(_startAt)) {
      _showMsg('截止时间不能早于开始时间');
      return;
    }

    setState(() => _saving = true);
    try {
      final actions = ref.read(taskActionsProvider);
      final existing = widget.args?.existingTask;
      if (existing != null) {
        await actions.updateTask(
          taskId: existing.id,
          title: title,
          courseName: _courseController.text,
          description: _descController.text,
          startAtLocal: _startAt,
          startTimeOrigin: _startTimeOrigin,
          deadlineAtLocal: deadline,
          quadrant: _quadrant,
          reminderOffsetsMinutes: _reminderOffsets,
          remindersEnabled: _remindersEnabled,
        );
      } else {
        final draft = widget.args?.parsedDraft;
        await actions.createTask(
          title: title,
          courseName: _courseController.text,
          description: _descController.text,
          startAtLocal: _startAt,
          startTimeOrigin: _startTimeOrigin,
          deadlineAtLocal: deadline,
          deadlineOriginalText: draft?.deadlineCandidate.sourceText,
          quadrant: _quadrant,
          reminderOffsetsMinutes: _reminderOffsets,
          remindersEnabled: _remindersEnabled,
          sourceAssetId: widget.args?.sourceAssetId,
          evidenceText: draft?.rawFullText,
        );
      }

      if (!mounted) return;
      context.pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMsg('保存失败: ${e.runtimeType}');
    }
  }

  void _showMsg(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.args?.existingTask;
    final draft = widget.args?.parsedDraft;
    final isEdit = existing != null;
    final isOcrConfirm = draft != null;
    final storage = ref.read(privateAssetStorageProvider);
    final previewRelPath =
        widget.args?.sourceRelativePath ??
        existing?.sources.firstOrNull?.asset.privatePath;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEdit ? '编辑任务' : (isOcrConfirm ? '识别结果确认' : '手动创建任务'),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (previewRelPath != null) ...[
                    FutureBuilder<File>(
                      future: storage.resolvePrivateFile(previewRelPath),
                      builder: (context, snap) {
                        final file = snap.data;
                        if (file == null || !file.existsSync()) {
                          return const SizedBox.shrink();
                        }
                        return Card(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => showDialog<void>(
                              context: context,
                              builder: (_) => Dialog(
                                child: InteractiveViewer(
                                  child: Image.file(file),
                                ),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: Image.file(
                                      file,
                                      height: 150,
                                      width: double.infinity,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    '原始截图（点击放大对照）',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (draft != null && draft.ambiguityWarnings.isNotEmpty) ...[
                    Card(
                      color: const Color(0xFFFEF3C7),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: draft.ambiguityWarnings
                              .map(
                                (w) => Text(
                                  '• $w',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF92400E),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _titleController,
                    decoration: const InputDecoration(
                      labelText: '任务名称 *',
                      hintText: '例如：数电实验报告',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _courseController,
                    decoration: const InputDecoration(
                      labelText: '课程或来源平台（可选）',
                      hintText: '例如：学习通 / 雨课堂 / 高等数学',
                    ),
                  ),
                  const SizedBox(height: 14),
                  _DateTimePickerTile(
                    label: '开始时间',
                    badge: _startTimeOrigin == 'default_now'
                        ? '默认当前时间'
                        : (_startTimeOrigin == 'ocr' ? 'OCR识别' : null),
                    valueText: formatDateTimeFull(_startAt),
                    onTap: () async {
                      final picked = await _pickDateTime(_startAt);
                      if (picked != null && mounted) {
                        setState(() {
                          _startAt = picked;
                          _startTimeOrigin = 'user';
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  _DateTimePickerTile(
                    label: '截止时间 *',
                    badge: _deadlineAt == null ? '需手动补充' : null,
                    isWarning: _deadlineAt == null,
                    valueText: _deadlineAt == null
                        ? '未识别到明确截止时间，点击选择'
                        : formatDateTimeFull(_deadlineAt!),
                    onTap: () async {
                      final picked = await _pickDateTime(
                        _deadlineAt ??
                            DateTime.now().add(const Duration(days: 1)),
                      );
                      if (picked != null && mounted) {
                        setState(() => _deadlineAt = picked);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '四象限分类（默认暂不分类）',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('暂不分类'),
                                selected: _quadrant == null,
                                onSelected: (_) =>
                                    setState(() => _quadrant = null),
                              ),
                              ...TaskQuadrant.values.map((q) {
                                final selected = _quadrant == q;
                                return ChoiceChip(
                                  label: Text('${q.code} · ${q.label}'),
                                  selected: selected,
                                  selectedColor: TaskLensColors.quadrantTint(q),
                                  labelStyle: TextStyle(
                                    color: selected
                                        ? TaskLensColors.quadrantAccent(q)
                                        : null,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                  onSelected: (_) =>
                                      setState(() => _quadrant = q),
                                );
                              }),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                '提醒节点',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Switch(
                                value: _remindersEnabled,
                                onChanged: (v) =>
                                    setState(() => _remindersEnabled = v),
                              ),
                            ],
                          ),
                          if (_remindersEnabled)
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _reminderOffsets
                                  .map(
                                    (m) => Chip(
                                      label: Text(
                                        ReminderPlanner.formatOffsetLabel(m),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            )
                          else
                            const Text(
                              '已关闭本任务提醒',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _descController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: '任务描述或备注（可选）',
                    ),
                  ),
                  if (draft != null && draft.rawFullText.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _showRawOcr = !_showRawOcr),
                      icon: Icon(
                        _showRawOcr
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                      ),
                      label: Text(_showRawOcr ? '收起 OCR 识别原文' : '展开核对 OCR 识别原文'),
                    ),
                    if (_showRawOcr)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: SelectableText(
                            draft.rawFullText,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: TaskLensColors.cardBorderLight),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => context.pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: TaskLensColors.brandPurple,
                      ),
                      onPressed: _saving ? null : _submit,
                      child: Text(isEdit ? '保存修改' : '确认创建'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateTimePickerTile extends StatelessWidget {
  const _DateTimePickerTile({
    required this.label,
    required this.valueText,
    required this.onTap,
    this.badge,
    this.isWarning = false,
  });

  final String label;
  final String valueText;
  final VoidCallback onTap;
  final String? badge;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isWarning
              ? const Color(0xFFDC2626)
              : TaskLensColors.cardBorderLight,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                Icons.calendar_today_rounded,
                size: 18,
                color: isWarning
                    ? const Color(0xFFDC2626)
                    : TaskLensColors.brandPurple,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                        if (badge != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: isWarning
                                  ? const Color(0xFFFEE2E2)
                                  : TaskLensColors.brandPurpleSoft,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badge!,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: isWarning
                                    ? const Color(0xFFB91C1C)
                                    : TaskLensColors.brandPurpleDeep,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      valueText,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: isWarning ? const Color(0xFFB91C1C) : null,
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
