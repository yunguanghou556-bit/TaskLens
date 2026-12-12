import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/features/scan/share_import.dart';

void main() {
  test('分享的表格忽略表头和分隔行，保留同日考试和未定日期', () {
    final now = DateTime(2026, 12, 12, 22, 40);
    final entries = parseShared('''| 任务名 | 截止时间 | 备注 |
| --- | --- | --- |
| 大学物理 | 2027-01-09 19:00 | 博2-B203 |
程序设计｜2027年1月9日 8：00｜计-25机房
实验报告 | 待定 | 提交''', now);
    expect(entries.length, 3);
    expect(entries.first.deadline, DateTime(2027, 1, 9, 19));
    expect(entries[1].deadline, DateTime(2027, 1, 9, 8));
    expect(entries.last.deadline, now.add(const Duration(days: 1)));
    expect(entries.last.timeHint, isNotNull);
  });
  test('普通链接不自动生成任务', () {
    expect(parseShared('https://example.com', DateTime(2026)), isEmpty);
  });
}
