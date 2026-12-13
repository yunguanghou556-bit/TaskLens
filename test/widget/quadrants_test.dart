import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/quadrants/quadrants_page.dart';
import 'package:tasklens/features/tasks/task_providers.dart';

void main() {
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
