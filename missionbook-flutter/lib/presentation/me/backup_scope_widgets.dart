import 'package:flutter/material.dart';

import '../../core/layout/app_layout.dart';
import '../../core/theme/app_tokens.dart';
import '../widgets/app_chrome.dart';
import '../widgets/app_settings_widgets.dart';
import '../widgets/app_top_bar.dart';

/// 导出、会话细化与恢复共用宽度、滚动区域和固定确认栏。
class ScopePage extends StatelessWidget {
  const ScopePage({
    super.key,
    required this.title,
    required this.confirmKey,
    required this.confirmLabel,
    required this.onConfirm,
    required this.children,
  });
  final String title;
  final Key confirmKey;
  final String confirmLabel;
  final VoidCallback? onConfirm;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(
      title: title,
      maxContentWidth: AppLayout.settingsFormMaxWidth,
    ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: pageContentMaxWidth(
                    context,
                    AppLayout.settingsFormMaxWidth,
                  ),
                ),
                child: ListView.separated(
                  padding: AppLayout.pagePadding(context),
                  itemCount: children.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppMetrics.spaceLg),
                  itemBuilder: (_, index) => children[index],
                ),
              ),
            ),
          ),
          PageFooterBar(
            maxContentWidth: AppLayout.settingsFormMaxWidth,
            child: AppSettingsFooterAction(
              child: FilledButton(
                key: confirmKey,
                onPressed: onConfirm,
                child: Text(confirmLabel),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget scopeCard(
  String title,
  List<Widget> children, {
  Key? key,
  Widget? action,
}) => AppSectionCard(
  key: key,
  padding: const EdgeInsets.symmetric(
    horizontal: AppMetrics.spaceSm,
    vertical: AppMetrics.spaceLg,
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.rowHorizontalInset,
        ),
        child: action == null
            ? AppSectionHeader(title)
            : Row(
                children: [
                  Expanded(child: AppSectionHeader(title)),
                  action,
                ],
              ),
      ),
      const SizedBox(height: AppMetrics.spaceSm),
      for (final child in children)
        if (child is ListTile ||
            child is CheckboxListTile ||
            child is SwitchListTile)
          child
        else
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.rowHorizontalInset,
            ),
            child: child,
          ),
    ],
  ),
);

void setSelected<T>(Set<T> selection, T item, bool? selected) {
  if (selected == true) {
    selection.add(item);
  } else {
    selection.remove(item);
  }
}
