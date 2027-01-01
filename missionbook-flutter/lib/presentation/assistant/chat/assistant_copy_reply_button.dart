import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_tokens.dart';
import '../../widgets/app_notice.dart';

class AssistantCopyReplyButton extends StatelessWidget {
  const AssistantCopyReplyButton({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '复制回复',
    icon: const Icon(Icons.copy_rounded, size: AppMetrics.iconMd),
    onPressed: () async {
      var feedback = '已复制回复';
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } catch (_) {
        feedback = '复制失败，请重试';
      }
      if (!context.mounted) {
        return;
      }
      showAppNotice(context, feedback);
    },
  );
}
