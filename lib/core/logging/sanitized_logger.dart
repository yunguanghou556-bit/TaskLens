import 'dart:collection';
import 'package:flutter/foundation.dart';

class SanitizedLogEntry {
  const SanitizedLogEntry({
    required this.timestampUtcMs,
    required this.module,
    required this.eventCode,
    this.durationMs,
    this.scheduleId,
    this.detailCode,
  });

  final int timestampUtcMs;
  final String module;
  final String eventCode;
  final int? durationMs;
  final int? scheduleId;
  final String? detailCode;

  String formatLine() {
    final buffer = StringBuffer()
      ..write('[$timestampUtcMs]')
      ..write(' [$module]')
      ..write(' $eventCode');
    if (durationMs != null) {
      buffer.write(' durationMs=$durationMs');
    }
    if (scheduleId != null) {
      buffer.write(' scheduleId=$scheduleId');
    }
    if (detailCode != null && detailCode!.isNotEmpty) {
      buffer.write(' code=$detailCode');
    }
    return buffer.toString();
  }
}

/// 脱敏本地日志记录器。
/// 安全红线：严禁记录完整 OCR 文本、截图路径中的个人信息、姓名、学号或任务正文。
class SanitizedLogger {
  SanitizedLogger({int maxEntries = 200}) : _maxEntries = maxEntries;

  final int _maxEntries;
  final ListQueue<SanitizedLogEntry> _entries = ListQueue<SanitizedLogEntry>();

  void log({
    required String module,
    required String eventCode,
    int? durationMs,
    int? scheduleId,
    String? detailCode,
  }) {
    final entry = SanitizedLogEntry(
      timestampUtcMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      module: module,
      eventCode: eventCode,
      durationMs: durationMs,
      scheduleId: scheduleId,
      detailCode: detailCode,
    );
    if (_entries.length >= _maxEntries) {
      _entries.removeFirst();
    }
    _entries.addLast(entry);
    if (kDebugMode) {
      debugPrint(entry.formatLine());
    }
  }

  List<SanitizedLogEntry> get entries => List.unmodifiable(_entries);

  String exportReport() {
    return _entries.map((e) => e.formatLine()).join('\n');
  }

  void clear() {
    _entries.clear();
  }
}
