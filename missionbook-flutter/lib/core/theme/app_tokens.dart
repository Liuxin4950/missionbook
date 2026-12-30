import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'colors.dart';

/// 主题和组件共用的视觉尺寸。
abstract final class AppMetrics {
  static const sectionGap = spaceLg;

  // 形状 token：按用途分层，页面不再直接写圆角数字。
  static const radiusXxs = 2.0; // 细条端点等极小装饰。
  static const radiusXs = 4.0; // 进度端点、微型装饰。
  static const radiusSm = 8.0; // 常规按钮、芯片、标签、紧凑搜索框。
  static const radiusMd = 12.0; // 输入框、通栏主操作、选项行、代码块。
  static const radiusLg = 16.0; // 弹出菜单、提示横幅、分段外框、聊天气泡。
  static const radiusXl = 20.0; // 内容卡、操作卡。
  static const radiusXxl = 24.0; // 品牌卡、确认框、底部弹层。
  static const radiusPill = 999.0; // 胶囊，视觉上与 StadiumBorder 等价。

  // 间距 token：4 的倍数；页面局部微调仍可保留，但新结构优先使用这组。
  static const spaceXs = 4.0;
  static const spaceSm = 8.0;
  static const spaceMd = 12.0;

  /// 交互行的背景边缘到文字、图标之间的水平留白。
  static const rowHorizontalInset = spaceMd;
  static const spaceLg = 16.0;
  static const spaceXl = 20.0;
  static const spaceXxl = 24.0;
  static const space3Xl = 32.0;

  /// 最小触控高度，沿用项目 48dp 约定。
  static const touchTargetMin = 48.0;

  // 主操作与顶栏高度；页面不得再用裸 52/64 表示同类尺寸。
  static const actionMinHeight = 52.0;
  static const guideActionMaxWidth = 420.0;
  static const topBarHeight = 64.0;

  /// 全局紧凑搜索框高度；图标槽命中区在常规态仍保持 48dp，紧凑态使用 28dp 独立清空按钮。
  static const searchFieldHeight = 36.0;

  /// 宽屏今天页计划区的最低展示高度，与右侧摘要卡形成稳定层级。
  static const dashboardScheduleMinHeight = 560.0;

  /// 聊天时间线内的网页预览区域，保证窄屏可操作且宽屏不挤占整页。
  static const inlinePreviewHeight = 400.0;

  // 描边和阴影 token：1px 常规分隔，1.5px 聚焦/选中；阴影保持轻量。
  static const strokeThin = 1.0;
  static const strokeFocus = 1.5;
  static const shadowBlur = 24.0;
  static const shadowOffsetY = 4.0;

  // 行内图标 18，普通操作与返回 20，主导航与重点状态 24。
  // 品牌标识、头像等图形尺寸属于组件自身，不强行套用图标 token。
  static const iconXs = 14.0; // 与 12 号元信息文字同量级的行内图标。
  static const iconSm = 18.0;
  static const iconMd = 20.0;
  static const iconLg = 24.0;
  static const iconXl = 40.0;
  static const iconDisplay = 32.0; // 空态/引导区的装饰图标。

  /// 点击范围由常规按钮 padded 热区（48dp）提供；以下尺寸描述可见圆面与控件高度。
  static const controlSurfaceMinHeight = 36.0;
  static const iconButtonSurface = controlSurfaceMinHeight;
  static const inlineHelpSize = 28.0;
  static const buttonPadding = EdgeInsets.symmetric(
    horizontal: spaceLg,
    vertical: spaceSm,
  );
  static const textButtonPadding = EdgeInsets.symmetric(
    horizontal: rowHorizontalInset,
    vertical: spaceSm,
  );

  /// 相邻菜单项各留半个间隔，按下和选中时轮廓也能分开。
  static const menuItemMargin = EdgeInsets.symmetric(vertical: spaceXs / 2);

  // 对话框统一尺寸与间距：扣除 padded 按钮/关闭图标的隐形触控留白，避免留白叠加。
  static const dialogMaxWidth = 460.0;
  static const dialogCompactMaxWidth = 360.0;
  static const dialogDatePickerMaxWidth = 400.0;
  static const dialogHorizontalPadding = spaceXl;
  static const dialogTopPadding = spaceLg;
  static const dialogBottomPadding = spaceLg;
  static const dialogTitleGap = spaceMd;
  static const dialogSectionGap = spaceMd;
  static const dialogActionsGap = spaceXl;
  static const dialogButtonPaddedInset =
      (touchTargetMin - controlSurfaceMinHeight) / 2;
  static const dialogHeaderButtonInset = (touchTargetMin - spaceXxl) / 2;
}

/// 全站统一的动画曲线与节奏规格；作为 ThemeExtension 随主题树传递。
///
/// - [curve] 始终保持在 `[0.0, 1.0]`，可安全用于透明度、颜色、尺寸、滚动和弹层。
/// - [spatialCurve] 用于位移、缩放、旋转等空间动效；[expressive] 带克制微过冲。
/// - [exitCurve] 始终保持在 `[0.0, 1.0]`，用于退出、收起和返回。
@immutable
class AppMotionSpec extends ThemeExtension<AppMotionSpec> {
  const AppMotionSpec({
    required this.durationScale,
    required this.curve,
    required this.spatialCurve,
    required this.exitCurve,
  });

