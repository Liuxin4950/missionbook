import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/layout/ui_scale_scope.dart';
import '../../core/theme/app_tokens.dart';

/// 可见内容在失去输入焦点时也继续刷新，真正隐藏或挂起后才停止。
bool isAppVisible(AppLifecycleState? state) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    state == AppLifecycleState.inactive;

/// 仅在应用和所在页面可见时走时。父级重建不重置下一次刷新。
abstract class VisibleClockState<T extends StatefulWidget> extends State<T>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _enabled = false;
  bool _foreground = true;
  bool get appVisible => _foreground;

  Duration get interval;
  bool get ticking => true;
  bool get needsTick => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = isAppVisible(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = TickerMode.valuesOf(context).enabled;
    syncClock();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    syncClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = isAppVisible(state);
    syncClock();
    if (_foreground && _enabled && ticking) setState(() {});
  }

  void syncClock() {
    if (!_foreground || !_enabled || !ticking) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(interval, (_) {
      if (needsTick) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

/// 分区标题统一提供读屏标题语义；设置页可选择更轻的标签层级。
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader(this.title, {super.key, this.subtle = false});

  final String title;
  final bool subtle; // 设置分组用轻标签，正文区块仍使用 titleMedium。

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      header: true,
      child: Text(
        title,
        style: subtle
            ? theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              )
            : theme.textTheme.titleMedium,
      ),
    );
  }
}

/// 内容分区的公共表面。仅当整个表面都能执行主操作时使用 [AppSectionCard.action]。
/// 卡片内的按钮、菜单和独立行仍管理各自的交互。
class AppSectionCard extends StatelessWidget {
  const AppSectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceXl,
      vertical: AppMetrics.spaceMd,
    ),
    this.paperBackground = false,
    this.showSurface = true,
    this.shape,
  }) : onTap = null;

  const AppSectionCard.action({
    super.key,
    required this.child,
    required this.onTap,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppMetrics.spaceXl,
      vertical: AppMetrics.spaceMd,
    ),
    this.shape,
  }) : paperBackground = false,
       showSurface = true;

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool paperBackground; // 仅引导和摘要区使用纸纹，正文表单保持白底。
  final bool showSurface;
  final OutlinedBorder? shape;
  final VoidCallback? onTap;

  static const paperTexture = DecorationImage(
    image: ResizeImage(
      AssetImage('assets/illustrations/paper-leaf-background.png'),
      width: 1024,
    ),
    fit: BoxFit.cover,
    alignment: Alignment.centerRight,
    opacity: .2, // 浅纸纹上仍保持次级正文的对比度。
  );
  @override
  Widget build(BuildContext context) {
    if (!showSurface) return child;
    final factor = UiScaleScope.factorOf(context);
    final content = Padding(padding: padding * factor, child: child);
    final theme = Theme.of(context);
    final action = onTap;
    return Card(
      shape: shape,
      semanticContainer: false,
      child: action != null
          ? Semantics(
              button: true,
              child: InkWell(onTap: action, child: content),
            )
          : paperBackground && theme.brightness == Brightness.light
          ? Ink(
              decoration: const BoxDecoration(image: paperTexture),
              child: content,
            )
          : content,
    );
  }
}

/// 减少动效时直接布局，切换策略时用同一子树保留输入和组件状态。
class AppAnimatedSize extends StatefulWidget {
  const AppAnimatedSize({
    super.key,
    required this.child,
    this.duration = AppMotion.standard,
    this.alignment = Alignment.topCenter,
    this.curve,
  });
  final Widget child;
  final Duration duration;
  final AlignmentGeometry alignment;
  final Curve? curve;

  @override
  State<AppAnimatedSize> createState() => _AppAnimatedSizeState();
}

class _AppAnimatedSizeState extends State<AppAnimatedSize> {
  final _content = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final child = KeyedSubtree(key: _content, child: widget.child);
    final duration = AppMotion.resolve(context, widget.duration);
    if (duration == Duration.zero) return child;
    return AnimatedSize(
      duration: duration,
      alignment: widget.alignment,
      curve: widget.curve ?? AppMotion.curveOf(context),
      child: child,
    );
  }
}

/// 页面外壳的呈现宽度：并排右栏保留各页阅读/表单限宽，其余情况铺满工作区。
///
/// 由右栏宿主提供；没有右栏外壳的独立页面（测试、单独预览）不提供该作用域，
/// 继续使用页面自己的限宽。
class PageSurfaceScope extends InheritedWidget {
  const PageSurfaceScope({
    super.key,
    required this.fullWidth,
    required super.child,
  });

