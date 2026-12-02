import 'package:tasklens/domain/entities/ocr_models.dart';

class ParsedTaskDraft {
  const ParsedTaskDraft({
    required this.titleCandidate,
    required this.startTimeCandidate,
    required this.deadlineCandidate,
    required this.rawFullText,
    required this.ambiguityWarnings,
  });

  final OcrCandidate<String> titleCandidate;
  final OcrCandidate<DateTime> startTimeCandidate;
  final OcrCandidate<DateTime> deadlineCandidate;
  final String rawFullText;
  final List<String> ambiguityWarnings;
}

class _DateMatch {
  const _DateMatch({
    required this.dateTime,
    required this.line,
    required this.score,
    required this.isStartKeyword,
    required this.isDeadlineKeyword,
    required this.isPublishNoise,
  });

  final DateTime dateTime;
  final String line;
  final int score;
  final bool isStartKeyword;
  final bool isDeadlineKeyword;
  final bool isPublishNoise;
}

/// 纯 Dart 任务文本规则解析器：
/// 将 OCR 原始识别结果与语义结构化解析彻底分离，便于单元验证与人工核对。
class TaskTextParser {
  static final RegExp _isoDateTimeRegex = RegExp(
    r'(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?\s*(?:[T\s](\d{1,2})[:：](\d{2})(?:[:：]\d{2})?)?',
  );
  static final RegExp _monthDayRegex = RegExp(
    r'(\d{1,2})[月/.](\d{1,2})日?\s*(?:(\d{1,2})[:：](\d{2}))?',
  );
  static final RegExp _statusBarTimeRegex = RegExp(r'^\d{1,2}[:：]\d{2}$');

  static const List<String> _deadlineKeywords = [
    '截止',
    '截至',
    'deadline',
    'ddl',
    '前完成',
    '前提交',
    '前交',
    '提交时间',
    '结束时间',
  ];
  static const List<String> _startKeywords = ['开始时间', '起始时间', '发布时间', '开放时间'];
  static const List<String> _publishNoiseKeywords = [
    '发布于',
    '发送于',
    '截屏',
    '截图时间',
    '发表于',
  ];
  static const List<String> _titleKeywords = [
    '作业',
    '实验',
    '报告',
    '测验',
    '考试',
    '设计',
    '论文',
    '报名',
    '项目',
    '任务',
    '打卡',
  ];
  static const List<String> _noiseExactLines = [
    '取消',
    '保存',
    '发现',
    '成绩',
    '返回',
    '未提交',
    '已提交',
    '进行中',
    '课程任务',
  ];

  static ParsedTaskDraft parse(OcrDocument doc, {DateTime? nowLocal}) {
    final now = nowLocal ?? DateTime.now();
    final lines = doc.fullText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);

    final matches = <_DateMatch>[];
    for (final line in lines) {
      if (_statusBarTimeRegex.hasMatch(line)) continue;
      final lower = line.toLowerCase();
      final isDeadlineKw = _deadlineKeywords.any(lower.contains);
      final isStartKw = _startKeywords.any(lower.contains);
      final isNoise = _publishNoiseKeywords.any(lower.contains);

      final parsed = _extractDateTime(line, now);
      if (parsed == null) continue;

      var score = 1;
      if (isDeadlineKw) score += 10;
      if (isStartKw) score += 4;
      if (isNoise) score -= 8;
      if (line.contains(':')) score += 1;

      matches.add(
        _DateMatch(
          dateTime: parsed,
          line: line,
          score: score,
          isStartKeyword: isStartKw,
          isDeadlineKeyword: isDeadlineKw,
          isPublishNoise: isNoise,
        ),
      );
    }

    final warnings = <String>[];

    // 1. 解析截止时间（严格原则：无明确截止时间候选时绝不猜测，要求用户补充）
    final deadlineCandidates = matches
        .where((m) => !m.isPublishNoise && !m.isStartKeyword)
        .toList();
    deadlineCandidates.sort((a, b) => b.score.compareTo(a.score));

    final _DateMatch? chosenDeadline;
    if (deadlineCandidates.isNotEmpty) {
      chosenDeadline = deadlineCandidates.first;
      if (deadlineCandidates.length > 1 && !chosenDeadline.isDeadlineKeyword) {
        warnings.add('识别到多个日期时间，请核对截止时间是否准确');
      }
    } else {
      chosenDeadline = null;
      warnings.add('未识别到明确截止时间，请手动补充');
    }

    // 2. 解析开始时间（若无明确开始时间，使用当前时间并标注 FieldOrigin.defaultNow）
    final startCandidates = matches
        .where(
          (m) =>
              m.isStartKeyword &&
              (chosenDeadline == null || m.line != chosenDeadline.line),
        )
        .toList();

