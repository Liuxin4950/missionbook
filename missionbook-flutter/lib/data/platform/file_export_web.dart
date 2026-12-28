import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../../application/platform/file_export.dart';

/// Web 端通过浏览器 Blob + `<a download>` 实现纯文本文件导出。
class _WebFileExportPort implements PlatformFileExportPort {
  const _WebFileExportPort();

  @override
  Future<String?> saveText(String fileName, String content) async {
    final bytes = Uint8List.fromList(utf8.encode(content));
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'text/plain;charset=utf-8'),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = fileName
      ..style.display = 'none';
    web.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    web.URL.revokeObjectURL(url);
    return '已交给浏览器下载：$fileName';
  }

  @override
  Future<String?> saveFilePath(
    String sourcePath,
    String fileName, {
    String? mimeType,
  }) => throw UnsupportedError('浏览器不支持按本机路径导出文件');
}

PlatformFileExportPort createPlatformFileExportPort() =>
    const _WebFileExportPort();
