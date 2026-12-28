import 'package:flutter/material.dart'; // 引入 Flutter 主题组件

import 'app_tokens.dart';
import 'colors.dart'; // 引入全局颜色令牌

abstract final class AppTheme {
  static const _hoverOpacity = .03;
  static const _focusOpacity = .08;
  static const _pressOpacity = .06;

  // 按下、悬停、键盘聚焦只显示轻微底色，不使用扩散的大水波纹。
  static WidgetStateProperty<Color?> _feedback(Color color) =>
      WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return null;
        if (states.contains(WidgetState.pressed)) {
          return color.withValues(alpha: _pressOpacity);
        }
        if (states.contains(WidgetState.focused)) {
          return color.withValues(alpha: _focusOpacity);
        }
        if (states.contains(WidgetState.hovered)) {
          return color.withValues(alpha: _hoverOpacity);
        }
        return null;
      });

  /// 让同行的实心、描边和文字按钮共用高度、字号与图标基线，保留各自的语义色。
  static ButtonStyle actionGroupStyle(BuildContext context) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(
      Size(AppMetrics.touchTargetMin, AppMetrics.touchTargetMin),
    ),
    visualDensity: VisualDensity.standard,
    alignment: Alignment.center,
    iconSize: const WidgetStatePropertyAll(AppMetrics.iconMd),
    textStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelMedium),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceSm,
        vertical: AppMetrics.spaceSm,
      ),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
    ),
  );

  static bool _hasOwnButtonSurface(BuildContext context) {
    final material = context.findAncestorWidgetOfExactType<Material>();
    if (material == null) return false;
    final color = material.color;
    final hasBackground = color != null && color.a > 0;
    final shape = material.shape;
    final hasBorder =
        shape is OutlinedBorder &&
        shape.side != BorderSide.none &&
        shape.side.width > 0 &&
        shape.side.color.a > 0;
    return hasBackground || hasBorder;
  }

  /// 带自身底色或描边的 IconButton（filled / filledTonal / outlined）共用样式，
  /// 跳过全局 32dp 内嵌底色圆并恢复统一轻反馈。
  static ButtonStyle surfaceIconButtonStyle(
    BuildContext context, {
    Color? overlayTint,
    Color? foregroundColor,
    Size? fixedSize,
    OutlinedBorder? shape,
  }) {
    final tint = overlayTint ?? context.appColors.primary;
    return ButtonStyle(
      foregroundColor: foregroundColor == null
          ? null
          : WidgetStatePropertyAll(foregroundColor),
      fixedSize: fixedSize == null ? null : WidgetStatePropertyAll(fixedSize),
      shape: shape == null ? null : WidgetStatePropertyAll(shape),
      overlayColor: _feedback(tint),
      foregroundBuilder: (_, _, child) => child ?? const SizedBox.shrink(),
    );
  }

  static Widget compactIconButtonFeedback(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child, {
    required Color tint,
    double diameter = 32.0,
    double horizontalPadding = 0,
    Color? baseColor,
  }) {
    final focused = states.contains(WidgetState.focused);
    final opacity = states.contains(WidgetState.pressed)
        ? .16
        : focused || states.contains(WidgetState.hovered)
        ? .09
        : .0;
    final bg = opacity == 0
        ? (baseColor ?? Colors.transparent)
        : Color.alphaBlend(
            tint.withValues(alpha: opacity),
            baseColor ?? Colors.transparent,
          );
    return AnimatedContainer(
      duration: AppMotion.resolve(context, AppMotion.quick),
      curve: AppMotion.curve,
      constraints: BoxConstraints(minWidth: diameter, minHeight: diameter),
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      decoration: ShapeDecoration(
        color: bg,
        shape: StadiumBorder(
          side: BorderSide(
            color: focused ? tint : Colors.transparent,
            strokeAlign: BorderSide.strokeAlignInside,
          ),
        ),
      ),
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );
  }

  // 全局主题配置：同一套语义角色分别由浅色与深色令牌填充。
  static final ThemeData light = _build(AppColors.light, Brightness.light);
  static final ThemeData dark = _build(AppColors.dark, Brightness.dark);

  static ThemeData _build(AppColors palette, Brightness brightness) {
    final textTheme = AppTypography.textThemeFor(palette);
    // 柑橘强调色在两种主题里都保持浅色，上面的文字始终用深色保证对比。
    final onAccent = brightness == Brightness.light
        ? palette.textPrimary
        : palette.onPrimary;
    return ThemeData(
      useMaterial3: true, // 使用 Material 3 设计规范
      brightness: brightness,
      splashFactory: NoSplash.splashFactory,
      highlightColor: palette.primary.withValues(alpha: _pressOpacity),
      hoverColor: palette.primary.withValues(alpha: _hoverOpacity),
      focusColor: palette.primary.withValues(alpha: _focusOpacity),
      scaffoldBackgroundColor: palette.background, // 页面背景
      textTheme: textTheme,
      iconTheme: IconThemeData(color: palette.textSecondary),
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: palette.primary,
        collapsedIconColor: palette.textSecondary,
        textColor: palette.textPrimary,
        collapsedTextColor: palette.textPrimary,
      ),
      // 原生 ListTile/展开头的点击反馈收进圆角，不再出现整条方角激活底。
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.rowHorizontalInset,
        ),
        titleTextStyle: AppTypography.itemTitle.copyWith(
          color: palette.textPrimary,
        ),
        subtitleTextStyle: AppTypography.metadata.copyWith(
          color: palette.textSecondary,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppMetrics.radiusMd)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: palette.inverseSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: palette.onInverseSurface,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        ),
        insetPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceLg,
          AppMetrics.spaceSm,
          AppMetrics.spaceLg,
          AppMetrics.spaceLg,
        ),
      ),
      cardTheme: CardThemeData(
        color: palette.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.card,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceLg,
          vertical: AppMetrics.spaceLg,
        ),
        floatingLabelBehavior: FloatingLabelBehavior.always,
        alignLabelWithHint: true,
        labelStyle: textTheme.titleSmall,
        hintStyle: textTheme.bodyLarge?.copyWith(color: palette.textSecondary),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(
            color: palette.primary,
            width: AppMetrics.strokeFocus,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(
            color: palette.error,
            width: AppMetrics.strokeFocus,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: palette.card,
        selectedColor: palette.primarySoft,
        labelStyle: textTheme.labelMedium?.copyWith(color: palette.textPrimary),
        checkmarkColor: palette.primary,
        side: BorderSide(color: palette.hairline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: AppMetrics.spaceSm,
        ),
      ),
      // 全局对话框统一使用 20dp 圆角、细描边与 460dp 最大宽度，收紧默认 M3 弧度。
      dialogTheme: DialogThemeData(
        backgroundColor: palette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        constraints: const BoxConstraints(maxWidth: 460),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: palette.hairline),
        ),
        insetPadding: const EdgeInsets.all(AppMetrics.spaceXl),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
        actionsPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceXl,
          0,
          AppMetrics.spaceXl,
          AppMetrics.spaceXl,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.background,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppMetrics.radiusXxl),
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(palette.card),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shadowColor: WidgetStatePropertyAll(palette.shadow),
          elevation: const WidgetStatePropertyAll(2),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
              side: BorderSide(color: palette.hairline),
            ),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.all(AppMetrics.spaceSm),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: palette.shadow,
        menuPadding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceXs),
        position: PopupMenuPosition.under,
        textStyle: textTheme.bodyMedium,
        // Material 3 实际读取 labelTextStyle；仅设置 textStyle 会回退到较粗的 labelLarge。
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return AppTypography.metadata.copyWith(
            color: states.contains(WidgetState.disabled)
                ? palette.onDisabled
                : palette.textPrimary,
          );
        }),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
          side: BorderSide(color: palette.hairline),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style:
            FilledButton.styleFrom(
              textStyle: textTheme.labelLarge,
              disabledBackgroundColor: palette.disabled,
              disabledForegroundColor: palette.onDisabled,
              minimumSize: const Size(
                AppMetrics.touchTargetMin,
                AppMetrics.touchTargetMin,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
              ),
            ).copyWith(
              splashFactory: NoSplash.splashFactory,
              overlayColor: _feedback(palette.onPrimary),
            ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            OutlinedButton.styleFrom(
              textStyle: textTheme.labelMedium,
              minimumSize: const Size(
                AppMetrics.touchTargetMin,
                AppMetrics.touchTargetMin,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
              ),
            ).copyWith(
              splashFactory: NoSplash.splashFactory,
              overlayColor: _feedback(palette.primary),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(textStyle: textTheme.labelMedium).copyWith(
          splashFactory: NoSplash.splashFactory,
          overlayColor: _feedback(palette.primary),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          // 保留 48dp 点击命中区，将标准无底色图标按钮的悬停/聚焦/按下底色收紧为 32dp；
          // filled / filledTonal / outlined 自带外层容器时自动跳过，避免嵌套双圆。
          foregroundBuilder: (context, states, child) {
            if (_hasOwnButtonSurface(context)) {
              return child ?? const SizedBox.shrink();
            }
            return compactIconButtonFeedback(
              context,
              states,
              child,
              tint: palette.primary,
              diameter: 32,
            );
          },
        ),
      ),
      appBarTheme: AppBarThemeData(
        // 顶部导航栏主题
        backgroundColor: palette.background, // 顶栏背景
        foregroundColor: palette.textPrimary, // 顶栏文字和图标
        titleTextStyle: textTheme.titleMedium,
        elevation: 0, // 移除阴影
        scrolledUnderElevation: 0, // 滚动时不增加阴影
      ),
      colorScheme:
          ColorScheme.fromSeed(
            // 生成基础配色方案
            seedColor: palette.primary, // 品牌主色
            brightness: brightness,
          ).copyWith(
            // 覆盖需要固定的设计颜色
            primary: palette.primary, // 主色
            onPrimary: palette.onPrimary, // 主色上的内容
            primaryContainer: palette.primarySoft, // 主色容器
            onPrimaryContainer: palette.textPrimary, // 主色容器上的内容
            secondary: palette.primary, // 普通辅助控件不自动获得柑橘强调色
            onSecondary: palette.onPrimary,
            secondaryContainer: palette.surfaceMuted,
            onSecondaryContainer: palette.textPrimary,
            tertiary: palette.accent, // 明确需要小面积强调时才选用
            onTertiary: onAccent,
            tertiaryContainer: palette.accentSoft,
            onTertiaryContainer: onAccent,
            surface: palette.background, // 基础表面
            surfaceDim: brightness == Brightness.dark
                ? palette.background
                : palette.surfaceMuted,
            surfaceBright: brightness == Brightness.dark
                ? palette.surfaceMuted
                : palette.card,
            surfaceContainerLowest: palette.card,
            surfaceContainerLow: palette.card, // 卡片表面
            surfaceContainer: palette.surfaceMuted,
            surfaceContainerHigh: palette.surfaceMuted,
            surfaceContainerHighest: palette.hairline,
            surfaceTint: Colors.transparent, // 普通容器不额外叠一层品牌染色
            onSurface: palette.textPrimary, // 主要文字
            onSurfaceVariant: palette.textSecondary, // 次级文字
            outline: palette.outline, // 控件边界
            outlineVariant: palette.hairline, // 弱分隔线
            inverseSurface: palette.inverseSurface,
            onInverseSurface: palette.onInverseSurface,
            error: palette.error, // 错误颜色
            onError: palette.onPrimary, // 错误色上的内容
            errorContainer: palette.errorSoft, // 错误提示背景
            onErrorContainer: palette.error, // 错误提示文字
          ),
      navigationBarTheme: NavigationBarThemeData(
        // 底部导航主题
        backgroundColor: palette.card, // 导航栏背景
        indicatorColor: palette.primarySoft, // 导航是位置提示，低于主操作的强调级别
        elevation: 0, // 移除阴影
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: palette.inverseSurface,
          borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
        ),
        textStyle: textTheme.labelSmall?.copyWith(
          color: palette.onInverseSurface,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: AppMetrics.spaceXs,
        ),
      ),
      dividerTheme: DividerThemeData(
        // 分隔线主题
        color: palette.hairline, // 分隔线颜色
        thickness: 1, // 分隔线粗细
      ),
      extensions: [palette],
    );
  }
}
