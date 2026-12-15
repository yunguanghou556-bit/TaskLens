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
                  end ? '已结束' : '我的计划',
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
  @override
  Widget build(BuildContext context) {
    final d = ref.watch(dateProvider).value ?? today;
    final p = ref.watch(habitsProvider).value?.find(widget.id);
    if (p == null) return const Scaffold(body: Center(child: Text('暂无计划')));
    final store = ref.read(storeProvider);
    final m = p.metrics(p.start, d);
    final unit = p.weekly > 0 ? '周' : '天';
    final history = {...p.logs.keys, ...p.pictures.keys}.map(int.parse).toList()
      ..sort((a, b) => b.compareTo(a));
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
                    if (p.weekly > 0)
                      Text('本周 ${p.weekWins(d)} / ${p.weekly} 天'),
                    if (p.data['description'] != null)
                      Text(p.data['description'].toString()),
                  ],
                ),
              ),
            ),
            if (!ended && p.active(d)) ...[
              if (p.type == 2) _TimerCard(p),
              if (p.type != 2)
                ListTile(
                  title: Text(
                    '今日进度  ${number(p.value(d))} / ${number(p.goal)} ${p.unit}',
                  ),
                  subtitle: LinearProgressIndicator(
                    value: (p.value(d) / p.goal).clamp(0.0, 1.0).toDouble(),
                    color: color,
                  ),
                  trailing: const Icon(Icons.edit_note),
                  onTap: p.running > 0
                      ? null
                      : () => logDay(context, ref, p, d),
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
            const SizedBox(height: 12),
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
            Card(
              child: ListTile(
                leading: const Icon(Icons.calendar_month_outlined),
                title: const Text('查看打卡记录'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => page<void>(context, _Calendar(p.id)),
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
          ],
        ),
      ),
    );
  }
}

String progressText(Plan p, num value) {
  if (p.type != 2) return '${number(value)} ${p.unit}';
  final seconds = (value * 60).round();
  return seconds % 60 == 0
      ? '${seconds ~/ 60} 分钟'
      : '${seconds ~/ 60} 分 ${seconds % 60} 秒';
}

class _Calendar extends ConsumerStatefulWidget {
  const _Calendar(this.id);
  final String id;
  @override
  ConsumerState<_Calendar> createState() => _CalendarState();
}

class _CalendarState extends ConsumerState<_Calendar> {
  int selected = today;
  DateTime month = civil(today);
  @override
  Widget build(BuildContext context) {
    final d = ref.watch(dateProvider).value ?? today;
    final p = ref.watch(habitsProvider).value?.find(widget.id);
    if (p == null) return const Scaffold(body: Center(child: Text('暂无计划')));
    final first = dayOf(DateTime.utc(month.year, month.month));
    final last = dayOf(DateTime.utc(month.year, month.month + 1, 0));

    final color = Theme.of(context).colorScheme.primary;
    final editable =
        !p.archived &&
        selected <= d &&
        selected >= d - 7 &&
        (p.scheduled(selected) || p.logs.containsKey('$selected')) &&
        (selected != d || (!p.expired && p.running == 0));
    final note = p.log(selected)['note'] as String? ?? '';
    return Scaffold(
      appBar: AppBar(
        title: const Text('打卡记录'),
        actions: [
          TextButton(
            onPressed: () => setState(() {
              month = civil(d);
              selected = d;
            }),
            child: const Text('今天'),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text(
              '${p.icon} ${p.name}',
              style: Theme.of(context).textTheme.titleLarge,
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
                          onPressed: () => setState(() {
                            month = DateTime.utc(month.year, month.month - 1);
                            selected = dayOf(month);
                          }),
                        ),
                        Expanded(
                          child: Center(
                            child: Text('${month.year} 年 ${month.month} 月'),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right),
                          onPressed: () => setState(() {
                            month = DateTime.utc(month.year, month.month + 1);
                            selected = dayOf(month);
                          }),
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
                  ],
                ),
              ),
            ),

            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${stamp(selected)} · ${p.dayLabel(selected, d)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (p.logs.containsKey('$selected'))
                      Text(progressText(p, p.value(selected))),
                    if (note.isNotEmpty) Text(note),
                    if (editable)
                      FilledButton.tonal(
                        onPressed: () => logDay(context, ref, p, selected),
                        child: Text(
                          p.done(selected)
                              ? '编辑或撤销'
                              : selected == d
                              ? '记录今天'
                              : '补签',
                        ),
                      ),
                    if (p.photosOn(selected).isNotEmpty ||
                        (p.photos && editable))
                      DayPhotos(
                        p,
                        selected,
                        key: ValueKey(selected),
                        allowAdd: p.photos && editable,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dayCell(Plan p, int i, int d, Color color) {
    final label = p.dayLabel(i, d);
    final fill = switch (label) {
      '正常打卡' => const Color(0xff158047),
      '补签' => const Color(0xffffd54f),
      '未完成' => const Color(0xffc63232),
      _ => null,
    };
    return Semantics(
      label: '${stamp(i)} $label',
      selected: selected == i,
      child: InkWell(
        onTap: () => setState(() => selected = i),
        child: Container(
          margin: const EdgeInsets.all(2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fill,
            border: selected == i ? Border.all(color: color, width: 2) : null,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                '${civil(i).day}',
                style: TextStyle(
                  color: label == '补签'
                      ? Colors.black
                      : fill != null
                      ? Colors.white
                      : !p.scheduled(i) || i > d
                      ? Colors.grey
                      : null,
                  fontWeight: i == d ? FontWeight.bold : null,
                ),
              ),
              if (p.photosOn(i).isNotEmpty)
                Positioned(
                  bottom: 0,
                  child: Icon(
                    Icons.circle,
                    size: 4,
                    color: fill != null && label != '补签'
                        ? Colors.white
                        : Colors.black,
                  ),
                ),
            ],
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
      final elapsed = p.value(today) + p.focused(now) / 60;
      final targetGoal = p.log(today)['goal'] as num? ?? p.goal;
      final reached = elapsed + 1e-8 >= targetGoal;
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
            Text(
              '今日进度  ${progressText(p, elapsed)} / ${progressText(p, p.goal)}',
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: LinearProgressIndicator(
                value: (elapsed / p.goal).clamp(0.0, 1.0),
                color: Color(p.color),
              ),
            ),
            if (p.running > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  reached
                      ? '已达今日目标，点击「暂停并保存」即可完成打卡'
                      : '到达 ${progressText(p, targetGoal)} 时将自动通知提醒',
                  style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                    color: reached ? Theme.of(ctx).colorScheme.primary : null,
                    fontWeight: reached ? FontWeight.w600 : null,
                  ),
                ),
              ),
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
