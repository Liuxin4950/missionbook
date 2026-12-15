import 'package:flutter/foundation.dart';

import 'development_web_surface_stub.dart'
    if (dart.library.io) 'development_web_surface_io.dart'
    as impl;

export 'development_web_surface_stub.dart'
    if (dart.library.io) 'development_web_surface_io.dart'
    show DevelopmentWebSurface;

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
    if (!identical(_reloadHandler, onReload)) return;
    _reloadHandler = null;
    _goBackHandler = null;
    notifyListeners();
  }

  void reload() => _reloadHandler?.call();

  Future<bool> goBack() async {
    final handler = _goBackHandler;
    return handler == null ? false : handler();
  }
}

bool isSameDshOrigin(Uri target, Uri base) {
  final scheme = target.scheme.toLowerCase();
  if (scheme == 'about' || scheme == 'blob' || scheme == 'data') return true;
  if (scheme != base.scheme.toLowerCase() || target.port != base.port) {
    return false;
  }
  const loopback = {'127.0.0.1', 'localhost', '::1'};
  final targetHost = target.host.toLowerCase();
  final baseHost = base.host.toLowerCase();
  if (loopback.contains(targetHost) && loopback.contains(baseHost)) return true;
  return targetHost == baseHost;
}

bool get developmentWebSurfaceSupported => impl.developmentWebSurfaceSupported;

bool get developmentWebSurfaceUsesNativeWindow =>
    impl.developmentWebSurfaceUsesNativeWindow;
