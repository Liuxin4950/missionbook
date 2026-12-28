/// 本地 HTML 安全预览模式。
enum PlanningHtmlPreviewMode {
  /// 安全交互模式：允许页面自身 JS/CSS 与同源本地资源，禁止外域网络外泄与框架嵌入。
  interactive('安全交互'),

  /// 纯静态模式：剥离脚本并强制 `script-src 'none'`，适合快速静态检阅。
  staticSafe('纯静态');

  const PlanningHtmlPreviewMode(this.label);
  final String label;
}

/// 一次本地 HTML 预览会话句柄；页面关闭时释放注册的资源。
abstract interface class PlanningHtmlPreviewHandle {
  String get url;
  String get title;
  PlanningHtmlPreviewMode get mode;

  /// 用户显式选择在系统浏览器中打开时，延长本机 token 存活窗口，避免关闭预览弹窗后刷新 404。
  void retainForExternalOpen([Duration grace = const Duration(minutes: 10)]) {}

  void dispose();
}

/// 跨平台本地 HTML 安全预览端口（由 `data/` 层实现，经 `PlatformPorts` 注入）。
abstract interface class PlanningHtmlPreviewPort {
  bool get supported;

  Future<PlanningHtmlPreviewHandle> publish({
    required String title,
    required String html,
    PlanningHtmlPreviewMode mode = PlanningHtmlPreviewMode.interactive,
    Map<String, List<int>> assets = const {},
  });
}

final class UnsupportedHtmlPreviewPort implements PlanningHtmlPreviewPort {
  const UnsupportedHtmlPreviewPort();

  @override
  bool get supported => false;

  @override
  Future<PlanningHtmlPreviewHandle> publish({
    required String title,
    required String html,
    PlanningHtmlPreviewMode mode = PlanningHtmlPreviewMode.interactive,
    Map<String, List<int>> assets = const {},
  }) => Future.error(UnsupportedError('当前平台不支持内置 HTML 预览'));
}

/// 纯静态模式下的 HTML 净化：移除 `<script>` / `<iframe>` / `<object>` / `<embed>` / `<base>` / `<meta refresh>`、危险事件属性与 `@import`。
String sanitizeStaticPreviewHtml(String html) {
  var out = html;
  for (final tag in const ['script', 'iframe', 'object', 'embed', 'noscript']) {
    out = out.replaceAll(
      RegExp(
        '<$tag\\b[^>]*>[\\s\\S]*?</$tag\\s*>',
        caseSensitive: false,
      ),
      '',
    );
    out = out.replaceAll(
      RegExp('<$tag\\b[^>]*/?>', caseSensitive: false),
      '',
    );
  }
  out = out.replaceAll(
    RegExp('<base\\b[^>]*/?>', caseSensitive: false),
    '',
  );
  out = out.replaceAll(
    RegExp(
      r'''<meta\b[^>]*http-equiv\s*=\s*(?:"refresh"|'refresh'|refresh)[^>]*/?>''',
      caseSensitive: false,
    ),
    '',
  );
  out = out.replaceAll(
    RegExp(
      r'''\s+(?:on[a-z]+|srcdoc)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)''',
      caseSensitive: false,
    ),
    '',
  );
  out = out.replaceAll(
    RegExp(r'(?:javascript|vbscript)\s*:', caseSensitive: false),
    'blocked:',
  );
  out = out.replaceAll(
    RegExp(r'@import\b[^;]*;?', caseSensitive: false),
    '',
  );
  return out;
}

/// 根据预览模式返回严格响应头 CSP。
String htmlPreviewCspHeader(PlanningHtmlPreviewMode mode) => switch (mode) {
  PlanningHtmlPreviewMode.staticSafe =>
    "default-src 'none'; script-src 'none'; style-src 'unsafe-inline' 'self'; "
        "img-src 'self' data: blob:; font-src 'self' data:; "
        "connect-src 'none'; frame-src 'none'; object-src 'none'; "
        "form-action 'none'; base-uri 'self'",
  PlanningHtmlPreviewMode.interactive =>
    "default-src 'self' data: blob:; "
        "script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; "
        "style-src 'self' 'unsafe-inline' blob:; "
        "img-src 'self' data: blob:; font-src 'self' data: blob:; "
        "media-src 'self' data: blob:; connect-src 'self' data: blob:; "
        "frame-src 'none'; object-src 'none'; base-uri 'self'",
};
