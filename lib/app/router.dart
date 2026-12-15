import 'package:tasklens/features/scan/share_import.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:tasklens/features/home/home_dashboard_page.dart';
import 'package:tasklens/features/m0_spike/deep_link_task_page.dart';
import 'package:tasklens/features/m0_spike/m0_spike_hub_page.dart';
import 'package:tasklens/features/quadrants/quadrants_page.dart';
import 'package:tasklens/features/scan/image_import_page.dart';
import 'package:tasklens/features/settings/account_backup_page.dart';
import 'package:tasklens/features/settings/image_manager_page.dart';
import 'package:tasklens/features/settings/privacy_permissions_page.dart';
import 'package:tasklens/features/settings/reminder_settings_page.dart';
import 'package:tasklens/features/settings/settings_page.dart';
import 'package:tasklens/features/shell/main_shell_page.dart';
import 'package:tasklens/features/stats/stats_page.dart';
import 'package:tasklens/features/tasks/task_detail_page.dart';
import 'package:tasklens/features/tasks/task_editor_page.dart';
import 'package:tasklens/features/tasks/task_list_page.dart';

final initialDeepLinkTaskIdProvider = Provider<String?>((ref) => null);
final initialRouteOverrideProvider = Provider<String?>((ref) => null);

final routerProvider = Provider<GoRouter>((ref) {
  final initialTaskId = ref.watch(initialDeepLinkTaskIdProvider);
  final routeOverride = ref.watch(initialRouteOverrideProvider);

  final String initialLocation;
  if (initialTaskId != null && initialTaskId.isNotEmpty) {
    initialLocation = '/task/${Uri.encodeComponent(initialTaskId)}';
  } else if (routeOverride != null && routeOverride.isNotEmpty) {
    initialLocation = routeOverride;
  } else {
    initialLocation = '/';
  }

  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return MainShellPage(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const HomeDashboardPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/tasks',
                builder: (context, state) => const TaskListPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/quadrants',
                builder: (context, state) => const QuadrantsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/stats',
                builder: (context, state) => const StatsPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/shared-text',
        builder: (_, state) => ShareImport(text: state.extra as String? ?? ''),
      ),
      GoRoute(
        path: '/scan',
        builder: (context, state) => const ImageImportPage(),
      ),
      GoRoute(
        path: '/task/new',
        builder: (context, state) =>
            TaskEditorPage(args: state.extra as TaskEditorArgs?),
      ),
      GoRoute(
        path: '/task/:taskId',
        builder: (context, state) {
          final taskId = state.pathParameters['taskId'] ?? '';
          return TaskDetailPage(taskId: taskId);
        },
      ),
      GoRoute(
        path: '/task/:taskId/edit',
        builder: (context, state) =>
            TaskEditorPage(args: state.extra as TaskEditorArgs?),
      ),
      GoRoute(
        path: '/settings/account',
        builder: (context, state) => const AccountBackupPage(),
      ),
      GoRoute(
        path: '/settings/reminders',
        builder: (context, state) => const ReminderSettingsPage(),
      ),
      GoRoute(
        path: '/settings/images',
        builder: (context, state) => const ImageManagerPage(),
      ),
      GoRoute(
        path: '/settings/privacy',
        builder: (context, state) => const PrivacyPermissionsPage(),
      ),
      GoRoute(
        path: '/m0-spike',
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
