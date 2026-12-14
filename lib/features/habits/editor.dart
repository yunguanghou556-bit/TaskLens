import 'package:tasklens/features/widgets/time_wheel.dart';
import 'dart:io';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'plans.dart';

Future<T?> page<T>(BuildContext context, Widget child) => Navigator.of(
  context,
  rootNavigator: true,
).push<T>(MaterialPageRoute(builder: (_) => child));
Future<bool> confirm(
  BuildContext context,
  String message, {
  String yes = '确定',
  String no = '取消',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(no),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;
void tell(BuildContext c, String text) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(text)));
Future<int?> pickDay(BuildContext c, int initial) async {
  final date = await showDatePicker(
    context: c,
    firstDate: DateTime(2000),
    lastDate: DateTime(2101),
    initialDate: civil(initial),
  );
  return date == null ? null : dayOf(date);
}

Future<void> createPlan(BuildContext c, WidgetRef ref) async {
  final chosen = await showModalBottomSheet<Json>(
    context: c,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => const _Choices(),
  );
  if (!c.mounted || chosen == null) return;
  if (chosen['manage'] == true) {
    await page<void>(c, const TemplateManager());
    return;
  }
  if (chosen['linked'] == true) {
    final tasks =
        ref
            .read(tasksStreamProvider)
            .value
            ?.where(
              (t) =>
                  !t.isCompleted && t.deadlineAtLocal.isAfter(DateTime.now()),
            )
            .toList() ??
        [];
    if (tasks.isEmpty) {
      tell(c, '暂无可以关联的未到期任务');
      return;
    }
    final task = await showModalBottomSheet<TaskItem>(
      context: c,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            for (final t in tasks)
              ListTile(
                title: Text(t.title),
                subtitle: Text('截止 ${stamp(dayOf(t.deadlineAtLocal))}'),
                onTap: () => Navigator.pop(ctx, t),
              ),
          ],
        ),
      ),
    );
    if (!c.mounted || task == null) return;
    await page<void>(c, PlanEditor(task: task));
  } else {
    await page<void>(c, PlanEditor(seed: chosen));
  }
}

