import 'package:tasklens/features/widgets/item_actions.dart';
import 'photos.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'editor.dart';
import 'plans.dart';

Future<void> logDay(BuildContext c, WidgetRef ref, Plan p, int d) async {
  if (d == today && (p.expired || p.running > 0)) {
    tell(c, p.expired ? '关联任务已到期' : '请先暂停计时');
    return;
  }
  if (d < today - 7 ||
      d > today ||
      p.archived ||
      (!p.scheduled(d) && !p.logs.containsKey('$d'))) {
    tell(c, '只能记录今天或补录过去七天的计划日');
    return;
  }
  final store = ref.read(storeProvider);
  final old = p.value(d);
  var value = number(old == 0 ? p.goal : old);
  var note = p.log(d)['note'] as String? ?? '';
  final result = await showDialog<num>(
    context: c,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: Text('${p.icon} ${p.name}'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${stamp(d)}${d < today ? ' · 补卡' : ''}'),
            if (p.type != 0) ...[
              TextFormField(
                key: ValueKey('input-$old'),
                initialValue: value,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: '当日累计（${p.unit}）'),
                onChanged: (v) => value = v,
              ),
              Text('已记录 ${number(old)} / ${number(p.goal)} ${p.unit}'),
            ],
            TextFormField(
              initialValue: note,
              maxLines: 2,
              maxLength: 300,
              decoration: const InputDecoration(labelText: '打卡备注（选填）'),
              onChanged: (v) => note = v,
            ),
          ],
        ),
        actions: [
          if (old > 0)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 0),
              child: const Text('撤销记录'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final n = num.tryParse(value);
              if (n != null && n.isFinite && n > 0 && n <= 1000000) {
                Navigator.pop(ctx, n);
              } else {
                tell(ctx, '请输入有效的正数');
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  if (result != null) {
    await store.change((b) {
      final plan = b.find(p.id)!;
      plan.record(d, result, result == 0 ? '' : note);
    });
  }
}

class PlanTile extends ConsumerWidget {
  const PlanTile(this.p, {super.key});
  final Plan p;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = today;
    final store = ref.read(storeProvider);
    final amount = p.value(d);
    final closed = p.archived || p.expired || d > p.end;
    final state = closed
        ? '已结束'
        : p.paused(d)
        ? '已暂停'
        : d < p.start
        ? '尚未开始'
        : p.weekly > 0
        ? '本周 ${p.weekWins(d)}/${p.weekly} 天'
        : !p.scheduled(d)
        ? '今日休息'
        : '连续 ${p.metrics(p.start, d).streak} 天';
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      leading: CircleAvatar(
        backgroundColor: Color(p.color).withValues(alpha: .12),
        child: Text(p.icon),
      ),
      title: Text(
        p.name,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        '${p.running > 0 ? '计时中 · ' : ''}$state${p.type == 0 ? '' : ' · ${number(amount)}/${number(p.goal)}${p.unit}'}',
      ),
      onLongPress: () async {
        final action = await itemActions(
          context,
          p.name,
          plan: true,
          editable: !p.archived,
        );
        if (!context.mounted) return;
        if (action == ItemAction.edit) {
          await page<void>(context, PlanEditor(edit: true, seed: p.data));
          return;
        }
        if (action == ItemAction.delete &&
            await confirm(
              context,
              '永久删除「${p.name}」及全部打卡记录和照片？关联的普通任务会保留。',
              yes: '确认删除',
            )) {
          await store.change((b) => b.rows.removeWhere((r) => r['id'] == p.id));
          try {
            await deletePlanPhotos(p.id);
          } catch (_) {
            if (context.mounted) tell(context, '计划已删除，部分照片未能清理');
          }
        }
      },
      onTap: () => page<void>(context, PlanDetail(p.id)),
      trailing: !p.active(d)
          ? const Icon(Icons.chevron_right)
          : p.done(d)
          ? IconButton(
              icon: const Icon(Icons.check_circle, color: Colors.teal),
              tooltip: '已完成，编辑记录',
              onPressed: () => logDay(context, ref, p, d),
            )
          : FilledButton.tonal(
              onPressed: () async {
                if (p.type == 2) {
                  await page<void>(context, PlanDetail(p.id));
                  return;
                }
                if (p.type == 3) {
                  await logDay(context, ref, p, d);
                  return;
                }
                await store.change((b) {
                  final v = b.find(p.id)!;
                  if (!v.done(d)) {
                    v.record(
                      d,
                      v.value(d) + 1,
                      v.log(d)['note'] as String? ?? '',
                    );
                  }
                });
              },
              child: Text(['打卡', '+1', '计时', '记录'][p.type]),
            ),
    );
  }
}

