import 'dart:convert';
import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../application/platform/file_export.dart';

class _IoFileExportPort implements PlatformFileExportPort {
  const _IoFileExportPort();

  static const _deviceChannel = MethodChannel('mission_book/device');

  @override
  Future<String?> saveText(String fileName, String content) async {
    final safeName = _sanitizeFileName(fileName);
    final root = await getTemporaryDirectory();
    final work = await root.createTemp('mb-export-');
    final tempFile = File('${work.path}/$safeName');
    try {
      await tempFile.writeAsBytes(utf8.encode(content), flush: true);
      return await saveFilePath(
        tempFile.path,
        safeName,
        mimeType: _mimeForFileName(safeName),
      );
    } finally {
      if (await work.exists()) await work.delete(recursive: true);
    }
  }

  @override
  Future<String?> saveFilePath(
    String sourcePath,
    String fileName, {
    String? mimeType,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw const FormatException('待导出的文件不存在或已被移除');
    }
    final safeName = _sanitizeFileName(fileName);
    final resolvedMime = mimeType ?? _mimeForFileName(safeName);
    if (Platform.isAndroid) {
      final root = await getTemporaryDirectory();
      final work = await root.createTemp('mb-export-');
      final staged = File('${work.path}/$safeName');
      try {
        await _streamCopy(source, staged);
        return await _deviceChannel.invokeMethod<String>('saveFile', {
          'path': staged.path,
          'name': safeName,
          'mimeType': resolvedMime,
        });
      } finally {
        if (await work.exists()) await work.delete(recursive: true);
      }
    }
    final ext = _extensionOf(safeName);
    final location = await FileSelectorPlatform.instance.getSaveLocation(
      options: SaveDialogOptions(suggestedName: safeName),
      acceptedTypeGroups: [
        if (ext.isNotEmpty)
          XTypeGroup(label: '${ext.toUpperCase()} 文件', extensions: [ext]),
        const XTypeGroup(label: '所有文件'),
      ],
    );
    if (location == null) return null;
    await _streamCopy(source, File(location.path));
    return '已保存到 ${location.path}';
  }

  Future<void> _streamCopy(File source, File target) async {
    final sink = target.openWrite();
    try {
      await sink.addStream(source.openRead());
      await sink.flush();
    } finally {
      await sink.close();
    }
  }
}

String _sanitizeFileName(String raw) {
  var name = raw.trim().replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_');
  if (name.isEmpty || name == '.' || name == '..') return 'output.txt';
  if (name.length > 180) {
    final dot = name.lastIndexOf('.');
    if (dot > 0 && name.length - dot <= 16) {
      final ext = name.substring(dot);
      name = '${name.substring(0, 180 - ext.length)}$ext';
    } else {
      name = name.substring(0, 180);
    }
  }
  return name;
}

String _extensionOf(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

String _mimeForFileName(String name) => switch (_extensionOf(name)) {
  'txt' || 'log' || 'csv' || 'tsv' || 'ini' || 'env' || 'conf' => 'text/plain',
  'md' || 'markdown' => 'text/markdown',
  'json' => 'application/json',
  'html' || 'htm' => 'text/html',
  'xml' => 'application/xml',
  'yaml' || 'yml' || 'toml' => 'text/plain',
  'py' || 'dart' || 'js' || 'ts' || 'java' || 'kt' || 'c' || 'h' || 'cpp' || 'go' || 'rs' || 'sh' || 'sql' || 'css' => 'text/plain',
  'pdf' => 'application/pdf',
  'png' => 'image/png',
  'jpg' || 'jpeg' => 'image/jpeg',
  'webp' => 'image/webp',
  'zip' => 'application/zip',
  'docx' =>
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'pptx' =>
    'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'epub' => 'application/epub+zip',
  _ => 'application/octet-stream',
};

PlatformFileExportPort createPlatformFileExportPort() =>
    const _IoFileExportPort();
