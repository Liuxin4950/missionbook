import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';

/// 解码 data URL 中 base64 段的后台实现；测试可注入同步计数实现。
typedef AssistantImageDecoder = Future<Uint8List> Function(String base64);

/// 生产默认：字符串传给后台 isolate 解码，主 isolate 只做缓存与图片装配。
Future<Uint8List> _decodeOnIsolate(String base64) =>
    Isolate.run(() => base64Decode(base64));

/// 助手消息图片的页面级解码缓存。
///
/// 由 [AssistantPage] 的 State 持有并显式传给消息气泡：同一页内滚动卸载
/// 消息卡片后仍可复用已解码图片，不同页面之间不再共享可变计数。
class AssistantImageCache {
  AssistantImageCache({
    this.maxEntries = 24,
    this.maxBytes = 12 * 1024 * 1024,
    AssistantImageDecoder? decoder,
  }) : assert(maxEntries > 0),
       assert(maxBytes > 0),
       _decoder = decoder ?? _decodeOnIsolate;

  final int maxEntries;
  final int maxBytes;
  final AssistantImageDecoder _decoder;
  final _entries = <String, MemoryImage>{};
  final _pending = <String, Future<MemoryImage?>>{};
  int _bytes = 0;

  @visibleForTesting
  int get entryCount => _entries.length;

  @visibleForTesting
  int get byteCount => _bytes;

  @visibleForTesting
  int get pendingCount => _pending.length;

  /// 同步查缓存：命中时把条目移到队尾，未命中不触发解码。
  MemoryImage? lookup(String dataUrl) {
    final cached = _entries.remove(dataUrl);
    if (cached == null) return null;
    _entries[dataUrl] = cached;
    return cached;
  }

  /// 命中直接返回；未命中在后台解码，同一 data URL 的并发请求只解码一次。
  Future<MemoryImage?> resolve(String dataUrl) {
    final cached = lookup(dataUrl);
    if (cached != null) return Future.value(cached);
    final pending = _pending[dataUrl];
    if (pending != null) return pending;
    final future = _decodeAndCache(dataUrl).whenComplete(() {
      _pending.remove(dataUrl);
    });
    _pending[dataUrl] = future;
    return future;
  }

  /// 解码完成后按条数与总字节数淘汰最旧项，以解码后的字节数计数。
  Future<MemoryImage?> _decodeAndCache(String dataUrl) async {
    final comma = dataUrl.indexOf(',');
    final base64 = comma < 0 ? dataUrl : dataUrl.substring(comma + 1);
    late final Uint8List bytes;
    try {
      bytes = await _decoder(base64);
    } catch (_) {
      return null;
    }
    final image = MemoryImage(bytes);
    if (bytes.lengthInBytes > maxBytes) return image;
    final replaced = _entries.remove(dataUrl);
    if (replaced != null) _bytes -= replaced.bytes.lengthInBytes;
    while (_entries.isNotEmpty &&
        (_entries.length >= maxEntries ||
            _bytes + bytes.lengthInBytes > maxBytes)) {
      final oldestKey = _entries.keys.first;
      final oldest = _entries.remove(oldestKey)!;
      _bytes -= oldest.bytes.lengthInBytes;
    }
    _entries[dataUrl] = image;
    _bytes += bytes.lengthInBytes;
    return image;
  }
}

/// 空会话在可用空间内居中，小窗口与软键盘出现时仍可滚动。
class ChatWelcome extends StatelessWidget {
  const ChatWelcome({
    super.key,
    required this.leading,
    required this.title,
    this.detail,
    required this.actions,
  });

  final Widget leading;
  final String title;
  final String? detail;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: AppLayout.assistantReadingPadding(context),
        vertical: AppMetrics.spaceLg,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading,
            const SizedBox(height: AppMetrics.spaceMd),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (detail != null) ...[
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                detail!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: AppMetrics.spaceLg),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceSm,
              children: actions,
            ),
          ],
        ),
      ),
    ),
  );
}