  final double durationScale;
  final Curve curve;
  final Curve spatialCurve;
  final Curve exitCurve;

  /// 柔和顺滑（默认）：平衡自然的节奏。
  static const standard = AppMotionSpec(
    durationScale: 1.0,
    curve: Cubic(0.22, 0.8, 0.24, 1.0),
    spatialCurve: Cubic(0.22, 0.8, 0.24, 1.0),
    exitCurve: Curves.easeInCubic,
  );

  /// 轻快利落：更短时长，干脆即时。
  static const snappy = AppMotionSpec(
    durationScale: 0.72,
    curve: Cubic(0.16, 0.92, 0.22, 1.0),
    spatialCurve: Cubic(0.16, 0.96, 0.22, 1.0),
    exitCurve: Cubic(0.4, 0.0, 1.0, 1.0),
  );

  /// 弹性灵动：空间微弹，触感饱满。
  static const expressive = AppMotionSpec(
    durationScale: 1.08,
    curve: Cubic(0.2, 0.86, 0.26, 1.0),
    spatialCurve: Cubic(0.22, 1.12, 0.34, 1.0),
    exitCurve: Cubic(0.36, 0.0, 0.86, 0.24),
  );

  /// 舒缓沉稳：稍缓过渡，柔和沉浸。
  static const gentle = AppMotionSpec(
    durationScale: 1.30,
    curve: Cubic(0.25, 0.72, 0.28, 1.0),
    spatialCurve: Cubic(0.25, 0.76, 0.28, 1.0),
    exitCurve: Cubic(0.32, 0.0, 0.68, 0.45),
  );

  /// 按节奏系数缩放基础时长；[Duration.zero] 与 `1.0` 系数保持原值。
  Duration scaleDuration(Duration duration) =>
      duration == Duration.zero || durationScale == 1.0
      ? duration
      : Duration(microseconds: (duration.inMicroseconds * durationScale).round());

  @override
  AppMotionSpec copyWith({
    double? durationScale,
    Curve? curve,
    Curve? spatialCurve,
    Curve? exitCurve,
  }) => AppMotionSpec(
    durationScale: durationScale ?? this.durationScale,
    curve: curve ?? this.curve,
    spatialCurve: spatialCurve ?? this.spatialCurve,
    exitCurve: exitCurve ?? this.exitCurve,
  );

