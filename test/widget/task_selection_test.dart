import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/tasks/task_list_page.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

void main() {
  testWidgets('长按后从菜单进入多选，全选与取消删除都不改变完成状态', (tester) async {
    final tasks = [
      for (final name in ['数电', '大学物理'])
        TaskItem(
          row: TaskRow(
            id: name,
            title: name,
            startAtUtcMs: 0,
            startZoneId: 'UTC',
            startTimeOrigin: 'user',
            deadlineAtUtcMs: DateTime(2099).millisecondsSinceEpoch,
            deadlineZoneId: 'UTC',
            isCompleted: false,
            scheduleRevision: 1,
            createdAtUtcMs: 0,
            updatedAtUtcMs: 0,
          ),
          reminders: const [],
          sources: const [],
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tasksStreamProvider.overrideWith((ref) => Stream.value(tasks)),
        ],
        child: const MaterialApp(home: TaskListPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('数电'));
    await tester.pumpAndSettle();
    expect(find.text('编辑任务'), findsOneWidget);
    expect(find.text('删除任务'), findsOneWidget);
    await tester.tap(find.text('批量选择'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsOneWidget);
    await tester.tap(find.byTooltip('批量删除'));
    await tester.pumpAndSettle();
    expect(find.text('删除所选任务？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<Checkbox>(find.byType(Checkbox))
          .map((box) => box.value),
      [false, false],
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
