import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_tokens.dart';

class LinuxDevelopmentWebSurface extends StatefulWidget {
  const LinuxDevelopmentWebSurface({
    super.key,
    required this.launchUrl,
    required this.active,
    this.errorHint,
    this.switchActionLabel,
    required this.onOpenExternal,
    required this.onSwitchToNative,
  });

  final String launchUrl;
  final bool active;
  final String? errorHint;
  final String? switchActionLabel;
  final VoidCallback onOpenExternal;
  final VoidCallback onSwitchToNative;

  @override
  State<LinuxDevelopmentWebSurface> createState() =>
      LinuxDevelopmentWebSurfaceState();
}

class LinuxDevelopmentWebSurfaceState extends State<LinuxDevelopmentWebSurface>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('mission_book/linux_web_view');
  final _boundsKey = GlobalKey();
  final _progress = ValueNotifier<int>(0);
  Rect _frame = Rect.zero;
  Rect? _sentFrame;
  String? _loadedUrl;
  String? _error;
  bool _visible = false;
  bool? _sentVisible;
  bool _scheduled = false;
  bool _syncing = false;
  bool _syncAgain = false;
  bool _routeCurrent = true;
  bool _applicationVisible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applicationVisible = _isVisible(WidgetsBinding.instance.lifecycleState);
  }

  static bool _isVisible(AppLifecycleState? state) =>
      state != AppLifecycleState.hidden &&
      state != AppLifecycleState.paused &&
      state != AppLifecycleState.detached;

  @override
  void didUpdateWidget(covariant LinuxDevelopmentWebSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.launchUrl != widget.launchUrl) {
      _error = null;
      _progress.value = 0;
    }
    _scheduleReport();
  }

  @override
  void didChangeMetrics() => _scheduleReport();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _applicationVisible = _isVisible(state);
    _scheduleReport();
  }

  void _scheduleReport() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _report();
    });
  }

  void _report() {
    final box = _boundsKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    final frame = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    _frame = frame;
    _visible =
        widget.active &&
        _routeCurrent &&
        _applicationVisible &&
        _error == null &&
        frame.isFinite &&
        frame.width > 1 &&
        frame.height > 1;
    unawaited(_sync());
  }

  Future<void> _sync() async {
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    _syncing = true;
    try {
      do {
        _syncAgain = false;
        if (!mounted) return;
        final url = widget.launchUrl;
        final frame = _frame;
        final visible = _visible;
        if (_loadedUrl == null && !visible) return;
        final opening = _loadedUrl != url;
        // 同帧替换时旧 State 在新 State.initState 之后才释放通道。
        // 首次 open 位于帧末，此时再注册，避免监听被旧实例清空。
        if (_loadedUrl == null) _channel.setMethodCallHandler(_handleEvent);
        if (!opening && _sentFrame == frame && _sentVisible == visible) {
          continue;
        }
        await _channel.invokeMethod<void>(opening ? 'open' : 'setBounds', {
          if (opening) 'url': url,
          'x': frame.left,
          'y': frame.top,
          'width': frame.width,
          'height': frame.height,
          'visible': visible,
        });
        if (!mounted) return;
        _loadedUrl = url;
        _sentFrame = frame;
        _sentVisible = visible;
      } while (_syncAgain);
    } on PlatformException {
      _showError('内嵌浏览器未能启动，请重试加载。');
    } on MissingPluginException {
      _showError('当前构建未接入 Linux 内嵌浏览器。');
    } finally {
      _syncing = false;
    }
  }

  void _showError(String message) {
    if (!mounted || _error == message) return;
    setState(() => _error = message);
    _scheduleReport();
  }

  Future<Object?> _handleEvent(MethodCall call) async {
    if (!mounted || call.method != 'event') return null;
    final args = call.arguments as Map;
    switch (args['type']) {
      case 'progress':
        _progress.value = ((args['progress'] as num?)?.toInt() ?? 0).clamp(
          0,
          100,
        );
      case 'pageFinished':
        _progress.value = 100;
      case 'loadFailed':
        _showError(widget.errorHint ?? '页面加载失败，请确认本机 DSH 服务正在运行后重试。');
      case 'closed':
        _loadedUrl = null;
        _sentFrame = null;
        _sentVisible = null;
        _showError('内嵌浏览器已关闭，请重试加载。');
    }
    return null;
  }

  Future<bool> goBack() async {
    try {
      return await _channel.invokeMethod<bool>('goBack') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void reload() {
    if (!mounted) return;
    setState(() => _error = null);
    _progress.value = 0;
    _sentVisible = null;
    _scheduleReport();
    if (_loadedUrl != null) {
      unawaited(
        _channel.invokeMethod<void>('reload').catchError((Object _) {
          _showError('刷新失败，请重试加载。');
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _channel.setMethodCallHandler(null);
    unawaited(_channel.invokeMethod<void>('close').catchError((Object _) {}));
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _routeCurrent =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    _scheduleReport();
    return _BoundsObserver(
      key: _boundsKey,
      onPaint: _scheduleReport,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Theme.of(context).scaffoldBackgroundColor),
          if (_error case final error?)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(AppMetrics.spaceLg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error, textAlign: TextAlign.center),
                    const SizedBox(height: AppMetrics.spaceMd),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceSm,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton(
                          onPressed: reload,
                          child: const Text('重试加载'),
                        ),
                        OutlinedButton(
                          onPressed: widget.onOpenExternal,
                          child: const Text('在浏览器中打开'),
                        ),
                        TextButton(
                          onPressed: widget.onSwitchToNative,
                          child: Text(widget.switchActionLabel ?? '切回精简视图'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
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
        ],
      ),
    );
  }
}

class _BoundsObserver extends SingleChildRenderObjectWidget {
  const _BoundsObserver({
    super.key,
    required this.onPaint,
    required super.child,
  });

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _BoundsRenderBox(onPaint);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _BoundsRenderBox renderObject,
  ) {
    renderObject.onPaint = onPaint;
  }
}

class _BoundsRenderBox extends RenderProxyBox {
  _BoundsRenderBox(this.onPaint);

  VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPaint();
  }
}
