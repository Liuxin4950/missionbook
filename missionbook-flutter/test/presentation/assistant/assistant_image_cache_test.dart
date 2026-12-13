import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mission_book/presentation/assistant/chat/assistant_chat_helpers.dart';

const _first = 'data:image/png;base64,AQID';
const _second = 'data:image/png;base64,BAUG';
const _third = 'data:image/png;base64,BwgJ';
const _invalid = 'data:image/png;base64,***';

class _CountingDecoder {
  int calls = 0;

  Future<Uint8List> call(String base64) async {
    calls++;
    return base64Decode(base64);
  }
}

void main() {
  test('后台解码完成后返回等价图片数据并写入缓存', () async {
    final decoder = _CountingDecoder();
    final cache = AssistantImageCache(decoder: decoder.call);

    final image = await cache.resolve(_first);

    expect(image, isNotNull);
    expect(image!.bytes, base64Decode('AQID'));
    expect(decoder.calls, 1);
    expect(cache.entryCount, 1);
    expect(cache.byteCount, 3);
    expect(identical(cache.lookup(_first), image), isTrue);

    // 命中后再次请求直接复用，不再触发解码。
    expect(await cache.resolve(_first), same(image));
    expect(decoder.calls, 1);
    expect(cache.pendingCount, 0);
  });

  test('同一 data URL 并发 3 次只解码 1 次', () async {
    var calls = 0;
    final gate = Completer<void>();
    final cache = AssistantImageCache(
      decoder: (source) async {
        calls++;
        await gate.future;
        return base64Decode(source);
      },
    );

    final futures = [
      cache.resolve(_first),
      cache.resolve(_first),
      cache.resolve(_first),
    ];
    expect(calls, 1);
    expect(cache.pendingCount, 1);

    gate.complete();
    final images = await Future.wait(futures);

    expect(calls, 1);
    expect(images.every((image) => image != null), isTrue);
    expect(images.every((image) => identical(image, images.first)), isTrue);
    expect(cache.pendingCount, 0);
    expect(cache.entryCount, 1);
    expect(cache.byteCount, 3);
  });

  test('超出条目上限时淘汰最旧项，计数随淘汰回收', () async {
    final cache = AssistantImageCache(
      maxEntries: 1,
      decoder: (source) async => base64Decode(source),
    );

    await cache.resolve(_first);
    await cache.resolve(_second);

    expect(cache.entryCount, 1);
    expect(cache.byteCount, 3);
    expect(cache.lookup(_first), isNull);
    expect(cache.lookup(_second), isNotNull);
  });

  test('超出字节上限的图片只解码不缓存', () async {
    final cache = AssistantImageCache(
      maxBytes: 2,
      decoder: (source) async => base64Decode(source),
    );

    expect(await cache.resolve(_first), isNotNull);
    expect(cache.entryCount, 0);
    expect(cache.byteCount, 0);
  });

  test('非法 base64 返回空且不写入缓存，不抛到调用方', () async {
    final cache = AssistantImageCache(
      decoder: (source) async => base64Decode(source),
    );

    expect(await cache.resolve(_invalid), isNull);
    expect(cache.entryCount, 0);
    expect(cache.byteCount, 0);
    expect(cache.pendingCount, 0);
  });

  test('多图按总字节数淘汰，剩余条目计数准确', () async {
    final cache = AssistantImageCache(
      maxEntries: 2,
      maxBytes: 8,
      decoder: (source) async => base64Decode(source),
    );

    await cache.resolve(_first);
    await cache.resolve(_second);
    await cache.resolve(_third);

    expect(cache.entryCount, 2);
    expect(cache.byteCount, 6);
    expect(cache.lookup(_first), isNull);
  });

  test('两个缓存实例各自计数，互不影响', () async {
    final first = AssistantImageCache(
      decoder: (source) async => base64Decode(source),
    );
    final second = AssistantImageCache(
      decoder: (source) async => base64Decode(source),
    );

    final firstImage = await first.resolve(_first);
    expect(first.entryCount, 1);
    expect(first.byteCount, 3);
    expect(second.entryCount, 0);
    expect(second.byteCount, 0);

    final secondImage = await second.resolve(_first);
    expect(identical(firstImage, secondImage), isFalse);
    expect(second.entryCount, 1);
    expect(first.entryCount, 1);
  });
}
