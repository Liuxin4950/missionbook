import 'package:flutter/material.dart'; // 引入 Flutter 颜色与主题类型

import '../brand/brand_colors.dart';

/// 设计页面的全局统一颜色来源（设计令牌）。
/// 同一组语义角色提供浅色与深色取值，页面通过 `context.appColors` 读取，
/// 禁止其他页面单独设计颜色，必须从这里引用。
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.background,
    required this.card,
    required this.surfaceMuted,
    required this.onPrimary,
    required this.primary,
    required this.primarySoft,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.hairline,
    required this.primaryPressed,
    required this.outline,
    required this.disabled,
    required this.onDisabled,
    required this.error,
    required this.errorSoft,
    required this.warning,
    required this.warningSoft,
    required this.scheduleMint,
    required this.scheduleBlue,
    required this.scheduleLilac,
    required this.scheduleOlive,
    required this.scheduleBlueAccent,
    required this.scheduleLilacAccent,
    required this.scheduleOliveAccent,
    required this.shadow,
    required this.inverseSurface,
    required this.onInverseSurface,
    required this.mediaBackground,
    required this.onMedia,
    required this.bookSun,
    required this.launchFar,
    required this.launchMid,
    required this.launchNear,
  });

  /// 中性暖白页面底，不用品牌色铺满页面。
  final Color background;

  /// 导航与卡片的表面。
  final Color card;

  /// 分类轨道、普通控件与低强调容器。
  final Color surfaceMuted;

  /// 主色上的内容。
  final Color onPrimary;

  /// 森林绿品牌与主操作，小面积使用。
  final Color primary;

  /// 品牌相关图标、导航选中项的浅底。
  final Color primarySoft;

  /// 柑橘强调色，仅用于小面积当前状态。
  final Color accent;

  /// 需要上下文提示时使用的低强调面。
  final Color accentSoft;

  /// 柑橘强调色上的内容；强调色在两种主题中都保持浅色，因此始终用深色文字。
  final Color onAccent;

  /// 中性文字，内容不全部染成绿色。
  final Color textPrimary;

  /// 次级文字。
  final Color textSecondary;

  /// 时间轴连线与装饰分隔线。
  final Color hairline;

  /// 按下的品牌主色。
  final Color primaryPressed;

  /// 控件边界。
  final Color outline;

  /// 禁用底色。
  final Color disabled;

  /// 禁用文字。
  final Color onDisabled;

  /// 错误红棕。
  final Color error;

  /// 错误浅底。
  final Color errorSoft;

  /// 提醒棕。
  final Color warning;

  /// 提醒浅底。
  final Color warningSoft;

  // 周表按任务名称稳定分色；这些浅色只帮助辨认任务，不代表执行阶段。
  final Color scheduleMint;
  final Color scheduleBlue;
  final Color scheduleLilac;
  final Color scheduleOlive;
  final Color scheduleBlueAccent;
  final Color scheduleLilacAccent;
  final Color scheduleOliveAccent;

  /// 浮层中性阴影，避免纯黑硬阴影。
  final Color shadow;

  /// 与页面底色相反的提示表面，用于浮起的轻提示。
  final Color inverseSurface;

  /// 反向提示表面上的文字。
  final Color onInverseSurface;

  /// 全屏相机取景底色，媒体上下文不随主题变化。
  final Color mediaBackground;

  /// 取景画面上的高对比操作与提示。
  final Color onMedia;

  /// 书页插画的日光与书签。
  final Color bookSun;

  /// 启动页远山装饰。
  final Color launchFar;

  /// 启动页中山装饰。
  final Color launchMid;

  /// 启动页近山装饰。
  final Color launchNear;

  static const AppColors light = AppColors(
    background: Color(0xFFF7F8F5),
    card: Color(0xFFFFFFFF),
    surfaceMuted: Color(0xFFF0F2EE),
    onPrimary: Color(0xFFFFFFFF),
    primary: Color(BrandColors.forestGreenArgb),
    primarySoft: Color(0xFFEEF2EC),
    accent: Color(0xFFD9F28B),
    accentSoft: Color(0xFFF1F6E6),
    onAccent: Color(0xFF282E2A),
    textPrimary: Color(0xFF282E2A),
    textSecondary: Color(0xFF626A64),
    hairline: Color(0xFFE0E5DD),
    primaryPressed: Color(0xFF1B3B2F),
    outline: Color(0xFF626A64),
    disabled: Color(0xFFE4E7DF),
    onDisabled: Color(0xFF5E675F),
    error: Color(0xFFA35448),
    errorSoft: Color(0xFFF8EAE6),
    warning: Color(0xFF805D28),
    warningSoft: Color(0xFFF4EBDD),
    scheduleMint: Color(0xFFE1ECE4),
    scheduleBlue: Color(0xFFE4EDF2),
    scheduleLilac: Color(0xFFECE7F1),
    scheduleOlive: Color(0xFFEDF0DE),
    scheduleBlueAccent: Color(0xFF4F7282),
    scheduleLilacAccent: Color(0xFF7A668A),
    scheduleOliveAccent: Color(0xFF6F7D4A),
    shadow: Color(0x33000000),
    inverseSurface: Color(0xFF282E2A),
    onInverseSurface: Color(0xFFFFFFFF),
    mediaBackground: Color(0xFF000000),
    onMedia: Color(0xFFFFFFFF),
    bookSun: Color(0xFFF4BC66),
    launchFar: Color(0xFFE9EDE5),
    launchMid: Color(0xFFDDE5DA),
    launchNear: Color(0xFFD0DCCF),
  );

  /// 深色取值保持同一语义关系：暖中性深底、森林绿提亮为主操作的浅绿。
  static const AppColors dark = AppColors(
    background: Color(0xFF121513),
    card: Color(0xFF1B211D),
    surfaceMuted: Color(0xFF252B26),
    onPrimary: Color(0xFF12231A),
    primary: Color(0xFFA8CFB8),
    primarySoft: Color(0xFF26332B),
    accent: Color(0xFFD9F28B),
    accentSoft: Color(0xFF2C3220),
    onAccent: Color(0xFF12231A),
    textPrimary: Color(0xFFE7EBE6),
    textSecondary: Color(0xFFA2AAA3),
    hairline: Color(0xFF333A34),
    primaryPressed: Color(0xFFC2E0CD),
    outline: Color(0xFF8D958E),
    disabled: Color(0xFF2B312C),
    onDisabled: Color(0xFF79817A),
    error: Color(0xFFE4A79C),
    errorSoft: Color(0xFF3C2824),
    warning: Color(0xFFDAB879),
    warningSoft: Color(0xFF393022),
    scheduleMint: Color(0xFF223029),
    scheduleBlue: Color(0xFF23313A),
    scheduleLilac: Color(0xFF2C2837),
    scheduleOlive: Color(0xFF2F3425),
    scheduleBlueAccent: Color(0xFF93B9C9),
    scheduleLilacAccent: Color(0xFFBCA9CE),
    scheduleOliveAccent: Color(0xFFB2C08B),
    shadow: Color(0x66000000),
    inverseSurface: Color(0xFFE3E7E1),
    onInverseSurface: Color(0xFF1B211D),
    mediaBackground: Color(0xFF000000),
    onMedia: Color(0xFFFFFFFF),
    bookSun: Color(0xFFF8DFA9),
    launchFar: Color(0xFF1B211C),
    launchMid: Color(0xFF222A23),
    launchNear: Color(0xFF2A342C),
  );

  @override
  AppColors copyWith({
    Color? background,
    Color? card,
    Color? surfaceMuted,
    Color? onPrimary,
    Color? primary,
    Color? primarySoft,
    Color? accent,
    Color? accentSoft,
    Color? onAccent,
    Color? textPrimary,
    Color? textSecondary,
    Color? hairline,
    Color? primaryPressed,
    Color? outline,
    Color? disabled,
    Color? onDisabled,
    Color? error,
    Color? errorSoft,
    Color? warning,
    Color? warningSoft,
    Color? scheduleMint,
    Color? scheduleBlue,
    Color? scheduleLilac,
    Color? scheduleOlive,
    Color? scheduleBlueAccent,
    Color? scheduleLilacAccent,
    Color? scheduleOliveAccent,
    Color? shadow,
    Color? inverseSurface,
    Color? onInverseSurface,
    Color? mediaBackground,
    Color? onMedia,
    Color? bookSun,
    Color? launchFar,
    Color? launchMid,
    Color? launchNear,
  }) => AppColors(
    background: background ?? this.background,
    card: card ?? this.card,
    surfaceMuted: surfaceMuted ?? this.surfaceMuted,
    onPrimary: onPrimary ?? this.onPrimary,
    primary: primary ?? this.primary,
    primarySoft: primarySoft ?? this.primarySoft,
    accent: accent ?? this.accent,
    accentSoft: accentSoft ?? this.accentSoft,
    onAccent: onAccent ?? this.onAccent,
    textPrimary: textPrimary ?? this.textPrimary,
    textSecondary: textSecondary ?? this.textSecondary,
    hairline: hairline ?? this.hairline,
    primaryPressed: primaryPressed ?? this.primaryPressed,
    outline: outline ?? this.outline,
    disabled: disabled ?? this.disabled,
    onDisabled: onDisabled ?? this.onDisabled,
    error: error ?? this.error,
    errorSoft: errorSoft ?? this.errorSoft,
    warning: warning ?? this.warning,
    warningSoft: warningSoft ?? this.warningSoft,
    scheduleMint: scheduleMint ?? this.scheduleMint,
    scheduleBlue: scheduleBlue ?? this.scheduleBlue,
    scheduleLilac: scheduleLilac ?? this.scheduleLilac,
    scheduleOlive: scheduleOlive ?? this.scheduleOlive,
    scheduleBlueAccent: scheduleBlueAccent ?? this.scheduleBlueAccent,
    scheduleLilacAccent: scheduleLilacAccent ?? this.scheduleLilacAccent,
    scheduleOliveAccent: scheduleOliveAccent ?? this.scheduleOliveAccent,
    shadow: shadow ?? this.shadow,
    inverseSurface: inverseSurface ?? this.inverseSurface,
    onInverseSurface: onInverseSurface ?? this.onInverseSurface,
    mediaBackground: mediaBackground ?? this.mediaBackground,
    onMedia: onMedia ?? this.onMedia,
    bookSun: bookSun ?? this.bookSun,
    launchFar: launchFar ?? this.launchFar,
    launchMid: launchMid ?? this.launchMid,
    launchNear: launchNear ?? this.launchNear,
  );

  @override
  AppColors lerp(covariant ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      primaryPressed: Color.lerp(primaryPressed, other.primaryPressed, t)!,
      outline: Color.lerp(outline, other.outline, t)!,
      disabled: Color.lerp(disabled, other.disabled, t)!,
      onDisabled: Color.lerp(onDisabled, other.onDisabled, t)!,
      error: Color.lerp(error, other.error, t)!,
      errorSoft: Color.lerp(errorSoft, other.errorSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      scheduleMint: Color.lerp(scheduleMint, other.scheduleMint, t)!,
      scheduleBlue: Color.lerp(scheduleBlue, other.scheduleBlue, t)!,
      scheduleLilac: Color.lerp(scheduleLilac, other.scheduleLilac, t)!,
      scheduleOlive: Color.lerp(scheduleOlive, other.scheduleOlive, t)!,
      scheduleBlueAccent: Color.lerp(
        scheduleBlueAccent,
        other.scheduleBlueAccent,
        t,
      )!,
      scheduleLilacAccent: Color.lerp(
        scheduleLilacAccent,
        other.scheduleLilacAccent,
        t,
      )!,
      scheduleOliveAccent: Color.lerp(
        scheduleOliveAccent,
        other.scheduleOliveAccent,
        t,
      )!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      inverseSurface: Color.lerp(inverseSurface, other.inverseSurface, t)!,
      onInverseSurface: Color.lerp(
        onInverseSurface,
        other.onInverseSurface,
        t,
      )!,
      mediaBackground: Color.lerp(mediaBackground, other.mediaBackground, t)!,
      onMedia: Color.lerp(onMedia, other.onMedia, t)!,
      bookSun: Color.lerp(bookSun, other.bookSun, t)!,
      launchFar: Color.lerp(launchFar, other.launchFar, t)!,
      launchMid: Color.lerp(launchMid, other.launchMid, t)!,
      launchNear: Color.lerp(launchNear, other.launchNear, t)!,
    );
  }
}

/// 页面读取当前主题色板的统一入口；主题切换时依赖自动重建。
extension AppColorsContext on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.light;
}
