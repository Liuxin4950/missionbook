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
        if (states.contains(WidgetState.disabled)) return Colors.transparent;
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

  /// TextButton.styleFrom 会按前景色额外推导 Material 默认反馈色。
  /// 自定义文字颜色时也沿用本应用的悬停、按下和键盘焦点强度。
  static ButtonStyle textActionStyle({
    required Color foregroundColor,
    Color? backgroundColor,
    Color? disabledForegroundColor,
    Color? disabledBackgroundColor,
    TextStyle? textStyle,
    EdgeInsetsGeometry? padding,
  }) => TextButton.styleFrom(
    foregroundColor: foregroundColor,
    backgroundColor: backgroundColor,
    disabledForegroundColor: disabledForegroundColor,
    disabledBackgroundColor: disabledBackgroundColor,
    textStyle: textStyle,
    padding: padding,
  ).copyWith(overlayColor: _feedback(foregroundColor));

  /// OutlinedButton.styleFrom 会按前景色推导默认反馈色。
  /// 自定义描边按钮颜色时沿用本应用的悬停、按下和键盘焦点强度。
  static ButtonStyle outlinedActionStyle({
    required Color foregroundColor,
    Color? borderColor,
    Color? backgroundColor,
    TextStyle? textStyle,
    EdgeInsetsGeometry? padding,
  }) => OutlinedButton.styleFrom(
    foregroundColor: foregroundColor,
    backgroundColor: backgroundColor,
    side: BorderSide(
      color: borderColor ?? foregroundColor.withValues(alpha: 0.45),
    ),
    textStyle: textStyle,
    padding: padding,
  ).copyWith(overlayColor: _feedback(foregroundColor));

  /// 52dp 通栏主操作按钮：与输入框共用 12dp 圆角和 14px 主操作字号。
  static ButtonStyle primaryActionStyle(
    BuildContext context, {
    Color? backgroundColor,
    Color? foregroundColor,
    double minWidth = double.infinity,
  }) =>
      FilledButton.styleFrom(
        backgroundColor: backgroundColor,
        foregroundColor: foregroundColor,
        textStyle: Theme.of(context).textTheme.labelLarge,
        minimumSize: Size(minWidth, AppMetrics.actionMinHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceXl,
          vertical: AppMetrics.spaceMd,
        ),
        iconSize: AppMetrics.iconMd,
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        alignment: Alignment.center,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppMetrics.radiusMd)),
        ),
      ).copyWith(
        overlayColor: foregroundColor == null
            ? null
            : _feedback(foregroundColor),
      );

  /// 带底色或描边的按钮在自身圆面内反馈。由 Material 的 padded 热区补足触控尺寸。
  static ButtonStyle surfaceIconButtonStyle(
    BuildContext context, {
    Color? overlayTint,
    Color? backgroundColor,
    Color? disabledBackgroundColor,
    Color? foregroundColor,
    Color? disabledForegroundColor,
    double diameter = AppMetrics.iconButtonSurface,
  }) =>
      IconButton.styleFrom(
        backgroundColor: backgroundColor,
        disabledBackgroundColor: disabledBackgroundColor ?? backgroundColor,
        foregroundColor: foregroundColor,
        disabledForegroundColor: disabledForegroundColor ?? foregroundColor,
        padding: EdgeInsets.zero,
        minimumSize: Size.square(diameter),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        shape: const CircleBorder(),
        splashFactory: NoSplash.splashFactory,
        animationDuration: AppMotion.resolve(context, AppMotion.quick),
      ).copyWith(
        overlayColor: _feedback(overlayTint ?? context.appColors.primary),
      );

  /// 行内紧凑图标按钮（28dp 圆面、18dp 图标，不扩大命中区抢占父行点击）。
  static ButtonStyle compactIconButtonStyle(
    BuildContext context, {
    Color? foregroundColor,
    Color? disabledForegroundColor,
    Color? overlayTint,
  }) {
    final colors = context.appColors;
    return IconButton.styleFrom(
      foregroundColor: foregroundColor ?? colors.textSecondary,
      disabledForegroundColor: disabledForegroundColor ?? colors.onDisabled,
      iconSize: AppMetrics.iconSm,
      padding: EdgeInsets.zero,
      minimumSize: const Size.square(AppMetrics.inlineHelpSize),
      maximumSize: const Size.square(AppMetrics.inlineHelpSize),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      shape: const CircleBorder(),
      splashFactory: NoSplash.splashFactory,
      animationDuration: AppMotion.resolve(context, AppMotion.quick),
    ).copyWith(overlayColor: _feedback(overlayTint ?? colors.primary));
  }

  /// 图标与胶囊共用一层反馈。分段控件已用前景色表达悬停，仅保留焦点描边。
  static ShapeDecoration compactFeedbackDecoration(
    Set<WidgetState> states, {
    required Color tint,
    Color background = Colors.transparent,
    bool highlightBackground = true,
  }) {
    final disabled = states.contains(WidgetState.disabled);
    final focused = !disabled && states.contains(WidgetState.focused);
    final opacity = disabled
        ? .0
        : states.contains(WidgetState.pressed)
        ? .16
        : focused || states.contains(WidgetState.hovered)
        ? .09
        : .0;
    return ShapeDecoration(
      color: highlightBackground && opacity > 0
          ? Color.alphaBlend(tint.withValues(alpha: opacity), background)
          : background,
      shape: StadiumBorder(
        side: BorderSide(
          color: focused ? tint : Colors.transparent,
          strokeAlign: BorderSide.strokeAlignInside,
        ),
      ),
    );
  }

  static Widget compactIconButtonFeedback(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child, {
    required Color tint,
    double diameter = AppMetrics.iconButtonSurface,
    double horizontalPadding = 0,
    Color? baseColor,
  }) {
    return AnimatedContainer(
      duration: AppMotion.resolve(context, AppMotion.quick),
      curve: AppMotion.curveOf(context),
      constraints: BoxConstraints(minWidth: diameter, minHeight: diameter),
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      decoration: compactFeedbackDecoration(
        states,
        tint: tint,
        background: baseColor ?? Colors.transparent,
      ),
      child: Center(widthFactor: 1, heightFactor: 1, child: child),
    );
  }

  /// 主窗口与桌面小窗只替换动效，保留当前主题的命中范围、形状和状态样式。
  static ThemeData withMotion(
    ThemeData theme,
    AppMotionSpec spec, {
    required bool reduced,
    PageTransitionsTheme? pageTransitionsTheme,
  }) {
    Duration duration(Duration value) =>
        reduced ? Duration.zero : spec.scaleDuration(value);
    ButtonStyle feedback(ButtonStyle? style) => (style ?? const ButtonStyle())
        .copyWith(animationDuration: duration(AppMotion.quick));
    return theme.copyWith(
      extensions: [
        for (final extension in theme.extensions.values)
          if (extension is! AppMotionSpec) extension,
        spec,
      ],
      filledButtonTheme: FilledButtonThemeData(
        style: feedback(theme.filledButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: feedback(theme.outlinedButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: feedback(theme.textButtonTheme.style),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: feedback(theme.iconButtonTheme.style),
      ),
      expansionTileTheme: theme.expansionTileTheme.copyWith(
        expansionAnimationStyle: AnimationStyle(
          duration: duration(AppMotion.standard),
          reverseDuration: duration(AppMotion.exit),
          curve: spec.curve,
          reverseCurve: spec.exitCurve,
        ),
      ),
      pageTransitionsTheme: pageTransitionsTheme,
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
      iconTheme: IconThemeData(
        color: palette.textSecondary,
        size: AppMetrics.iconMd,
      ),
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
        fillColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return palette.disabled.withValues(alpha: .45);
          }
          if (states.contains(WidgetState.focused)) return palette.card;
          if (states.contains(WidgetState.hovered)) return palette.surfaceMuted;
          return Color.alphaBlend(
            palette.surfaceMuted.withValues(alpha: .55),
            palette.card,
          );
        }),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceLg,
          vertical: AppMetrics.spaceLg,
        ),
        visualDensity: VisualDensity.standard,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        alignLabelWithHint: true,
        labelStyle: textTheme.titleSmall,
        floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
          if (states.contains(WidgetState.error)) {
            return textTheme.titleSmall!.copyWith(color: palette.error);
          }
          if (states.contains(WidgetState.focused)) {
            return textTheme.titleSmall!.copyWith(color: palette.primary);
          }
          if (states.contains(WidgetState.disabled)) {
            return textTheme.titleSmall!.copyWith(color: palette.onDisabled);
          }
          return textTheme.titleSmall!.copyWith(color: palette.textSecondary);
        }),
        hintStyle: textTheme.bodyLarge?.copyWith(
          color: palette.textSecondary.withValues(alpha: .72),
          leadingDistribution: TextLeadingDistribution.even,
        ),
        helperStyle: textTheme.bodySmall?.copyWith(
          color: palette.textSecondary,
        ),
        errorStyle: textTheme.bodySmall?.copyWith(color: palette.error),
        prefixIconColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.onDisabled;
          if (states.contains(WidgetState.focused)) return palette.primary;
          return palette.textSecondary;
        }),
        suffixIconColor: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.onDisabled;
          if (states.contains(WidgetState.focused)) return palette.primary;
          return palette.textSecondary;
        }),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.hairline),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(color: palette.hairline.withValues(alpha: .6)),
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
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        pressElevation: 0,
        labelStyle: textTheme.labelMedium?.copyWith(color: palette.textPrimary),
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(
          color: palette.primary,
          fontWeight: FontWeight.w600,
        ),
        checkmarkColor: palette.primary,
        side: BorderSide(color: palette.hairline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusSm),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: AppMetrics.spaceSm,
        ),
      ),
      switchTheme: SwitchThemeData(
        overlayColor: _feedback(palette.primary),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.onDisabled;
          if (states.contains(WidgetState.selected)) return palette.onPrimary;
          return palette.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.disabled;
          if (states.contains(WidgetState.selected)) return palette.primary;
          return palette.surfaceMuted;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return palette.hairline.withValues(alpha: .6);
          }
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return palette.outline.withValues(alpha: .45);
        }),
        trackOutlineWidth: const WidgetStatePropertyAll(AppMetrics.strokeThin),
      ),
      checkboxTheme: CheckboxThemeData(
        overlayColor: _feedback(palette.primary),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXs),
        ),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return states.contains(WidgetState.selected)
                ? palette.disabled
                : Colors.transparent;
          }
          if (states.contains(WidgetState.selected)) return palette.primary;
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.onDisabled;
          return palette.onPrimary;
        }),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return BorderSide(
              color: palette.hairline.withValues(alpha: .7),
              width: AppMetrics.strokeFocus,
            );
          }
          if (states.contains(WidgetState.selected)) {
            return BorderSide(
              color: palette.primary,
              width: AppMetrics.strokeFocus,
            );
          }
          return BorderSide(
            color: palette.outline,
            width: AppMetrics.strokeFocus,
          );
        }),
      ),
      radioTheme: RadioThemeData(
        overlayColor: _feedback(palette.primary),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return palette.onDisabled;
          if (states.contains(WidgetState.selected)) return palette.primary;
          return palette.outline;
        }),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: palette.primary,
        inactiveTrackColor: palette.hairline,
        thumbColor: palette.primary,
        overlayColor: palette.primary.withValues(alpha: _pressOpacity),
        valueIndicatorColor: palette.inverseSurface,
        valueIndicatorTextStyle: textTheme.labelSmall?.copyWith(
          color: palette.onInverseSurface,
        ),
        disabledActiveTrackColor: palette.disabled,
        disabledInactiveTrackColor: palette.hairline.withValues(alpha: .5),
        disabledThumbColor: palette.onDisabled,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: palette.primary,
        unselectedLabelColor: palette.textSecondary,
        indicatorColor: palette.primary,
        dividerColor: palette.hairline,
        splashFactory: NoSplash.splashFactory,
        overlayColor: _feedback(palette.primary),
        labelStyle: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w500,
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: palette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: palette.hairline),
        ),
        headerBackgroundColor: palette.card,
        headerForegroundColor: palette.textPrimary,
        dividerColor: palette.hairline,
        todayBorder: BorderSide(color: palette.primary),
        dayShape: const WidgetStatePropertyAll(CircleBorder()),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: palette.card,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: palette.hairline),
        ),
        dialBackgroundColor: palette.surfaceMuted,
        dialHandColor: palette.primary,
        dialTextColor: palette.textPrimary,
        hourMinuteShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        dayPeriodShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        dayPeriodBorderSide: BorderSide(color: palette.hairline),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.primary,
        linearTrackColor: palette.surfaceMuted,
        circularTrackColor: palette.surfaceMuted,
        borderRadius: BorderRadius.circular(AppMetrics.radiusPill),
      ),
      // 全局对话框统一使用 20dp 圆角、细描边、460dp 最大宽度与补偿后的操作区底距。
      dialogTheme: DialogThemeData(
        backgroundColor: palette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        constraints: const BoxConstraints(maxWidth: AppMetrics.dialogMaxWidth),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
          side: BorderSide(color: palette.hairline),
        ),
        insetPadding: const EdgeInsets.all(AppMetrics.dialogHorizontalPadding),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
        actionsPadding: const EdgeInsets.fromLTRB(
          AppMetrics.dialogHorizontalPadding,
          0,
          AppMetrics.dialogHorizontalPadding,
          AppMetrics.dialogBottomPadding - AppMetrics.dialogButtonPaddedInset,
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
            EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceSm,
              vertical: AppMetrics.spaceSm - AppMetrics.spaceXs / 2,
            ),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: palette.shadow,
        menuPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: AppMetrics.spaceSm - AppMetrics.spaceXs / 2,
        ),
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
              textStyle: textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              disabledBackgroundColor: palette.disabled,
              disabledForegroundColor: palette.onDisabled,
              padding: AppMetrics.buttonPadding,
              minimumSize: const Size(
                AppMetrics.touchTargetMin,
                AppMetrics.controlSurfaceMinHeight,
              ),
              iconSize: AppMetrics.iconSm,
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
              alignment: Alignment.center,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(AppMetrics.radiusSm),
                ),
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
              padding: AppMetrics.buttonPadding,
              minimumSize: const Size(
                AppMetrics.touchTargetMin,
                AppMetrics.controlSurfaceMinHeight,
              ),
              iconSize: AppMetrics.iconSm,
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
              alignment: Alignment.center,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(AppMetrics.radiusSm),
                ),
              ),
            ).copyWith(
              splashFactory: NoSplash.splashFactory,
              overlayColor: _feedback(palette.primary),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style:
            TextButton.styleFrom(
              textStyle: textTheme.labelMedium,
              padding: AppMetrics.buttonPadding,
              minimumSize: const Size(
                AppMetrics.touchTargetMin,
                AppMetrics.controlSurfaceMinHeight,
              ),
              iconSize: AppMetrics.iconSm,
              tapTargetSize: MaterialTapTargetSize.padded,
              visualDensity: VisualDensity.standard,
              alignment: Alignment.center,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(AppMetrics.radiusSm),
                ),
              ),
            ).copyWith(
              splashFactory: NoSplash.splashFactory,
              overlayColor: _feedback(palette.primary),
            ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: AppMetrics.iconMd,
          padding: EdgeInsets.zero,
          minimumSize: const Size.square(AppMetrics.iconButtonSurface),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
          shape: const CircleBorder(),
          splashFactory: NoSplash.splashFactory,
        ).copyWith(overlayColor: _feedback(palette.primary)),
      ),
      appBarTheme: AppBarThemeData(
        // 顶部导航栏主题
        backgroundColor: palette.background, // 顶栏背景
        foregroundColor: palette.textPrimary, // 顶栏文字和图标
        iconTheme: IconThemeData(
          color: palette.textPrimary,
          size: AppMetrics.iconMd,
        ),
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
      extensions: [palette, AppMotionSpec.standard],
    );
  }
}
