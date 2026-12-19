import 'dart:typed_data';

import '../../application/platform/file_source.dart';
import 'file_picker_native.dart'
    if (dart.library.js_interop) 'file_picker_web.dart'
    as impl;

export '../../application/platform/file_source.dart';

class PlatformFileSourceAccess implements PlatformFileSourcePort {
  const PlatformFileSourceAccess();

  @override
  Future<PickedFileSource?> openPath(String path) => openPlatformFilePath(path);

  @override
  Future<void> release(PickedFileSource source) => releasePlatformFile(source);
}

PlatformFileSourcePort createPlatformFileSourcePort() =>
    const PlatformFileSourceAccess();

Future<void> releasePlatformFile(PickedFileSource source) =>
    impl.releasePlatformFile(source);

Future<PickedFileSource?> openPlatformFilePath(String path) =>
    impl.openPlatformFilePath(path);

Future<List<PickedFileSource>> pickPlatformFiles({
  required String label,
  required List<String> extensions,
  List<String> mimeTypes = const [],
  String? confirmButtonText,
  bool allowMultiple = false,
}) => impl.pickPlatformFiles(
  label: label,
  extensions: extensions,
  mimeTypes: mimeTypes,
  confirmButtonText: confirmButtonText,
  allowMultiple: allowMultiple,
);

Future<PickedFileSource?> pickPlatformFile({
  required String label,
  required List<String> extensions,
  List<String> mimeTypes = const [],
  String? confirmButtonText,
}) async {
  final files = await pickPlatformFiles(
    label: label,
    extensions: extensions,
    mimeTypes: mimeTypes,
    confirmButtonText: confirmButtonText,
  );
  return files.isEmpty ? null : files.first;
}

/// 按上限将选中文件流读入内存；超出上限立即抛出 [FormatException]。
Future<Uint8List> readPickedFileBytes(
  PickedFileSource source, {
  required int maxBytes,
  String overflowMessage = '文件读取时超出大小限制',
}) async {
  final data = BytesBuilder(copy: false);
  await for (final chunk in source.openRead()) {
    if (data.length + chunk.length > maxBytes) {
      throw FormatException(overflowMessage);
    }
    data.add(chunk);
  }
  return data.takeBytes();
}
