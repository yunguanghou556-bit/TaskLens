import 'dart:io';
import 'package:tasklens/domain/entities/ocr_models.dart';

abstract interface class OcrEngine {
  Future<OcrDocument> recognize(File imageFile);
  Future<List<OcrStageDiagnostic>> diagnoseStages(File imageFile);
  Future<void> dispose();
}
