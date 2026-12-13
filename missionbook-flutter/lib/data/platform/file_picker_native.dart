import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

import 'file_picker.dart';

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
    result.add((
      name: file.name,
      length: await file.length(),
      openRead: () => file.openRead().cast<List<int>>(),
    ));
  }
  return result;
}
