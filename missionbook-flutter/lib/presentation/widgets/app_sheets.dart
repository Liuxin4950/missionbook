import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'app_menu.dart';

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
  Color? backgroundColor,
}) {
  // 操作与设置面板按平台，编辑表单继续按可用宽度选择并保留退出保护。
  final bottom = adaptToPlatform
      ? !usesDesktopMenus
      : AppLayout.windowClassOf(context) == WindowClass.compact;
  if (bottom) {
    return showModalBottomSheet<T>(
      context: context,
      sheetAnimationStyle: AppMotion.overlayStyle(context),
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
  // 宽屏：居中对话框。高度封顶九成屏高、宽度封顶 detailPaneMaxWidth；
  // 内容自带的高度/滚动约束（FractionallySizedBox、ListView 等）照常生效。
  return showDialog<T>(
    context: context,
    animationStyle: AppMotion.overlayStyle(context),
    barrierDismissible: isDismissible,
    builder: (dialogContext) => Dialog(
      backgroundColor: backgroundColor ?? context.appColors.background,
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.all(AppMetrics.spaceXxl),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: AppLayout.detailPaneMaxWidth,
          maxHeight: MediaQuery.sizeOf(dialogContext).height * .9,
        ),
        child: builder(dialogContext),
      ),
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
      padding: const EdgeInsets.all(AppMetrics.spaceXxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(message),
          const SizedBox(height: AppMetrics.spaceLg),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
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
  });

  final String title;
  final String message;
  final String cancelText;
  final String confirmText;

  /// 页面 await 此方法取得选择：确认返回 true，其余关闭方式统一返回 false。
  static Future<bool> show({
    required BuildContext context,
    required String title,
    required String message,
    String cancelText = '取消',
    String confirmText = '确定',
  }) async {
    final result = await showDialog<bool>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: (dialogContext) => AppConfirmDialog(
        title: title,
        message: message,
        cancelText: cancelText,
        confirmText: confirmText,
      ),
    );
    // 点击遮罩或按系统返回可能没有结果，不能当作已经确认。
    return result == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final buttonStyle = theme.textTheme.labelLarge;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
    );

    return Dialog(
      backgroundColor: colors.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(AppMetrics.spaceXl),
      constraints: const BoxConstraints(maxWidth: 360),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        side: BorderSide(color: colors.outlineVariant),
      ),
      // 高度由内容决定；横屏或大字体时整个内容可以滚动。
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppMetrics.spaceXl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              namesRoute: true,
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceXxl),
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
                    shape: buttonShape,
                  ),
                  child: Text(cancelText, textAlign: TextAlign.center),
                );
                final confirmButton = OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.outline),
                    minimumSize: const Size(0, AppMetrics.touchTargetMin),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceLg,
                      vertical: AppMetrics.spaceMd,
                    ),
                    textStyle: buttonStyle,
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
