import 'dart:ui';

class OcrLine {
  const OcrLine({required this.text, this.boundingBox, this.confidence});

  final String text;
  final Rect? boundingBox;
  final double? confidence;
}

class OcrBlock {
  const OcrBlock({required this.text, required this.lines, this.boundingBox});

  final String text;
  final List<OcrLine> lines;
  final Rect? boundingBox;
}

class OcrStageDiagnostic {
  const OcrStageDiagnostic({
    required this.stage,
    required this.passed,
    required this.durationMs,
    this.summary,
    this.exceptionType,
    this.message,
    this.stackPreview,
  });

  final String stage;
  final bool passed;
  final int durationMs;
  final String? summary;
  final String? exceptionType;
  final String? message;
  final String? stackPreview;
}

class OcrDocument {
  const OcrDocument({
    required this.fullText,
    required this.blocks,
    required this.durationMs,
    required this.engineId,
    this.errorCode,
    this.errorMessage,
    this.errorDetails,
    this.stageDiagnostics = const [],
  });

  final String fullText;
  final List<OcrBlock> blocks;
  final int durationMs;
  final String engineId;
  final String? errorCode;
  final String? errorMessage;
  final String? errorDetails;
  final List<OcrStageDiagnostic> stageDiagnostics;

  bool get isSuccess => errorCode == null;
}

enum FieldOrigin { ocr, user, defaultNow }

class OcrCandidate<T> {
  const OcrCandidate({
    required this.value,
    required this.sourceText,
    required this.origin,
    required this.needsConfirmation,
    this.boundingBox,
    this.confidence,
  });

  final T? value;
  final String? sourceText;
  final Rect? boundingBox;
  final double? confidence;
  final FieldOrigin origin;
  final bool needsConfirmation;
}
