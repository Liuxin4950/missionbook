import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' as url_launcher;

import '../../../application/assistant/planning_html_preview.dart';
import '../../../application/assistant/planning_library.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../application/platform/platform_ports.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_top_bar.dart';
import 'development_web_surface.dart';
import 'planning_library_preview.dart';

/// 打开规划资料库 HTML 文件的安全预览（响应式：窄屏全屏页，宽屏大尺寸弹层）。
Future<void> openPlanningHtmlPreview(
  BuildContext context, {
  required PlanningLibrary library,
  required String fileId,
  required String title,
  PlanningHtmlPreviewMode initialMode = PlanningHtmlPreviewMode.interactive,
}) {
  final isWide = AppLayout.windowClassOf(context) != WindowClass.compact;
  final page = PlanningHtmlPreviewPage(
    library: library,
    fileId: fileId,
    title: title,
    initialMode: initialMode,
  );
  if (isWide) {
    final size = MediaQuery.sizeOf(context);
    return showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.all(AppMetrics.spaceXl),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        ),
        child: SizedBox(
          width: (size.width * 0.86).clamp(640.0, 1280.0),
          height: (size.height * 0.86).clamp(520.0, 920.0),
          child: page,
        ),
      ),
    );
  }
  return Navigator.of(
    context,
  ).push<void>(MaterialPageRoute<void>(builder: (_) => page));
}

/// 规划模式 HTML 交付件跨平台安全预览页（安全交互 / 纯静态 / 源码三态切换）。
class PlanningHtmlPreviewPage extends StatefulWidget {
  const PlanningHtmlPreviewPage({
    super.key,
    required this.library,
    required this.fileId,
    required this.title,
    this.initialMode = PlanningHtmlPreviewMode.interactive,
  });

  final PlanningLibrary library;
  final String fileId;
  final String title;
  final PlanningHtmlPreviewMode initialMode;

  @override
  State<PlanningHtmlPreviewPage> createState() =>
      _PlanningHtmlPreviewPageState();
}

enum _PreviewViewTab { rendered, source }

class _PlanningHtmlPreviewPageState extends State<PlanningHtmlPreviewPage> {
  static const _maxHtmlBytes = 16 * 1024 * 1024;

