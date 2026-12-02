import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

class DeepLinkTaskPage extends StatelessWidget {
  const DeepLinkTaskPage({required this.taskId, super.key});

  final String taskId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('M0 通知深链验证')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.notifications_active, size: 48),
              const SizedBox(height: 16),
              Text(
                '已通过原生通知 PendingIntent 成功路由到目标任务页',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              SelectableText('传递的 taskId: $taskId'),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: () =>
                    context.go('/task/${Uri.encodeComponent(taskId)}'),
                icon: const Icon(Icons.open_in_new),
                label: const Text('查看任务详情'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => context.go('/'),
                icon: const Icon(Icons.arrow_back),
                label: const Text('返回首页'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
