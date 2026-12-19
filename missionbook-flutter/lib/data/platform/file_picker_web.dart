import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'file_picker.dart';

Future<void> releasePlatformFile(PickedFileSource source) async {}

Future<PickedFileSource?> openPlatformFilePath(String path) async => null;

Future<List<PickedFileSource>> pickPlatformFiles({
  required String label,
  required List<String> extensions,
  List<String> mimeTypes = const [],
  String? confirmButtonText,
  bool allowMultiple = false,
}) async {
  final result = Completer<List<PickedFileSource>>();
  final accept = [
    ...extensions.map((ext) => ext.startsWith('.') ? ext : '.$ext'),
    ...mimeTypes,
  ].join(',');
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = allowMultiple
    ..accept = accept;
  input.style.display = 'none';
  input.onchange = ((web.Event _) {
    final selected = input.files;
    final count = selected?.length ?? 0;
    final files = <PickedFileSource>[];
    for (var i = 0; i < count; i++) {
      final file = selected!.item(i);
      if (file == null) continue;
      files.add((
        name: file.name,
        length: file.size,
        openRead: () async* {
          for (var offset = 0; offset < file.size; offset += 65536) {
            final end = (offset + 65536).clamp(0, file.size);
            final blob = file.slice(offset, end);
            yield (await blob.arrayBuffer().toDart).toDart.asUint8List();
          }
        },
      ));
    }
    if (!result.isCompleted) result.complete(files);
  }).toJS;
  input.oncancel = ((web.Event _) {
    if (!result.isCompleted) result.complete(const []);
  }).toJS;
  web.document.body!.append(input);
  try {
    input.click();
    return await result.future;
  } finally {
    input.remove();
  }
}
