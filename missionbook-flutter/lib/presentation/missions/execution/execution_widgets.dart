import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_sheets.dart';
import '../shared/mission_execution_display.dart';

/// 暂停前可选填原因；取消返回 null，留空确认返回空字符串。
class ExecutionPauseDialog extends StatefulWidget {
  const ExecutionPauseDialog({super.key});

  static Future<String?> show(BuildContext context) => showAppDialog<String>(
    context: context,
    builder: (_) => const ExecutionPauseDialog(),
  );

  @override
  State<ExecutionPauseDialog> createState() => _ExecutionPauseDialogState();
}

class _ExecutionPauseDialogState extends State<ExecutionPauseDialog> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: context.appColors.card,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.all(AppMetrics.dialogHorizontalPadding),
    constraints: const BoxConstraints(maxWidth: AppMetrics.dialogCompactMaxWidth),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppMetrics.radiusXl),
      side: BorderSide(color: context.appColors.hairline),
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppMetrics.dialogHorizontalPadding,
        AppMetrics.dialogTopPadding,
        AppMetrics.dialogHorizontalPadding,
        AppMetrics.dialogBottomPadding,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('暂停任务', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppMetrics.dialogTitleGap),
          const Text('需要记录暂停原因吗？可选填，确认后暂停计时。'),
          const SizedBox(height: AppMetrics.dialogSectionGap),
          TextField(
            key: const Key('pause-reason'),
            controller: _reason,
            minLines: 2,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '暂停原因（选填）'),
          ),
          const SizedBox(height: AppMetrics.dialogActionsGap),
          MissionActionPair(
            primary: OutlinedButton(
              key: const Key('pause-cancel'),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('继续专注', textAlign: TextAlign.center),
            ),
            secondary: FilledButton(
              key: const Key('pause-confirm'),
              onPressed: () => Navigator.of(context).pop(_reason.text.trim()),
              child: const Text('确认暂停', textAlign: TextAlign.center),
            ),
          ),
        ],
      ),
    ),
  );
}

class MissionActionPair extends StatelessWidget {
  const MissionActionPair({
    super.key,
    required this.primary,
    required this.secondary,
  });
  final Widget primary;
  final Widget secondary;
  @override
  Widget build(BuildContext context) {
    final filledStyle = AppTheme.primaryActionStyle(context, minWidth: 0);
    final outlinedStyle = OutlinedButton.styleFrom(
      minimumSize: const Size(0, AppMetrics.actionMinHeight),
      textStyle: Theme.of(context).textTheme.labelLarge,
      iconSize: AppMetrics.iconMd,
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppMetrics.radiusMd)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceMd,
      ),
    );
    return FilledButtonTheme(
      data: FilledButtonThemeData(
        style: filledStyle.merge(FilledButtonTheme.of(context).style),
      ),
      child: OutlinedButtonTheme(
        data: OutlinedButtonThemeData(
          style: outlinedStyle.merge(OutlinedButtonTheme.of(context).style),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
            if (box.maxWidth < 300 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  primary,
                  const SizedBox(height: AppMetrics.spaceSm),
                  secondary,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: primary),
                const SizedBox(width: AppMetrics.spaceMd),
                Expanded(child: secondary),
              ],
            );
          },
        ),
      ),
    );
  }
}

class ExecutionFocusRing extends StatelessWidget {
  const ExecutionFocusRing({
    super.key,
    required this.focus,
    required this.budgetMinutes,
    this.paused = false,
  });
  final Duration focus;
  final int budgetMinutes;
  final bool paused; // 使用已保存的阶段显示暂停，不从计时进度猜测状态。
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final size = math.min(box.maxWidth, 300.0);
      final progress =
          (focus.inMilliseconds /
                  Duration(minutes: budgetMinutes).inMilliseconds)
              .clamp(0.0, 1.0);
      return Center(
        child: Semantics(
          label: '专注时长 ${executionDuration(focus)}',
          child: SizedBox(
            width: size,
            height: size,
            child: CustomPaint(
              key: const Key('execution-ring'),
              painter: _FocusPainter(
                progress,
                context.appColors.hairline,
                context.appColors.primary,
              ),
              child: Center(
                child: SizedBox(
                  width: size * .72,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        paused ? '已暂停' : '正在专注',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          focusDuration(focus),
                          key: const Key('execution-focus'),
                          style: Theme.of(context).textTheme.displaySmall
                              ?.copyWith(
                                fontFeatures: AppTypography.tabularFigures,
                              ),
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: AppMetrics.spaceXs,
                        children: [
                          Text(
                            '当前额度',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          Text(
                            '$budgetMinutes 分钟',
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _FocusPainter extends CustomPainter {
  const _FocusPainter(this.progress, this.hairline, this.primary);
  final double progress;
  final Color hairline;
  final Color primary;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2 - 8;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, paint..color = hairline);
    if (progress <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      paint..color = primary,
    );
  }

  @override
  bool shouldRepaint(_FocusPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.hairline != hairline ||
      oldDelegate.primary != primary;
}
