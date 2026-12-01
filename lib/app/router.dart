import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/features/m0_spike/deep_link_task_page.dart';
import 'package:tasklens/features/m0_spike/m0_spike_hub_page.dart';

final initialDeepLinkTaskIdProvider = Provider<String?>((ref) => null);

final routerProvider = Provider<GoRouter>((ref) {
  final initialTaskId = ref.watch(initialDeepLinkTaskIdProvider);
  final initialLocation = (initialTaskId != null && initialTaskId.isNotEmpty)
      ? '/spike/task/${Uri.encodeComponent(initialTaskId)}'
      : '/';

  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const M0SpikeHubPage(),
      ),
      GoRoute(
        path: '/spike/task/:taskId',
        builder: (context, state) {
          final taskId = state.pathParameters['taskId'] ?? 'unknown';
          return DeepLinkTaskPage(taskId: taskId);
        },
      ),
    ],
  );
});
