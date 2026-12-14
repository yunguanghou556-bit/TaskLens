import 'package:drift/native.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/quadrants/quadrants_page.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

void main() {
  testWidgets('拖入后仅更新数量，移回未分类恢复任务', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.createTask(
        taskId: 'sample',
        title: '实验报告',
        startAtUtcMs: 0,
        startZoneId: 'UTC',
        startTimeOrigin: 'user',
        deadlineAtUtcMs: DateTime(2099).millisecondsSinceEpoch,
        deadlineZoneId: 'UTC',
        remindersEnabled: false,
      );
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: QuadrantsPage()),
      ),
    );
    await tester.pumpAndSettle();
    final target = find.byKey(const ValueKey('zone-II'));
    final before = tester.getSize(target);
    await tester.longPress(find.text('实验报告'));
    await tester.pumpAndSettle();
    expect(find.text('编辑任务'), findsOneWidget);
    await tester.tap(find.text('删除任务'));
    await tester.pumpAndSettle();
    expect(find.text('确认删除任务？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_indicator_rounded)),
    );
    await tester.pump(const Duration(milliseconds: 650));
    await drag.moveTo(tester.getCenter(target));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getSize(target), before);
    expect(find.text('实验报告'), findsNothing);
    expect(
      find.descendant(of: target, matching: find.text('1')),
      findsOneWidget,
    );
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(find.text('实验报告'), findsOneWidget);
    await tester.tap(find.byTooltip('调整分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移回未分类'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('返回四象限'));
    await tester.pumpAndSettle();
    expect(find.text('实验报告'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
  });

  testWidgets('象限高度不随数量变化，点开仅显示当前象限待办', (tester) async {
    final rows = [
      for (var i = 0; i < 14; i++)
        TaskItem(
          row: TaskRow(
            id: '$i',
            title: '课程$i',
            startAtUtcMs: 0,
            startZoneId: 'UTC',
            startTimeOrigin: 'user',
            deadlineAtUtcMs: DateTime(2099).millisecondsSinceEpoch,
            deadlineZoneId: 'UTC',
            isCompleted: i == 1,
            quadrant: i == 0 ? 'I' : 'II',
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
          tasksStreamProvider.overrideWith((ref) => Stream.value(rows)),
          quadrantCountsProvider.overrideWith(
            (ref) => Stream.value([1, 12, 0, 0]),
          ),
          unclassifiedProvider.overrideWith((ref) => Stream.value(<TaskRow>[])),
        ],
        child: const MaterialApp(home: QuadrantsPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
    expect(find.text('课程2'), findsNothing);
    final heights = TaskQuadrant.values.map(
      (q) => tester.getSize(find.byKey(ValueKey('zone-${q.code}'))).height,
    );
    expect(heights.toSet().length, 1);
    await tester.tap(find.text('重要但不紧急'));
    await tester.pumpAndSettle();
    expect(find.text('课程2'), findsOneWidget);
    expect(find.text('课程1'), findsNothing);
    expect(find.text('课程0'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
