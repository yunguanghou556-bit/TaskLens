import 'dart:io';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:tasklens/core/logging/sanitized_logger.dart';
import 'package:tasklens/domain/entities/ocr_models.dart';
import 'package:tasklens/domain/services/ocr_engine.dart';

class AndroidMlKitChineseOcrEngine implements OcrEngine {
  AndroidMlKitChineseOcrEngine({required this._logger});

  static const String engineIdentifier = 'mlkit_bundled_chinese_v2';
  static const int maxFileSizeBytes = 25 * 1024 * 1024;
  static const MethodChannel _diagnosticChannel = MethodChannel(
    'com.tasklens.app/ocr_diagnostics',
  );

  final SanitizedLogger _logger;
  TextRecognizer? _recognizer;
  bool _disposed = false;

  TextRecognizer _getOrCreateRecognizer() {
    if (_disposed) {
      _disposed = false;
    }
    return _recognizer ??= TextRecognizer(
      script: TextRecognitionScript.chinese,
    );
  }

  String _sanitizeDiagnosticText(String? raw, {int maxLength = 400}) {
    if (raw == null || raw.isEmpty) return '';
    final cleaned = raw
        .replaceAll(RegExp(r'/data/[^\s]+'), '<app_private_path>')
        .replaceAll(RegExp(r'/storage/[^\s]+'), '<external_path>');
    if (cleaned.length <= maxLength) return cleaned;
    return '${cleaned.substring(0, maxLength)}...';
  }

  @override
  Future<List<OcrStageDiagnostic>> diagnoseStages(File imageFile) async {
    try {
      final rawList = await _diagnosticChannel.invokeListMethod<dynamic>(
        'diagnoseStages',
        {'imagePath': imageFile.path},
      );
      if (rawList == null) return const [];
      return rawList
          .whereType<Map<dynamic, dynamic>>()
          .map((item) {
            return OcrStageDiagnostic(
              stage: item['stage'] as String? ?? 'unknown',
              passed: item['passed'] == true,
              durationMs: (item['durationMs'] as num?)?.toInt() ?? 0,
              summary: item['summary'] as String?,
              exceptionType: item['exceptionType'] as String?,
              message: _sanitizeDiagnosticText(
                item['message'] as String?,
                maxLength: 300,
              ),
              stackPreview: _sanitizeDiagnosticText(
                item['stackPreview'] as String?,
                maxLength: 700,
              ),
            );
          })
          .toList(growable: false);
    } catch (e) {
      return [
        OcrStageDiagnostic(
          stage: 'diagnostic_channel',
          passed: false,
          durationMs: 0,
          exceptionType: e.runtimeType.toString(),
          message: _sanitizeDiagnosticText(e.toString(), maxLength: 300),
        ),
      ];
    }
  }

  @override
  Future<OcrDocument> recognize(File imageFile) async {
    final stopwatch = Stopwatch()..start();
    try {
      if (!await imageFile.exists()) {
        stopwatch.stop();
        _logger.log(
          module: 'ocr',
          eventCode: 'file_missing',
          durationMs: stopwatch.elapsedMilliseconds,
        );
        return OcrDocument(
          fullText: '',
          blocks: const [],
          durationMs: stopwatch.elapsedMilliseconds,
          engineId: engineIdentifier,
          errorCode: 'file_missing',
          errorMessage: '待识别图片文件不存在',
        );
      }

      final length = await imageFile.length();
      if (length <= 0 || length > maxFileSizeBytes) {
        stopwatch.stop();
        final code = length <= 0 ? 'empty_file' : 'image_too_large';
        _logger.log(
          module: 'ocr',
          eventCode: code,
          durationMs: stopwatch.elapsedMilliseconds,
        );
        return OcrDocument(
          fullText: '',
          blocks: const [],
          durationMs: stopwatch.elapsedMilliseconds,
          engineId: engineIdentifier,
          errorCode: code,
          errorMessage: length <= 0 ? '图片文件为空 (0 bytes)' : '图片超过 25 MB 上限',
        );
      }

      final recognizer = _getOrCreateRecognizer();
      final inputImage = InputImage.fromFilePath(imageFile.path);
      final recognized = await recognizer.processImage(inputImage);
      stopwatch.stop();

      final blocks = recognized.blocks
          .map((block) {
            final lines = block.lines
                .map(
                  (line) => OcrLine(
                    text: line.text,
                    boundingBox: line.boundingBox,
                    confidence: line.confidence,
                  ),
                )
                .toList(growable: false);
            return OcrBlock(
              text: block.text,
              lines: lines,
              boundingBox: block.boundingBox,
            );
          })
          .toList(growable: false);

      _logger.log(
        module: 'ocr',
        eventCode: 'recognize_succeeded',
        durationMs: stopwatch.elapsedMilliseconds,
        detailCode: 'blocks_${blocks.length}',
      );

      return OcrDocument(
        fullText: recognized.text,
        blocks: blocks,
        durationMs: stopwatch.elapsedMilliseconds,
        engineId: engineIdentifier,
      );
    } on PlatformException catch (e, st) {
      stopwatch.stop();
      final stages = await diagnoseStages(imageFile);
      final failedStage = stages.where((s) => !s.passed).firstOrNull;
      final detailCode = failedStage?.exceptionType != null
          ? '${e.code}:${failedStage!.stage}:${failedStage.exceptionType}'
          : e.code;

      _logger.log(
        module: 'ocr',
        eventCode: 'recognize_platform_error',
        durationMs: stopwatch.elapsedMilliseconds,
        detailCode: detailCode,
      );
      return OcrDocument(
        fullText: '',
        blocks: const [],
        durationMs: stopwatch.elapsedMilliseconds,
        engineId: engineIdentifier,
        errorCode: 'platform_${e.code}',
        errorMessage: _sanitizeDiagnosticText(e.message),
        errorDetails: _sanitizeDiagnosticText(
          e.details?.toString() ?? st.toString(),
          maxLength: 800,
        ),
        stageDiagnostics: stages,
      );
    } catch (e, st) {
      stopwatch.stop();
      final stages = await diagnoseStages(imageFile);
      _logger.log(
        module: 'ocr',
        eventCode: 'recognize_unexpected_error',
        durationMs: stopwatch.elapsedMilliseconds,
        detailCode: e.runtimeType.toString(),
      );
      return OcrDocument(
        fullText: '',
        blocks: const [],
        durationMs: stopwatch.elapsedMilliseconds,
        engineId: engineIdentifier,
        errorCode: 'unexpected_${e.runtimeType}',
        errorMessage: _sanitizeDiagnosticText(e.toString()),
        errorDetails: _sanitizeDiagnosticText(st.toString(), maxLength: 800),
        stageDiagnostics: stages,
      );
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final current = _recognizer;
    _recognizer = null;
    if (current != null) {
      await current.close();
    }
  }
}