class TodayHabits extends ConsumerWidget {
  const TodayHabits({super.key, this.task});
  final TaskItem? task;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(dateProvider).value ?? today;
    final book = ref.watch(habitsProvider).value;
    final linked = task != null;
    final list =
        book?.plans
            .where((p) => linked ? p.task == task!.id : p.active(d))
            .toList() ??
        [];
    list.sort((a, b) => (a.done(d) ? 1 : 0) - (b.done(d) ? 1 : 0));
    final n = list.where((p) => p.done(d)).length;
    return Card(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    linked ? '关联打卡计划' : '今日打卡  $n/${list.length}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (!linked)
                  TextButton(
                    onPressed: () => page<void>(context, const AllHabits()),
                    child: const Text('全部 ›'),
                  ),
                if (!linked ||
                    (!task!.isCompleted &&
                        task!.deadlineAtLocal.isAfter(DateTime.now())))
                  IconButton(
                    tooltip: '添加打卡计划',
                    onPressed: () => linked
                        ? page<void>(context, PlanEditor(task: task))
                        : createPlan(context, ref),
                    icon: const Icon(Icons.add_circle_outline),
                  ),
              ],
            ),
          ),
          if (!linked && list.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
              child: LinearProgressIndicator(
                value: n / list.length,
                borderRadius: BorderRadius.circular(6),
                minHeight: 6,
              ),
            ),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Text(
                linked ? '可添加复习、练习等执行计划' : '今天暂无打卡，点 ＋ 创建学习或运动计划',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          for (final p in list.take(linked ? list.length : 4)) PlanTile(p),
        ],
      ),
    );
  }
}

