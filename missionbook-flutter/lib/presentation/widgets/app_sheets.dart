import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'app_inputs.dart';
import 'app_menu.dart';

/// 统一对话框入口：强制遵循全局动效时长、曲线与减少动效设置。
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
}) => showDialog<T>(
  context: context,
  builder: builder,
  barrierDismissible: barrierDismissible,
  barrierColor: barrierColor,
  barrierLabel: barrierLabel,
  useSafeArea: useSafeArea,
  useRootNavigator: useRootNavigator,
  routeSettings: routeSettings,
  anchorPoint: anchorPoint,
  traversalEdgeBehavior: traversalEdgeBehavior,
  animationStyle: AppMotion.overlayStyle(context),
);

/// 统一底部弹层入口：强制遵循全局动效时长、曲线、安全区与减少动效设置。
Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = true,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool showDragHandle = false,
  bool useSafeArea = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
}) => showModalBottomSheet<T>(
  context: context,
  builder: builder,
  backgroundColor: backgroundColor,
  barrierLabel: barrierLabel,
  elevation: elevation,
  shape: shape,
  clipBehavior: clipBehavior,
  constraints: constraints,
  barrierColor: barrierColor,
  isScrollControlled: isScrollControlled,
  useRootNavigator: useRootNavigator,
  isDismissible: isDismissible,
  enableDrag: enableDrag,
  showDragHandle: showDragHandle,
  useSafeArea: useSafeArea,
  routeSettings: routeSettings,
  anchorPoint: anchorPoint,
  sheetAnimationStyle: AppMotion.overlayStyle(context),
);

/// 统一对话框标题栏：补偿关闭按钮 48dp 隐形热区留白，保持与正文边缘和标题垂直居中对齐。
class AppDialogHeader extends StatelessWidget {
  const AppDialogHeader({
    super.key,
    required this.title,
    this.trailing,
    this.onClose,
    this.closeTooltip = '关闭',
    this.bottomGap = AppMetrics.dialogTitleGap,
  });

  final Widget title;
  final Widget? trailing;
  final VoidCallback? onClose;
  final String closeTooltip;
  final double bottomGap;

  @override
  Widget build(BuildContext context) {
    final titleStyle =
        Theme.of(context).dialogTheme.titleTextStyle ??
        Theme.of(context).textTheme.titleLarge;
    final titleWidget = Semantics(
      namesRoute: true,
      header: true,
      child: DefaultTextStyle.merge(style: titleStyle, child: title),
    );
    if (onClose != null) {
      const inset = AppMetrics.dialogHeaderButtonInset;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          AppMetrics.dialogHorizontalPadding,
          (AppMetrics.dialogTopPadding - inset).clamp(0.0, double.infinity),
          (AppMetrics.dialogHorizontalPadding - inset).clamp(
            0.0,
            double.infinity,
          ),
          (bottomGap - inset).clamp(0.0, double.infinity),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: inset),
                child: titleWidget,
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: AppMetrics.spaceSm),
              trailing!,
            ],
            const SizedBox(width: AppMetrics.spaceXs),
            IconButton(
              tooltip: closeTooltip,
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: AppMetrics.iconMd),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppMetrics.dialogHorizontalPadding,
        AppMetrics.dialogTopPadding,
        AppMetrics.dialogHorizontalPadding,
        bottomGap,
      ),
      child: trailing == null
          ? titleWidget
          : SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceXs,
                children: [titleWidget, trailing!],
              ),
            ),
    );
  }
}

/// 统一对话框底部操作区：补偿常规 padded 按钮的 6dp 上下隐形留白。
class AppDialogActions extends StatelessWidget {
  const AppDialogActions({
    super.key,
    required this.actions,
    this.padding,
    this.paddedButtons = true,
  });

  final List<Widget> actions;
  final EdgeInsetsGeometry? padding;
  final bool paddedButtons;

