/// 跨平台文件导出/另存为端口；presentation 经 PlatformPortsScope 使用。
///
/// 返回值：用户取消时返回 `null`；保存成功时返回面向用户的简短位置说明。
abstract interface class PlatformFileExportPort {
  Future<String?> saveText(String fileName, String content);

  Future<String?> saveFilePath(
    String sourcePath,
    String fileName, {
    String? mimeType,
  });
}
