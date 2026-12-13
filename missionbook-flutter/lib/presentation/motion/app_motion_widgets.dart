import 'package:flutter/material.dart';

import '../../application/settings/appearance_settings.dart';
import '../../core/theme/app_tokens.dart';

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
      final feedbackDuration = reduced ? Duration.zero : AppMotion.quick;
      return MotionSettingsScope(
        settings: settings,
        systemReducedMotion: systemMedia.disableAnimations,
        child: MediaQuery(
          data: systemMedia.copyWith(
            disableAnimations: settings.reduceMotion(
              systemMedia.disableAnimations,
            ),
          ),
          child: Theme(
            data: theme.copyWith(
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
                  duration: reduced ? Duration.zero : AppMotion.standard,
                  reverseDuration: reduced ? Duration.zero : AppMotion.exit,
                  curve: AppMotion.curve,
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
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([animation, secondaryAnimation]),
    child: child,
    builder: (context, child) {
      final entering = AppMotion.curve.transform(animation.value.clamp(0, 1));
      final leaving = AppMotion.curve.transform(
        secondaryAnimation.value.clamp(0, 1),
      );
      final throughIn = const Interval(
        .3,
        1,
        curve: AppMotion.curve,
      ).transform(animation.value.clamp(0, 1));
      final throughOut = const Interval(
        0,
        .3,
        curve: Curves.easeOut,
      ).transform(secondaryAnimation.value.clamp(0, 1));
      final (offset, scale, opacity) = switch (style) {
        PageMotionStyle.platform ||
        PageMotionStyle.fade => (Offset.zero, 1.0, entering),
        PageMotionStyle.slide => (
          Offset(.06 * (1 - entering) * horizontalDirection, 0),
          1.0,
          entering,
        ),
        PageMotionStyle.zoom => (Offset.zero, .94 + .06 * entering, entering),
        PageMotionStyle.lift => (
          Offset(0, .08 * (1 - entering)),
          1.0,
          entering,
        ),
        PageMotionStyle.push => (
          Offset((1 - entering - .25 * leaving) * horizontalDirection, 0),
          1.0,
          1.0,
        ),
        PageMotionStyle.fadeThrough => (
          Offset.zero,
          .96 + .04 * throughIn,
          throughIn * (1 - throughOut),
        ),
      };
      return FractionalTranslation(
        translation: offset,
        child: Transform.scale(
          scale: scale,
          child: Opacity(opacity: opacity, child: child),
        ),
      );
    },
  );
}

/// 页面风格统一作用于普通路由和详情栏内的 MaterialPageRoute。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder({
    required this.platformBuilder,
    required this.style,
    required this.reduced,
  });

  final PageTransitionsBuilder platformBuilder;
  final PageMotionStyle style;
  final bool reduced;

  @override
  Duration get transitionDuration => reduced
      ? Duration.zero
      : style == PageMotionStyle.platform
      ? platformBuilder.transitionDuration
      : AppMotion.navigation;

  @override
  Duration get reverseTransitionDuration => reduced
      ? Duration.zero
      : style == PageMotionStyle.platform
      ? platformBuilder.reverseTransitionDuration
      : AppMotion.exit;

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
