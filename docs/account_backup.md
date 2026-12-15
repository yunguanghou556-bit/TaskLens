# TaskLens 邮箱账号与云端备份指南

本阶段在保留现有邀请码门禁（`cloud/invitations.sql`）的前提下，增加免费 **CloudBase 邮箱验证码登录 + 多设备恢复授权 + PostgreSQL 结构化云备份**。

## 1. CloudBase 控制台准备（免费）

1. 登录腾讯云开发 CloudBase 控制台，进入环境 `thoughtless-mole-d8e6mfu94e17736`。
2. 打开 **身份认证 -> 登录方式**：
   - 开启 **邮箱验证码登录**（使用平台内置免费发信即可；如日发送量达到上限，可在同一页面免费配置个人 QQ 邮箱 `smtp.qq.com` 或 163 邮箱自定义 SMTP）。
3. 打开 **数据库（PostgreSQL）-> SQL 编辑**：
   - 新建空白查询页，完整粘贴并执行 `cloud/account_backup.sql`（幂等脚本，不会重置已有邀请码和绑定状态）。
   - 再新建一个空白查询页，执行 `cloud/test_account_backup.sql` 验证权限隔离、多设备恢复和防绕过逻辑（内部自动回滚测试数据）。

## 2. 安全边界与产品规则

- **防绕过邀请码**：门禁前的“已有账号，邮箱登录恢复”会先验证邮箱验证码，再调用 `public.tasklens_restore_device` 检查该 `auth.uid()` 是否已绑定有效且未停用的邀请码。未绑定邀请码的新邮箱会被直接拒绝并登出。
- **单码唯一绑定，支持多设备**：每个邀请码只能绑定 1 个账号（`bound_user_id` 唯一），绑定后原码不可被其他人再次兑换；已绑定账号可在多台设备登录恢复，设备记录写入 `tasklens_private.user_devices`。
- **停用联动**：管理员停用某个邀请码（`update tasklens_private.invites set disabled = true where ...`）后，该账号下所有设备的冷启动复检、换机恢复和云端备份读写会同时失效。
- **备份范围**：第一阶段仅备份结构化数据（任务、四象限、逻辑提醒配置、打卡计划与记录、统计重置时间、单任务静音偏好），不启用云存储、不上传图片；任务截图、打卡照片、DeepSeek API Key、登录令牌与安装凭据均只保存在本机。

## 3. 管理员常用查询

查看邀请码与绑定账号状态：

```sql
select
  code_hash,
  activated_at,
  bound_user_id,
  bound_at,
  disabled
from tasklens_private.invites
order by bound_at desc nulls last, activated_at desc nulls last;
```

查看某账号已授权的设备数（仅哈希与设备名）：

```sql
select user_id, count(*) as devices, max(last_seen_at) as last_seen
from tasklens_private.user_devices
group by user_id;
```

## 4. 后续扩展微信 / QQ 登录说明

本阶段已以 CloudBase Auth V3 的统一 `auth.uid()` 作为账号主键。待后续具备微信开放平台企业/个体户资质（300 元/年认证）或 QQ 互联个人软著与 APP 备案后，可在已登录账号页面调用 CloudBase `bindWithProvider` 关联 `wx_open` 或 `qq`，已有云备份与邀请码绑定无需迁移。
