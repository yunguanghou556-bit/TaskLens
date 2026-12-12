import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/features/scan/share_import.dart';

void main() {
  test('五场考试的换行被合并后仍按日期拆分，保留考场和结束时间', () {
    const raw =
        '数字逻辑与数字系统设计 | 2026-12-13 19:00 | 考场：博1-B101，结束时间：20:40 毛泽东思想和中国特色社会主义理… | 2027-01-08 16:15 | 考场：博1-C203，结束时间：17:55 大学物理（2） | 2027-01-09 19:00 | 考场：博2-B203，结束时间：20:40 程序设计综合实践 （CSP） | 2027-01-09 08:00 | 考场：计-25机房，结束时间：12:00 概率论与数理统计 | 2027-01-10 10:15 | 考场：博5-B506，结束时间：12:15';
    final entries = parseShared(raw, DateTime(2026, 12, 12));
    expect(entries.map((e) => e.title), [
      '数字逻辑与数字系统设计',
      '毛泽东思想和中国特色社会主义理…',
      '大学物理（2）',
      '程序设计综合实践 （CSP）',
      '概率论与数理统计',
    ]);
    expect(entries.first.notes, '考场：博1-B101，结束时间：20:40');
    expect(entries[3].deadline, DateTime(2027, 1, 9, 8));
    expect(entries.last.notes, contains('博5-B506'));
  });
  test('标记分隔多任务且允许缺日期', () {
    final items = parseShared(
      '【任务】实验报告 | 待定 | 明天提交【任务】课程设计 | 2027-01-12 | 分组',
      DateTime(2026, 12, 12, 13),
    );
    expect(items.length, 2);
    expect(items.first.deadline, DateTime(2026, 12, 13, 13));
    expect(items.last.deadline, DateTime(2027, 1, 12, 23, 59));
  });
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
