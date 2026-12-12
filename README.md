# TaskLens V1.0

面向大学生的 **Android-first · Offline-first · Local-first** 本地优先任务管理应用。通过截图导入、离线中文 OCR 与本地规则解析，经用户人工核对确认后创建本地任务与系统级截止提醒，帮助避免错过学习通、雨课堂、教务系统及微信/QQ 群通知中的作业与任务截止时间。

## 冻结架构概览

- **UI 与业务层**：Flutter + Dart (`>=3.12.0`)，Material 3，Riverpod，go_router
- **本地单一事实源**：Drift + `sqlite3` 3.x（固定数据库文件 `tasklens.sqlite`，启用外键与 WAL）
- **离线中文 OCR**：`OcrEngine` 抽象 + Android ML Kit Text Recognition v2 Bundled 中文依赖（`com.google.mlkit:text-recognition-chinese:16.0.1`）
- **原生提醒层**：Kotlin `AlarmManager` + `BroadcastReceiver` + `NotificationManager`（只读查询 `native_reminder_projection`，通过 `ReminderGateway` MethodChannel 桥接）
- **隐私与备份边界**：声明 `INTERNET` 用于可选的豆包或 DeepSeek 识图。只有点击确认才向所选服务发送当前图片和本地时间。API Key 使用设备安全存储，离线 OCR 继续可用，、`android:allowBackup="false"`，并同时配置 Android 12+ `dataExtractionRules` 与 Android 11 及以下 `fullBackupContent`

## 当前开发阶段

- **阶段 0 + M0（进行中）**：工程骨架、GitHub Actions 云端构建、API 36 / 16 KB 对齐检查、OCR / SQLite / 原生提醒技术 Spike。
- 完整业务功能将严格按照 `M0 -> M1 -> M2 -> M3 -> M4 -> M5` 门禁逐步交付，详情见 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)。

## 本地与云端构建

### 云端 CI（GitHub Actions）
每次推送到 `main` 或提交 PR 会自动执行：
1. `flutter pub get` 与 `dart run build_runner build`
2. `dart format --output=none --set-exit-if-changed .`
3. `flutter analyze` 与 `flutter test`
4. `flutter build apk --release`
5. 合并 `AndroidManifest.xml` 权限审计、`zipalign -c -P 16 -v 4` 检查、所有 64 位 `.so` 的 `llvm-readelf -lW` 16 KB `LOAD` 段检查

### GitHub Secrets（正式签名发布用）
正式签名构建需在 GitHub 仓库 Settings -> Secrets and variables -> Actions 中配置：
- `ANDROID_KEYSTORE_BASE64`
- `ANDROID_KEYSTORE_PASSWORD`
- `ANDROID_KEY_ALIAS`
- `ANDROID_KEY_PASSWORD`
