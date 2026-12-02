import 'package:flutter/material.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/entities/task_models.dart';

String formatDateTimeShort(DateTime dt) {
  final month = dt.month.toString();
  final day = dt.day.toString();
  final hour = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '$month月$day日 $hour:$min';
}

String formatDateTimeFull(DateTime dt) {
  final month = dt.month.toString().padLeft(2, '0');
  final day = dt.day.toString().padLeft(2, '0');
  final hour = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '${dt.year}-$month-$day $hour:$min';
}

String formatRemainingLabel(DateTime deadlineLocal, {required bool completed}) {
  if (completed) return '已完成';
  final diff = deadlineLocal.difference(DateTime.now());
  if (diff.isNegative) {
    final overdue = diff.abs();
    if (overdue.inDays >= 1) return '已逾期 ${overdue.inDays} 天';
    if (overdue.inHours >= 1) return '已逾期 ${overdue.inHours} 小时';
    return '已逾期 ${overdue.inMinutes.clamp(1, 59)} 分钟';
  }
  if (diff.inDays >= 1) {
    final hours = diff.inHours % 24;
    return hours > 0 ? '剩余: ${diff.inDays}天 $hours小时' : '剩余: ${diff.inDays}天';
  }
  if (diff.inHours >= 1) {
    final mins = diff.inMinutes % 60;
    return mins > 0 ? '剩余: ${diff.inHours}小时 $mins分钟' : '剩余: ${diff.inHours}小时';
  }
  return '剩余: ${diff.inMinutes.clamp(0, 59)}分钟';
}

class TaskCard extends StatelessWidget {
  const TaskCard({
    required this.task,
    required this.onTap,
    required this.onToggleCompleted,
    super.key,
  });

  final TaskItem task;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggleCompleted;

  @override
  Widget build(BuildContext context) {
    final nowUtc = DateTime.now().toUtc();
    final status = task.statusAt(nowUtc);
    final quadrant = task.quadrant;
    final qColor = TaskLensColors.quadrantAccent(quadrant);
    final qTint = TaskLensColors.quadrantTint(quadrant);
    final isUrgent =
        status == TaskDerivedStatus.overdue ||
        (task.isDueSoonAt(nowUtc) && !task.isCompleted);

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(
                value: task.isCompleted,
                activeColor: TaskLensColors.brandPurple,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
                onChanged: (val) {
                  if (val != null) onToggleCompleted(val);
                },
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            task.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              decoration: task.isCompleted
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: task.isCompleted
                                  ? Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant
                                  : Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: qTint,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            quadrant?.label ?? '未分类',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: qColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '截止: ${formatDateTimeShort(task.deadlineAtLocal)}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          formatRemainingLabel(
                            task.deadlineAtLocal,
                            completed: task.isCompleted,
                          ),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: task.isCompleted
                                ? const Color(0xFF059669)
                                : (isUrgent
                                      ? const Color(0xFFDC2626)
                                      : TaskLensColors.brandPurple),
                          ),
                        ),
                        if (task.sources.isNotEmpty) ...[
                          const SizedBox(width: 10),
                          Icon(
                            Icons.image_outlined,
                            size: 14,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            '含原图',
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
