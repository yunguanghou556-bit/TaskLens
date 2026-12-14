import 'package:flutter/material.dart' show BuildContext;
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/features/habits/editor.dart' show confirm;
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/domain/entities/reminder_models.dart';
import 'package:tasklens/domain/entities/task_models.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/services/reminders/android_delivery.dart';
import 'package:tasklens/domain/services/batch_parser.dart';
import 'package:uuid/uuid.dart';

final taskMutedProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => AndroidDelivery.taskMuted(id),
);

final tasksStreamProvider = StreamProvider<List<TaskItem>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.watchAllTasks();
});

final liveNowProvider = StreamProvider<DateTime>((ref) {
  final hasPending =
      ref.watch(tasksStreamProvider).value?.any((t) => !t.isCompleted) ?? false;
  final controller = StreamController<DateTime>();
  controller.add(DateTime.now());
  Timer? timer;
  if (hasPending) {
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!controller.isClosed) {
        controller.add(DateTime.now());
      }
    });
  }
  ref.onDispose(() {
    timer?.cancel();
    controller.close();
  });
  return controller.stream;
});

final statsResetAtUtcMsProvider = StreamProvider<int?>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.watchStatsResetAtUtcMs();
});

final reminderPreferencesProvider = FutureProvider<ReminderPreferences>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.loadReminderPreferences();
});

final permissionStateProvider = FutureProvider<ReminderPermissionState>((ref) {
  final gateway = ref.watch(reminderGatewayProvider);
  return gateway.getPermissionState();
});

final sourceAssetsProvider = FutureProvider<List<SourceAssetRow>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.getAllSourceAssets();
});

final referencedAssetIdsProvider = FutureProvider<Set<String>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.getReferencedSourceAssetIds();
});

final taskActionsProvider = Provider<TaskActionsController>((ref) {
  return TaskActionsController(ref);
});

class TaskActionsController {
  TaskActionsController(this._ref);

  final Ref _ref;
  static const Uuid _uuid = Uuid();

  Future<bool> createBatch(List<BatchEntry> entries, String? assetId) async {
    final db = _ref.read(appDatabaseProvider);
    final gateway = _ref.read(reminderGatewayProvider);
    final prefs = await db.loadReminderPreferences();
    final start = DateTime.now();
    final zone = start.timeZoneName;
    await db.transaction(() async {
      for (final entry in entries) {
        if (!entry.deadline.isAfter(start) || entry.title.trim().isEmpty) {
          throw ArgumentError();
        }
        await db.createTask(
          taskId: _uuid.v4(),
          title: entry.title,
          description: entry.notes,
          startAtUtcMs: start.millisecondsSinceEpoch,
          startZoneId: zone,
          startTimeOrigin: 'default_now',
          deadlineAtUtcMs: entry.deadline.millisecondsSinceEpoch,
          deadlineZoneId: zone,
          reminderOffsetsSeconds: prefs.defaultOffsetsSeconds,
          remindersEnabled: prefs.remindersEnabled,
          sourceAssetId: assetId,
          evidenceText: entry.evidence,
        );
      }
    });
    _ref.invalidate(sourceAssetsProvider);
    _ref.invalidate(referencedAssetIdsProvider);
    if (!prefs.remindersEnabled) return true;
    try {
      final result = await gateway.reconcile();
      return result.status == 'ok' && result.failedCount == 0;
    } catch (_) {
      return false;
    }
  }

