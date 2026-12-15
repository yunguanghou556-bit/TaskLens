import 'dart:io';
import 'package:tasklens/services/reminders/android_delivery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tasklens/app/app.dart';
import 'package:tasklens/app/invite_gate.dart';
import 'package:tasklens/app/router.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/services/reminders/method_channel_reminder_gateway.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final logger = SanitizedLogger();
  final gateway = MethodChannelReminderGateway(logger: logger);

  String canonicalPath;
  if (Platform.isAndroid) {
    canonicalPath = await gateway.getDatabaseCanonicalPath();
  } else {
    final dir = await getApplicationSupportDirectory();
    canonicalPath = p.join(dir.path, 'tasklens.sqlite');
  }

  final database = AppDatabase.openAtPath(canonicalPath);
  String? initialTaskId;
  if (Platform.isAndroid) {
    await AndroidDelivery.sync(await database.loadReminderPreferences());
    initialTaskId = await gateway.consumeInitialDeepLinkTaskId();
  }

  runApp(
    ProviderScope(
      retry: (retryCount, error) => null,
      overrides: [
        sanitizedLoggerProvider.overrideWithValue(logger),
        reminderGatewayProvider.overrideWithValue(gateway),
        databaseCanonicalPathProvider.overrideWithValue(canonicalPath),
        appDatabaseProvider.overrideWithValue(database),
        initialDeepLinkTaskIdProvider.overrideWithValue(initialTaskId),
      ],
      child: const bool.fromEnvironment('TASKLENS_INVITE_REQUIRED')
          ? const InviteGate(child: TaskLensApp())
          : const TaskLensApp(),
    ),
  );
}