  @override
  Widget build(BuildContext context) {
    final halo = paddedButtons ? AppMetrics.dialogButtonPaddedInset : 0.0;
    return Padding(
      padding:
          padding ??
          EdgeInsets.fromLTRB(
            AppMetrics.dialogHorizontalPadding,
            AppMetrics.dialogActionsGap - halo,
            AppMetrics.dialogHorizontalPadding,
            AppMetrics.dialogBottomPadding - halo,
          ),
      child: OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: AppMetrics.spaceSm,
        overflowAlignment: OverflowBarAlignment.end,
        overflowSpacing: AppMetrics.spaceXs,
        children: actions,
      ),
    );
  }
}

/// 统一对话框容器：取代默认留白叠加、与 actionsPadding 错位的 AlertDialog。
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    this.title,
    this.titleWidget,
    this.headerTrailing,
    this.onClose,
    this.closeTooltip = '关闭',
    this.content,
    this.actions,
    this.scrollable = false,
    this.contentPadding,
    this.maxWidth,
    this.maxHeight,
    this.backgroundColor,
    this.insetPadding,
  }) : assert(title == null || titleWidget == null);

  final String? title;
  final Widget? titleWidget;
  final Widget? headerTrailing;
  final VoidCallback? onClose;
  final String closeTooltip;
  final Widget? content;
  final List<Widget>? actions;
  final bool scrollable;
  final EdgeInsetsGeometry? contentPadding;
  final double? maxWidth;
  final double? maxHeight;
  final Color? backgroundColor;
  final EdgeInsets? insetPadding;

  @override
  Widget build(BuildContext context) {
    final hasHeader = title != null || titleWidget != null;
    final hasActions = actions != null && actions!.isNotEmpty;
    final contentStyle =
        Theme.of(context).dialogTheme.contentTextStyle ??
        Theme.of(context).textTheme.bodyMedium;
    final effectiveContentPadding =
        contentPadding ??
        EdgeInsets.fromLTRB(
          AppMetrics.dialogHorizontalPadding,
          hasHeader ? 0 : AppMetrics.dialogTopPadding,
          AppMetrics.dialogHorizontalPadding,
          hasActions ? 0 : AppMetrics.dialogBottomPadding,
        );

    return Dialog(
      backgroundColor: backgroundColor,
      clipBehavior: Clip.antiAlias,
      insetPadding: insetPadding,
      constraints: BoxConstraints(
        minWidth: 280,
        maxWidth: maxWidth ?? AppMetrics.dialogMaxWidth,
        maxHeight: maxHeight ?? double.infinity,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasHeader)
            AppDialogHeader(
              title: titleWidget ?? Text(title!),
              trailing: headerTrailing,
              onClose: onClose,
              closeTooltip: closeTooltip,
              bottomGap: content == null
                  ? (hasActions ? 0 : AppMetrics.dialogBottomPadding)
                  : AppMetrics.dialogTitleGap,
            ),
          if (content != null)
            Flexible(
              child: scrollable
                  ? SingleChildScrollView(
                      padding: effectiveContentPadding,
                      child: DefaultTextStyle.merge(
                        style: contentStyle,
                        child: content!,
                      ),
                    )
                  : Padding(
                      padding: effectiveContentPadding,
                      child: DefaultTextStyle.merge(
                        style: contentStyle,
                        child: content!,
                      ),
                    ),
            ),
          if (hasActions) AppDialogActions(actions: actions!),
        ],
      ),
    );
  }
}

/// 统一单输入弹窗：共享对话框样式、校验与回车提交。
Future<String?> showAppTextInputDialog({
  required BuildContext context,
  required String title,
  String? message,
  String label = '',
  String hint = '',
  String initialValue = '',
  String cancelText = '取消',
  String confirmText = '确定',
  int minLines = 1,
  int maxLines = 1,
  int? maxLength,
  bool allowEmpty = false,
  TextInputType? keyboardType,
  String? Function(String value)? validator,
  Key? fieldKey,
  Key? confirmKey,
}) => showAppDialog<String>(
  context: context,
  builder: (dialogContext) => _AppTextInputDialog(
    title: title,
    message: message,
    label: label,
    hint: hint,
    initialValue: initialValue,
    cancelText: cancelText,
    confirmText: confirmText,
    minLines: minLines,
    maxLines: maxLines,
    maxLength: maxLength,
    allowEmpty: allowEmpty,
    keyboardType: keyboardType,
    validator: validator,
    fieldKey: fieldKey,
    confirmKey: confirmKey,
  ),
);