  Future<String> createTask({
    required String title,
    String? courseName,
    String? description,
    required DateTime startAtLocal,
    required String startTimeOrigin,
    required DateTime deadlineAtLocal,
    String? deadlineOriginalText,
    TaskQuadrant? quadrant,
    List<int> reminderOffsetsMinutes = const [],
    List<int>? reminderOffsetsSeconds,
    required bool remindersEnabled,
    String? sourceAssetId,
    String? evidenceText,
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final gateway = _ref.read(reminderGatewayProvider);
    final taskId = _uuid.v4();
    final zoneId = DateTime.now().timeZoneName;

    await db.createTask(
      taskId: taskId,
      title: title,
      courseName: courseName,
      description: description,
      startAtUtcMs: startAtLocal.toUtc().millisecondsSinceEpoch,
      startZoneId: zoneId,
      startTimeOrigin: startTimeOrigin,
      deadlineAtUtcMs: deadlineAtLocal.toUtc().millisecondsSinceEpoch,
      deadlineZoneId: zoneId,
      deadlineOriginalText: deadlineOriginalText,
      quadrant: quadrant,
      reminderOffsetsMinutes: reminderOffsetsMinutes,
      reminderOffsetsSeconds: reminderOffsetsSeconds,
      remindersEnabled: remindersEnabled,
      sourceAssetId: sourceAssetId,
      evidenceText: evidenceText,
    );

    if (remindersEnabled) {
      await gateway.reconcile();
    }
    _ref.invalidate(sourceAssetsProvider);
    _ref.invalidate(referencedAssetIdsProvider);
    return taskId;
  }

  Future<void> muteTask(String id, int revision) async {
    final db = _ref.read(appDatabaseProvider);
    final gateway = _ref.read(reminderGatewayProvider);
    final ids = await db.transaction(() async {
      final task = await db.getTaskById(id);
      if (task == null ||
          task.isCompleted ||
          task.row.scheduleRevision != revision ||
          task.reminders.isEmpty) {
        return <int>[];
      }
      return db.updateTask(
        taskId: id,
        title: task.title,
        courseName: task.courseName,
        description: task.description,
        startAtUtcMs: task.row.startAtUtcMs,
        startZoneId: task.row.startZoneId,
        startTimeOrigin: task.row.startTimeOrigin,
        deadlineAtUtcMs: task.row.deadlineAtUtcMs,
        deadlineZoneId: task.row.deadlineZoneId,
        quadrant: task.quadrant,
        remindersEnabled: false,
      );
    });
    for (final oldId in ids) {
      await gateway.cancel(oldId);
    }
  }

  Future<void> updateTask({
    required String taskId,
    required String title,
    String? courseName,
    String? description,
    required DateTime startAtLocal,
    required String startTimeOrigin,
    required DateTime deadlineAtLocal,
    TaskQuadrant? quadrant,
    List<int> reminderOffsetsMinutes = const [],
    List<int>? reminderOffsetsSeconds,
    required bool remindersEnabled,
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final gateway = _ref.read(reminderGatewayProvider);
    final zoneId = DateTime.now().timeZoneName;

    final cancelledIds = await db.updateTask(
      taskId: taskId,
      title: title,
      courseName: courseName,
      description: description,
      startAtUtcMs: startAtLocal.toUtc().millisecondsSinceEpoch,
      startZoneId: zoneId,
      startTimeOrigin: startTimeOrigin,
      deadlineAtUtcMs: deadlineAtLocal.toUtc().millisecondsSinceEpoch,
      deadlineZoneId: zoneId,
      quadrant: quadrant,
      reminderOffsetsMinutes: reminderOffsetsMinutes,
      reminderOffsetsSeconds: reminderOffsetsSeconds,
      remindersEnabled: remindersEnabled,
    );
    final store = _ref.read(storeProvider);
    if ((await store.load()).plans.any((p) => p.task == taskId)) {
      await store.change((b) {
        for (final p in b.plans.where((p) => p.task == taskId && !p.archived)) {
          p.data['end'] = dayOf(deadlineAtLocal);
          p.data['deadline'] = deadlineAtLocal.millisecondsSinceEpoch;
        }
      });
    }
    for (final id in cancelledIds) {
      await gateway.cancel(id);
    }
    if (remindersEnabled) {
      await gateway.reconcile();
    }
  }

  Future<void> _linked(
    String id,
    BuildContext? context, {
    bool delete = false,
  }) async {
    final store = _ref.read(storeProvider);
    final matches = (await store.load()).plans.where((p) => p.task == id);
    if (matches.isEmpty || (!delete && matches.every((p) => p.archived))) {
      return;
    }
    final archive =
        context != null &&
        context.mounted &&
        await confirm(
          context,
          delete ? '删除任务后，如何处理关联打卡？' : '同时归档关联打卡计划？历史记录会保留。',
          yes: '归档计划',
          no: delete ? '转为独立计划' : '继续打卡',
        );
    if (!delete && !archive) return;
    await store.change((book) {
      for (final p in book.plans.where((p) => p.task == id)) {
        if (archive && !p.archived) {
          p.finishTimer(DateTime.now());
          p.data['archived'] = today;
        }
        if (delete) {
          p.data.remove('task');
          p.data.remove('deadline');
          if (!archive && !p.archived) p.data.remove('end');
        }
      }
    });
  }

  Future<void> setCompleted(
    String taskId, {
    required bool completed,
    BuildContext? context,
  }) async {
    if (completed) await _linked(taskId, context);

    final db = _ref.read(appDatabaseProvider);
    final gateway = _ref.read(reminderGatewayProvider);
    final cancelledIds = await db.setTaskCompleted(
      taskId,
      completed: completed,
    );
    for (final id in cancelledIds) {
      await gateway.cancel(id);
    }
    if (!completed) {
      await gateway.reconcile();
    }
  }

  Future<void> updateQuadrant(String taskId, TaskQuadrant? quadrant) async {
    await _ref.read(appDatabaseProvider).updateTaskQuadrant(taskId, quadrant);
  }

  Future<void> deleteTask(String taskId, {BuildContext? context}) async {
    await _linked(taskId, context, delete: true);
    final db = _ref.read(appDatabaseProvider);
    final gateway = _ref.read(reminderGatewayProvider);
    final storage = _ref.read(privateAssetStorageProvider);

    final result = await db.deleteTaskAndUnreferencedAssets(taskId);
    for (final id in result.cancelledNotificationIds) {
      await gateway.cancel(id);
    }
    for (final relPath in result.orphanAssetRelativePaths) {
      await storage.deleteByRelativePathIfExists(relPath);
    }
    _ref.invalidate(sourceAssetsProvider);
    _ref.invalidate(referencedAssetIdsProvider);
  }

  Future<void> saveReminderPreferences(ReminderPreferences prefs) async {
    await _ref.read(appDatabaseProvider).saveReminderPreferences(prefs);
    _ref.invalidate(reminderPreferencesProvider);
    await AndroidDelivery.sync(prefs);
    _ref.invalidate(permissionStateProvider);
    await _ref.read(reminderGatewayProvider).reconcile();
  }

  Future<void> resetStatsBaseline() async {
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    await _ref.read(appDatabaseProvider).setStatsResetAtUtcMs(nowMs);
  }

  Future<void> clearStatsResetBaseline() async {
    await _ref.read(appDatabaseProvider).setStatsResetAtUtcMs(null);
  }

  Future<int> pruneOrphanImages() async {
    final db = _ref.read(appDatabaseProvider);
    final storage = _ref.read(privateAssetStorageProvider);
    final paths = await db.pruneOrphanSourceAssets();
    for (final relPath in paths) {
      await storage.deleteByRelativePathIfExists(relPath);
    }
    _ref.invalidate(sourceAssetsProvider);
    _ref.invalidate(referencedAssetIdsProvider);
    return paths.length;
  }
}
