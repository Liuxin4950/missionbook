import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../widgets/app_common_widgets.dart';

class EmptySchedule extends StatelessWidget {
  const EmptySchedule({super.key, this.illustrate = false, this.onCreate});

  final bool illustrate;
  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) => AppEmptyState(
    title: '这一天还没有固定任务',
    asset: illustrate ? 'assets/illustrations/day-plan.png' : null,
    illustrationKey: illustrate
        ? const Key('today-empty-illustration')
        : null,
    illustrationGap: AppMetrics.spaceSm,
    actions: onCreate == null
        ? null
        : FilledButton.icon(
            onPressed: onCreate,
            icon: const Icon(Icons.add_rounded),
            label: const Text('添加固定任务'),
          ),
  );
}
