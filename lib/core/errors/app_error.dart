enum TaskLensErrorCode {
  ocrEngineFailed,
  ocrUnsupportedPlatform,
  imageImportCancelled,
  imageTooLarge,
  databaseOpenFailed,
  databaseWriteFailed,
  reminderScheduleFailed,
  reminderPermissionDenied,
}

class TaskLensException implements Exception {
  const TaskLensException(this.code, this.message);

  final TaskLensErrorCode code;
  final String message;

  @override
  String toString() => 'TaskLensException(${code.name}): $message';
}
