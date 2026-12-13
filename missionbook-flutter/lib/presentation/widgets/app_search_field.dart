import 'package:flutter/material.dart';

import '../../core/theme/app_metrics.dart';
import '../../core/theme/colors.dart';

/// 全项目统一的紧凑搜索框：侧栏、弹窗与历史页共用同一视觉比例。
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.hintText,
    this.fieldKey,
    this.controller,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.trailingAction,
  });

  final String hintText;
  final Key? fieldKey;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      style: Theme.of(context).textTheme.bodyMedium,
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: context.appColors.surfaceMuted,
        hintText: hintText,
        hintStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.appColors.textSecondary,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.spaceSm,
          vertical: 6,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          borderSide: BorderSide(
            color: colors.primary,
            width: AppMetrics.strokeFocus,
          ),
        ),
        prefixIcon: const Icon(Icons.search_rounded, size: AppMetrics.iconSm),
        prefixIconConstraints: const BoxConstraints(
          minWidth: AppMetrics.searchFieldHeight,
          minHeight: AppMetrics.searchFieldHeight,
        ),
        suffixIcon:
            trailingAction ??
            (onClear == null
                ? null
                : IconButton(
                    tooltip: '清空搜索',
                    onPressed: onClear,
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.close_rounded,
                      size: AppMetrics.iconSm,
                      color: colors.onSurfaceVariant,
                    ),
                  )),
        suffixIconConstraints: const BoxConstraints(
          minWidth: AppMetrics.searchFieldHeight,
          minHeight: AppMetrics.searchFieldHeight,
        ),
      ),
    );
  }
}
