import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/app_chrome.dart';

/// 等设置加载后再建立表单，避免默认值覆盖设备已保存配置。
class AssistantSettingsLoader extends StatefulWidget {
  const AssistantSettingsLoader({
    super.key,
    required this.controller,
    required this.title,
    required this.builder,
  });
  final AssistantController controller;
  final String title;
  final WidgetBuilder builder;
  @override
  State<AssistantSettingsLoader> createState() =>
      _AssistantSettingsLoaderState();
}

class _AssistantSettingsLoaderState extends State<AssistantSettingsLoader> {
  String? _error;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    _loading = !widget.controller.initialized;
    if (_loading) {
      // 初始化会通知同一控制器的其他页面，等当前构建结束后再启动。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_load());
      });
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.controller.initialize();
      if (!widget.controller.initialized) {
        throw StateError(widget.controller.errorMessage ?? '设置加载失败');
      }
    } catch (error) {
      if (mounted) _error = userErrorMessage(error, fallback: '设置加载失败，请重试');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loading && _error == null) return widget.builder(context);
    return Scaffold(
      appBar: AppTopBar(
        title: widget.title,
        maxContentWidth: AppLayout.settingsMaxWidth,
        useDashboardWidthWhenFullScreen: false,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: _loading
              ? const CircularProgressIndicator()
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Padding(
                    padding: AppLayout.pagePadding(context),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: context.appColors.error),
                        ),
                        const SizedBox(height: AppMetrics.spaceLg),
                        FilledButton(
                          key: const Key('assistant-settings-retry'),
                          onPressed: _load,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// 独立设置页共用返回草稿保护、阅读限宽、反馈和底部保存。
class AssistantSettingsForm extends StatefulWidget {
  const AssistantSettingsForm({
    super.key,
    required this.title,
    required this.changed,
    required this.busy,
    required this.child,
    this.error,
    this.message,
    this.onSave,
    this.maxContentWidth = AppLayout.settingsFormMaxWidth,
    this.saveLabel = '保存设置',
    this.saveKey = const Key('assistant-save-settings'),
    this.actions,
  });
  final String title;
  final bool changed, busy;
  final String? error, message;
  final VoidCallback? onSave;
  final double maxContentWidth;
  final String saveLabel;

  /// 子页可在顶栏追加服务级操作，不改变正文布局。
  final List<Widget>? actions;

  /// 底部主按钮的标识；子页可换成自己的键，避免与外层设置页冲突。
  final Key saveKey;
  final Widget child;
  @override
  State<AssistantSettingsForm> createState() => _AssistantSettingsFormState();
}

class _AssistantSettingsFormState extends State<AssistantSettingsForm> {
  bool _allowPop = false, _asking = false;
  Future<void> _back() async {
    if (widget.busy || _asking) return;
    _asking = true;
    final leave =
        !widget.changed ||
        await AppConfirmDialog.show(
          context: context,
          title: '放弃${widget.title}修改？',
          message: '尚未保存的修改会丢失。',
          cancelText: '继续编辑',
          confirmText: '放弃修改',
        );
    _asking = false;
    if (!mounted || !leave) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _allowPop || (!widget.busy && !widget.changed),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_back());
    },
    child: LayoutBuilder(
      builder: (context, box) {
        final keyboard = MediaQuery.viewInsetsOf(context).bottom;
        final availableHeight =
            (box.maxHeight -
                    keyboard -
                    MediaQuery.paddingOf(context).top -
                    AppMetrics.topBarHeight)
                .clamp(0.0, double.infinity);
        return Scaffold(
          appBar: AppTopBar(
            title: widget.title,
            maxContentWidth: widget.maxContentWidth,
            useDashboardWidthWhenFullScreen: false,
            canGoBack: !widget.busy,
            onBack: _back,
            actions: widget.actions,
          ),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: pageContentMaxWidth(
                    context,
                    widget.maxContentWidth,
                    useDashboardWidthWhenFullScreen: false,
                  ),
                ),
                child: ListView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: AppLayout.pagePadding(context),
                  children: [widget.child],
                ),
              ),
            ),
          ),
          // 把键盘避让计入底栏，SnackBar 也会停在保存按钮上方。
          bottomNavigationBar: Padding(
            padding: EdgeInsets.only(bottom: keyboard),
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: availableHeight / 2),
                child: SingleChildScrollView(
                  child: PageFooterBar(
                    maxContentWidth: widget.maxContentWidth,
                    useDashboardWidthWhenFullScreen: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.error != null || widget.message != null)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: AppMetrics.spaceSm,
                            ),
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                widget.error ?? widget.message!,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: widget.error != null
                                          ? context.appColors.error
                                          : context.appColors.primary,
                                    ),
                              ),
                            ),
                          ),
                        AppSettingsFooterAction(
                          child: FilledButton(
                            key: widget.saveKey,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(
                                AppMetrics.actionMinHeight,
                              ),
                            ),
                            onPressed: widget.busy ? null : widget.onSave,
                            child: Text(
                              widget.busy ? '正在处理…' : widget.saveLabel,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
