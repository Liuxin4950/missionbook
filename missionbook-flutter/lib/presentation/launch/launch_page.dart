import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'book_landscape.dart';

/// 真实等待、可提前进入的封面与工作区重试共用同一画面。
class LaunchPage extends StatelessWidget {
  const LaunchPage({
    super.key,
    this.onContinue,
    this.onRetry,
    this.message,
    this.loading = false,
  });

  final VoidCallback? onContinue;
  final VoidCallback? onRetry;
  final String? message;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final short =
                box.maxHeight < 500 ||
                MediaQuery.textScalerOf(context).scale(1) >= 1.6;
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    fit: FlexFit.loose,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.spaceXxl,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 540,
                            height: math.min(
                              356,
                              box.maxHeight * (short ? .3 : .36),
                            ),
                            child: const BookLandscape(unfold: true),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              'MissionBook',
                              style: AppTypography.brandTitle.copyWith(
                                color: colors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: AppMetrics.spaceSm),
                          Text(
                            message ?? '让方向，成为今天的行动。',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(
                                  color: colors.textSecondary,
                                  letterSpacing: 1.1,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    height: short ? AppMetrics.spaceMd : AppMetrics.space3Xl,
                  ),
                  if (loading)
                    const SizedBox(
                      height: AppMetrics.actionMinHeight,
                      child: Center(child: BookLoader()),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppMetrics.spaceXxl,
                      ),
                      child: SizedBox(
                        width: AppMetrics.guideActionMaxWidth,
                        child: FilledButton.icon(
                          style: AppTheme.primaryActionStyle(
                            context,
                            minWidth: 0,
                          ),
                          key: const Key('launch-continue'),
                          onPressed: onRetry ?? onContinue,
                          label: Text(onRetry == null ? '进入' : '重试'),
                          icon: Icon(
                            onRetry == null
                                ? Icons.arrow_forward_rounded
                                : Icons.refresh_rounded,
                            size: AppMetrics.iconSm,
                          ),
                          iconAlignment: IconAlignment.end,
                        ),
                      ),
                    ),
                  SizedBox(
                    height: short ? AppMetrics.spaceSm : box.maxHeight * .07,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 只有在等待真实异步任务时才翻页，减少动效时保留静态书本和读屏提示。
class BookLoader extends StatefulWidget {
  const BookLoader({super.key, this.label = '正在加载'});
  final String label;

  @override
  State<BookLoader> createState() => _BookLoaderState();
}

class _BookLoaderState extends State<BookLoader>
    with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = AppMotion.resolve(context, AppMotion.bookOpening);
    if (duration == Duration.zero) {
      _turn.value = 0;
    } else if (!_turn.isAnimating || _turn.duration != duration) {
      _turn.duration = duration;
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: RepaintBoundary(
      child: CustomPaint(
        size: const Size(42, 32),
        painter: _TurningPage(context.appColors, _turn),
      ),
    ),
  );
}

class _TurningPage extends CustomPainter {
  _TurningPage(this.colors, this.turn) : super(repaint: turn);
  final AppColors colors;
  final Animation<double> turn;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 42, size.height / 32);
    final pen = Paint()
      ..color = colors.primary
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(21, 29)
        ..quadraticBezierTo(14, 24, 2, 24)
        ..lineTo(2, 7)
        ..quadraticBezierTo(14, 7, 21, 12)
        ..quadraticBezierTo(28, 7, 40, 7)
        ..lineTo(40, 24)
        ..quadraticBezierTo(28, 24, 21, 29)
        ..lineTo(21, 12),
      pen,
    );
    final angle = math.pi * Curves.easeInOut.transform(turn.value);
    final x = 21 + 17 * math.cos(angle);
    final y = 7 - 6 * math.sin(angle);
    canvas.drawPath(
      Path()
        ..moveTo(21, 12)
        ..quadraticBezierTo(22, y, x, y)
        ..lineTo(x, y + 17)
        ..quadraticBezierTo(22, y + 17, 21, 29)
        ..close(),
      Paint()..color = colors.bookSun,
    );
  }

  @override
  bool shouldRepaint(_TurningPage old) =>
      old.colors != colors || old.turn != turn;
}