  /// 页面是否占据整个窗口或整个工作区（全屏子页、窄窗接管）。
  final bool fullWidth;

  static bool fullWidthOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PageSurfaceScope>()
          ?.fullWidth ??
      false;

  @override
  bool updateShouldNotify(PageSurfaceScope oldWidget) =>
      oldWidget.fullWidth != fullWidth;
}

/// 页面正文、顶栏与底栏共用的限宽解析。
///
/// 全屏/整窗模式（`PageSurfaceScope.fullWidth == true`）统一铺满可用宽度；
/// 并排右栏或无宿主作用域的独立预览保留页面传入的 `preferred` 限宽。
double pageContentMaxWidth(BuildContext context, double preferred) {
  if (!preferred.isFinite) return preferred;
  return PageSurfaceScope.fullWidthOf(context)
      ? AppLayout.dashboardMaxWidth
      : preferred;
}

/// 二级页面正文共用的外框：与 [AppTopBar] 和 [PageFooterBar] 共享同一套宽度规则。
///
/// 全屏/整窗模式自动铺满工作区；并排右栏按 [maxWidth] 限宽居中。
class PageContentFrame extends StatelessWidget {
  const PageContentFrame({
    super.key,
    required this.child,
    this.maxWidth = AppLayout.maxPageWidth,
    this.alignment = Alignment.topCenter,
    this.safeAreaBottom = true,
  });

  final Widget child;
  final double maxWidth;
  final AlignmentGeometry alignment;
  final bool safeAreaBottom;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      bottom: safeAreaBottom,
      child: Align(
        alignment: alignment,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(context, maxWidth),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 主操作固定在滚动区外：统一左右边距、限宽居中、主按钮占满可用宽。
/// 页面底部与宽屏右栏共用同一形态；键盘避让由调用方按所在容器处理
/// （表单页需要跟随键盘时把避让高度算进 bottomPadding）。
class PageFooterBar extends StatelessWidget {
  const PageFooterBar({
    super.key,
    required this.child,
    this.topPadding = AppMetrics.spaceSm,
    this.bottomPadding = AppMetrics.spaceLg,
    this.maxContentWidth = AppLayout.maxPageWidth,
  });

  /// 页面传入的主操作区（单按钮、双按钮行或按钮+提示列）。
  final Widget child;

  // 上下留白可按容器微调；默认值与既有页面 footer 一致。
  final double topPadding;
  final double bottomPadding;
  final double maxContentWidth;

  @override
  Widget build(BuildContext context) {
    return Center(
      // 高度按内容收缩：footer 既可放在 Column 末尾，也可放进底部操作条。
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: pageContentMaxWidth(context, maxContentWidth),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            AppLayout.horizontalPadding(context),
            topPadding,
            AppLayout.horizontalPadding(context),
            bottomPadding,
          ),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }
}

/// 主页面共用说明与操作位置；导航已标明页面时可隐藏重复标题。
class AppPageHeader extends StatelessWidget {
  const AppPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.action,
    this.showTitle = true,
  });

  final String title;
  final Widget? subtitle;
  final Widget? action;
  final bool showTitle; // 主导航已标明页面时，使用说明与操作组成紧凑工具栏。

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppMetrics.touchTargetMin),
        child: Row(
          children: [
            Expanded(
              child: !showTitle
                  ? subtitle ?? const SizedBox.shrink()
                  : Semantics(
                      container: true,
                      header: true,
                      child: Text(
                        title,
                        key: ValueKey('page-heading-$title'),
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
            ),
            if (action != null) ...[
              const SizedBox(width: AppMetrics.spaceMd),
              IconButtonTheme(
                data: IconButtonThemeData(
                  style: IconButton.styleFrom(
                    fixedSize: const Size(
                      AppMetrics.touchTargetMin,
                      AppMetrics.touchTargetMin,
                    ),
                    shape: const CircleBorder(),
                  ),
                ),
                child: action!,
              ),
            ],
          ],
        ),
      ),
      // 有标题时，说明另起一行；紧凑工具栏中说明与操作共用一行。
      if (showTitle && subtitle != null)
        ConstrainedBox(
          key: ValueKey('page-subtitle-$title'),
          constraints: const BoxConstraints(
            minHeight: AppMetrics.touchTargetMin,
          ),
          child: Align(alignment: Alignment.centerLeft, child: subtitle),
        ),
    ],
  );
}
