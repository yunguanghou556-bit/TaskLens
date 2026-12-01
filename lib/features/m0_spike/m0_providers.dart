import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/data/database/app_database.dart';
import 'package:tasklens/data/files/private_asset_storage.dart';
import 'package:tasklens/domain/repositories/reminder_gateway.dart';
import 'package:tasklens/domain/services/ocr_engine.dart';
import 'package:tasklens/services/ocr/android_mlkit_chinese_ocr_engine.dart';
import 'package:tasklens/services/reminders/method_channel_reminder_gateway.dart';

final sanitizedLoggerProvider = Provider<SanitizedLogger>((ref) {
  return SanitizedLogger();
});

final databaseCanonicalPathProvider = Provider<String>((ref) {
  throw UnimplementedError(
    'databaseCanonicalPathProvider must be overridden at app startup',
  );
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError(
    'appDatabaseProvider must be overridden at app startup',
  );
});

final reminderGatewayProvider = Provider<ReminderGateway>((ref) {
  final logger = ref.watch(sanitizedLoggerProvider);
  return MethodChannelReminderGateway(logger: logger);
});

final privateAssetStorageProvider = Provider<PrivateAssetStorage>((ref) {
  return PrivateAssetStorage();
});

final ocrEngineProvider = Provider<OcrEngine>((ref) {
  final logger = ref.watch(sanitizedLoggerProvider);
  final engine = AndroidMlKitChineseOcrEngine(logger: logger);
  ref.onDispose(() {
    engine.dispose();
  });
  return engine;
});
