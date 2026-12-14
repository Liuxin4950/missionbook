import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../domain/entities/app_usage.dart';

String usageDuration(int seconds) {
  final minutes = seconds ~/ 60;
  final hours = minutes ~/ 60;
  return hours > 0 ? '$hours 小时 ${minutes % 60} 分钟' : '$minutes 分钟';
}

/// 亮屏和应用共用纵轴。遇到本地时钟回拨，同一小时可能超过 3600 秒。
class UsageChart extends StatelessWidget {
  const UsageChart(this.result, {super.key, required this.height});

  final AppUsageResult result;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screen = result.screenOnByHour ?? const <int>[];
    final apps = result.items;
    final maximum = apps.fold(
      screen.fold(3600, math.max),
      (n, item) => math.max(n, item.seconds),
    );
    Widget bar(int seconds, Color color) => Container(
      height: seconds == 0 ? 0 : math.max(2, height * seconds / maximum),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppMetrics.radiusXxs),
      ),
    );
    final primary = theme.colorScheme.primary;
    return Semantics(
      label: '24 小时应用使用分布',
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var hour = 0; hour < 24; hour++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Stack(
                        alignment: Alignment.bottomCenter,
                        children: [
                          if (hour < screen.length)
                            bar(screen[hour], primary.withValues(alpha: .18)),
                          if (hour < apps.length)
                            bar(apps[hour].seconds, primary),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          LayoutBuilder(
            builder: (context, box) {
              final labels = box.maxWidth < 360
                  ? const [0, 12, 23]
                  : const [0, 6, 12, 18, 23];
              return Row(
                children: [
                  for (final hour in labels)
                    Expanded(
                      child: Align(
                        alignment: hour == 0
                            ? Alignment.centerLeft
                            : hour == 23
                            ? Alignment.centerRight
                            : Alignment.center,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '${hour.toString().padLeft(2, '0')}:00',
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
