import 'package:flutter/material.dart';

import '../../application/settings/appearance_settings.dart';
import '../../core/theme/app_tokens.dart';

/// 将应用层曲线偏好映射为核心主题令牌 [AppMotionSpec]。
extension MotionCurveStyleSpec on MotionCurveStyle {
  AppMotionSpec get spec => switch (this) {
    MotionCurveStyle.standard => AppMotionSpec.standard,
    MotionCurveStyle.snappy => AppMotionSpec.snappy,
    MotionCurveStyle.expressive => AppMotionSpec.expressive,
    MotionCurveStyle.gentle => AppMotionSpec.gentle,
  };
}

/// 把本机选择统一应用到页面、弹层和导航动画。
class MotionSettingsHost extends StatelessWidget {
  const MotionSettingsHost({
    super.key,
    required this.settings,
    required this.child,
  });
  final MotionSettings settings;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) {
      final systemMedia = MediaQuery.of(context);
      final reduced = settings.reduceMotion(systemMedia.disableAnimations);
      final theme = Theme.of(context);
      final spec = settings.curveStyle.spec;
      final feedbackDuration = reduced
          ? Duration.zero
          : spec.scaleDuration(AppMotion.quick);
      return MotionSettingsScope(
        settings: settings,
        systemReducedMotion: systemMedia.disableAnimations,
        child: MediaQuery(
          data: systemMedia.copyWith(disableAnimations: reduced),
          child: Theme(
            data: theme.copyWith(
              extensions: [
                for (final extension in theme.extensions.values)
                  if (extension is! AppMotionSpec) extension,
                spec,
              ],
              filledButtonTheme: FilledButtonThemeData(
                style: (theme.filledButtonTheme.style ?? const ButtonStyle())
                    .copyWith(animationDuration: feedbackDuration),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: (theme.outlinedButtonTheme.style ?? const ButtonStyle())
                    .copyWith(animationDuration: feedbackDuration),
              ),
              textButtonTheme: TextButtonThemeData(
                style: (theme.textButtonTheme.style ?? const ButtonStyle())
                    .copyWith(animationDuration: feedbackDuration),
              ),
              iconButtonTheme: IconButtonThemeData(
                style: (theme.iconButtonTheme.style ?? const ButtonStyle())
                    .copyWith(animationDuration: feedbackDuration),
              ),
              expansionTileTheme: theme.expansionTileTheme.copyWith(
                expansionAnimationStyle: AnimationStyle(
                  duration: reduced
                      ? Duration.zero
                      : spec.scaleDuration(AppMotion.standard),
                  reverseDuration: reduced
                      ? Duration.zero
                      : spec.scaleDuration(AppMotion.exit),
                  curve: spec.curve,
                  reverseCurve: spec.exitCurve,
                ),
              ),
              pageTransitionsTheme: PageTransitionsTheme(
                builders: {
                  for (final platform in TargetPlatform.values)
                    platform: AppPageTransitionsBuilder(
                      platformBuilder:
                          theme.pageTransitionsTheme.builders[platform] ??
                          const ZoomPageTransitionsBuilder(),
                      style: settings.pageStyle,
                      reduced: reduced,
                      spec: spec,
                    ),
                },
              ),
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

/// 动效选择作用于完整导航树；系统偏好保留给“跟随系统”的状态说明。
class MotionSettingsScope extends InheritedNotifier<MotionSettings> {
  const MotionSettingsScope({
    super.key,
    required MotionSettings settings,
    required this.systemReducedMotion,
    required super.child,
  }) : super(notifier: settings);

  final bool systemReducedMotion;
  MotionSettings get settings => notifier!;

  static MotionSettingsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MotionSettingsScope>();

  @override
  bool updateShouldNotify(covariant MotionSettingsScope oldWidget) =>
      systemReducedMotion != oldWidget.systemReducedMotion ||
      super.updateShouldNotify(oldWidget);
}

/// 内容身份变化时短暂进入，保留子树 State；连续切换以最后一次内容为准。
class AppContentTransition extends StatefulWidget {
  const AppContentTransition({
    super.key,
    required this.identity,
    required this.child,
  });
  final Object identity;
  final Widget child;

  @override
  State<AppContentTransition> createState() => _AppContentTransitionState();
}

class _AppContentTransitionState extends State<AppContentTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, value: 1);
  double _direction = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = AppMotion.resolve(context, AppMotion.standard);
    if (_controller.duration == Duration.zero) _controller.value = 1;
  }

  @override
  void didUpdateWidget(covariant AppContentTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity &&
        _controller.duration != Duration.zero) {
      if ((oldWidget.identity, widget.identity) case (int before, int after)) {
        _direction = after < before ? -1 : 1;
      }
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AppPageMotion(
      style:
          MotionSettingsScope.maybeOf(context)?.settings.pageStyle ??
          PageMotionStyle.fade,
      animation: _controller,
      horizontalDirection:
          _direction *
          (Directionality.of(context) == TextDirection.rtl ? -1 : 1),
      child: widget.child,
    ),
  );
}

/// 路由、主导航和预览共用的转场绘制；切换风格时保留内容子树。
class AppPageMotion extends StatelessWidget {
  const AppPageMotion({
    super.key,
    required this.style,
    required this.animation,
    required this.child,
    this.secondaryAnimation = const AlwaysStoppedAnimation(0),
    this.horizontalDirection = 1,
  });

  final PageMotionStyle style;
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final double horizontalDirection;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final spec = AppMotion.specOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: child,
      builder: (context, child) {
        final raw = animation.value.clamp(0.0, 1.0);
        final rawOut = secondaryAnimation.value.clamp(0.0, 1.0);
        final reversing = animation.status == AnimationStatus.reverse;
        final entering = (reversing
                ? 1 - spec.exitCurve.transform(1 - raw)
                : spec.curve.transform(raw))
            .clamp(0.0, 1.0);
        final spatial = reversing
            ? (1 - spec.exitCurve.transform(1 - raw)).clamp(0.0, 1.0)
            : spec.spatialCurve.transform(raw);
        final leaving = spec.curve.transform(rawOut).clamp(0.0, 1.0);
        final throughIn = Interval(
          .3,
          1,
          curve: spec.curve,
        ).transform(raw).clamp(0.0, 1.0);
        final throughOut = Interval(
          0,
          .3,
          curve: spec.exitCurve,
        ).transform(rawOut).clamp(0.0, 1.0);
        final sharedIn = Interval(
          .3,
          1,
          curve: spec.curve,
        ).transform(raw).clamp(0.0, 1.0);
        final sharedInSpatial = Interval(
          .3,
          1,
          curve: spec.spatialCurve,
        ).transform(raw);
        final sharedOut = Interval(
          0,
          .35,
          curve: spec.exitCurve,
        ).transform(rawOut).clamp(0.0, 1.0);
        final (offset, scale, opacity) = switch (style) {
          PageMotionStyle.platform ||
          PageMotionStyle.fade => (Offset.zero, 1.0, entering),
          PageMotionStyle.slide => (
            Offset(
              (.06 * (1 - spatial) - .03 * leaving) * horizontalDirection,
              0,
            ),
            1.0,
            entering,
          ),
          PageMotionStyle.zoom => (
            Offset.zero,
            (.94 + .06 * spatial) * (1 - .03 * leaving),
            entering,
          ),
          PageMotionStyle.lift => (
            Offset(0, .08 * (1 - spatial)),
            1.0,
            entering,
          ),
          PageMotionStyle.push => (
            Offset((1 - spatial - .25 * leaving) * horizontalDirection, 0),
            1.0,
            1.0,
          ),
          PageMotionStyle.fadeThrough => (
            Offset.zero,
            .96 + .04 * throughIn,
            throughIn * (1 - throughOut),
          ),
          PageMotionStyle.sharedAxisX => (
            Offset(
              (.08 * (1 - sharedInSpatial) - .08 * sharedOut) *
                  horizontalDirection,
              0,
            ),
            1.0,
            sharedIn * (1 - sharedOut),
          ),
          PageMotionStyle.sharedAxisY => (
            Offset(0, .06 * (1 - sharedInSpatial) - .06 * sharedOut),
            1.0,
            sharedIn * (1 - sharedOut),
          ),
          PageMotionStyle.depth => (
            Offset(.18 * (1 - spatial) * horizontalDirection, 0),
            1 - .06 * leaving,
            entering * (1 - .18 * leaving),
          ),
          PageMotionStyle.sheetRise => (
            Offset(0, .16 * (1 - spatial)),
            1 - .04 * leaving,
            entering,
          ),
          PageMotionStyle.bloom => (
            Offset.zero,
            (.90 + .10 * spatial) * (1 + .04 * leaving),
            entering * (1 - .35 * leaving),
          ),
        };
        return FractionalTranslation(
          translation: offset,
          child: Transform.scale(
            scale: scale,
            child: Opacity(opacity: opacity.clamp(0.0, 1.0), child: child),
          ),
        );
      },
    );
  }
}

