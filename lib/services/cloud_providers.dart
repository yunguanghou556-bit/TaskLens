import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tasklens/features/habits/plans.dart';
import 'package:tasklens/features/m0_spike/m0_providers.dart';
import 'package:tasklens/services/cloud_auth.dart';
import 'package:tasklens/services/cloud_backup.dart';
import 'package:tasklens/services/cloud_config.dart';

final cloudConfigProvider = Provider<CloudConfig>((ref) {
  return CloudConfig.fromEnvironment();
});

final keyValueSecretStoreProvider = Provider<KeyValueSecretStore>((ref) {
  return const FlutterSecureKeyValueStore();
});

final cloudAuthServiceProvider = Provider<CloudAuthService>((ref) {
  return CloudAuthService(
    config: ref.watch(cloudConfigProvider),
    secretStore: ref.watch(keyValueSecretStoreProvider),
  );
});

final cloudBackupServiceProvider = Provider<CloudBackupService>((ref) {
  return CloudBackupService(
    config: ref.watch(cloudConfigProvider),
    authService: ref.watch(cloudAuthServiceProvider),
    secretStore: ref.watch(keyValueSecretStoreProvider),
    database: ref.watch(appDatabaseProvider),
    reminderGateway: ref.watch(reminderGatewayProvider),
    habitStore: ref.watch(storeProvider),
  );
});

final cloudSessionProvider = FutureProvider<CloudAuthSession?>((ref) {
  return ref.watch(cloudAuthServiceProvider).loadSavedSession();
});
