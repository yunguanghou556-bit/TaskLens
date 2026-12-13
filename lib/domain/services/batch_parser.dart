import 'package:tasklens/domain/entities/ocr_models.dart';

import 'package:tasklens/domain/services/task_text_parser.dart';

class BatchEntry {
  BatchEntry(
    this.title,
    this.deadline,
    this.notes,
    this.evidence, {
    this.timeHint,
  });
  String? timeHint;
  String title;
  DateTime deadline;
  String notes;
  final String evidence;
  bool selected = true;
}

class BatchParser {
  static List<BatchEntry> automatic(OcrDocument doc, {DateTime? nowLocal}) {
    if (!doc.isSuccess) return [];
    final now = nowLocal ?? DateTime.now();
    final rows = parse(doc, nowLocal: now);
    if (rows.isNotEmpty) return rows;
    final draft = TaskTextParser.parse(doc, nowLocal: now);
    final title = draft.titleCandidate.value?.trim() ?? '';
    if (title.isEmpty) return [];
    final deadline = draft.deadlineCandidate.value;
    return [
      BatchEntry(
        title,
        deadline ?? now.add(const Duration(days: 1)),
        '',
        doc.fullText,
        timeHint: deadline == null ? '未识别截止时间，默认 1 天后' : '请核对识别时间',
      ),
    ];
  }

  static final _date = RegExp(
    r'(?:(20\d\d)[年./-])?(\d{1,2})[月./-](\d{1,2})日?[\s(（T]*(\d{1,2}):(\d{2})(?:[-~至—–](\d{1,2}):(\d{2}))?',
  );
  static final _noise = RegExp(r'剩余.*|^\d+天$|(?<=[…⋯])\d+天?$|考试倒计时.*|已结束考试.*');
  static List<String> _rows(OcrDocument doc) {
    final lines = doc.blocks
        .expand((b) => b.lines)
        .where((l) => l.boundingBox != null)
        .toList();
    if (lines.isEmpty) return doc.fullText.split('\n');
    lines.sort(
      (a, b) => a.boundingBox!.center.dy.compareTo(b.boundingBox!.center.dy),
    );
    final rows = <List<OcrLine>>[];
    for (final line in lines) {
      final box = line.boundingBox!;
      if (rows.isEmpty ||
          (box.center.dy - rows.last.first.boundingBox!.center.dy).abs() >
              box.height * 0.6) {
        rows.add([]);
      }
      rows.last.add(line);
    }
    return rows.map((row) {
      row.sort((a, b) => a.boundingBox!.left.compareTo(b.boundingBox!.left));
      return row.map((l) => l.text).join(' ');
    }).toList();
  }

  static List<BatchEntry> parse(OcrDocument doc, {DateTime? nowLocal}) {
    final now = nowLocal ?? DateTime.now();
    final entries = <BatchEntry>[];
    final pending = <String>[];
    for (final raw in _rows(doc)) {
      final row = raw
          .replaceAll(RegExp(r'\s+'), '')
          .replaceAll('：', ':')
          .replaceAll('－', '-');
      final match = _date.firstMatch(row);
      if (match == null) {
        final text = row.replaceAll(_noise, '');
        if (text.isNotEmpty &&
            RegExp(r'[a-zA-Z\u4e00-\u9fff]').hasMatch(text)) {
          pending.add(text);
        }
        continue;
      }
      final prefix = row
          .substring(0, match.start)
          .replaceFirst(RegExp(r'(提交时间|截止时间|截止|开考时间|时间)?[:：]?$'), '');
      final previous = pending.isEmpty ? '' : pending.last;
      final before = pending.length < 2 ? '' : pending[pending.length - 2];
      pending.clear();
      int number(int index) => int.parse(match.group(index)!);
      final year = match[1] == null ? now.year : number(1);
      var time = DateTime(year, number(2), number(3), number(4), number(5));
      if (match[1] == null &&
          time.isBefore(now.subtract(const Duration(days: 90)))) {
        time = DateTime(year + 1, number(2), number(3), number(4), number(5));
      }
      if (time.month != number(2) ||
          time.day != number(3) ||
          time.hour != number(4) ||
          time.minute != number(5)) {
        continue;
      }
      final range = match[6] != null;
      final separateRoom =
          range &&
          prefix.isEmpty &&
          before.isNotEmpty &&
          RegExp(r'机房|教室|楼|馆|[A-Za-z]\d{2,}').hasMatch(previous);
      final room = separateRoom
          ? previous
          : range && previous.isNotEmpty
          ? prefix
          : '';
      final title = separateRoom
          ? before
          : room.isNotEmpty || prefix.isEmpty
          ? previous
          : prefix;
      if (title.isEmpty || RegExp(r'^(开始|发布|开放)').hasMatch(title)) continue;
      final notes = [
        if (room.isNotEmpty) '考场：$room',
        if (range && number(6) < 24 && number(7) < 60)
          '结束：${match[6]}:${match[7]}',
      ].join(' · ');
      entries.add(BatchEntry(title, time, notes, raw));
    }
    return entries;
  }
}
