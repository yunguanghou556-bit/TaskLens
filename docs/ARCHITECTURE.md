# TaskLens V1.0 架构设计（TL-ARCH-V1.0）

## 1. 总体分层与职责边界

```text
Flutter UI (Material 3 / Riverpod / go_router)
   └── Domain (实体 / UseCases / 规则解析 / 状态派生)
          └── Data (Drift SQLite / 私有文件管理 / Schedule Outbox)
                 ├── OCR Engine Port  ──▶ Android ML Kit Bundled 中文 OCR
                 └── ReminderGateway  ──▶ Kotlin (AlarmManager / Receiver / NotificationManager)
                                              ▲ 只读投影查询 (native_reminder_projection)
```

### 硬性隔离边界
- **UI 层**：禁止直接执行 SQL，禁止直接调用 `AlarmManager`，禁止用 `Timer` / `Future.delayed` 充当后台提醒。
- **Domain / OCR 层**：OCR 仅输出带原文证据的候选结果，绝不未经待确认页直接创建任务，绝不自动判断四象限。
- **Kotlin 原生层**：仅负责通知渠道、权限检查、系统闹钟调度、系统广播恢复及只读查询 `native_reminder_projection`；严禁修改 `tasks` 主表或执行数据库迁移。

## 2. 数据一致性模型
采用 **SQLite 单一事实源 + `schedule_outbox` + 幂等对账 + `schedule_revision` 原生投影校验**：
1. 任务创建/修改/完成/删除时，Dart 在同一 SQLite 事务中更新主表、提醒表、`native_reminder_projection` 与 `schedule_outbox`。
2. 事务提交后调用 `ReminderGateway` 同步系统 `AlarmManager`。
3. 闹钟触发时，`ReminderReceiver` 读取只读投影核验 `active=1`、`is_completed=0` 与 `schedule_revision` 一致性，阻断陈旧通知。
4. App 启动、回到前台、重启、升级、时间/时区变化与精确闹钟授权后执行幂等对账（滚动窗口上限 400 条）。
