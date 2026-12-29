import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart' as url_launcher;

import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import 'development_web_surface.dart'
    show DevelopmentWebSurfaceController, isSameDshOrigin;
import 'development_web_surface_linux.dart';

bool get developmentWebSurfaceSupported =>
    Platform.isWindows || Platform.isAndroid || Platform.isLinux;

bool get developmentWebSurfaceUsesNativeWindow => Platform.isLinux;

/// 内嵌完整 DeepSeek Harness 官方 Web 界面的跨平台承载视图。
///
/// - Windows：通过 Edge WebView2（`flutter_inappwebview_windows`）加载本机 `dsh web`。
/// - Android：通过原生 `android.webkit.WebView` PlatformView（`mission_book/development_web_view`）
///   直接承载 PRoot/chroot 中的 `dsh web`，并原生对接文件上传与导出下载。
/// - Linux：通过 WebKitGTK 原生子窗口承载，并跟随 Flutter 布局与可见性。
class DevelopmentWebSurface extends StatefulWidget {
  const DevelopmentWebSurface({
    super.key,
    required this.launchUrl,
    this.active = true,
    this.controller,
    this.sandboxed = false,
    this.onBlockedNavigation,
    this.loadingLabel,
    this.errorTitle,
    this.errorHint,
    this.switchActionLabel,
    required this.onOpenExternal,
    required this.onSwitchToNative,
  });

  /// 本机回环启动地址（仅在内存传递，不落盘、不展示）。
  final String launchUrl;
  final bool active;
  final DevelopmentWebSurfaceController? controller;
  /// 启用隔离沙箱模式（用于规划资料库 HTML 预览）：独立 WebView2 数据目录、
  /// 禁用设备权限与 Cookie 共享、拦截外域跳转不自动拉起系统浏览器。
  final bool sandboxed;
  final ValueChanged<Uri>? onBlockedNavigation;
  final String? loadingLabel;
  final String? errorTitle;
  final String? errorHint;
  final String? switchActionLabel;
  final VoidCallback onOpenExternal;
  final VoidCallback onSwitchToNative;

  @override
  State<DevelopmentWebSurface> createState() => _DevelopmentWebSurfaceState();
}

class _DevelopmentWebSurfaceState extends State<DevelopmentWebSurface> {
  static const _androidViewType = 'mission_book/development_web_view';
  static Future<WindowsWebViewEnvironment?>? _sharedDshEnvFuture;
  static Future<WindowsWebViewEnvironment?>? _sharedSandboxEnvFuture;

  final _linuxKey = GlobalKey<LinuxDevelopmentWebSurfaceState>();
  final ValueNotifier<int> _progress = ValueNotifier<int>(0);
  WindowsWebViewEnvironment? _environment;
  WindowsInAppWebViewWidget? _platformWebView;
  Widget? _builtWindowsWebView;
  PlatformInAppWebViewController? _webController;
  MethodChannel? _androidChannel;

  bool _initializing = true;
  int _initGeneration = 0;
  String? _initError;
  String? _loadError;
  Uri? _baseUri;

  @override
  void initState() {
    super.initState();
    _baseUri = Uri.tryParse(widget.launchUrl);
    widget.controller?.attach(onReload: _handleReload, onGoBack: _handleGoBack);
    if (Platform.isWindows) {
      unawaited(_initializeWindowsWebView());
    } else {
      _initializing = false;
    }
  }