  final _webController = DevelopmentWebSurfaceController();
  late PlanningHtmlPreviewMode _mode = widget.initialMode;
  _PreviewViewTab _tab = _PreviewViewTab.rendered;
  PlanningHtmlPreviewHandle? _handle;
  String? _html;
  String? _error;
  bool _loading = true;
  bool _loadedOnce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadedOnce) return;
    _loadedOnce = true;
    unawaited(_loadAndPublish());
  }

  @override
  void dispose() {
    _handle?.dispose();
    _handle = null;
    _webController.dispose();
    super.dispose();
  }

  Future<void> _loadAndPublish({PlanningHtmlPreviewMode? nextMode}) async {
    final targetMode = nextMode ?? _mode;
    final port = PlatformPortsScope.maybeOf(context)?.htmlPreview;
    setState(() {
      _loading = true;
      _error = null;
      _mode = targetMode;
    });
    try {
      var html = _html;
      if (html == null) {
        final bytes = await widget.library.readOriginalBytes(
          widget.fileId,
          maxBytes: _maxHtmlBytes,
        );
        if (bytes == null) {
          throw const FormatException('原件缺失，无法预览 HTML 文件');
        }
        html = utf8.decode(bytes, allowMalformed: true);
        _html = html;
      }
      if (port == null || !port.supported || !developmentWebSurfaceSupported) {
        if (!mounted) return;
        setState(() {
          _tab = _PreviewViewTab.source;
          _loading = false;
          _error = '当前平台暂不支持内置网页渲染，已切换为源码查看';
        });
        return;
      }
      final previous = _handle;
      final handle = await port.publish(
        title: widget.title,
        html: html,
        mode: targetMode,
      );
      if (!mounted) {
        handle.dispose();
        return;
      }
      previous?.dispose();
      setState(() {
        _handle = handle;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = userErrorMessage(error, fallback: 'HTML 预览加载失败');
      });
    }
  }

  Future<void> _openExternal() async {
    final url = _handle?.url;
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await url_launcher.launchUrl(
        uri,
        mode: url_launcher.LaunchMode.externalApplication,
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法调用系统浏览器打开')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final handle = _handle;

    return Scaffold(
      appBar: AppTopBar(
        title: widget.title,
        actions: [
          if (_tab == _PreviewViewTab.rendered && handle != null)
            IconButton(
              key: const Key('html-preview-reload'),
              tooltip: '刷新预览',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _loading ? null : _webController.reload,
            ),
          if (handle != null)
            IconButton(
              key: const Key('html-preview-open-external'),
              tooltip: '在系统浏览器打开',
              icon: const Icon(Icons.open_in_browser_outlined),
              onPressed: _openExternal,
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceMd,
              vertical: AppMetrics.spaceSm,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceMuted,
              border: Border(bottom: BorderSide(color: colors.hairline)),
            ),
            child: Wrap(
              spacing: AppMetrics.spaceSm,
              runSpacing: AppMetrics.spaceXs,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  children: [
                    ChoiceChip(
                      key: const Key('html-preview-mode-interactive'),
                      label: const Text('安全交互'),
                      selected:
                          _tab == _PreviewViewTab.rendered &&
                          _mode == PlanningHtmlPreviewMode.interactive,
                      onSelected: _loading
                          ? null
                          : (_) {
                              setState(() => _tab = _PreviewViewTab.rendered);
                              if (_mode != PlanningHtmlPreviewMode.interactive ||
                                  _handle == null) {
                                unawaited(
                                  _loadAndPublish(
                                    nextMode:
                                        PlanningHtmlPreviewMode.interactive,
                                  ),
                                );
                              }
                            },
                    ),
                    ChoiceChip(
                      key: const Key('html-preview-mode-static'),
                      label: const Text('纯静态'),
                      selected:
                          _tab == _PreviewViewTab.rendered &&
                          _mode == PlanningHtmlPreviewMode.staticSafe,
                      onSelected: _loading
                          ? null
                          : (_) {
                              setState(() => _tab = _PreviewViewTab.rendered);
                              if (_mode != PlanningHtmlPreviewMode.staticSafe ||
                                  _handle == null) {
                                unawaited(
                                  _loadAndPublish(
                                    nextMode: PlanningHtmlPreviewMode.staticSafe,
                                  ),
                                );
                              }
                            },
                    ),
                    ChoiceChip(
                      key: const Key('html-preview-mode-source'),
                      label: const Text('源码'),
                      selected: _tab == _PreviewViewTab.source,
                      onSelected: _html == null
                          ? null
                          : (_) => setState(() => _tab = _PreviewViewTab.source),
                    ),
                  ],
                ),
                Text(
                  _tab == _PreviewViewTab.source
                      ? 'HTML 源码'
                      : _mode == PlanningHtmlPreviewMode.interactive
                      ? '本机隔离回环预览 · 允许页面脚本，拦截外域跳转'
                      : '纯静态安全模式 · 已禁用脚本',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (_error != null)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              ),
              color: colors.warningSoft,
              child: Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(color: colors.warning),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _tab == _PreviewViewTab.source || handle == null
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(AppMetrics.spaceMd),
                    child: LibraryTextPreviewCard(
                      text: _html ?? '',
                      title: widget.title,
                      isCode: true,
                      extension: 'html',
                    ),
                  )
                : DevelopmentWebSurface(
                    key: ValueKey('${handle.url}:${handle.mode.name}'),
                    launchUrl: handle.url,
                    controller: _webController,
                    onOpenExternal: _openExternal,
                    onSwitchToNative: () =>
                        setState(() => _tab = _PreviewViewTab.source),
                  ),
          ),
        ],
      ),
    );
  }
}