class _Choices extends ConsumerWidget {
  const _Choices();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final templates = ref.watch(habitsProvider).value?.templates ?? defaults();
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .78,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          children: [
            Text('创建打卡计划', style: Theme.of(context).textTheme.titleLarge),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('关联已有任务'),
              subtitle: const Text('跟随考试、作业的截止日期'),
              onTap: () =>
                  Navigator.pop(context, <String, dynamic>{'linked': true}),
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('新建独立打卡'),
              onTap: () => Navigator.pop(context, <String, dynamic>{}),
            ),
            const Divider(),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    '快速创建',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      Navigator.pop(context, <String, dynamic>{'manage': true}),
                  child: const Text('管理'),
                ),
              ],
            ),
            LayoutBuilder(
              builder: (ctx, box) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in [
                    ...templates.where((t) => t['hidden'] != true),
                    <String, dynamic>{
                      'name': '自定义',
                      'icon': '＋',
                      'custom': true,
                    },
                  ])
                    SizedBox(
                      width: (box.maxWidth - 17) / 3,
                      child: Material(
                        borderRadius: BorderRadius.circular(16),
                        color: Color(
                          palette[t['color'] as int? ?? 0],
                        ).withValues(alpha: .09),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => Navigator.pop(ctx, t),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                              children: [
                                Text(
                                  t['icon'] as String,
                                  style: const TextStyle(fontSize: 24),
                                ),
                                Text(
                                  t['name'] as String,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ),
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

class TemplateManager extends ConsumerWidget {
  const TemplateManager({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(habitsProvider).value?.templates ?? defaults();
    final store = ref.read(storeProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('管理快速创建'),
        actions: [
          IconButton(
            tooltip: '新增模板',
            onPressed: () =>
                page<void>(context, const PlanEditor(template: true)),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: SafeArea(
        child: ReorderableListView.builder(
          header: const Padding(
            padding: EdgeInsets.all(16),
            child: Text('长按拖动排序，点名称编辑。隐藏模板不会影响已有计划。'),
          ),
          footer: TextButton(
            onPressed: () async {
              if (await confirm(context, '恢复内置模板和顺序？自定义模板将保留。')) {
                await store.change(
                  (b) => b.data['templates'] = [
                    ...defaults(),
                    ...b.templates.where(
                      (t) => !t['id'].toString().startsWith('base'),
                    ),
                  ],
                );
              }
            },
            child: const Text('恢复默认设置'),
          ),
          itemCount: rows.length,
          onReorderItem: (from, to) => store.change((b) {
            final t = b.templates.removeAt(from);
            b.templates.insert(to, t);
          }),
          itemBuilder: (ctx, i) {
            final t = rows[i];
            return ListTile(
              key: ValueKey(t['id']),
              leading: Text(
                t['icon'] as String,
                style: const TextStyle(fontSize: 22),
              ),
              title: Text(t['name'] as String),
              onTap: () =>
                  page<void>(context, PlanEditor(template: true, seed: t)),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!t['id'].toString().startsWith('base'))
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(context, '删除模板？已有计划将保留。')) {
                          await store.change(
                            (b) => b.templates.removeWhere(
                              (v) => v['id'] == t['id'],
                            ),
                          );
                        }
                      },
                    ),
                  Switch(
                    value: t['hidden'] != true,
                    onChanged: (v) => store.change(
                      (b) => b.templates.firstWhere(
                        (e) => e['id'] == t['id'],
                      )['hidden'] = !v,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class PlanEditor extends ConsumerStatefulWidget {
  const PlanEditor({
    super.key,
    this.seed = const {},
    this.template = false,
    this.edit = false,
    this.task,
  });
  final Json seed;
  final bool template, edit;
  final TaskItem? task;
  @override
  ConsumerState<PlanEditor> createState() => _Editor();
}

class _Editor extends ConsumerState<PlanEditor> {
  late final Json initial = widget.seed;
  late String name =
      widget.task?.title ??
      (initial['custom'] == true ? '' : initial['name'] as String? ?? '');
  late String icon = initial['icon'] as String? ?? '🎯';
  late int type = initial['type'] as int? ?? 0,
      color = initial['color'] as int? ?? 0;
  late String goal = (initial['goal'] ?? 1).toString(),
      unit = initial['unit'] as String? ?? '次';
  late int start = initial['start'] as int? ?? today;
  late int? end = widget.task == null
      ? initial['end'] as int?
      : dayOf(widget.task!.deadlineAtLocal);
  late int mask = initial['mask'] as int? ?? 127,
      weekly = initial['weekly'] as int? ?? 0,
      step = initial['step'] as int? ?? 1;
  late int freq = weekly > 0
      ? 2
      : step > 1
      ? 3
      : mask != 127
      ? 1
      : 0;
  late bool photos = initial['photos'] == true,
      vibrate = initial['vibrate'] != false,
      tomato = initial['tomato'] == true;
  late int work = initial['work'] as int? ?? 25,
      rest = initial['rest'] as int? ?? 5;
  late final List<int> times = List<int>.from(
    initial['times'] as List<dynamic>? ?? [],
  );
  bool busy = false;
  Future<void> settings() async {
    try {
      await habitChannel.invokeMethod<void>('habitSettings', vibrate);
    } catch (_) {
      if (mounted) {
        await ref.read(reminderGatewayProvider).openAppNotificationSettings();
      }
    }
  }

  Future<void> testReminder() async {
    try {
      final gateway = ref.read(reminderGatewayProvider);
      await gateway.requestNotificationPermission();
      final msg = await habitChannel.invokeMethod<String>('habitTest', vibrate);
      if (!mounted) return;
      if (msg == null || msg.isEmpty) {
        tell(context, '已发送测试通知，如未听到提示音请检查「声音与振动设置」');
      } else if (await confirm(context, msg, yes: '检查设置', no: '关闭')) {
        if (msg == '系统通知未开启') {
          await gateway.openAppNotificationSettings();
        } else {
          await settings();
        }
      }
    } catch (_) {
      if (mounted) tell(context, '无法发送测试通知，请检查系统通知权限');
    }
  }

  Future<void> save() async {
    final amount = type == 0 ? 1 : num.tryParse(goal);
    if (name.trim().isEmpty ||
        amount == null ||
        !amount.isFinite ||
        amount <= 0 ||
        amount > 1000000 ||
        (type == 3 && unit.trim().isEmpty) ||
        (freq == 1 && mask == 0) ||
        (end != null && end! < start)) {
      tell(context, '请检查名称、目标、单位、日期范围和星期');
      return;
    }
    final config = <String, dynamic>{
      'name': name.trim(),
      'icon': icon,
      'color': color,
      'goal': amount,
      'unit': type == 2
          ? '分钟'
          : type == 0
          ? '次'
          : unit.trim(),
      'type': type,
      'times': times..sort(),
      'vibrate': vibrate,
      'photos': photos,
      'mask': freq == 1 ? mask : 127,
      'weekly': freq == 2 ? weekly.clamp(1, 7) : 0,
      'step': freq == 3 ? step.clamp(2, 365) : 1,
      'work': work,
      'rest': rest,
      'tomato': tomato,
    };
    setState(() => busy = true);
    try {
      await ref.read(storeProvider).change((b) {
        if (widget.template) {
          final key = initial['id'];
          if (key == null) {
            b.templates.add({...config, 'id': const Uuid().v4()});
          } else {
            b.templates.firstWhere((t) => t['id'] == key).addAll(config);
          }
        }
        if (!widget.template) {
          final row = <String, dynamic>{
            ...config,
            'start': start,
            'end': end,
            'task': widget.task?.id ?? initial['task'],
            'deadline': widget.task?.row.deadlineAtUtcMs ?? initial['deadline'],
            'description': initial['description'],
          };
          if (widget.edit) {
            final p = b.find(initial['id'] as String)!;
            p.finishTimer(DateTime.now());
            p.data.addAll(row);
          } else {
            b.add(row);
          }
        }
      });
      if (mounted &&
          Platform.isAndroid &&
          times.isNotEmpty &&
          !widget.template) {
        try {
          final gateway = ref.read(reminderGatewayProvider);
          await gateway.requestNotificationPermission();
          final permissions = await gateway.getPermissionState();
          if (mounted && !permissions.notificationsEnabled) {
            if (await confirm(
              context,
              '计划已保存。系统通知未开启，是否前往设置？',
              yes: '打开设置',
              no: '稍后',
            )) {
              await gateway.openAppNotificationSettings();
            }
          } else if (mounted && !permissions.exactAlarmAllowed) {
            if (await confirm(
              context,
              '计划已保存。允许精确闹钟可减少提醒延迟。',
              yes: '前往授权',
              no: '稍后',
            )) {
              await gateway.requestExactAlarmAccess();
            }
          }
        } catch (_) {
          if (mounted) tell(context, '请在设置中检查通知权限');
        }
      }
      if (mounted) {
        if (initial['ai'] == true) {
          Navigator.pop(context, true);
        } else {
          Navigator.pop(context);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => busy = false);
        tell(context, '保存失败，请重试');
      }
    }
  }

  Widget choice(
    String label,
    int value,
    List<String> options,
    ValueChanged<int> changed,
  ) => DropdownButtonFormField<int>(
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    items: [
      for (var i = 0; i < options.length; i++)
        DropdownMenuItem(value: i, child: Text(options[i])),
    ],
    onChanged: (v) {
      if (v != null) setState(() => changed(v));
    },
  );
  Widget amountField(
    String label,
    int v,
    int max,
    ValueChanged<int> onChanged, {
    int min = 1,
  }) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        onPressed: v > min ? () => setState(() => onChanged(v - 1)) : null,
        icon: const Icon(Icons.remove_circle_outline),
      ),
      Text('$v'),
      IconButton(
        onPressed: v < max ? () => setState(() => onChanged(v + 1)) : null,
        icon: const Icon(Icons.add_circle_outline),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.template
              ? '快速创建模板'
              : widget.edit
              ? '编辑打卡计划'
              : widget.task == null
              ? '新建打卡'
              : '关联任务打卡',
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: FilledButton(
            onPressed: busy ? null : save,
            child: Text(widget.template ? '保存模板' : '保存计划'),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          TextFormField(
            initialValue: name,
            decoration: const InputDecoration(labelText: '名称'),
            maxLength: 60,
            onChanged: (v) => name = v,
          ),
          Wrap(
            spacing: 4,
            children: [
              for (final e in [
                '🎯',
                '📚',
                '🏋️',
                '🏃',
                '💧',
                '📖',
                '🌅',
                '💻',
                '📝',
                '🎸',
                '🎨',
                '🌱',
                '🚲',
                '🧘',
              ])
                ChoiceChip(
                  label: Text(e),
                  selected: icon == e,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => icon = e),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('计划主题色', style: TextStyle(fontWeight: FontWeight.w600)),
          Wrap(
            children: [
              for (var i = 0; i < palette.length; i++)
                IconButton(
                  onPressed: () => setState(() => color = i),
                  tooltip: const ['紫色', '蓝色', '绿色', '橙色', '玫红色', '蓝灰色'][i],
                  color: Color(palette[i]),
                  icon: Icon(
                    i == color ? Icons.check_circle : Icons.circle_outlined,
                  ),
                ),
            ],
          ),
          choice('打卡方式', type, types, (v) {
            type = v;
            goal = v == 2 ? '30' : '1';
            unit = '次';
          }),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              const [
                '例如早起，每天点一次「打卡」就算完成。',
                '例如每天喝 8 杯水，每点一次加 1。',
                '例如学习 60 分钟，可分段计时或手动补录。',
                '例如跑步 3.5 公里，手动填写当天累计数值。',
              ][type],
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('拍照记录'),
            subtitle: const Text('每天可拍多张或从相册多选，仅保存在本机。不拍照也能打卡。'),
            value: photos,
            onChanged: (v) => setState(() => photos = v),
          ),
          if (type != 0)
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: ValueKey(type),
                    initialValue: goal,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: type == 2 ? '目标分钟' : '每日目标',
                    ),
                    onChanged: (v) => goal = v,
                  ),
                ),
                if (type != 2)
                  Expanded(
                    child: TextFormField(
                      key: ValueKey(-type),
                      initialValue: unit,
                      decoration: const InputDecoration(labelText: '单位'),
                      onChanged: (v) => unit = v,
                    ),
                  ),
              ],
            ),
          if (type == 2) ...[
            SwitchListTile(
              title: const Text('番茄钟'),
              value: tomato,
              onChanged: (v) => setState(() => tomato = v),
            ),
            if (tomato) ...[
              amountField('专注分钟', work, 120, (v) => work = v),
              amountField('休息分钟', rest, 60, (v) => rest = v),
            ],
          ],
          choice('重复周期', freq, ['每天', '指定星期', '每周达标天数', '每隔 N 天'], (v) {
            freq = v;
            if (v == 2 && weekly == 0) weekly = 3;
            if (v == 3 && step < 2) step = 2;
          }),
          if (freq == 1)
            Wrap(
              children: [
                for (var i = 0; i < 7; i++)
                  FilterChip(
                    label: Text('一二三四五六日'[i]),
                    selected: (mask & (1 << i)) != 0,
                    onSelected: (_) => setState(() => mask ^= 1 << i),
                  ),
              ],
            ),
          if (freq == 2) amountField('每周目标（天）', weekly, 7, (v) => weekly = v),
          if (freq == 3)
            amountField('间隔天数', step, 365, (v) => step = v, min: 2),
          if (!widget.template) ...[
            ListTile(
              title: const Text('开始日期'),
              trailing: Text(stamp(start)),
              onTap: () async {
                final d = await pickDay(context, start);
                if (d != null && mounted) setState(() => start = d);
              },
            ),
            if (widget.task == null && initial['task'] == null) ...[
              ListTile(
                title: const Text('结束日期'),
                subtitle: Text(end == null ? '长期坚持' : stamp(end!)),
                trailing: IconButton(
                  onPressed: () => setState(() => end = null),
                  icon: const Icon(Icons.clear),
                ),
                onTap: () async {
                  final d = await pickDay(context, end ?? start);
                  if (d != null && mounted) setState(() => end = d);
                },
              ),
              Wrap(
                spacing: 6,
                children: [
                  for (final n in [21, 30, 100])
                    ActionChip(
                      label: Text('$n 天'),
                      onPressed: () => setState(() => end = start + n - 1),
                    ),
                ],
              ),
            ] else
              ListTile(
                title: const Text('跟随任务截止时间'),
                subtitle: Text(
                  DateTime.fromMillisecondsSinceEpoch(
                    widget.task?.row.deadlineAtUtcMs ??
                        initial['deadline'] as int,
                  ).toString().substring(0, 16),
                ),
              ),
          ],
          ListTile(
            title: const Text('提醒时间'),
            trailing: const Icon(Icons.add_alarm),
            onTap: () async {
              final t = await pickClock(
                title: '添加提醒时间',
                context: context,
                initialTime: const TimeOfDay(hour: 20, minute: 0),
              );
              if (t != null && mounted) {
                final n = t.hour * 60 + t.minute;
                if (!times.contains(n)) setState(() => times.add(n));
              }
            },
          ),
          Wrap(
            children: [
              for (final m in times)
                InputChip(
                  label: Text(clockText(m * 60).substring(0, 5)),
                  onPressed: () async {
                    final t = await pickClock(
                      context: context,
                      title: '修改提醒时间',
                      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
                    );
                    if (t == null || !context.mounted) return;
                    final n = t.hour * 60 + t.minute;
                    if (n != m && times.contains(n)) {
                      tell(context, '该时间已有提醒');
                      return;
                    }
                    setState(() {
                      times[times.indexOf(m)] = n;
                      times.sort();
                    });
                  },
                  onDeleted: () => setState(() => times.remove(m)),
                ),
            ],
          ),
          if (times.isNotEmpty) ...[
            SwitchListTile(
              title: const Text('提醒时振动'),
              value: vibrate,
              onChanged: (v) => setState(() => vibrate = v),
            ),
            if (Platform.isAndroid)
              Wrap(
                children: [
                  OutlinedButton.icon(
                    onPressed: testReminder,
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('测试提醒'),
                  ),
                  TextButton(onPressed: settings, child: const Text('声音与振动设置')),
                ],
              ),
          ],
        ],
      ),
    );
  }
}