/// 统一内容切换动效：自动遵循全局动效时长、曲线预设与减少动效偏好。
class AppAnimatedSwitcher extends StatelessWidget {
  const AppAnimatedSwitcher({
    super.key,
    required this.child,
    this.duration = AppMotion.standard,
    this.reverseDuration,
    this.transitionBuilder = AnimatedSwitcher.defaultTransitionBuilder,
    this.layoutBuilder = AnimatedSwitcher.defaultLayoutBuilder,
  });

  final Widget child;
  final Duration duration;
  final Duration? reverseDuration;
  final AnimatedSwitcherTransitionBuilder transitionBuilder;
  final AnimatedSwitcherLayoutBuilder layoutBuilder;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: AppMotion.resolve(context, duration),
    reverseDuration: reverseDuration == null
        ? null
        : AppMotion.resolve(context, reverseDuration!),
    switchInCurve: AppMotion.curveOf(context),
    switchOutCurve: AppMotion.exitCurveOf(context),
    transitionBuilder: transitionBuilder,
    layoutBuilder: layoutBuilder,
    child: child,
  );
}

/// 页面风格统一作用于普通路由和详情栏内的 MaterialPageRoute。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder({
    required this.platformBuilder,
    required this.style,
    required this.reduced,
    this.spec = AppMotionSpec.standard,
  });

  final PageTransitionsBuilder platformBuilder;
  final PageMotionStyle style;
  final bool reduced;
  final AppMotionSpec spec;

  @override
  Duration get transitionDuration => reduced
      ? Duration.zero
      : style == PageMotionStyle.platform
      ? platformBuilder.transitionDuration
      : spec.scaleDuration(AppMotion.navigation);

  @override
  Duration get reverseTransitionDuration => reduced
      ? Duration.zero
      : style == PageMotionStyle.platform
      ? platformBuilder.reverseTransitionDuration
      : spec.scaleDuration(AppMotion.exit);

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      !reduced && style == PageMotionStyle.platform
      ? platformBuilder.delegatedTransition
      : null;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduced) return child;
    if (style == PageMotionStyle.platform) {
      return platformBuilder.buildTransitions(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    // 平台组件继续持有返回手势检测器。普通导航由应用风格绘制，
    // 交互返回期间把真实进度交给平台，保留预览、取消与完成返回。
    return platformBuilder.buildTransitions(
      route,
      context,
      _GestureAnimation(animation, route: route, restingValue: 1),
      _GestureAnimation(secondaryAnimation, route: route, restingValue: 0),
      AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          if (route.popGestureInProgress) return child!;
          return AppPageMotion(
            style: style,
            animation: animation,
            secondaryAnimation: secondaryAnimation,
            horizontalDirection: Directionality.of(context) == TextDirection.rtl
                ? -1
                : 1,
            child: child!,
          );
        },
      ),
    );
  }
}

/// 保留动画通知，只在平台交互返回时暴露实际的路由进度。
class _GestureAnimation extends Animation<double>
    with AnimationWithParentMixin<double> {
  _GestureAnimation(
    this.parent, {
    required this.route,
    required this.restingValue,
  });
  @override
  final Animation<double> parent;
  final PageRoute<dynamic> route;
  final double restingValue;

  @override
  double get value => route.popGestureInProgress ? parent.value : restingValue;
}
