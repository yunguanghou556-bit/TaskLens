# 邮箱登录与云端备份

TaskLens 1.4 本地使用无需联网或登录。设置中的云端备份是可选功能。登录不会自动覆盖本机数据，恢复前先预览并确认。

## 自行部署

1. 在自己的 CloudBase 环境中开启邮箱验证码登录。仅允许验证后的用户获得 authenticated 身份；不要将匿名访客映射为该角色。设置发信频率和用量上限。
2. 在测试环境执行 [account_backup.sql](../cloud/account_backup.sql)，再执行 [test_account_backup.sql](../cloud/test_account_backup.sql)。测试脚本需要模拟角色和 JWT 声明，仅用于测试库。
3. 新建本地文件 cloud/client.local.json，包含 TASKLENS_ENV 和 TASKLENS_PUBLISHABLE_KEY 两个字符串。使用自己的环境 ID 和客户端匿名公钥，不要填写管理密钥。官方构建使用 cloud/client.json。
4. 运行 flutter build apk --debug --dart-define-from-file=cloud/client.local.json，验证两台设备分别登录同一邮箱后的备份与恢复。

## 从旧版升级

先备份数据库并安排用户升级到 1.4。新客户端可直接启动；旧服务器仍可能拒绝新账号的云备份。迁移脚本保留已有备份、已关联账号和停用状态，不删除旧凭据表。它会撤下旧版激活与绑定接口，旧客户端将无法再进行启动复检或首次绑定。不要在仍需支持旧客户端的环境直接执行。

设备标识仅用于登记。备份按 auth.uid() 和账号状态通过行级安全策略隔离，匿名用户不能读写。备份不含图片、模型密钥、设备凭据或会话令牌。停用云备份账号不影响本机使用。
