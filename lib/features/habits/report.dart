import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'editor.dart';
import 'hub.dart';
import 'plans.dart';

String csvCell(Object value) {
  var s = value.toString().replaceAll('"', '""');
  if (RegExp(r'^\s*[=+@-]').hasMatch(s)) s = "'$s";
  return '"$s"';
}

String exportLog(List<Plan> plans, int from, int to) {
  final rows = ['日期,计划,记录,目标,单位,达标,补卡,备注'];
  for (final p in plans) {
    for (final key in p.logs.keys) {
      final d = int.parse(key);
      if (d < from || d > to) continue;
      final log = p.log(d);
      rows.add(
        [
          stamp(d),
          p.name,
          number(p.value(d)),
          log['goal'] as num,
          p.unit,
          p.done(d) ? '是' : '否',
          log['back'] == true ? '是' : '否',
          log['note'] as String,
        ].map(csvCell).join(','),
      );
    }
  }
  return '\ufeff${rows.join('\r\n')}';
}

class HabitReport extends ConsumerStatefulWidget {
  const HabitReport({super.key});
  @override
  ConsumerState<HabitReport> createState() => _Report();
}

class _Report extends ConsumerState<HabitReport> {
  int range = 0;
  @override
  Widget build(BuildContext context) {
    final d = ref.watch(dateProvider).value ?? today;
    final now = civil(d);
    final plans = ref.watch(habitsProvider).value?.plans.toList() ?? <Plan>[];
    final totals = ref.watch(dailyTotalsProvider).value ?? <int, List<num>>{};
    final start = [
      monday(d),
      dayOf(DateTime.utc(now.year, now.month)),
      dayOf(DateTime.utc(now.year)),
      plans.fold<int>(d, (v, p) => math.min(v, p.start)),
    ][range];
    final data = {
      for (final p in plans)
        if (p.start <= d && p.until >= start) p: p.metrics(start, d),
    };
    final focus = {
      for (final p in data.keys)
        if (p.type == 2)
          p: p.logs.keys
              .map(int.parse)
              .where((i) => i >= start && i <= d)
              .fold<num>(0, (sum, i) => sum + p.value(i)),
    };
    final seconds = totals.isEmpty
        ? focus.values.fold<num>(0, (sum, v) => sum + v * 60)
        : totals.entries
              .where((e) => e.key >= start && e.key <= d)
              .fold<num>(0, (sum, e) => sum + e.value[1]);
    final wins = data.values.fold<int>(0, (a, v) => a + v.count);
    final need = data.values.fold<int>(0, (a, v) => a + v.expected);
    final result = need == 0 ? '暂无目标' : '达标率 ${(100 * wins / need).round()}%';
    final earned = data.entries.fold<int>(
      0,
      (n, e) => n | badges(e.key.weekly > 0 ? 0 : e.value.best, e.value.count),
    );
    final color = Theme.of(context).colorScheme.primary;
    void show(int day) {
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text(stamp(day)),
                subtitle: const Text('点击计划可查看或补录'),
              ),
              for (final p in plans.where(
                (p) => p.scheduled(day) || p.logs.containsKey('$day'),
              ))
                ListTile(
                  leading: Text(p.icon),
                  title: Text(p.name),
                  subtitle: Text(
                    '${number(p.value(day))} ${p.unit}  ${p.log(day)['note'] ?? ''}',
                  ),
                  trailing: Icon(
                    p.done(day) ? Icons.check_circle : Icons.circle_outlined,
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    page<void>(context, PlanDetail(p.id));
                  },
                ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            for (final e in ['本周', '本月', '本年', '全部'].indexed)
              ButtonSegment(value: e.$1, label: Text(e.$2)),
          ],
          selected: {range},
          onSelectionChanged: (s) => setState(() => range = s.first),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ['本周报告', '本月报告', '年度报告', '全部记录'][range],
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text('${stamp(start)} 至 ${stamp(d)}'),
                const SizedBox(height: 12),
                Text('已达标 $wins / $need 项次   ·   $result'),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: need > 0 ? wins / need : 0),
                const SizedBox(height: 10),
                Text(
                  '专注 ${clockText(seconds.round())}   ·   ${data.length} 个计划',
                ),
                const Text(
                  '未结束的周期只计已完成项，暂停日不计入。',
                  style: TextStyle(fontSize: 12),
                ),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final (i, a) in awards.indexed)
                      if (earned & (1 << i) != 0) Chip(label: Text(a)),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (plans.isEmpty)
          TextButton(
            onPressed: () => createPlan(context, ref),
            child: const Text('创建第一个打卡计划'),
          ),
        const ListTile(
          title: Text('近一年打卡热力图'),
          subtitle: Text('颜色越深，达标越多 · 点击日期查看'),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          reverse: true,
          child: Row(
            children: [
              for (var w = monday(d) - 364; w <= d; w += 7)
                Column(
                  children: [
                    for (var j = 0; j < 7; j++)
                      Builder(
                        builder: (_) {
                          final i = w + j;
                          final count =
                              totals[i]?[0] ??
                              plans.where((p) => p.done(i)).length;
                          return Tooltip(
                            message: '${stamp(i)} · $count 项',
                            child: GestureDetector(
                              onTap: i > d ? null : () => show(i),
                              child: Container(
                                width: 19,
                                height: 19,
                                margin: const EdgeInsets.all(1),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(4),
                                  color: i > d
                                      ? Colors.transparent
                                      : color.withValues(
                                          alpha: count == 0
                                              ? .08
                                              : math.min(
                                                  1.0,
                                                  .25 + count * .18,
                                                ),
                                        ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
            ],
          ),
        ),
        if (seconds > 0) ...[
          const ListTile(title: Text('专注时长分布')),
          for (final e in focus.entries)
            if (e.value > 0)
              ListTile(
                title: Text('${e.key.name} · ${number(e.value)} 分钟'),
                subtitle: LinearProgressIndicator(
                  color: Color(e.key.color),
                  value: (60 * e.value / seconds).clamp(0.0, 1.0),
                ),
              ),
        ],
        const ListTile(title: Text('各计划表现'), subtitle: Text('点击查看月历、补卡和备注')),
        for (final e in data.entries)
          ListTile(
            leading: Text(e.key.icon),
            title: Text(e.key.name),
            subtitle: Text(
              '连续 ${e.value.streak} · 最长 ${e.value.best} ${e.key.weekly > 0 ? '周' : '个计划日'}',
            ),
            trailing: Text('${e.value.count}/${e.value.expected}'),
            onTap: () => page<void>(context, PlanDetail(e.key.id)),
          ),
        OutlinedButton.icon(
          onPressed: () async {
            try {
              final ok = await habitChannel.invokeMethod<bool>(
                'habitCsv',
                exportLog(plans, start, d),
              );
              if (context.mounted && ok == true) tell(context, '打卡记录已导出');
            } catch (_) {
              if (context.mounted) tell(context, '导出失败，请检查保存位置');
            }
          },
          icon: const Icon(Icons.download),
          label: const Text('导出本期记录 CSV'),
        ),
      ],
    );
  }
}