class _AppTextInputDialog extends StatefulWidget {
  const _AppTextInputDialog({
    required this.title,
    this.message,
    required this.label,
    required this.hint,
    required this.initialValue,
    required this.cancelText,
    required this.confirmText,
    required this.minLines,
    required this.maxLines,
    this.maxLength,
    required this.allowEmpty,
    this.keyboardType,
    this.validator,
    this.fieldKey,
    this.confirmKey,
  });

  final String title;
  final String? message;
  final String label;
  final String hint;
  final String initialValue;
  final String cancelText;
  final String confirmText;
  final int minLines;
  final int maxLines;
  final int? maxLength;
  final bool allowEmpty;
  final TextInputType? keyboardType;
  final String? Function(String value)? validator;
  final Key? fieldKey;
  final Key? confirmKey;

  @override
  State<_AppTextInputDialog> createState() => _AppTextInputDialogState();
}

class _AppTextInputDialogState extends State<_AppTextInputDialog> {
  late final _controller = TextEditingController(text: widget.initialValue);
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text.trim();
    if (!widget.allowEmpty && value.isEmpty) {
      setState(() => _error = '内容不能为空');
      return;
    }
    final validationError = widget.validator?.call(value);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: widget.title,
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.message case final message?) ...[
          Text(message, style: AppTypography.proseStyle(context)),
          const SizedBox(height: AppMetrics.dialogSectionGap),
        ],
        AppTextField(
          fieldKey: widget.fieldKey,
          label: widget.label,
          hint: widget.hint,
          controller: _controller,
          autofocus: true,
          minLines: widget.minLines,
          maxLines: widget.maxLines,
          maxLength: widget.maxLength,
          keyboardType: widget.keyboardType,
          errorText: _error,
          textInputAction: widget.maxLines == 1
              ? TextInputAction.done
              : TextInputAction.newline,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: widget.maxLines == 1 ? (_) => _submit() : null,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(widget.cancelText),
      ),
      FilledButton(
        key: widget.confirmKey,
        onPressed: _submit,
        child: Text(widget.confirmText),
      ),
    ],
  );
}

/// 自适应弹层：手机从底部升起（现行稿），平板/桌面居中为对话框。
/// 两种形态共用同一份内容构建器；离开确认等关闭逻辑仍由调用方掌控，
/// 这里只决定“从哪里升起”，不改变任何业务语义。
Future<T?> showAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool adaptToPlatform = false,
  bool showDragHandle = false,
  bool isDismissible = true,
  bool enableDrag = true,
  BoxConstraints? constraints,
  double? dialogMaxWidth,
  Color? backgroundColor,
}) {
  // 操作与设置面板按平台，编辑表单继续按可用宽度选择并保留退出保护。
  final bottom = adaptToPlatform
      ? !usesDesktopMenus
      : AppLayout.windowClassOf(context) == WindowClass.compact;
  if (bottom) {
    return showAppBottomSheet<T>(
      context: context,
      builder: builder,
      isScrollControlled: isScrollControlled,
      showDragHandle: showDragHandle,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useSafeArea: true,
      constraints:
          constraints ?? const BoxConstraints(maxWidth: AppLayout.maxPageWidth),
      backgroundColor: backgroundColor,
    );
  }
  // 宽屏：居中对话框。高度封顶九成屏高、宽度默认 dialogMaxWidth；
  // 内容自带的高度/滚动约束（FractionallySizedBox、ListView 等）照常生效。
  return showAppDialog<T>(
    context: context,
    barrierDismissible: isDismissible,
    builder: (dialogContext) => Dialog(
      backgroundColor: backgroundColor ?? context.appColors.background,
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(AppMetrics.dialogHorizontalPadding),
      constraints: BoxConstraints(
        maxWidth: dialogMaxWidth ?? AppMetrics.dialogMaxWidth,
        maxHeight: MediaQuery.sizeOf(dialogContext).height * .9,
      ),
      child: builder(dialogContext),
    ),
  );
}

