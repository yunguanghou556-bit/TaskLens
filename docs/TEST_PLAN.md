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