  @override
  void didUpdateWidget(covariant DevelopmentWebSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.detach(_handleReload);
      widget.controller?.attach(
        onReload: _handleReload,
        onGoBack: _handleGoBack,
      );
    }
    if (oldWidget.launchUrl != widget.launchUrl) {
      _baseUri = Uri.tryParse(widget.launchUrl);
      _loadError = null;
      _progress.value = 0;
      if (Platform.isAndroid) {
        final channel = _androidChannel;
        if (channel != null) {
          unawaited(
            channel
                .invokeMethod<void>('loadUrl', {'url': widget.launchUrl})
                .catchError((Object _) {}),
          );
        }
      } else if (Platform.isWindows) {
        final controller = _webController;
        if (controller != null) {
          unawaited(
            controller
                .loadUrl(urlRequest: URLRequest(url: WebUri(widget.launchUrl)))
                .catchError((Object _) {}),
          );
        } else if (!_initializing) {
          _rebuildPlatformWebView();
        }
      }
    }
  }

  @override
  void dispose() {
    _initGeneration++;
    widget.controller?.detach(_handleReload);
    _androidChannel?.setMethodCallHandler(null);
    _androidChannel = null;
    _disposeWindowsWebView();
    _progress.dispose();
    super.dispose();
  }

  void _disposeWindowsWebView() {
    final view = _platformWebView;
    _platformWebView = null;
    _builtWindowsWebView = null;
    _webController = null;
    view?.dispose();
  }

  Future<bool> _handleGoBack() async {
    if (Platform.isLinux) return _linuxKey.currentState?.goBack() ?? false;
    if (Platform.isAndroid) {
      final channel = _androidChannel;
      if (channel == null) return false;
      try {
        return (await channel.invokeMethod<bool>('goBack')) ?? false;
      } catch (_) {
        return false;
      }
    }
    final controller = _webController;
    if (controller == null) return false;
    try {
      if (await controller.canGoBack()) {
        await controller.goBack();
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  void _handleReload() {
    if (!mounted) return;
    if (Platform.isLinux) {
      _linuxKey.currentState?.reload();
      return;
    }
    if (Platform.isAndroid) {
      final channel = _androidChannel;
      if (channel == null) return;
      setState(() => _loadError = null);
      _progress.value = 0;
      unawaited(channel.invokeMethod<void>('reload').catchError((Object _) {}));
      return;
    }
    if (Platform.isWindows) {
      // 初始化进行中直接忽略重复刷新，避免并发创建多个 WebView2 实例。
      if (_initializing) return;
      final controller = _webController;
      if (controller == null) {
        unawaited(_initializeWindowsWebView());
        return;
      }
      setState(() => _loadError = null);
      _progress.value = 0;
      unawaited(controller.reload().catchError((Object _) {}));
    }
  }

  Future<void> _initializeWindowsWebView() async {
    final generation = ++_initGeneration;
    setState(() {
      _initializing = true;
      _initError = null;
      _loadError = null;
    });
    _progress.value = 0;
    try {
      final version = await WindowsWebViewEnvironment.static()
          .getAvailableVersion();
      if (!mounted || generation != _initGeneration) return;
      if (version == null || version.trim().isEmpty) {
        setState(() {
          _initializing = false;
          _initError = '未检测到 Microsoft Edge WebView2 运行时，可先在系统浏览器中打开完整 DSH。';
        });
        return;
      }
      final env = await _ensureSharedWindowsEnvironment(
        sandboxed: widget.sandboxed,
      );
      if (!mounted || generation != _initGeneration) return;
      _environment = env;
      _rebuildPlatformWebView();
      setState(() {
        _initializing = false;
      });
    } catch (error) {
      if (!mounted || generation != _initGeneration) return;
      setState(() {
        _initializing = false;
        _initError = '初始化内嵌浏览器失败：$error';
      });
    }
  }

  void _rebuildPlatformWebView() {
    _disposeWindowsWebView();
    final created = WindowsInAppWebViewWidget(
      WindowsInAppWebViewWidgetCreationParams(
        key: ValueKey<String>(widget.launchUrl),
        webViewEnvironment: _environment,
        initialUrlRequest: URLRequest(url: WebUri(widget.launchUrl)),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          transparentBackground: false,
          supportZoom: true,
          javaScriptCanOpenWindowsAutomatically: !widget.sandboxed,
          useShouldOverrideUrlLoading: true,
          isInspectable: kDebugMode && !widget.sandboxed,
        ),
        onWebViewCreated: (controller) {
          if (!mounted) return;
          _webController = controller as PlatformInAppWebViewController;
        },
        onProgressChanged: (_, progress) {
          if (!mounted) return;
          _progress.value = progress;
        },
        onLoadStop: (_, _) {
          if (!mounted) return;
          _progress.value = 100;
          if (_loadError != null) {
            setState(() => _loadError = null);
          }
        },
        onReceivedError: (_, request, error) {
          if (!mounted) return;
          if (request.isForMainFrame != true) return;
          setState(() {
            _loadError = error.description.trim().isEmpty
                ? (widget.errorHint ?? '页面加载失败，请确认本机 DSH 服务正在运行。')
                : error.description;
          });
        },
        shouldOverrideUrlLoading: (_, navigationAction) async {
          final target = navigationAction.request.url?.uriValue;
          if (_isInternalUri(target)) {
            return NavigationActionPolicy.ALLOW;
          }
          if (target != null) {
            if (widget.sandboxed) {
              widget.onBlockedNavigation?.call(target);
            } else {
              unawaited(_openExternalUrl(target));
            }
          }
          return NavigationActionPolicy.CANCEL;
        },
        onCreateWindow: (_, createWindowAction) async {
          final target = createWindowAction.request.url?.uriValue;
          if (target == null) return false;
          if (_isInternalUri(target)) {
            final controller = _webController;
            if (controller != null) {
              unawaited(
                controller
                    .loadUrl(urlRequest: URLRequest(url: WebUri.uri(target)))
                    .catchError((Object _) {}),
              );
            }
          } else if (widget.sandboxed) {
            widget.onBlockedNavigation?.call(target);
          } else {
            unawaited(_openExternalUrl(target));
          }
          return false;
        },
        onPermissionRequest: (_, request) async {
          if (widget.sandboxed) {
            return PermissionResponse(
              resources: request.resources,
              action: PermissionResponseAction.DENY,
            );
          }
          final origin = request.origin.uriValue;
          if (_isInternalUri(origin)) {
            return PermissionResponse(
              resources: request.resources,
              action: PermissionResponseAction.GRANT,
            );
          }
          return PermissionResponse(
            resources: request.resources,
            action: PermissionResponseAction.DENY,
          );
        },
      ),
    );
    _platformWebView = created;
    _builtWindowsWebView = KeyedSubtree(
      key: ObjectKey(created),
      child: Builder(builder: created.build),
    );
  }

  void _onAndroidViewCreated(int id) {
    if (!mounted) return;
    _androidChannel?.setMethodCallHandler(null);
    final channel = MethodChannel('${_androidViewType}_$id');
    channel.setMethodCallHandler(_handleAndroidCallback);
    _androidChannel = channel;
  }

  Future<Object?> _handleAndroidCallback(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'onProgressChanged':
        final progress = (call.arguments as num?)?.toInt() ?? 0;
        _progress.value = progress.clamp(0, 100);
      case 'onLoadStop':
        _progress.value = 100;
        if (_loadError != null) {
          setState(() => _loadError = null);
        }
      case 'onReceivedError':
        final message = (call.arguments as String?)?.trim() ?? '';
        setState(() {
          _loadError = message.isEmpty
              ? (widget.errorHint ?? '页面加载失败，请确认本机 DSH 服务正在运行。')
              : message;
        });
      case 'onBlockedNavigation':
        final raw = (call.arguments as String?)?.trim() ?? '';
        final uri = Uri.tryParse(raw);
        if (uri != null) widget.onBlockedNavigation?.call(uri);
    }
    return null;
  }

  static Future<WindowsWebViewEnvironment?> _ensureSharedWindowsEnvironment({
    required bool sandboxed,
  }) {
    final slot = sandboxed ? _sharedSandboxEnvFuture : _sharedDshEnvFuture;
    if (slot != null) return slot;
    final created = () async {
      try {
        final supportDir = await getApplicationSupportDirectory();
        final folder = sandboxed
            ? 'html_preview_webview2'
            : 'development_runtime${Platform.pathSeparator}webview2_data';
        final dataDir = Directory(
          '${supportDir.path}${Platform.pathSeparator}$folder',
        );
        await dataDir.create(recursive: true);
        return await WindowsWebViewEnvironment.static().create(
          settings: WebViewEnvironmentSettings(userDataFolder: dataDir.path),
        );
      } catch (_) {
        // 自定义数据目录失败时回退到插件默认环境，不阻断加载。
        return null;
      }
    }();
    if (sandboxed) {
      _sharedSandboxEnvFuture = created;
    } else {
      _sharedDshEnvFuture = created;
    }
    return created;
  }

  bool _isInternalUri(Uri? uri) {
    final base = _baseUri;
    if (uri == null || base == null) return true;
    return isSameDshOrigin(uri, base);
  }

  Future<void> _openExternalUrl(Uri uri) async {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return;
    await url_launcher.launchUrl(
      uri,
      mode: url_launcher.LaunchMode.externalApplication,
    );
  }

  Widget _buildAndroidWebView() => PlatformViewLink(
    viewType: _androidViewType,
    surfaceFactory: (context, controller) => AndroidViewSurface(
      controller: controller as AndroidViewController,
      gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
      hitTestBehavior: PlatformViewHitTestBehavior.opaque,
    ),
    onCreatePlatformView: (params) =>
        PlatformViewsService.initSurfaceAndroidView(
            id: params.id,
            viewType: _androidViewType,
            layoutDirection: TextDirection.ltr,
            creationParams: <String, Object?>{
              'initialUrl': widget.launchUrl,
              'sandboxed': widget.sandboxed,
            },
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () => params.onFocusChanged(true),
          )
          ..addOnPlatformViewCreatedListener((id) {
            params.onPlatformViewCreated(id);
            _onAndroidViewCreated(id);
          })
          ..create(),
  );

  @override
  Widget build(BuildContext context) {
    if (!developmentWebSurfaceSupported) {
      return _buildUnsupportedCard(
        context,
        title: '完整 DSH 官方界面',
        description: '当前平台暂不支持应用内嵌视图。本机 DSH 服务已在运行，你可以直接在系统浏览器中打开完整界面，或切回精简视图。',
      );
    }

    if (Platform.isLinux) {
      return LinuxDevelopmentWebSurface(
        key: _linuxKey,
        launchUrl: widget.launchUrl,
        active: widget.active,
        errorHint: widget.errorHint,
        switchActionLabel: widget.switchActionLabel,
        onOpenExternal: widget.onOpenExternal,
        onSwitchToNative: widget.onSwitchToNative,
      );
    }

    late final Widget content;
    if (Platform.isAndroid) {
      content = _buildAndroidWebView();
    } else {
      if (_initializing) {
        final label = widget.loadingLabel ?? '正在启动完整 DSH 界面…';
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(semanticsLabel: label),
              const SizedBox(height: AppMetrics.spaceMd),
              Text(label),
            ],
          ),
        );
      }
      if (_initError != null || _builtWindowsWebView == null) {
        return _buildUnsupportedCard(
          context,
          title: '无法启动内嵌视图',
          description: _initError ?? '内嵌浏览器尚未就绪。',
          showRetry: true,
        );
      }
      content = _builtWindowsWebView!;
    }

    return Stack(
      children: [
        Positioned.fill(child: content),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<int>(
            valueListenable: _progress,
            builder: (_, progress, _) => progress > 0 && progress < 100
                ? LinearProgressIndicator(value: progress / 100, minHeight: 2)
                : const SizedBox.shrink(),
          ),
        ),
        if (_loadError != null)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: _buildUnsupportedCard(
                context,
                title: widget.errorTitle ?? '完整 DSH 加载失败',
                description: _loadError!,
                showRetry: true,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildUnsupportedCard(
    BuildContext context, {
    required String title,
    required String description,
    bool showRetry = false,
  }) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceLg),
        child: AppSectionCard(
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.web_asset_rounded,
                    color: context.appColors.primary,
                  ),
                  const SizedBox(width: AppMetrics.spaceSm),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              Text(
                description,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: context.appColors.textSecondary,
                ),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceSm,
                children: [
                  if (showRetry)
                    FilledButton.icon(
                      onPressed: _handleReload,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重试加载'),
                    ),
                  FilledButton.tonalIcon(
                    onPressed: widget.onOpenExternal,
                    icon: const Icon(Icons.open_in_new_rounded),
                    label: const Text('在浏览器中打开'),
                  ),
                  OutlinedButton(
                    onPressed: widget.onSwitchToNative,
                    child: Text(widget.switchActionLabel ?? '切回精简视图'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
