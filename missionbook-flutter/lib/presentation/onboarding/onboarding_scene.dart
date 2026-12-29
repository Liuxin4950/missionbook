import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import '../launch/book_landscape.dart';

/// 引导中的界面示意。三个步骤保留同一张任务卡，沿操作关系平滑接续。
/// 插图没有业务按钮；实际导航与完成由 OnboardingPage 负责。
class OnboardingScene extends StatelessWidget {
  const OnboardingScene({
    super.key,
    required this.progress,
    this.expanded = false,
  });
  final double progress;

  /// 平板画布横向展开归属关系，手机保留已确认的紧凑纵向示意。
  final bool expanded;

  double _weight(int page) => (1 - (progress - page).abs()).clamp(0, 1);

  Rect _rect(Rect first, Rect second, Rect third) => progress <= 1
      ? Rect.lerp(first, second, progress)!
      : Rect.lerp(second, third, progress - 1)!;

  @override
  Widget build(BuildContext context) {
    final today = _weight(0);
    final goal = _weight(1);
    final assistant = _weight(2);
    final paper = _rect(
      expanded
          ? const Rect.fromLTWH(110, 180, 340, 142)
          : const Rect.fromLTWH(40, 185, 340, 142),
      expanded
          ? const Rect.fromLTWH(260, 224, 280, 106)
          : const Rect.fromLTWH(68, 224, 312, 106),
      expanded
          ? const Rect.fromLTWH(140, 164, 370, 166)
          : const Rect.fromLTWH(40, 166, 340, 166),
    );
    return Center(
      child: FittedBox(
        fit: BoxFit.contain,
        child: MediaQuery.withNoTextScaling(
          // 图中文字与图形共同缩放，读屏通过外层完整的示意描述读取。
          child: SizedBox(
            width: expanded ? 560 : 420,
            height: expanded ? 360 : 400,
            child: Stack(
              children: [
                Positioned.fill(child: BookLandscape(chapter: progress)),

                Positioned.fill(
                  child: CustomPaint(
                    painter: _Connections(
                      goal: goal,
                      expanded: expanded,
                      color: context.appColors.primary,
                    ),
                  ),
                ),
                _layer(
                  Rect.fromLTWH(
                    expanded ? 24 : 40,
                    66 + 12 * (1 - goal),
                    expanded ? 236 : 288,
                    66,
                  ),
                  opacity: goal,
                  child: _Sheet(
                    child: Row(
                      children: [
                        Icon(
                          Icons.flag_outlined,
                          size: 21,
                          color: context.appColors.primary,
                        ),
                        const SizedBox(width: AppMetrics.spaceMd),
                        Text(
                          '读完一本书',
                          style: Theme.of(context).textTheme.bodyLarge
                              ?.copyWith(color: context.appColors.textPrimary),
                        ),
                      ],
                    ),
                  ),
                ),
                _layer(
                  expanded
                      ? const Rect.fromLTWH(92, 152, 200, 40)
                      : const Rect.fromLTWH(77, 152, 250, 40),
                  opacity: goal,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.appColors.card,
                        borderRadius: BorderRadius.circular(
                          AppMetrics.radiusPill,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppMetrics.spaceMd,
                          vertical: AppMetrics.spaceSm,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.subdirectory_arrow_right_rounded,
                              size: AppMetrics.iconSm,
                              color: context.appColors.primary,
                            ),
                            const SizedBox(width: AppMetrics.spaceSm),
                            Text(
                              '第一章',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: context.appColors.textPrimary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _layer(
                  Rect.fromLTWH(40, 72 + 12 * (1 - assistant), 40, 40),
                  opacity: assistant,
                  child: ClipOval(
                    child: Image.asset(
                      'assets/branding/shuqi-avatar.png',
                      fit: BoxFit.cover,
                      cacheWidth: 120,
                    ),
                  ),
                ),
                _layer(
                  Rect.fromLTWH(
                    (expanded ? 230 : 143) + 12 * (1 - assistant),
                    105,
                    237,
                    42,
                  ),
                  opacity: assistant,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceLg,
                    ),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: context.appColors.primarySoft,
                      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                    ),
                    child: Text(
                      '想每天读一会儿书',
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: context.appColors.textPrimary,
                      ),
                    ),
                  ),
                ),
                // 页面切换时这张纸保持同一个 Element，位置和尺寸连续插值。
                Positioned.fromRect(
                  key: const Key('onboarding-shared-paper'),
                  rect: paper,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: AppMotion.resolve(context, AppMotion.entrance),
                    curve: AppMotion.curveOf(context),
                    builder: (context, value, child) => Opacity(
                      opacity: value,
                      child: Transform.translate(
                        offset: Offset(0, (1 - value) * 54),
                        child: child,
                      ),
                    ),
                    child: _Sheet(
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          _content(
                            today,
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const _TaskRow(),
                                const SizedBox(height: AppMetrics.spaceXl),
                                Divider(
                                  height: 1,
                                  color: context.appColors.hairline,
                                ),
                                const SizedBox(height: AppMetrics.spaceMd),
                                Text(
                                  '今天 · 留一点时间，专注眼前',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: context.appColors.textSecondary,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          _content(goal, const _TaskRow(), height: 52),
                          _content(
                            assistant,
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '从今天的 20 分钟开始',
                                  style: Theme.of(context).textTheme.bodyLarge
                                      ?.copyWith(
                                        color: context.appColors.textPrimary,
                                      ),
                                ),
                                const SizedBox(height: 18),
                                const _TaskRow(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _layer(Rect rect, {required double opacity, required Widget child}) =>
      Positioned.fromRect(
        rect: rect,
        child: Opacity(opacity: opacity, child: child),
      );

  Widget _content(double weight, Widget child, {double height = 100}) =>
      Opacity(
        opacity: (weight * 2 - 1).clamp(0, 1),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: SizedBox(width: 300, height: height, child: child),
        ),
      );
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.appColors.card,
      boxShadow: [
        BoxShadow(
          color: context.appColors.shadow.withValues(alpha: .09),
          blurRadius: AppMetrics.shadowBlur,
          offset: const Offset(0, 8),
        ),
      ],
      borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      border: Border.all(color: context.appColors.hairline),
    ),
    child: Padding(padding: const EdgeInsets.all(AppMetrics.spaceXl), child: child),
  );
}

class _TaskRow extends StatelessWidget {
  const _TaskRow();

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 3,
        height: 32,
        decoration: BoxDecoration(
          color: context.appColors.primary,
          borderRadius: BorderRadius.circular(AppMetrics.radiusXxs),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '阅读',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: context.appColors.textPrimary,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceXs),
            Text(
              '20 分钟',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
      Icon(
        Icons.play_circle_outline_rounded,
        color: context.appColors.primary,
        size: AppMetrics.iconDisplay,
      ),
    ],
  );
}

class _Connections extends CustomPainter {
  const _Connections({
    required this.goal,
    required this.expanded,
    required this.color,
  });
  final double goal;
  final bool expanded;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = expanded
        ? (Path()
            ..moveTo(56, 132)
            ..lineTo(56, 194)
            ..quadraticBezierTo(56, 212, 76, 212)
            ..lineTo(240, 212)
            ..quadraticBezierTo(260, 212, 260, 224))
        : (Path()
            ..moveTo(56, 132)
            ..lineTo(56, 202)
            ..quadraticBezierTo(56, 212, 68, 212)
            ..lineTo(86, 212)
            ..quadraticBezierTo(96, 212, 96, 224));
    final metric = path.computeMetrics().first;
    canvas.drawPath(
      metric.extractPath(0, metric.length * goal),
      Paint()
        ..color = color.withValues(alpha: .3 * goal)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_Connections oldDelegate) =>
      goal != oldDelegate.goal ||
      expanded != oldDelegate.expanded ||
      color != oldDelegate.color;
}
