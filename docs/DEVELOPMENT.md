# TaskLens V1.0 开发指南与阶段门禁

## 1. 工具链基线
- Flutter：`3.47.9`（见 `.fvmrc`）
- Dart：`>=3.12.0`
- Android：`compileSdk 36` / `targetSdk 36` / `minSdk 23`
- AGP：`9.3.1` / Gradle：`9.5.0` / JDK：21（兼容 >=17）

## 2. 里程碑阶段
- **阶段 0**：工程骨架、Gradle Wrapper 与 GitHub Actions 云端构建闭环
- **M0**：Android API 36 / 16 KB 对齐检查、OCR Bundled 中文 Spike、SQLite WAL 并发 Spike、原生提醒 Spike
- **M1**：7 表完整 Schema 与任务 CRUD 离线闭环
- **M2**：Kotlin 提醒引擎、Outbox 重试与 400 条滚动队列对账
- **M3**：图片预处理、本地规则解析器与待确认页交互
- **M4**：四象限视图、权限诊断页与 Release 发布候选
- **M5**：无 GMS / 主流国产机型真机 Beta 验证
