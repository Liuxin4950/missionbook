import 'package:flutter/foundation.dart';

import 'development_web_surface_stub.dart'
    if (dart.library.io) 'development_web_surface_io.dart'
    as impl;

export 'development_web_surface_stub.dart'
    if (dart.library.io) 'development_web_surface_io.dart'
    show DevelopmentWebSurface;

/// 供外层顶栏控制内嵌 DSH WebView 的轻量句柄（刷新、后退）。
class DevelopmentWebSurfaceController extends ChangeNotifier {
  VoidCallback? _reloadHandler;
  Future<bool> Function()? _goBackHandler;

  bool get attached => _reloadHandler != null;

  void attach({
    required VoidCallback onReload,
    Future<bool> Function()? onGoBack,
  }) {
    _reloadHandler = onReload;
    _goBackHandler = onGoBack;
    notifyListeners();
  }

  void detach(VoidCallback onReload) {
    if (identical(_reloadHandler, onReload)) {
      _reloadHandler = null;
      _goBackHandler = null;
      notifyListeners();
    }
  }

  void reload() {
    _reloadHandler?.call();
  }

  /// 尝试在内嵌网页内后退；未处理时返回 false，交由外层导航返回。
  Future<bool> goBack() async {
    final handler = _goBackHandler;
    if (handler == null) return false;
    return handler();
  }
}

/// 判断目标链接是否属于当前本机 DSH 服务同源（含 `about:`/`blob:`/`data:`）。
///
/// 同源请求留在内嵌 WebView 中；外部 `http(s)://` 链接交由系统浏览器打开，
/// 避免点开文档链接把 DSH 界面顶掉。
bool isSameDshOrigin(Uri target, Uri base) {
  final scheme = target.scheme.toLowerCase();
  if (scheme == 'about' || scheme == 'blob' || scheme == 'data') {
    return true;
  }
  if (scheme != base.scheme.toLowerCase()) return false;
  if (target.port != base.port) return false;
  const loopback = {'127.0.0.1', 'localhost', '::1'};
  final targetHost = target.host.toLowerCase();
  final baseHost = base.host.toLowerCase();
  if (loopback.contains(targetHost) && loopback.contains(baseHost)) {
    return true;
  }
  return targetHost == baseHost;
}

/// 当前运行环境是否具备内嵌 WebView 能力（供平台层同步判断）。
bool get developmentWebSurfaceSupported => impl.developmentWebSurfaceSupported;
