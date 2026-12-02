import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

class CopiedSourceAsset {
  const CopiedSourceAsset({
    required this.id,
    required this.privateFile,
    required this.relativePath,
    required this.originalSha256,
    required this.fileSizeBytes,
  });

  final String id;
  final File privateFile;
  final String relativePath;
  final String originalSha256;
  final int fileSizeBytes;
}

/// App 私有图片资产存储：
/// 1. 复制原始选图至 App 私有目录，绝不修改或删除相册原文件；
/// 2. SHA-256 严格针对裁剪前原始文件计算。
class PrivateAssetStorage {
  PrivateAssetStorage({Uuid? uuid}) : _uuid = uuid ?? const Uuid();

  final Uuid _uuid;
  static const String _assetsFolderName = 'source_assets';

  Future<Directory> _ensureAssetsDirectory() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, _assetsFolderName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<CopiedSourceAsset> copyOriginalToPrivateStorage(
    File originalFile,
  ) async {
    final bytes = await originalFile.readAsBytes();
    final digest = sha256.convert(bytes).toString();
    final assetId = _uuid.v4();
    final ext = p.extension(originalFile.path).isEmpty
        ? '.jpg'
        : p.extension(originalFile.path).toLowerCase();
    final assetsDir = await _ensureAssetsDirectory();
    final relativePath = p.join(_assetsFolderName, '$assetId$ext');
    final targetFile = File(p.join(assetsDir.path, '$assetId$ext'));
    await targetFile.writeAsBytes(bytes, flush: true);

    return CopiedSourceAsset(
      id: assetId,
      privateFile: targetFile,
      relativePath: relativePath,
      originalSha256: digest,
      fileSizeBytes: bytes.length,
    );
  }

  Future<File> resolvePrivateFile(String relativePath) async {
    final supportDir = await getApplicationSupportDirectory();
    return File(p.join(supportDir.path, relativePath));
  }

  Future<void> deletePrivateFileIfExists(File file) async {
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<void> deleteByRelativePathIfExists(String relativePath) async {
    final file = await resolvePrivateFile(relativePath);
    await deletePrivateFileIfExists(file);
  }
}
