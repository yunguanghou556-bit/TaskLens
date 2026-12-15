import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'package:tasklens/services/backup_codec.dart';
import 'package:tasklens/services/cloud_auth.dart';
import 'package:tasklens/services/cloud_backup.dart';
import 'package:tasklens/services/cloud_providers.dart';

class AccountBackupPage extends ConsumerStatefulWidget {
  const AccountBackupPage({super.key});

  @override
  ConsumerState<AccountBackupPage> createState() => _AccountBackupPageState();
}

class _AccountBackupPageState extends ConsumerState<AccountBackupPage> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  CloudAuthSession? _session;
  CloudAccountStatus? _accountStatus;
  CloudBackupMetadata? _cloudPreview;
  RollbackPreview? _rollbackPreview;
  EmailOtpChallenge? _challenge;
  String? _statusMessage;
  bool _isError = false;
  int _cooldownSeconds = 0;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _refreshState();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _startCooldown([int seconds = 60]) {
    _cooldownTimer?.cancel();
    setState(() => _cooldownSeconds = seconds);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_cooldownSeconds <= 1) {
        timer.cancel();
        setState(() => _cooldownSeconds = 0);
      } else {
        setState(() => _cooldownSeconds--);
      }
    });
  }

  String _deviceLabel() => Platform.isAndroid
      ? 'Android (${Platform.operatingSystemVersion.split(' ').first})'
      : Platform.operatingSystem;

  Future<void> _refreshState() async {
    setState(() {
      _loading = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final auth = ref.read(cloudAuthServiceProvider);
      final backup = ref.read(cloudBackupServiceProvider);
      final session = await auth.loadSavedSession();
      final rollback = await backup.readRollbackPreview();
      if (session == null) {
        if (!mounted) return;
        setState(() {
          _session = null;
          _accountStatus = null;
          _cloudPreview = null;
          _rollbackPreview = rollback;
        });
        return;
      }

      CloudAccountStatus? status;
      CloudBackupMetadata? preview;
      try {
        status = await auth.fetchAccountStatus();
        if (status.bound && !status.disabled) {
          preview = await backup.fetchCloudPreview();
        }
      } on CloudAuthException catch (e) {
        if (e.code == 'session_expired' || e.code == 'not_logged_in') {
          if (!mounted) return;
          setState(() {
            _session = null;
            _accountStatus = null;
            _cloudPreview = null;
            _rollbackPreview = rollback;
            _statusMessage = e.message;
            _isError = true;
          });
          return;
        }
        if (mounted) {
          _statusMessage = e.message;
          _isError = true;
        }
      } on CloudBackupException catch (e) {
        if (mounted) {
          _statusMessage = e.message;
          _isError = true;
        }
      }

      if (!mounted) return;
      setState(() {
        _session = session;
        _accountStatus = status;
        _cloudPreview = preview;
        _rollbackPreview = rollback;
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _sendOtp() async {
    if (_busy || _cooldownSeconds > 0) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final auth = ref.read(cloudAuthServiceProvider);
      final challenge = await auth.sendEmailOtp(_emailController.text);
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _statusMessage = '验证码已发送至 ${challenge.email}，10 分钟内有效';
        _isError = false;
      });
      _startCooldown();
    } on CloudAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyAndBind() async {
    final challenge = _challenge;
    if (_busy || challenge == null) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final auth = ref.read(cloudAuthServiceProvider);
      final backup = ref.read(cloudBackupServiceProvider);
      final db = ref.read(appDatabaseProvider);
      await auth.verifyEmailOtpAndAuthenticate(challenge, _codeController.text);
      await auth.bindCurrentInstallation(deviceLabel: _deviceLabel());

      ref.invalidate(cloudSessionProvider);
      _codeController.clear();
      _challenge = null;

      final preview = await backup.fetchCloudPreview();
      final hasLocal = await db.hasLocalUserData();
      await _refreshState();
      if (!mounted) return;

      if (preview != null) {
        final action = await showDialog<String>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('邮箱绑定成功'),
            content: Text(
              '云端已存在历史备份（${_formatSummary(preview.summary)}，更新于 ${_formatIso(preview.updatedAtIso)}）。'
              '${hasLocal ? '\n\n当前手机上也有数据，你希望如何处理？' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'keep'),
                child: const Text('保留本机数据'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, 'restore'),
                child: const Text('预览并恢复云端'),
              ),
            ],
          ),
        );
        if (action == 'restore' && mounted) {
          await _confirmAndRestore(preview);
        }
      } else {
        setState(() {
          _statusMessage = '邮箱绑定成功！原本地数据已完整保留，建议立即备份到云端';
          _isError = false;
        });
      }
    } on CloudAuthException catch (e) {
      ref.invalidate(cloudSessionProvider);
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backupNow({bool forceOverwrite = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final backup = ref.read(cloudBackupServiceProvider);
      final result = await backup.backupNow(
        forceOverwrite: forceOverwrite,
        deviceLabel: _deviceLabel(),
      );
      await _refreshState();
      if (!mounted) return;
      setState(() {
        _statusMessage =
            '云端备份成功（第 ${result.backupRevision} 版 · ${_formatSummary(result.summary)}）';
        _isError = false;
      });
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      if (e.code == 'revision_conflict' ||
          e.code == 'cross_account_confirm_required') {
        final choice = await showDialog<String>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: Text(
              e.code == 'cross_account_confirm_required'
                  ? '防串号确认'
                  : '云端已有更新版本',
            ),
            content: Text(
              '${e.message}'
              '${e.conflictUpdatedAtIso != null ? '\n云端更新时间：${_formatIso(e.conflictUpdatedAtIso!)}' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, 'cancel'),
                child: const Text('取消'),
              ),
              if (e.code == 'revision_conflict')
                TextButton(
                  onPressed: () => Navigator.pop(dialog, 'restore'),
                  child: const Text('先从云端恢复'),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, 'force'),
                child: const Text('仍以本机覆盖云端'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        setState(() => _busy = false);
        if (choice == 'force') {
          await _backupNow(forceOverwrite: true);
        } else if (choice == 'restore') {
          await _startRestoreFlow();
        }
        return;
      }
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } on CloudAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startRestoreFlow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final backup = ref.read(cloudBackupServiceProvider);
      final preview = await backup.fetchCloudPreview();
      if (!mounted) return;
      setState(() => _busy = false);
      if (preview == null) {
        setState(() {
          _statusMessage = '云端暂无可恢复的备份，本机数据保持不变';
          _isError = false;
        });
        return;
      }
      await _confirmAndRestore(preview);
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = e.message;
        _isError = true;
      });
    } on CloudAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = e.message;
        _isError = true;
      });
    }
  }

  Future<void> _confirmAndRestore(CloudBackupMetadata preview) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('确认从云端恢复'),
        content: Text(
          '云端备份版本：第 ${preview.backupRevision} 版\n'
          '备份时间：${_formatIso(preview.updatedAtIso)}\n'
          '内容摘要：${_formatSummary(preview.summary)}\n\n'
          '恢复将以云端为准替换本机任务、四象限、提醒设置与打卡记录，'
          '并在本机自动保存一份回滚副本以便撤回。本机照片与 DeepSeek 密钥不会被清除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final backup = ref.read(cloudBackupServiceProvider);
      final meta = await backup.restoreFromCloud();
      _invalidateAppProviders();
      await _refreshState();
      if (!mounted) return;
      setState(() {
        _statusMessage =
            '恢复完成（第 ${meta.backupRevision} 版 · ${_formatSummary(meta.summary)}），已重建本机提醒闹钟';
        _isError = false;
      });
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } on CloudAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rollbackRestore() async {
    final preview = _rollbackPreview;
    if (_busy || preview == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('撤回上次云端恢复'),
        content: Text(
          '将恢复到备份时间 ${DateTime.fromMillisecondsSinceEpoch(preview.savedAtUtcMs).toLocal().toString().substring(0, 16)} 保存的本机副本：\n'
          '${_formatSummary(preview.summary)}\n\n'
          '撤回后将重新生成对应的本机提醒闹钟。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认撤回'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final restored = await ref
          .read(cloudBackupServiceProvider)
          .rollbackLastRestore();
      _invalidateAppProviders();
      await _refreshState();
      if (!mounted) return;
      setState(() {
        _statusMessage = '已撤回上次恢复（${_formatSummary(restored.summary)}）';
        _isError = false;
      });
    } on CloudBackupException catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = e.message;
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('退出当前邮箱账号？'),
        content: const Text(
          '退出登录仅断开云端账号连接，不会删除本机当前的任务、打卡和设置。\n'
          '若稍后切换其他邮箱登录，请先确认已备份当前数据以防覆盖或串号。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await ref.read(cloudAuthServiceProvider).signOut();
      ref.invalidate(cloudSessionProvider);
      await _refreshState();
      if (!mounted) return;
      setState(() {
        _statusMessage = '已退出云端账号，本机任务与打卡已完整保留';
        _isError = false;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _invalidateAppProviders() {
    ref.invalidate(tasksStreamProvider);
    ref.invalidate(habitsProvider);
    ref.invalidate(dailyTotalsProvider);
    ref.invalidate(reminderPreferencesProvider);
    ref.invalidate(statsResetAtUtcMsProvider);
    ref.invalidate(permissionStateProvider);
  }

  String _formatSummary(BackupSummary s) =>
      '${s.taskCount} 条任务（${s.reminderCount} 条提醒）、${s.habitPlanCount} 个打卡计划（${s.habitLogCount} 条打卡）';

  String _formatIso(String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return raw.isEmpty ? '未知时间' : raw;
    return dt.toString().substring(0, 16);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(cloudConfigProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('账号与云备份'),
        actions: [
          IconButton(
            tooltip: '刷新状态',
            onPressed: _busy ? null : _refreshState,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                if (_statusMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: MaterialBanner(
                      backgroundColor: _isError
                          ? Theme.of(context).colorScheme.errorContainer
                          : Theme.of(context).colorScheme.primaryContainer,
                      content: Text(_statusMessage!),
                      actions: [
                        TextButton(
                          onPressed: () =>
                              setState(() => _statusMessage = null),
                          child: const Text('知道了'),
                        ),
                      ],
                    ),
                  ),
                if (!config.isConfigured)
                  const Card(
                    child: ListTile(
                      leading: Icon(Icons.warning_amber_rounded),
                      title: Text('当前构建缺少云端环境配置'),
                      subtitle: Text('本地使用不受影响，如需云备份请安装正式签名包'),
                    ),
                  )
                else if (_session == null)
                  _buildBindCard(context)
                else
                  _buildConnectedSection(context),
                const SizedBox(height: 12),
                if (_rollbackPreview != null) _buildRollbackCard(context),
                if (_rollbackPreview != null) const SizedBox(height: 12),
                _buildScopeNoticeCard(context),
              ],
            ),
    );
  }

  Widget _buildBindCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '绑定邮箱账号（免费）',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              '无需密码，通过邮箱验证码即可绑定当前邀请码并开启跨设备备份与换机恢复。绑定不会清空本机已有任务。',
              style: TextStyle(fontSize: 13, height: 1.45),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _emailController,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '邮箱地址',
                hintText: '例如 name@qq.com',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _codeController,
                    enabled: !_busy && _challenge != null,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    maxLength: 8,
                    decoration: const InputDecoration(
                      labelText: '邮箱验证码',
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: (_busy || _cooldownSeconds > 0) ? null : _sendOtp,
                  child: Text(
                    _cooldownSeconds > 0
                        ? '${_cooldownSeconds}s'
                        : (_challenge == null ? '发送验证码' : '重新发送'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: (_busy || _challenge == null)
                    ? null
                    : _verifyAndBind,
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('验证并绑定账号'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectedSection(BuildContext context) {
    final session = _session!;
    final status = _accountStatus;
    final preview = _cloudPreview;
    final disabled = status?.disabled == true;

    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.verified_user_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        session.email.isEmpty ? '已登录邮箱账号' : session.email,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Chip(
                      label: Text(
                        disabled
                            ? '邀请码已停用'
                            : (status?.bound == true ? '已绑定授权' : '待核验'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (status != null)
                  Text(
                    '已授权设备：${status.deviceCount} 台（支持多设备同时登录与恢复）',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 6),
                Text(
                  preview == null
                      ? '云端状态：尚无备份快照（仅本机有数据）'
                      : '最近云端备份：第 ${preview.backupRevision} 版 · ${_formatIso(preview.updatedAtIso)}\n'
                            '备份内容：${_formatSummary(preview.summary)}',
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      onPressed: (_busy || disabled) ? null : () => _backupNow(),
                      icon: const Icon(Icons.cloud_upload_outlined),
                      label: const Text('立即备份到云端'),
                    ),
                    OutlinedButton.icon(
                      onPressed: (_busy || disabled) ? null : _startRestoreFlow,
                      icon: const Icon(Icons.cloud_download_outlined),
                      label: const Text('从云端恢复到本机'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _signOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('退出登录'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRollbackCard(BuildContext context) {
    final preview = _rollbackPreview!;
    final savedText = DateTime.fromMillisecondsSinceEpoch(
      preview.savedAtUtcMs,
    ).toLocal().toString().substring(0, 16);
    return Card(
      child: ListTile(
        leading: const Icon(Icons.history),
        title: const Text('存在上次恢复前的本机副本'),
        subtitle: Text('保存于 $savedText · ${_formatSummary(preview.summary)}'),
        trailing: TextButton(
          onPressed: _busy ? null : _rollbackRestore,
          child: const Text('撤回恢复'),
        ),
      ),
    );
  }

  Widget _buildScopeNoticeCard(BuildContext context) {
    return const Card(
      child: Padding(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '备份范围与隐私说明',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 6),
            Text(
              '• 会备份：任务、四象限分类、提醒配置与节点、打卡计划与全部历史记录、统计重置基线、单任务静音偏好。\n'
              '• 不会备份（仅留在本机）：任务截图、打卡照片、DeepSeek API Key、邀请码激活凭据与登录令牌。\n'
              '• 换机提示：在新手机输入同一邮箱验证码即可恢复账号与结构化数据；原手机上的照片需自行留存。',
              style: TextStyle(fontSize: 12.5, height: 1.55),
            ),
          ],
        ),
      ),
    );
  }
}
