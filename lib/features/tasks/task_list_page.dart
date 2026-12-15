import 'package:tasklens/features/tasks/task_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/features/widgets/task_card.dart';

enum TaskFilterTab { all, inProgress, notStarted, completed, overdue }

enum TaskSortMode { deadlineAsc, deadlineDesc, createdDesc, quadrantPriority }

class TaskListPage extends ConsumerStatefulWidget {
  const TaskListPage({super.key});

  @override
  ConsumerState<TaskListPage> createState() => _TaskListPageState();
}

class _TaskListPageState extends ConsumerState<TaskListPage> {
  final TextEditingController _searchController = TextEditingController();
  TaskFilterTab _filter = TaskFilterTab.all;
  TaskSortMode _sortMode = TaskSortMode.deadlineAsc;
  String _query = '';

  final _selected = <String>{};
  bool _busy = false;
  void _toggle(String id) {
    if (_busy) return;
    setState(() {
      if (!_selected.add(id)) _selected.remove(id);
    });
  }

  Future<void> _apply({required bool delete}) async {
    if (_busy || _selected.isEmpty) return;
    final ids = _selected.toSet();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(delete ? '删除所选任务？' : '标记为完成？'),
        content: Text(
          delete
              ? '将删除 ${ids.length} 个任务并取消提醒，无法撤销。'
              : '将完成 ${ids.length} 个任务并取消提醒。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(delete ? '删除' : '完成'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      setState(() => _busy = true);
      final actions = ref.read(taskActionsProvider);
      for (final id in ids) {
        if (!mounted) break;
        if (delete) {
          await actions.deleteTask(id, context: context);
        } else {
          await actions.setCompleted(id, context: context, completed: true);
        }
        _selected.remove(id);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('部分操作失败，请核对任务列表')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tasksAsync = ref.watch(tasksStreamProvider);
    final nowLocal = ref.watch(liveNowProvider).value ?? DateTime.now();
    final nowUtc = nowLocal.toUtc();

    final selecting = _selected.isNotEmpty;
    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (popped, result) {
        if (!popped && !_busy) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: selecting
            ? AppBar(
                leading: IconButton(
                  onPressed: _busy ? null : () => setState(_selected.clear),
                  icon: const Icon(Icons.close),
                ),
                title: Text('已选 ${_selected.length} 项'),
                actions: [
                  IconButton(
                    tooltip: '批量完成',
                    onPressed: _busy ? null : () => _apply(delete: false),
                    icon: const Icon(Icons.done_all),
                  ),
                  IconButton(
                    tooltip: '批量删除',
                    onPressed: _busy ? null : () => _apply(delete: true),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              )
            : AppBar(
                title: const Text(
                  '任务',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                actions: [
                  IconButton(
                    tooltip: '上传截图识别',
                    onPressed: () => context.push('/scan'),
                    icon: const Icon(Icons.document_scanner_outlined),
                  ),
                  IconButton(
                    tooltip: '手动新建任务',
                    onPressed: () => context.push('/task/new'),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
        body: SafeArea(
          child: tasksAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (err, _) => Center(child: Text('加载失败: ${err.runtimeType}')),
            data: (allItems) {
              final counts = <TaskFilterTab, int>{
                TaskFilterTab.all: allItems.length,
                TaskFilterTab.inProgress: allItems
                    .where(
                      (t) => t.statusAt(nowUtc) == TaskDerivedStatus.inProgress,
                    )
                    .length,
                TaskFilterTab.notStarted: allItems
                    .where(
                      (t) => t.statusAt(nowUtc) == TaskDerivedStatus.notStarted,
                    )
                    .length,
                TaskFilterTab.completed: allItems
                    .where(
                      (t) => t.statusAt(nowUtc) == TaskDerivedStatus.completed,
                    )
                    .length,
                TaskFilterTab.overdue: allItems
                    .where(
                      (t) => t.statusAt(nowUtc) == TaskDerivedStatus.overdue,
                    )
                    .length,
              };

              final q = _query.trim().toLowerCase();
              final filtered = allItems.where((item) {
                final status = item.statusAt(nowUtc);
                final matchesFilter = switch (_filter) {
                  TaskFilterTab.all => true,
                  TaskFilterTab.inProgress =>
                    status == TaskDerivedStatus.inProgress,
                  TaskFilterTab.notStarted =>
                    status == TaskDerivedStatus.notStarted,
                  TaskFilterTab.completed =>
                    status == TaskDerivedStatus.completed,
                  TaskFilterTab.overdue => status == TaskDerivedStatus.overdue,
                };
                if (!matchesFilter) return false;
                if (q.isEmpty) return true;
                return item.title.toLowerCase().contains(q) ||
                    (item.courseName?.toLowerCase().contains(q) ?? false) ||
                    (item.description?.toLowerCase().contains(q) ?? false);
              }).toList();

              filtered.sort((a, b) {
                switch (_sortMode) {
                  case TaskSortMode.deadlineAsc:
                    return a.row.deadlineAtUtcMs.compareTo(
                      b.row.deadlineAtUtcMs,
                    );
                  case TaskSortMode.deadlineDesc:
                    return b.row.deadlineAtUtcMs.compareTo(
                      a.row.deadlineAtUtcMs,
                    );
                  case TaskSortMode.createdDesc:
                    return b.row.createdAtUtcMs.compareTo(a.row.createdAtUtcMs);
                  case TaskSortMode.quadrantPriority:
                    final qa = a.quadrant?.index ?? 99;
                    final qb = b.quadrant?.index ?? 99;
                    final cmp = qa.compareTo(qb);
                    if (cmp != 0) return cmp;
                    return a.row.deadlineAtUtcMs.compareTo(
                      b.row.deadlineAtUtcMs,
                    );
                }
              });

              return Column(
                children: [
                  if (selecting)
                    ListTile(
                      title: Text('当前列表共 ${filtered.length} 项'),
                      trailing: TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(
                                () =>
                                    _selected.addAll(filtered.map((e) => e.id)),
                              ),
                        child: const Text('全选'),
                      ),
                    )
                  else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _searchController,
                              onChanged: (v) => setState(() => _query = v),
                              decoration: InputDecoration(
                                hintText: '搜索任务名称或课程...',
                                prefixIcon: const Icon(Icons.search_rounded),
                                isDense: true,
                                suffixIcon: _query.isNotEmpty
                                    ? IconButton(
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _query = '');
                                        },
                                        icon: const Icon(Icons.clear_rounded),
                                      )
                                    : null,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          PopupMenuButton<TaskSortMode>(
                            tooltip: '排序方式',
                            initialValue: _sortMode,
                            onSelected: (mode) =>
                                setState(() => _sortMode = mode),
                            icon: const Icon(Icons.sort_rounded),
                            itemBuilder: (context) => const [
                              PopupMenuItem(
                                value: TaskSortMode.deadlineAsc,
                                child: Text('按截止时间升序'),
                              ),
                              PopupMenuItem(
                                value: TaskSortMode.deadlineDesc,
                                child: Text('按截止时间降序'),
                              ),
                              PopupMenuItem(
                                value: TaskSortMode.quadrantPriority,
                                child: Text('按四象限优先级'),
                              ),
                              PopupMenuItem(
                                value: TaskSortMode.createdDesc,
                                child: Text('按创建时间最新'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        children: [
                          _buildChip(
                            TaskFilterTab.all,
                            '全部(${counts[TaskFilterTab.all]})',
                          ),
                          _buildChip(
                            TaskFilterTab.inProgress,
                            '进行中(${counts[TaskFilterTab.inProgress]})',
                          ),
                          _buildChip(
                            TaskFilterTab.notStarted,
                            '未开始(${counts[TaskFilterTab.notStarted]})',
                          ),
                          _buildChip(
                            TaskFilterTab.completed,
                            '已完成(${counts[TaskFilterTab.completed]})',
                          ),
                          _buildChip(
                            TaskFilterTab.overdue,
                            '已逾期(${counts[TaskFilterTab.overdue]})',
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                allItems.isEmpty
                                    ? '暂无任务，点击右上角「+」新建或识图导入'
                                    : '当前筛选条件下没有匹配任务',
                                style: TextStyle(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final task = filtered[index];
                              return TaskCard(
                                onLongPress: selecting
                                    ? () => _toggle(task.id)
                                    : () => taskMenu(
                                        context,
                                        ref,
                                        task.id,
                                        task.title,
                                        select: () => _toggle(task.id),
                                      ),
                                selected: selecting
                                    ? _selected.contains(task.id)
                                    : null,
                                task: task,
                                nowLocal: nowLocal,
                                onTap: selecting
                                    ? () => _toggle(task.id)
                                    : () => context.push('/task/${task.id}'),
                                onToggleCompleted: selecting
                                    ? (_) => _toggle(task.id)
                                    : (val) => ref
                                          .read(taskActionsProvider)
                                          .setCompleted(
                                            task.id,
                                            context: context,
                                            completed: val,
                                          ),
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildChip(TaskFilterTab tab, String label) {
    final selected = _filter == tab;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: TaskLensColors.brandPurple,
        labelStyle: TextStyle(
          color: selected ? Colors.white : null,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
        onSelected: (_) => setState(() => _filter = tab),
      ),
    );
  }
}
