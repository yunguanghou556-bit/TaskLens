# TaskLens V1.0 隐私、权限与安全规范

## 1. 权限最小化
V1.0 仅在 `AndroidManifest.xml` 中申请：
- `android.permission.POST_NOTIFICATIONS`
- `android.permission.SCHEDULE_EXACT_ALARM`
- `android.permission.RECEIVE_BOOT_COMPLETED`
- `android.permission.VIBRATE`

V1.0 **不主动声明 `INTERNET` 权限**，不申请存储通配权限、定位、联系人、无障碍或通知监听权限。选图统一通过系统 Photo Picker。

## 2. 备份排除与本地数据边界
- `android:allowBackup="false"`
- Android 12+ 配置 `res/xml/data_extraction_rules.xml`，Android 11 及以下配置 `res/xml/backup_rules.xml`，显式排除 `database`、`sharedpref`、`file`、`root`。
- 导入图片仅复制到 App 私有目录，绝不修改或删除用户系统相册原图。
- 脱敏日志禁止记录完整 OCR 文本、截图路径中的个人信息、姓名、学号或任务正文。
