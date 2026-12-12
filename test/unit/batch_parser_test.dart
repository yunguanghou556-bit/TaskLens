import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/services/batch_parser.dart';

void main() {
  test('按页面坐标配对五场考试，保留同日两场', () {
    const titles = [
      '数字逻辑与数字系统设计',
      '毛泽东思想和中国特色社会主义理…',
      '大学物理（2）',
      '程序设计综合实践（CSP）',
      '概率论与数理统计',
    ];
    const rooms = ['博1-B101', '博1-C203', '博2-B203', '计-25机房', '博5-B506'];
    const dates = [
      '2026-12-13(19:00-20:40)',
      '2027-01-08（16：15-17：55）',
      '2027-01-09(19:00-20:40)',
      '2027-01-09(08:00-12:00)',
      '2027-01-10(10:15-12:15)',
    ];
    final lines = <OcrLine>[];
    for (var i = 0; i < 5; i++) {
      final y = i * 200.0;
      lines.addAll([
        OcrLine(
          text: dates[i],
          boundingBox: Rect.fromLTWH(500, y + 80, 400, 40),
        ),
        OcrLine(
          text: rooms[i],
          boundingBox: Rect.fromLTWH(20, y + 80, 200, 40),
        ),
        OcrLine(text: '剩余 1 天', boundingBox: Rect.fromLTWH(700, y, 200, 40)),
        OcrLine(text: titles[i], boundingBox: Rect.fromLTWH(20, y, 600, 40)),
      ]);
    }
    final result = BatchParser.parse(
      OcrDocument(
        fullText: '',
        blocks: [OcrBlock(text: '', lines: lines)],
        durationMs: 1,
        engineId: 'test',
      ),
    );
    expect(result.map((e) => e.title), titles);
    expect(result.first.deadline, DateTime(2026, 12, 13, 19));
    expect(result.first.notes, '考场：博1-B101 · 结束：20:40');
    expect(result[3].deadline, DateTime(2027, 1, 9, 8));
    expect(result[3].notes, contains('计-25机房'));
  });
  test('过滤不存在的日期并支持普通截止时间', () {
    const doc = OcrDocument(
      fullText:
          '作业一 2027-02-30 10:00\n物理报告\n截止：2027/03/02 20:00\n英语作业 2027-03-03 18:30',
      blocks: [],
      durationMs: 0,
      engineId: 'test',
    );
    expect(BatchParser.parse(doc).map((e) => e.title), ['物理报告', '英语作业']);
  });
}
