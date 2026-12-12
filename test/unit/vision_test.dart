import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/services/vision.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/services/batch_parser.dart';

void main() {
  test('AI 识别按开考时间、日期或 24 小时默认值生成待核对任务', () {
    final now = DateTime(2026, 12, 12, 21, 18);
    final entries = parseTasks(
      '''{"tasks":[{"title":"剩余"},{"title":"数字逻辑","deadline":"2026-12-13 19:00","notes":"博1-B101 结束 20:40"},{"title":"报告","deadline":null},{"title":"阅读","deadline":"2026-12-18"},{"title":"无效日期","deadline":"2027-02-30"}]}''',
      now,
    );
    expect(entries.length, 4);
    expect(entries.first.deadline, DateTime(2026, 12, 13, 19));
    expect(entries.first.notes, contains('20:40'));
    expect(entries[1].deadline, now.add(const Duration(days: 1)));
    expect(entries[2].deadline, DateTime(2026, 12, 18, 23, 59));
    expect(entries.last.timeHint, isNotNull);
  });
  test('离线识别剔除独立倒计时行', () {
    const doc = OcrDocument(
      fullText: '数字逻辑与数字系统设计\n剩余\n1 天\n博1-B101 2026-12-13(19:00-20:40)',
      blocks: [],
      durationMs: 0,
      engineId: 'test',
    );
    expect(BatchParser.parse(doc).single.title, '数字逻辑与数字系统设计');
  });
}
