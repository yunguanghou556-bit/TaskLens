import 'package:tasklens/features/scan/share_import.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/app/router.dart';
import 'package:tasklens/app/theme.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';

class TaskLensApp extends ConsumerStatefulWidget {
  const TaskLensApp({super.key});

  @override
  ConsumerState<TaskLensApp> createState() => _TaskLensAppState();
}

class _TaskLensAppState extends ConsumerState<TaskLensApp> {
  late final ReminderGateway _gateway;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      shareBridge.setMethodCallHandler((call) async {
        if (call.method == 'incoming') {
          await _receive();
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_receive());
        }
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

  Future<void> _receive() async {
    final text = await shareBridge.invokeMethod<String>('receive');
    if (mounted && text != null && text.trim().isNotEmpty) {
      unawaited(
        ref.read(routerProvider).push<void>('/shared-text', extra: text),
      );
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) {
      shareBridge.setMethodCallHandler(null);
    }
    _gateway.setDeepLinkHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'TaskLens',
      debugShowCheckedModeBanner: false,
      theme: TaskLensTheme.light(),
      darkTheme: TaskLensTheme.dark(),
      themeMode: ThemeMode.system,
      routerConfig: router,
    );
  }
}
