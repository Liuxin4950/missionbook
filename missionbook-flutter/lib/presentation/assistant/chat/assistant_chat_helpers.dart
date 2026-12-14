import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';

typedef AssistantImageDecoder = Future<Uint8List> Function(String base64);

Future<Uint8List> _decodeOnIsolate(String base64) =>
    Isolate.run(() => base64Decode(base64));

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

  MemoryImage? lookup(String dataUrl) {
    final cached = _entries.remove(dataUrl);
    if (cached == null) {
      return null;
    }
    _entries[dataUrl] = cached;
    return cached;
  }

  Future<MemoryImage?> resolve(String dataUrl) {
    final cached = lookup(dataUrl);
    if (cached != null) {
      return Future.value(cached);
    }
    final pending = _pending[dataUrl];
    if (pending != null) {
      return pending;
    }
    final future = _decodeAndCache(dataUrl).whenComplete(() {
      _pending.remove(dataUrl);
    });
    _pending[dataUrl] = future;
    return future;
  }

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
    if (bytes.lengthInBytes > maxBytes) {
      return image;
    }
    final replaced = _entries.remove(dataUrl);
    if (replaced != null) {
      _bytes -= replaced.bytes.lengthInBytes;
    }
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
