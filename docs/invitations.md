# TaskLens 邀请版

当前环境已经初始化。首次部署到新环境时，管理员在 CloudBase PostgreSQL 的空白 SQL 编辑页执行 cloud/invitations.sql，再在另一空白页执行 cloud/test_invitations.sql。测试在异常处理块内自动回滚模拟数据。同版本初始化脚本可以重复执行，保留原有表和激活状态。请在新建的空白查询中粘贴完整脚本，尤其保留最后的 commit。日常增加邀请码只执行新批次的 import.sql。

## 发码

1. 在项目根目录执行 `python scripts/invites.py "D:/Documents/chatgpt/10_GitHub项目/TaskLens/邀请码/第二批" --count 10`。每批使用一个新目录。
2. 管理员在 CloudBase PostgreSQL 新建空白查询，只执行本批 import.sql。重复导入不会重置激活状态。
3. 自己保管 codes.txt，每人私发一行。任何人拿到未使用的码都可以抢先激活。可按行号在 import.sql 找到对应哈希。
4. 查看使用状态可执行以下查询。

```sql
select code_hash, activated_at, disabled from tasklens_private.invites order by activated_at desc nulls last;
```

管理员可用以下语句停用单个码。把占位内容换成对应行的哈希。换机时先停旧码，再发新码。

```sql
update tasklens_private.invites set disabled = true where code_hash = '替换为对应哈希';
```

## 打包

手动运行 TaskLens Android CI，或执行 `flutter build apk --release --dart-define-from-file=cloud/invite-build.json`。所有新构建强制经过激活页，缺少配置时禁止进入。旧版无法远程停用，覆盖安装邀请版后首次进入需激活。配置文件仅使用客户端 Publishable Key，禁止替换为服务端密钥。

首次启动需联网。每次安装生成随机凭据并写入安全存储，云端只在表内保存邀请码和凭据的哈希及激活时间等状态。未绑定个人身份。覆盖更新应保留凭据，清除应用数据或重新安装要领新码。每次冷启动检查缓存，距上次验证满一天时联网检查，网络出错最多宽限至上次验证后七天。停用不会立即中断已运行的应用。时间判断依赖设备时钟。纯本地功能不能防止修改过的客户端绕开入口。

上线前验证同签名覆盖升级、首启、重复用码、断网和通知跳转，并确认云环境有效期。云环境失效且超出宽限期后用户无法进入邀请版。邀请码不提供任务备份或恢复。
