import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/features/scan/share_import.dart';
import 'dart:async';
import 'package:tasklens/features/tasks/task_providers.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/app/router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/services/cloud_providers.dart';

class TaskLensApp extends ConsumerStatefulWidget {
  const TaskLensApp({super.key});

  @override
  ConsumerState<TaskLensApp> createState() => _TaskLensAppState();
}

class _TaskLensAppState extends ConsumerState<TaskLensApp> {
  AppLifecycleListener? lifecycle;
  Future<void> refreshPlans() async {
    final store = ref.read(storeProvider);
    await store.resume();
    await store.sync();
  }

  late final ReminderGateway _gateway;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      lifecycle = AppLifecycleListener(onResume: refreshPlans);
      shareBridge.setMethodCallHandler((call) async {
        if (call.method == 'habitChanged' && mounted) await refreshPlans();
        if (call.method == 'quietTask' && mounted) {
          ref.invalidate(taskMutedProvider(call.arguments as String));
        }
        if (call.method == 'muted') {
          await _applyMutes();
        }
        if (call.method == 'incoming') {
          await _receive();
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_applyMutes());
          unawaited(_receive());
          unawaited(refreshPlans());
          unawaited(_checkPendingRestoreNotice());
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_checkPendingRestoreNotice());
      });
    }
    _gateway = ref.read(reminderGatewayProvider);
    final router = ref.read(routerProvider);
    _gateway.setDeepLinkHandler((taskId) {
      router.go('/task/${Uri.encodeComponent(taskId)}');
    });

    // 启动后异步执行一次幂等对账，不阻塞首帧渲染
    unawaited(
      _gateway
          .reconcile()
          .catchError((_) => throw StateError('startup_reconcile_failed'))
          .then<void>((_) {}, onError: (_) {}),
    );
  }

  Future<void> _applyMutes() async {
    try {
      final keys =
          await shareBridge.invokeListMethod<String>('pendingMutes') ?? [];
      for (final key in keys) {
        if (!mounted) return;
        final split = key.indexOf(':');
        if (split < 1) continue;
        await ref
            .read(taskActionsProvider)
            .muteTask(
              key.substring(split + 1),
              int.parse(key.substring(0, split)),
            );
        await shareBridge.invokeMethod<void>('ackMute', {'key': key});
      }
    } catch (_) {
      // 未确认的关闭操作仍由原生层拦截，在下次回到前台时重试。
    }
  }

  Future<void> _receive() async {
    final text = await shareBridge.invokeMethod<String>('receive');
    if (mounted && text != null && text.trim().isNotEmpty) {
      unawaited(
        ref.read(routerProvider).push<void>('/shared-text', extra: text),
      );
    }
  }

  Future<void> _checkPendingRestoreNotice() async {
    try {
      final config = ref.read(cloudConfigProvider);
      if (!config.isConfigured) return;
      final store = ref.read(keyValueSecretStoreProvider);
      final flag = await store.read(config.pendingRestoreNoticeKey);
      if (flag != '1' || !mounted) return;
      await store.delete(config.pendingRestoreNoticeKey);
      if (!mounted) return;
      unawaited(ref.read(routerProvider).push<void>('/settings/account'));
    } catch (_) {
      // 安全存储不可用时不阻断启动。
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) {
      lifecycle?.dispose();
      shareBridge.setMethodCallHandler(null);
    }
    _gateway.setDeepLinkHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid) {
      ref.listen(dateProvider, (prev, next) {
        if (prev?.value != null && prev?.value != next.value) {
          unawaited(refreshPlans());
        }
      });
    }
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'TaskLens',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: TaskLensTheme.light(),
      darkTheme: TaskLensTheme.dark(),
      themeMode: ThemeMode.system,
      routerConfig: router,
    );
  }
}
