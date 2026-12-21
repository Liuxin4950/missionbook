import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/data/attachments/attachment_native.dart';

void main() {
  test('NativeAttachmentStore 排他写入不覆盖原件，并清理过期临时文件', () async {
    final temp = await Directory.systemTemp.createTemp('attachment-native-');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final store = NativeAttachmentStore(applicationDirectory: () async => temp);
    const key = 'attachments/owner-1/proof.png';
    final bytes = Uint8List.fromList(utf8.encode('image'));
    await store.writeNew(key, bytes);
    expect(await store.read(key), bytes);
    expect(await store.listKeys(), contains(key));
    await expectLater(
      store.writeNew(key, Uint8List.fromList(utf8.encode('other'))),
      throwsA(isA<FileSystemException>()),
    );
    expect(await store.read(key), bytes);

    final stalePart = File(
      '${temp.path}${Platform.pathSeparator}attachments'
      '${Platform.pathSeparator}owner-1'
      '${Platform.pathSeparator}stale.png.1.part',
    );
    await stalePart.writeAsBytes(const [1, 2, 3]);
    final old = DateTime.now().subtract(const Duration(hours: 2));
    await stalePart.setLastModified(old);
    await store.listKeys();
    expect(await stalePart.exists(), isFalse);
  });
}
