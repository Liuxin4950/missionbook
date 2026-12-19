import '../../application/platform/file_export.dart';

class _StubFileExportPort implements PlatformFileExportPort {
  const _StubFileExportPort();

  @override
  Future<String?> saveText(String fileName, String content) =>
      throw UnsupportedError('当前环境不支持直接导出文件，请复制内容或使用客户端');

  @override
  Future<String?> saveFilePath(
    String sourcePath,
    String fileName, {
    String? mimeType,
  }) => throw UnsupportedError('当前环境不支持直接导出文件，请复制内容或使用客户端');
}

PlatformFileExportPort createPlatformFileExportPort() =>
    const _StubFileExportPort();