  @override
  AppMotionSpec lerp(covariant ThemeExtension<AppMotionSpec>? other, double t) {
    if (other is! AppMotionSpec) return this;
    return AppMotionSpec(
      durationScale: lerpDouble(durationScale, other.durationScale, t)!,
      curve: t < 0.5 ? curve : other.curve,
      spatialCurve: t < 0.5 ? spatialCurve : other.spatialCurve,
      exitCurve: t < 0.5 ? exitCurve : other.exitCurve,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppMotionSpec &&
          durationScale == other.durationScale &&
          curve == other.curve &&
          spatialCurve == other.spatialCurve &&
          exitCurve == other.exitCurve;

  @override
  int get hashCode =>
      Object.hash(durationScale, curve, spatialCurve, exitCurve);
}

/// 全站动效节奏：时长、曲线和减少动效处理集中在这里。
///
/// 页面只选择语义时长与上下文曲线，不再各自写毫秒数或缓动；系统要求减少动效时统一归零。
abstract final class AppMotion {
  /// 轻量反馈和展开，如分类切换、列表展开箭头。
  static const quick = Duration(milliseconds: 180);

  /// 常规状态过渡，如高度、底色和计划进度。
  static const standard = Duration(milliseconds: 240);

  /// 导航与弹层进入、退出的节奏。
  static const navigation = Duration(milliseconds: 280);
  static const exit = Duration(milliseconds: 200);

  /// 空态插画与启动封面首次进入。
  static const entrance = Duration(milliseconds: 420);
  static const bookOpening = Duration(milliseconds: 1050);

  /// 默认柔和顺滑缓动曲线，保留供无 BuildContext 的纯计算使用。
  static const curve = Cubic(0.22, 0.8, 0.24, 1);

  /// 默认退场曲线，保留供无 BuildContext 的纯计算使用。
  static const exitCurve = Curves.easeInCubic;

  /// 读取当前主题树注入的动画曲线规格。
  static AppMotionSpec specOf(BuildContext context) =>
      Theme.of(context).extension<AppMotionSpec>() ?? AppMotionSpec.standard;

  /// 通用曲线（始终在 `[0.0, 1.0]`，适用于透明度、颜色、尺寸、滚动、弹层）。
  static Curve curveOf(BuildContext context) => specOf(context).curve;

  /// 空间曲线（适用于位移、缩放、旋转等，弹性预设带克制微过冲）。
  static Curve spatialCurveOf(BuildContext context) =>
      specOf(context).spatialCurve;

  /// 退场曲线（始终在 `[0.0, 1.0]`，适用于退出、收起、返回）。
  static Curve exitCurveOf(BuildContext context) => specOf(context).exitCurve;

  /// 弹层、菜单使用同一个入口，减少动效时显式禁用进出动画。
  static AnimationStyle overlayStyle(BuildContext context) => AnimationStyle(
    duration: resolve(context, standard),
    reverseDuration: resolve(context, exit),
    curve: curveOf(context),
    reverseCurve: exitCurveOf(context),
  );

  /// 读取当前系统与曲线设置；减少动效时返回零时长，默认曲线保持原值。
  static Duration resolve(BuildContext context, Duration duration) =>
      (MediaQuery.maybeOf(context)?.disableAnimations ?? false)
      ? Duration.zero
      : specOf(context).scaleDuration(duration);
}

/// 全站字号按用途集中定义；页面选择文字角色，不自行设置字号或行高。
/// 角色样式只描述字形，颜色由 `textThemeFor` 按当前色板或调用处补充。
abstract final class AppTypography {
  // 品牌和执行计时是明确的展示场景，不用于普通标题或统计数字。
  static const brandTitle = TextStyle(
    fontSize: 34,
    height: 1.2,
    letterSpacing: -.8,
    fontWeight: FontWeight.w700,
  );
  static const readingLineHeight = 1.5;
  static const tabularFigures = <FontFeature>[FontFeature.tabularFigures()];
  static const code = TextStyle(
    fontSize: 12,
    height: readingLineHeight,
    fontWeight: FontWeight.w400,
    fontFamily: 'monospace',
  );

  static TextStyle proseStyle(BuildContext context, {Color? color}) =>
      (Theme.of(context).textTheme.bodyLarge ?? readingBody).copyWith(
        height: readingLineHeight,
        color: color,
      );

  static TextStyle codeStyle(BuildContext context, {Color? color}) =>
      (Theme.of(context).textTheme.bodySmall ?? code).copyWith(
        fontFamily: 'monospace',
        height: readingLineHeight,
        color: color ?? context.appColors.textPrimary,
      );
  static const executionTimer = TextStyle(
    fontSize: 48,
    height: 56 / 48,
    fontWeight: FontWeight.w500,
  );
  static const pageTitle = TextStyle(
    fontSize: 20,
    height: 28 / 20,
    fontWeight: FontWeight.w600,
  );
  static const dialogTitle = TextStyle(
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w600,
  );
  static const sectionTitle = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w600,
    leadingDistribution: TextLeadingDistribution.even,
  );
  static const itemTitle = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    leadingDistribution: TextLeadingDistribution.even,
  );
  static const readingBody = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
  );
  static const metadata = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// 密集周表的星期和日期；保留系统缩放，完整信息由日期入口提供。
  static const calendarLabel = TextStyle(
    fontSize: 11,
    height: 14 / 11,
    fontWeight: FontWeight.w500,
  );

  /// 取景变焦刻度盘由 Canvas 绘制文字，颜色在绘制时按选中状态给出。
  static const zoomTickSelected = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
  );
  static const zoomTick = TextStyle(fontSize: 11, fontWeight: FontWeight.w400);
  static const zoomValue = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);

  // 操作文字继承按钮前景色，不在文字角色中固定品牌色。
  static const primaryAction = TextStyle(
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w600,
    leadingDistribution: TextLeadingDistribution.even,
  );
  static const secondaryAction = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// 补齐 Material 所有文字档位，避免未指定的档位回落到系统的大字号。
  /// 正文阅读及输入用 bodyLarge；普通说明、日期和状态用 bodyMedium/Small。
  static TextTheme textThemeFor(AppColors colors) {
    final theme = TextTheme(
      displayLarge: executionTimer.copyWith(color: colors.textPrimary),
      displayMedium: executionTimer.copyWith(color: colors.textPrimary),
      displaySmall: executionTimer.copyWith(color: colors.textPrimary),
      headlineLarge: pageTitle.copyWith(color: colors.textPrimary),
      headlineMedium: pageTitle.copyWith(color: colors.textPrimary),
      headlineSmall: pageTitle.copyWith(color: colors.textPrimary),
      titleLarge: dialogTitle.copyWith(color: colors.textPrimary),
      titleMedium: sectionTitle.copyWith(color: colors.textPrimary),
      titleSmall: itemTitle.copyWith(color: colors.textPrimary),
      bodyLarge: readingBody.copyWith(color: colors.textPrimary),
      bodyMedium: metadata.copyWith(color: colors.textSecondary),
      bodySmall: metadata.copyWith(color: colors.textSecondary),
      labelLarge: primaryAction,
      labelMedium: secondaryAction,
      labelSmall: secondaryAction,
    );
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) return theme;
    // Linux 桌面字体由 fontconfig 提供；中文缺字时显式回退到常见中文字体。
    return theme.apply(
      fontFamily: 'Noto Sans CJK SC',
      fontFamilyFallback: const [
        'Noto Sans CJK JP',
        'Noto Sans CJK TC',
        'Source Han Sans SC',
        'WenQuanYi Micro Hei',
        'Droid Sans Fallback',
      ],
    );
  }
}