/// 设置说明共用自适应弹层与次级关闭按钮。
Future<void> showAppInfoSheet(
  BuildContext context,
  String title,
  String message,
) => showAdaptiveSheet<void>(
  adaptToPlatform: true,
  context: context,
  builder: (context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppDialogHeader(title: Text(title)),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppMetrics.dialogHorizontalPadding,
              0,
              AppMetrics.dialogHorizontalPadding,
              AppMetrics.dialogBottomPadding -
                  AppMetrics.dialogButtonPaddedInset,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message, style: AppTypography.proseStyle(context)),
                const SizedBox(
                  height:
                      AppMetrics.dialogActionsGap -
                      AppMetrics.dialogButtonPaddedInset,
                ),
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('知道了'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  ),
);

/// 应用共用的双按钮确认框。这里只展示文案并返回选择，业务仍由页面处理。
class AppConfirmDialog extends StatelessWidget {
  const AppConfirmDialog({
    super.key,
    required this.title,
    required this.message,
    this.cancelText = '取消',
    this.confirmText = '确定',
    this.destructive = false,
    this.confirmKey,
  });

  final String title;
  final String message;
  final String cancelText;
  final String confirmText;
  final bool destructive;
  final Key? confirmKey;

  /// 页面 await 此方法取得选择：确认返回 true，其余关闭方式统一返回 false。
  static Future<bool> show({
    required BuildContext context,
    required String title,
    required String message,
    String cancelText = '取消',
    String confirmText = '确定',
    bool destructive = false,
    Key? confirmKey,
  }) async {
    final result = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AppConfirmDialog(
        title: title,
        message: message,
        cancelText: cancelText,
        confirmText: confirmText,
        destructive: destructive,
        confirmKey: confirmKey,
      ),
    );
    // 点击遮罩或按系统返回可能没有结果，不能当作已经确认。
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = context.appColors;
    final buttonStyle = theme.textTheme.labelLarge;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
    );

    return Dialog(
      backgroundColor: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(AppMetrics.dialogHorizontalPadding),
      constraints: const BoxConstraints(
        maxWidth: AppMetrics.dialogCompactMaxWidth,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        side: BorderSide(color: colors.outlineVariant),
      ),
      // 高度由内容决定；横屏或大字体时整个内容可以滚动。
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppMetrics.dialogHorizontalPadding,
          AppMetrics.dialogTopPadding,
          AppMetrics.dialogHorizontalPadding,
          AppMetrics.dialogBottomPadding,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              namesRoute: true,
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
            const SizedBox(height: AppMetrics.dialogTitleGap),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppMetrics.dialogActionsGap),
            LayoutBuilder(
              builder: (context, constraints) {
                // 窄屏或放大字号时改成纵排，给按钮文字留出完整空间。
                final stackButtons =
                    constraints.maxWidth < 280 ||
                    MediaQuery.textScalerOf(context).scale(16) > 20;
                final cancelButton = FilledButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                    minimumSize: const Size(0, AppMetrics.touchTargetMin),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceLg,
                      vertical: AppMetrics.spaceMd,
                    ),
                    textStyle: buttonStyle,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                    shape: buttonShape,
                  ),
                  child: Text(cancelText, textAlign: TextAlign.center),
                );
                final confirmColor = destructive
                    ? palette.error
                    : colors.primary;
                final confirmBorder = destructive
                    ? palette.error
                    : colors.outline;
                final confirmButton = OutlinedButton(
                  key: confirmKey,
                  onPressed: () => Navigator.of(context).pop(true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: confirmColor,
                    side: BorderSide(color: confirmBorder),
                    minimumSize: const Size(0, AppMetrics.touchTargetMin),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceLg,
                      vertical: AppMetrics.spaceMd,
                    ),
                    textStyle: buttonStyle,
                    tapTargetSize: MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                    shape: buttonShape,
                  ),
                  child: Text(confirmText, textAlign: TextAlign.center),
                );
                if (stackButtons) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      cancelButton,
                      const SizedBox(height: AppMetrics.spaceMd),
                      confirmButton,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: cancelButton),
                    const SizedBox(width: AppMetrics.spaceMd),
                    Expanded(child: confirmButton),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