class AllHabits extends ConsumerWidget {
  const AllHabits({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(dateProvider).value ?? today;
    final plans = ref.watch(habitsProvider).value?.plans.toList() ?? [];
    return Scaffold(
      appBar: AppBar(
        title: const Text('打卡计划'),
        actions: [
          IconButton(
            tooltip: '管理快速创建',
            onPressed: () => page<void>(context, const TemplateManager()),
            icon: const Icon(Icons.tune),
          ),
          IconButton(
            onPressed: () => createPlan(context, ref),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            for (final end in [false, true]) ...[
              Padding(
                padding: const EdgeInsets.all(10),
                child: Text(
                  end ? '已结束与归档' : '我的计划',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final p in plans.where(
                (v) => (v.archived || v.expired || v.end < d) == end,
              ))
                Card(child: PlanTile(p)),
            ],
            OutlinedButton.icon(
              onPressed: () => createPlan(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('创建打卡计划'),
            ),
          ],
        ),
      ),
    );
  }
}

class PlanDetail extends ConsumerStatefulWidget {
  const PlanDetail(this.id, {super.key});
  final String id;
  @override
  ConsumerState<PlanDetail> createState() => _Detail();
}

class _Detail extends ConsumerState<PlanDetail> {
  DateTime month = civil(today);
  @override
  Widget build(BuildContext context) {
    final d = ref.watch(dateProvider).value ?? today;
    final p = ref.watch(habitsProvider).value?.find(widget.id);
    if (p == null) return const Scaffold(body: Center(child: Text('暂无计划')));
    final store = ref.read(storeProvider);
    final m = p.metrics(p.start, d);
    final first = dayOf(DateTime.utc(month.year, month.month));
    final last = dayOf(DateTime.utc(month.year, month.month + 1, 0));
    final unit = p.weekly > 0 ? '周' : '天';
    final history = {...p.logs.keys, ...p.pictures.keys}.map(int.parse).toList()
      ..sort((a, b) => b.compareTo(a));
    final sum = history.fold<num>(0, (v, day) => v + p.value(day));
    final color = Color(p.color);
    final ended = p.archived || p.expired || p.end < d;
    return Scaffold(
      appBar: AppBar(
        title: Text('${p.icon} ${p.name}'),
        actions: [
          if (!p.archived)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              onPressed: () =>
                  page<void>(context, PlanEditor(edit: true, seed: p.data)),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              color: color.withValues(alpha: .10),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '连续达标 ${m.streak} $unit',
                      style: TextStyle(
                        color: color,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '最长 ${m.best} $unit   ·   累计 ${history.where(p.done).length} 天   ·   达标率 ${m.expected == 0 ? '—' : '${(100 * m.count / m.expected).round()}%'}',
                    ),
                    Text(
                      '累计 ${number(sum)} ${p.unit} · 每个记录日平均 ${number(p.logs.isEmpty ? 0 : sum / p.logs.length)} ${p.unit}',
                    ),
                    Text(
                      '${stamp(p.start)} 至 ${p.until == 99999 ? '长期' : stamp(p.until)}',
                    ),
                    if (p.weekly > 0)
                      Text('本周 ${p.weekWins(d)} / ${p.weekly} 天'),
                    if (p.data['description'] != null)
                      Text(p.data['description'].toString()),
                  ],
                ),
              ),
            ),
            if ((p.photos && !ended && p.active(d)) || p.photosOn(d).isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: DayPhotos(
                    p,
                    d,
                    key: ValueKey('today-$d'),
                    allowAdd: p.photos && !ended && p.active(d),
                  ),
                ),
              ),
            if (!ended && p.active(d)) ...[
              if (p.type == 2) _TimerCard(p),
              ListTile(
                title: Text(
                  '今日进度  ${number(p.value(d))} / ${number(p.goal)} ${p.unit}',
                ),
                subtitle: LinearProgressIndicator(
                  value: (p.value(d) / p.goal).clamp(0.0, 1.0).toDouble(),
                  color: color,
                ),
                trailing: const Icon(Icons.edit_note),
                onTap: p.running > 0 ? null : () => logDay(context, ref, p, d),
              ),
              FilledButton(
                onPressed: p.running > 0
                    ? null
                    : () => logDay(context, ref, p, d),
                child: Text(p.done(d) ? '修改记录与备注' : '打卡或手动录入'),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  ended
                      ? '计划已结束，历史记录保留'
                      : p.paused(d)
                      ? '已暂停'
                      : '今天无需打卡',
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left),
                          onPressed: () => setState(
                            () => month = DateTime.utc(
                              month.year,
                              month.month - 1,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Center(
                            child: Text('${month.year} 年 ${month.month} 月'),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right),
                          onPressed: () => setState(
                            () => month = DateTime.utc(
                              month.year,
                              month.month + 1,
                            ),
                          ),
                        ),
                      ],
                    ),
                    GridView.count(
                      crossAxisCount: 7,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        for (final s in '一二三四五六日'.split(''))
                          Center(child: Text(s)),
                        for (var i = monday(first); i <= last; i++)
                          if (i < first)
                            const SizedBox.shrink()
                          else
                            _dayCell(p, i, d, color),
                      ],
                    ),
                    const Text(
                      '紫色达标 · 绿色补卡 · 橙色部分 · 红色漏打',
                      style: TextStyle(fontSize: 12),
                    ),
                    const Text(
                      '点击日期可补录近 7 天或撤销记录',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
            if (!ended)
              OutlinedButton(
                onPressed: () async {
                  int? days = 0;
                  if (!p.paused(d)) {
                    days = await showModalBottomSheet<int>(
                      context: context,
                      builder: (ctx) => SafeArea(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final n in [1, 3, 7, -1])
                              ListTile(
                                title: Text(n < 0 ? '暂停至手动恢复' : '暂停 $n 天后自动恢复'),
                                onTap: () => Navigator.pop(ctx, n),
                              ),
                          ],
                        ),
                      ),
                    );
                  }
                  if (days == null) return;
                  final n = days;
                  await store.change((b) {
                    final v = b.find(p.id)!;
                    v.finishTimer(DateTime.now());
                    if (n == 0) {
                      v.pauses.last['to'] = d;
                    } else {
                      v.data['pauses'] = [
                        ...v.pauses,
                        {'from': d, 'to': n < 0 ? null : d + n},
                      ];
                    }
                  });
                },
                child: Text(p.paused(d) ? '恢复打卡' : '暂停计划'),
              ),
            if (!p.archived)
              TextButton(
                onPressed: () async {
                  if (await confirm(context, '归档计划并停止提醒？')) {
                    await store.change((b) {
                      final v = b.find(p.id)!;
                      v.finishTimer(DateTime.now());
                      v.data['archived'] = today;
                    });
                  }
                },
                child: const Text('归档计划'),
              )
            else
              Row(
                children: [
                  TextButton(
                    onPressed: () => store.change(
                      (b) => b.find(p.id)!.data.remove('archived'),
                    ),
                    child: const Text('恢复计划'),
                  ),
                  TextButton(
                    onPressed: () async {
                      if (await confirm(
                        context,
                        '永久删除计划、全部打卡记录和照片？此操作无法撤销。',
                        yes: '永久删除',
                      )) {
                        await store.change(
                          (b) => b.rows.removeWhere((r) => r['id'] == p.id),
                        );
                        try {
                          await deletePlanPhotos(p.id);
                        } catch (_) {
                          if (context.mounted) tell(context, '计划已删除，部分照片未能清理');
                        }
                        if (context.mounted) Navigator.pop(context);
                      }
                    },
                    child: const Text(
                      '永久删除',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
                ],
              ),
            const Divider(),
            const Text('历史记录', style: TextStyle(fontWeight: FontWeight.bold)),
            for (final i in history) ...[
              ListTile(
                title: Text(
                  '${stamp(i)}${p.log(i)['back'] == true ? ' · 补卡' : ''}',
                ),
                subtitle: Text(p.log(i)['note'] as String? ?? ''),
                trailing: Text(
                  p.logs.containsKey('$i')
                      ? '${number(p.value(i))} ${p.unit}'
                      : '仅照片',
                ),
                onTap: () => logDay(context, ref, p, i),
              ),
              if (i != d &&
                  (p.photosOn(i).isNotEmpty ||
                      (p.photos && i >= d - 7 && !p.archived)))
                DayPhotos(
                  p,
                  i,
                  key: ValueKey('history-$i'),
                  allowAdd: p.photos && i >= d - 7 && !p.archived,
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _dayCell(Plan p, int i, int d, Color color) {
    final fill = p.done(i)
        ? (p.log(i)['back'] == true ? Colors.teal : color)
        : p.value(i) > 0
        ? Colors.orange.shade800
        : null;
    final missed = i < d && i <= p.until && p.scheduled(i) && p.weekly == 0;
    return InkWell(
      onTap: () => logDay(context, ref, p, i),
      child: Container(
        margin: const EdgeInsets.all(2),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fill ?? (missed ? Colors.red.shade50 : null),
          border: i == d ? Border.all(color: color, width: 2) : null,
        ),
        child: Text(
          '${civil(i).day}',
          style: TextStyle(
            color: fill != null
                ? Colors.white
                : missed
                ? Colors.red
                : !p.scheduled(i)
                ? Colors.grey
                : null,
          ),
        ),
      ),
    );
  }
}

class _TimerCard extends ConsumerWidget {
  const _TimerCard(this.p);
  final Plan p;
  @override
  Widget build(BuildContext context, WidgetRef ref) => StreamBuilder<int>(
    stream: p.running == 0
        ? null
        : Stream.periodic(const Duration(seconds: 1), (i) => i),
    builder: (ctx, _) {
      final now = DateTime.now();
      final phase =
          ((p.data['phase'] as int? ?? 0) + p.elapsed(now)) % (p.work + p.rest);
      final rest = phase >= p.work;
      return Card(
        child: Column(
          children: [
            const SizedBox(height: 10),
            Text(
              p.tomato
                  ? '${rest ? '休息' : '专注'}剩余 ${clockText((rest ? p.work + p.rest : p.work) - phase)}'
                  : '正向计时',
            ),
            Text(
              clockText((p.value(today) * 60).round() + p.focused(now)),
              style: Theme.of(ctx).textTheme.headlineMedium,
            ),
            const Text('按实际专注时长累计，暂停时保存，午夜结算'),
            FilledButton.tonal(
              onPressed: () => ref.read(storeProvider).change((b) {
                final v = b.find(p.id)!;
                if (v.running > 0) {
                  v.finishTimer(DateTime.now());
                } else {
                  for (final other in b.plans) {
                    other.finishTimer(DateTime.now());
                  }
                  v.data['since'] = DateTime.now().millisecondsSinceEpoch;
                }
              }),
              child: Text(p.running > 0 ? '暂停并保存' : '开始 / 继续'),
            ),
          ],
        ),
      );
    },
  );
}
