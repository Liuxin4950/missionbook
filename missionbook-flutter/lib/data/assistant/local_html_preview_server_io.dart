import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../application/assistant/planning_html_preview.dart';

PlanningHtmlPreviewPort createPlanningHtmlPreviewPort() =>
    LocalHtmlPreviewServer.instance;

final class _PublishedPreview {
  _PublishedPreview({
    required this.title,
    required this.mode,
    required this.htmlBytes,
    required this.assets,
  });

  final String title;
  final PlanningHtmlPreviewMode mode;
  final List<int> htmlBytes;
  final Map<String, List<int>> assets;
}

final class _PreviewHandle implements PlanningHtmlPreviewHandle {
  _PreviewHandle({
    required this.url,
    required this.title,
    required this.mode,
    required void Function(Duration? retainGrace) onDispose,
  }) : _onDispose = onDispose;

  @override
  final String url;
  @override
  final String title;
  @override
  final PlanningHtmlPreviewMode mode;
  final void Function(Duration? retainGrace) _onDispose;
  Duration? _retainGrace;
  bool _disposed = false;

  @override
  void retainForExternalOpen([Duration grace = const Duration(minutes: 10)]) {
    _retainGrace = grace;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _onDispose(_retainGrace);
  }
}

/// 仅监听本机回环地址 `127.0.0.1` 的隔离 HTML 预览服务器。
///
/// 每个预览句柄分配独立随机 token 路径 `/p/<token>/index.html`，响应头强制 CSP
/// 与 `no-store`，退出预览即释放内存条目。
class LocalHtmlPreviewServer implements PlanningHtmlPreviewPort {
  LocalHtmlPreviewServer._();

  static final LocalHtmlPreviewServer instance = LocalHtmlPreviewServer._();

  static final _random = Random.secure();
  final Map<String, _PublishedPreview> _entries = {};
  final Map<String, Timer> _expiryTimers = {};
  HttpServer? _server;
  Future<HttpServer>? _starting;

  @override
  bool get supported =>
      Platform.isWindows || Platform.isAndroid || Platform.isLinux || Platform.isMacOS;

  Future<HttpServer> _ensureServer() async {
    final existing = _server;
    if (existing != null) return existing;
    return _starting ??= HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((
      server,
    ) {
      _server = server;
      _starting = null;
      unawaited(_serve(server));
      return server;
    });
  }

  Future<void> _serve(HttpServer server) async {
    await for (final request in server) {
      try {
        await _handleRequest(request);
      } catch (_) {
        try {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set('cache-control', 'no-store, no-cache, must-revalidate')
      ..set('x-content-type-options', 'nosniff')
      ..set('referrer-policy', 'no-referrer');
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.statusCode = HttpStatus.methodNotAllowed;
      await response.close();
      return;
    }
    final segments = request.uri.pathSegments;
    if (segments.length < 2 || segments[0] != 'p') {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final token = segments[1];
    final entry = _entries[token];
    if (entry == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final subPath = segments.length <= 2
        ? 'index.html'
        : segments.sublist(2).join('/');
    if (subPath.isEmpty || subPath == 'index.html') {
      response.headers
        ..contentType = ContentType.html
        ..set('content-security-policy', htmlPreviewCspHeader(entry.mode));
      if (request.method != 'HEAD') {
        response.add(entry.htmlBytes);
      }
      await response.close();
      return;
    }
    final asset = entry.assets[subPath] ?? entry.assets[Uri.decodeFull(subPath)];
    if (asset == null) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    response.headers.contentType = _contentTypeFor(subPath);
    if (request.method != 'HEAD') {
      response.add(asset);
    }
    await response.close();
  }

  ContentType _contentTypeFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.css')) return ContentType('text', 'css', charset: 'utf-8');
    if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
      return ContentType('application', 'javascript', charset: 'utf-8');
    }
    if (lower.endsWith('.json')) return ContentType.json;
    if (lower.endsWith('.svg')) return ContentType('image', 'svg+xml');
    if (lower.endsWith('.png')) return ContentType('image', 'png');
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return ContentType('image', 'jpeg');
    }
    if (lower.endsWith('.webp')) return ContentType('image', 'webp');
    if (lower.endsWith('.woff2')) return ContentType('font', 'woff2');
    if (lower.endsWith('.html') || lower.endsWith('.htm')) return ContentType.html;
    return ContentType.binary;
  }

  String _nextToken() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  @override
  Future<PlanningHtmlPreviewHandle> publish({
    required String title,
    required String html,
    PlanningHtmlPreviewMode mode = PlanningHtmlPreviewMode.interactive,
    Map<String, List<int>> assets = const {},
  }) async {
    final server = await _ensureServer();
    final token = _nextToken();
    final renderedHtml = mode == PlanningHtmlPreviewMode.staticSafe
        ? sanitizeStaticPreviewHtml(html)
        : html;
    final normalizedAssets = <String, List<int>>{};
    for (final entry in assets.entries) {
      final key = entry.key.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
      if (key.isEmpty || key.contains('..')) continue;
      normalizedAssets[key] = entry.value;
    }
    _entries[token] = _PublishedPreview(
      title: title,
      mode: mode,
      htmlBytes: utf8.encode(renderedHtml),
      assets: normalizedAssets,
    );
    final url = 'http://127.0.0.1:${server.port}/p/$token/index.html';
    return _PreviewHandle(
      url: url,
      title: title,
      mode: mode,
      onDispose: (retainGrace) {
        _expiryTimers.remove(token)?.cancel();
        if (retainGrace != null && retainGrace > Duration.zero) {
          _expiryTimers[token] = Timer(retainGrace, () {
            _expiryTimers.remove(token);
            _entries.remove(token);
          });
        } else {
          _entries.remove(token);
        }
      },
    );
  }
}
