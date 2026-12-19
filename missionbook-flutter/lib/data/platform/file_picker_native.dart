import 'dart:io';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/services.dart';

import 'file_picker.dart';

final _selectedPaths = Expando<String>();

Future<void> releasePlatformFile(PickedFileSource source) async {
  if (!Platform.isAndroid) return;
  final path = _selectedPaths[source.openRead];
  if (path == null) return;
  try {
    await const MethodChannel('plugins.flutter.io/file_selector')
        .invokeMethod<void>('releaseSelectedFile', path);
  } on PlatformException {
    // The Android cache will also be reclaimed on subsequent selections.
  } on MissingPluginException {
    // Test and alternate platform implementations have no owned cache.
  } finally {
    _selectedPaths[source.openRead] = null;
  }
}

Future<PickedFileSource?> openPlatformFilePath(String path) async {
  final entityType = await FileSystemEntity.type(path, followLinks: false);
  if (entityType != FileSystemEntityType.file) {
    throw const FormatException('请选择普通文件，不支持文件夹');
  }
  final file = File(path);
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  final name = slash >= 0 ? normalized.substring(slash + 1) : normalized;
  return (
    name: name,
    length: await file.length(),
    openRead: () => file.openRead(),
  );
}

Future<List<PickedFileSource>> pickPlatformFiles({
  required String label,
  required List<String> extensions,
  List<String> mimeTypes = const [],
  String? confirmButtonText,
  bool allowMultiple = false,
}) async {
  final groups = extensions.isEmpty && mimeTypes.isEmpty
      ? const <XTypeGroup>[]
      : [
          XTypeGroup(
            label: label,
            extensions: extensions,
            mimeTypes: mimeTypes.isEmpty ? null : mimeTypes,
          ),
        ];
  final List<XFile> files;
  if (allowMultiple) {
    files = await FileSelectorPlatform.instance.openFiles(
      acceptedTypeGroups: groups,
      confirmButtonText: confirmButtonText,
    );
  } else {
    final file = await FileSelectorPlatform.instance.openFile(
      acceptedTypeGroups: groups,
      confirmButtonText: confirmButtonText,
    );
    files = [?file];
  }
  final result = <PickedFileSource>[];
  for (final file in files) {
    Stream<List<int>> openRead() => file.openRead().cast<List<int>>();
    if (Platform.isAndroid) _selectedPaths[openRead] = file.path;
    result.add((
      name: file.name,
      length: await file.length(),
      openRead: openRead,
    ));
  }
  return result;
}
