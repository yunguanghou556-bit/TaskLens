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
    } on PlatformException catch (e) {
      stopwatch.stop();
      _logger.log(
        module: 'ocr',
        eventCode: 'recognize_platform_error',
        durationMs: stopwatch.elapsedMilliseconds,
        detailCode: e.code,
      );
      return OcrDocument(
        fullText: '',
        blocks: const [],
        durationMs: stopwatch.elapsedMilliseconds,
        engineId: engineIdentifier,
        errorCode: 'platform_${e.code}',
      );
    } catch (e) {
      stopwatch.stop();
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
