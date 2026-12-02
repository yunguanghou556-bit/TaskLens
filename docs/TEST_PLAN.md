# TaskLens V1.0 测试与验收计划

## M0 门禁验收项
1. **Android 构建与 16 KB 门禁**：
   - `flutter analyze` 与 `flutter test` 零错误通过
   - `flutter build apk --release` 成功产出包
   - `zipalign -c -P 16 -v 4 app-release.apk` 通过
   - 使用 `llvm-readelf -lW` 检查 APK 内所有 64 位 `.so`（`arm64-v8a` / `x86_64`）的 `LOAD` 段对齐 `>= 0x4000`
   - 合并后 `AndroidManifest.xml` 权限与备份属性审计通过
2. **OCR Spike**：离线中文识别、预处理缩放与内存耗时记录、无 GMS 真机验证。
3. **SQLite Spike**：固定路径 canonical path 一致性、WAL 模式、Dart 写 + Kotlin 只读并发与短超时失败保护。
4. **原生提醒 Spike**：`task_deadline_reminders` 渠道、精确/非精确降级、revision 拦截旧通知、重启/升级/时间时区广播恢复。

## 真机断网与权限边界专项测试计划（未在 CI 自动执行，需真机手工验证）
> [!NOTE]
> 移除 `android.permission.INTERNET` 仅表示系统在 Manifest 层面不授予应用网络访问权限，**不等同于彻底消除 SDK 内部遥测调度逻辑或网络状态读取路径**（当前保守方案保留 `ACCESS_NETWORK_STATE` 与 DataTransport 组件）。必须区分“权限声明”“实际网络请求”和“SDK 遥测行为”，并在真机上完成以下实测：

1. **断网状态启动 App**：开启飞行模式（关闭 Wi-Fi 与移动数据），冷启动 Release APK，确认主页正常渲染、无崩溃或阻塞弹窗。
2. **离线中文 OCR**：在断网状态下导入含中文作业/截止时间的截图，确认 Bundled 中文 OCR 正常返回识别结果且不触发在线模型下载失败报错。
3. **SQLite 任务保存**：将 OCR 解析或手动录入的任务写入本地数据库，杀进程重启后确认任务数据持久化完整。
4. **创建和触发本地提醒**：创建临近时间提醒，验证通知渠道 `task_deadline_reminders` 正常弹出提醒。
5. **Logcat 异常排查**：全程抓取 `adb logcat`，重点检索 `SecurityException`、`mlkit`、`datatransport`、`TransportRuntime`、`CctTransportBackend` 等关键字，确认是否出现因缺少 `INTERNET` 权限导致的未捕获异常或 ML Kit 初始化受阻（若存在被 SDK 内部吞掉的非致命异常也应记录级别与堆栈）。