    final OcrCandidate<DateTime> startCandidate;
    if (startCandidates.isNotEmpty) {
      final firstStart = startCandidates.first;
      startCandidate = OcrCandidate<DateTime>(
        value: firstStart.dateTime,
        sourceText: firstStart.line,
        origin: FieldOrigin.ocr,
        needsConfirmation: true,
      );
    } else {
      startCandidate = OcrCandidate<DateTime>(
        value: now,
        sourceText: null,
        origin: FieldOrigin.defaultNow,
        needsConfirmation: false,
      );
    }

    final OcrCandidate<DateTime> deadlineCandidate;
    if (chosenDeadline != null) {
      deadlineCandidate = OcrCandidate<DateTime>(
        value: chosenDeadline.dateTime,
        sourceText: chosenDeadline.line,
        origin: FieldOrigin.ocr,
        needsConfirmation: true,
      );
    } else {
      deadlineCandidate = const OcrCandidate<DateTime>(
        value: null,
        sourceText: null,
        origin: FieldOrigin.user,
        needsConfirmation: true,
      );
    }

    // 3. 解析任务名称
    final titleCandidate = _extractTitle(lines, now);

    return ParsedTaskDraft(
      titleCandidate: titleCandidate,
      startTimeCandidate: startCandidate,
      deadlineCandidate: deadlineCandidate,
      rawFullText: doc.fullText,
      ambiguityWarnings: warnings,
    );
  }

  static OcrCandidate<String> _extractTitle(List<String> lines, DateTime now) {
    String? bestLine;
    var bestScore = -999;

    for (final line in lines) {
      if (_statusBarTimeRegex.hasMatch(line)) continue;
      if (_noiseExactLines.contains(line)) continue;
      if (line.length < 2) continue;

      var score = 0;
      if (_titleKeywords.any(line.contains)) score += 10;
      if (!_isoDateTimeRegex.hasMatch(line) &&
          !_monthDayRegex.hasMatch(line)) {
        score += 4;
      }
      if (line.length >= 4 && line.length <= 28) score += 3;
      if (line.startsWith('状态') ||
          line.startsWith('开始时间') ||
          line.startsWith('截止时间')) {
        score -= 10;
      }

      if (score > bestScore) {
        bestScore = score;
        bestLine = line;
      }
    }

    if (bestLine == null || bestLine.isEmpty) {
      return const OcrCandidate<String>(
        value: null,
        sourceText: null,
        origin: FieldOrigin.user,
        needsConfirmation: true,
      );
    }

    final cleaned = bestLine
        .replaceFirst(RegExp(r'^任务名称[:：]\s*'), '')
        .replaceAll(RegExp(r'[，,。；;]+$'), '')
        .trim();

    return OcrCandidate<String>(
      value: cleaned.isEmpty ? bestLine : cleaned,
      sourceText: bestLine,
      origin: FieldOrigin.ocr,
      needsConfirmation: true,
    );
  }

  static DateTime? _extractDateTime(String text, DateTime now) {
    final fullMatch = _isoDateTimeRegex.firstMatch(text);
    if (fullMatch != null) {
      final year = int.tryParse(fullMatch.group(1) ?? '');
      final month = int.tryParse(fullMatch.group(2) ?? '');
      final day = int.tryParse(fullMatch.group(3) ?? '');
      final hour = int.tryParse(fullMatch.group(4) ?? '') ?? 23;
      final minute = int.tryParse(fullMatch.group(5) ?? '') ?? 59;
      if (year != null &&
          month != null &&
          day != null &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31 &&
          hour >= 0 &&
          hour <= 23 &&
          minute >= 0 &&
          minute <= 59) {
        return DateTime(year, month, day, hour, minute);
      }
    }

    final mdMatch = _monthDayRegex.firstMatch(text);
    if (mdMatch != null) {
      final month = int.tryParse(mdMatch.group(1) ?? '');
      final day = int.tryParse(mdMatch.group(2) ?? '');
      final hour = int.tryParse(mdMatch.group(3) ?? '') ?? 23;
      final minute = int.tryParse(mdMatch.group(4) ?? '') ?? 59;
      if (month != null &&
          day != null &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31 &&
          hour >= 0 &&
          hour <= 23 &&
          minute >= 0 &&
          minute <= 59) {
        var year = now.year;
        var candidate = DateTime(year, month, day, hour, minute);
        if (candidate.isBefore(now.subtract(const Duration(days: 90)))) {
          year += 1;
          candidate = DateTime(year, month, day, hour, minute);
        }
        return candidate;
      }
    }
    return null;
  }
}
