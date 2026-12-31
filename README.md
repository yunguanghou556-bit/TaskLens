<div align="center">

# TaskLens 1.4

**把课程截图变成带提醒的任务，用打卡记录每天的学习进度。**

[下载 Android 版](https://github.com/yunguanghou556-bit/TaskLens/releases/tag/v1.4.0) · [换机与备份](#换机与备份) · [开发指南](#开发指南) · [MIT 许可证](LICENSE)

</div>

## 打开即用

从 1.4 开始，安装后直接进入首页。手动建任务、四象限、打卡和本地提醒都可以离线使用，无需注册或激活。邮箱登录仅用于可选的云备份。

## 计时达标提醒

给「专业课复习」设定每天 60 分钟的目标。上午已完成 40 分钟，晚上继续正向计时或使用番茄钟，累计达到 60 分钟时，TaskLens 会发出达标提醒。

计时卡片显示今日进度。点击「暂停并保存」会保存本次时长，取消尚未触发的达标闹钟，并撤回对应通知。需要锁屏提醒时，请在系统设置中允许通知和准时提醒。

## 从收到通知到完成任务

| 页面 | 可以做什么 |
| --- | --- |
| 首页 | 导入作业通知或考试安排截图，用 DeepSeek 提取多条任务，核对日期和时间后批量保存。也可手动创建任务。 |
| 任务 | 查看截止时间，设置多个提前提醒，单独调整任务振动或静音。长按任务可编辑或删除。 |
| 四象限 | 将未分类任务拖入象限。卡片显示待办数量，点开查看该象限的任务。 |
| 打卡 | 关联已有任务，或独立创建学习、健身等计划。支持按次、数量和时长记录，可选多张照片，在日历中查看记录或补签。 |
| 统计 | 分别查看任务完成情况和打卡进度，了解哪些计划已经达标。 |

## 安装与更新

- **首次使用**　请使用 [v1.4.0 或以上的正式 APK](https://github.com/yunguanghou556-bit/TaskLens/releases)，旧安装包仍保留原有的启动限制。
- **更新已有版本**　直接覆盖安装同签名的新版 APK。请勿先卸载或清除应用数据。
- **使用截图识别**　在「设置 → 云端识图」配置 DeepSeek API Key。仅在确认后发送当前图片和本地时间。不使用云端识图也可以手动建任务。

## 换机与备份

任务和打卡记录默认保存在本机。云端备份用于恢复结构化数据，新账号需服务端支持 1.4，详见[部署说明](docs/account_backup.md)。**换机前请在旧手机完成备份，并确认上传成功。**

1. 在旧手机打开「设置 → 账号与云备份」，用邮箱验证码登录。
2. 上传备份，核对云端记录的时间和内容。另行保存需要保留的图片。
3. 在新设备上用同一邮箱登录，预览云端备份并确认恢复。恢复前应用会保存本机回滚副本。

| 云备份包含 | 仅保存在本机 |
| --- | --- |
| 任务、四象限分类、提醒配置与节点、单任务静音偏好 | 任务截图、打卡照片 |
| 打卡计划、历史记录、统计重置基线 | DeepSeek API Key、设备标识、登录令牌 |

多台设备可以使用同一账号。若另一台设备已更新云端备份，上传时会提示版本冲突。请先核对最新备份，避免覆盖需要保留的记录。

## 版本记录

| 版本 | 主要更新 |
| --- | --- |
| [1.4](https://github.com/yunguanghou556-bit/TaskLens/tree/v1.4.0) | 开源，首次安装直接进入首页；云端备份改为独立的邮箱登录 |
| [1.3](https://github.com/yunguanghou556-bit/TaskLens/tree/v1.3.0) | 正向计时与番茄钟达标提醒、今日进度提示、暂停后取消提醒 |
| [1.2](https://github.com/yunguanghou556-bit/TaskLens/tree/v1.2.0) | 官网版本检查、国内下载入口、官网五个页面的交互演示 |
| [1.1](https://github.com/yunguanghou556-bit/TaskLens/tree/v1.1.0) | 邮箱验证码登录、多设备恢复、云端备份和本机回滚 |
| 1.0 | 截图批量建任务、四象限、打卡与统计 |

## 开发指南

| 模块 | 技术与代码入口 |
| --- | --- |
| 界面与状态 | Flutter、Dart、Material 3、Riverpod、go_router · [功能模块](lib/features) |
| 本地存储 | Drift、SQLite · [数据库](lib/data/database) |
| Android 提醒 | Kotlin、AlarmManager、BroadcastReceiver · [原生提醒](android/app/src/main/kotlin/com/tasklens/app/reminder) |
| 账号与备份 | 腾讯云 CloudBase Auth、PostgreSQL、行级安全策略 · [账号与备份指南](docs/account_backup.md) |
| 原生处理与测试 | C、C++、Python · [原生模块测试](scripts/test_native.py) · [16 KB 对齐检查](scripts/check_16kb_alignment.py) |

使用 [.fvmrc](.fvmrc) 指定的 Flutter 版本，在项目根目录运行以下命令。构建对应发布版时，先切换至上表中的版本标签。

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze
flutter test
flutter build apk --debug
```

默认构建不使用云账号服务。如需接入自己的 CloudBase 环境，请按[部署说明](docs/account_backup.md)配置客户端参数。正式覆盖包需要沿用原发布签名。签名配置与自动检查见 [CI 工作流](.github/workflows/ci.yml) 和 [发布工作流](.github/workflows/release.yml)。请勿提交签名私钥或管理员凭据。

## 开源许可

项目原创代码按 [MIT License](LICENSE) 发布。第三方组件遵循各自的许可。
