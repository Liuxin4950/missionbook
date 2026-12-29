import '../../widgets/app_notice.dart';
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
import '../../widgets/app_sheets.dart';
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
    return showAppDialog<void>(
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

/// 规划模式 HTML 交付件跨平台安全预览页。
class PlanningHtmlPreviewPage extends StatelessWidget {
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
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: title),
    body: PlanningHtmlPreviewPanel(
      library: library,
      fileId: fileId,
      title: title,
      initialMode: initialMode,
    ),
  );
}

enum _PreviewViewTab { rendered, source }

/// 可复用于全屏页和聊天时间线的网页预览主体。
class PlanningHtmlPreviewPanel extends StatefulWidget {
  const PlanningHtmlPreviewPanel({
    super.key,
    required this.library,
    required this.fileId,
    required this.title,
    this.revision,
    this.initialMode = PlanningHtmlPreviewMode.interactive,
  });

  final PlanningLibrary library;
  final String fileId;
  final String title;
  final String? revision;
  final PlanningHtmlPreviewMode initialMode;

  @override
  State<PlanningHtmlPreviewPanel> createState() =>
      _PlanningHtmlPreviewPanelState();
}

/// 内嵌聊天的网页预览框；沿用同一 CSP、隔离沙箱 WebView 和源码回退。
class PlanningHtmlInlinePreview extends StatelessWidget {
  const PlanningHtmlInlinePreview({
    super.key,
    required this.library,
    required this.fileId,
    required this.title,
    this.revision,
  });

  final PlanningLibrary library;
  final String fileId;
  final String title;
  final String? revision;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: context.appColors.card,
      border: Border.all(color: context.appColors.hairline),
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
    ),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      height: AppMetrics.inlinePreviewHeight,
      child: PlanningHtmlPreviewPanel(
        library: library,
        fileId: fileId,
        title: title,
        revision: revision,
      ),
    ),
  );
}

class _PlanningHtmlPreviewPanelState extends State<PlanningHtmlPreviewPanel> {
  static const _maxHtmlBytes = 16 * 1024 * 1024;

  final _webController = DevelopmentWebSurfaceController();
  late PlanningHtmlPreviewMode _mode = widget.initialMode;
  _PreviewViewTab _tab = _PreviewViewTab.rendered;
  PlanningHtmlPreviewHandle? _handle;
  String? _html;
  String? _error;
  Uri? _blockedUri;
  bool _loading = true;
  bool _loadedOnce = false;
  int _loadGeneration = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadedOnce) return;
    _loadedOnce = true;
    unawaited(_loadAndPublish());
  }

  @override
  void dispose() {
    _loadGeneration++;
    _handle?.dispose();
    _handle = null;
    _webController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant PlanningHtmlPreviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.library == widget.library &&
        oldWidget.fileId == widget.fileId &&
        oldWidget.revision == widget.revision &&
        oldWidget.initialMode == widget.initialMode) {
      return;
    }
    _handle?.dispose();
    _handle = null;
    _html = null;
    _blockedUri = null;
    _mode = widget.initialMode;
    _tab = _PreviewViewTab.rendered;
    _loadedOnce = true;
    unawaited(_loadAndPublish());
  }

  Future<void> _loadAndPublish({PlanningHtmlPreviewMode? nextMode}) async {
    final generation = ++_loadGeneration;
    final targetMode = nextMode ?? _mode;
    final port = PlatformPortsScope.maybeOf(context)?.htmlPreview;
    _handle?.dispose();
    _handle = null;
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
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _tab = _PreviewViewTab.source;
          _loading = false;
          _error = '当前平台暂不支持内置网页渲染，已切换为源码查看';
        });
        return;
      }
      final handle = await port.publish(
        title: widget.title,
        html: html,
        mode: targetMode,
      );
      if (!mounted || generation != _loadGeneration) {
        handle.dispose();
        return;
      }
      setState(() {
        _handle = handle;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = userErrorMessage(error, fallback: 'HTML 预览加载失败');
      });
    }
  }

  Future<void> _openExternal([Uri? explicitUri]) async {
    final handle = _handle;
    final uri = explicitUri ?? Uri.tryParse(handle?.url ?? '');
    if (uri == null) return;
    if (explicitUri == null) {
      handle?.retainForExternalOpen();
    }
    try {
      await url_launcher.launchUrl(
        uri,
        mode: url_launcher.LaunchMode.externalApplication,
      );
    } catch (_) {
      if (!mounted) return;
      showAppNotice(context, '无法调用系统浏览器打开');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final handle = _handle;

    return Column(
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
                                  nextMode: PlanningHtmlPreviewMode.interactive,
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
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceXs,
                children: [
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
                      onPressed: () => unawaited(_openExternal()),
                    ),
                  IconButton(
                    key: const Key('html-preview-expand'),
                    tooltip: '全屏预览',
                    icon: const Icon(Icons.open_in_full_rounded),
                    onPressed: () => unawaited(
                      openPlanningHtmlPreview(
                        context,
                        library: widget.library,
                        fileId: widget.fileId,
                        title: widget.title,
                        initialMode: _mode,
                      ),
                    ),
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
        if (_blockedUri case final blocked?)
          Container(
            key: const Key('html-preview-blocked-banner'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceMd,
              vertical: AppMetrics.spaceXs,
            ),
            color: colors.warningSoft,
            child: Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: AppMetrics.iconSm,
                  color: colors.warning,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    '已拦截外域跳转：${blocked.host.isEmpty ? blocked.toString() : blocked.host}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(color: colors.warning),
                  ),
                ),
                TextButton(
                  onPressed: () => unawaited(_openExternal(blocked)),
                  child: const Text('在浏览器打开'),
                ),
                IconButton(
                  tooltip: '忽略',
                  icon: const Icon(
                    Icons.close_rounded,
                    size: AppMetrics.iconSm,
                  ),
                  onPressed: () => setState(() => _blockedUri = null),
                ),
              ],
            ),
          ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _html == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppMetrics.spaceLg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.web_asset_off_outlined,
                          color: colors.textSecondary,
                          size: AppMetrics.iconDisplay,
                        ),
                        const SizedBox(height: AppMetrics.spaceSm),
                        Text('网页原件暂不可读', style: textTheme.titleSmall),
                        const SizedBox(height: AppMetrics.spaceSm),
                        FilledButton.icon(
                          onPressed: () => unawaited(_loadAndPublish()),
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('重新加载'),
                        ),
                      ],
                    ),
                  ),
                )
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
                  sandboxed: true,
                  loadingLabel: '正在准备隔离网页预览…',
                  errorTitle: '网页预览加载失败',
                  errorHint: '隔离网页预览未能加载，可重试、切换纯静态或查看源码。',
                  switchActionLabel: '查看源码',
                  onBlockedNavigation: (uri) {
                    if (!mounted) return;
                    setState(() => _blockedUri = uri);
                  },
                  onOpenExternal: () => unawaited(_openExternal()),
                  onSwitchToNative: () =>
                      setState(() => _tab = _PreviewViewTab.source),
                ),
        ),
      ],
    );
  }
}
