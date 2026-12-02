import 'package:flutter_test/flutter_test.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/services/task_text_parser.dart';

void main() {
  test(
    'extracts Chinese task title and deadline, defaulting start time to now',
    () {
      const doc = OcrDocument(
        fullText: '6:37\n高等数学作业第三章\n请于 2026-12-10 23:59 前提交\n未提交',
        blocks: [],
        durationMs: 42,
        engineId: 'test',
      );
      final now = DateTime(2026, 12, 2, 10, 0);
      final draft = TaskTextParser.parse(doc, nowLocal: now);

      expect(draft.titleCandidate.value, '高等数学作业第三章');
      expect(draft.startTimeCandidate.origin, FieldOrigin.defaultNow);
      expect(draft.startTimeCandidate.value, now);
      expect(draft.deadlineCandidate.origin, FieldOrigin.ocr);
      expect(draft.deadlineCandidate.value, DateTime(2026, 12, 10, 23, 59));
    },
  );

  test('does not guess deadline when missing and emits warning', () {
    const doc = OcrDocument(
      fullText: '数字逻辑与数字系统设计实验\n发布于 2026-12-01 09:00',
      blocks: [],
      durationMs: 30,
      engineId: 'test',
    );
    final draft = TaskTextParser.parse(doc);

    expect(draft.titleCandidate.value, '数字逻辑与数字系统设计实验');
    expect(draft.deadlineCandidate.value, isNull);
    expect(draft.deadlineCandidate.needsConfirmation, isTrue);
    expect(draft.ambiguityWarnings, isNotEmpty);
  });
}
