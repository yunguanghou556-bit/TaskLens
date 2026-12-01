# TaskLens V1.0 数据库设计

## 1. 文件与并发协议
- **固定文件名**：`tasklens.sqlite`
- **路径一致性**：Dart 通过 Kotlin `ReminderMethodChannel.getDatabaseCanonicalPath()` 获取 `context.getDatabasePath("tasklens.sqlite").canonicalPath`，确保两端指向绝对一致的规范路径。
- **SQLite 模式**：启用 `PRAGMA foreign_keys = ON`、`PRAGMA journal_mode = WAL`、`PRAGMA busy_timeout = 3000`。
- **读写分离**：Dart/Drift 是唯一写入者；Kotlin 原生层仅以 `SQLiteDatabase.OPEN_READONLY` 读取 `native_reminder_projection`。

## 2. 核心表清单（V1.0 基线）
1. `tasks`：任务主表（含 `start_at_utc_ms`, `start_zone_id`, `start_time_origin`, `deadline_at_utc_ms`, `deadline_zone_id`, `quadrant`, `is_completed`, `schedule_revision` 等）。
2. `source_assets`：App 私有目录图片副本与原图 `original_sha256`。
3. `task_sources`：`tasks` 与 `source_assets` 多对多关联及 `evidence_text`。
4. `reminders`：每个任务的提醒节点（`platform_notification_id` 严格落在 `1..2_147_483_647` 受控递增）。
5. `native_reminder_projection`：Kotlin `ReminderReceiver` 专用只读投影表（含 `projection_version`）。
6. `schedule_outbox`：待执行系统闹钟命令队列（幂等 `command_key`、重试次数与退避状态）。
7. `app_settings`：本地偏好与筛选记忆。
