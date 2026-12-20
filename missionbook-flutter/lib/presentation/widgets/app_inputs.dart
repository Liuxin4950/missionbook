import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'app_common_widgets.dart';

/// 目标与节点表单沿用任务表单的外置标签、输入字号和柔和底色。
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    this.readOnly = false,
    this.minLines = 1,
    this.maxLines = 3,
    this.autofocus = false,
    this.textInputAction,
    this.validator,
    this.inputFormatters,
    this.onChanged,
  });
  final String label;
  final String hint;
  final TextEditingController controller;
  final bool readOnly;
  final int minLines;
  final int maxLines;
  final bool autofocus;
  final TextInputAction? textInputAction;
  final FormFieldValidator<String>? validator;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(child: Text(label, style: theme.textTheme.titleSmall)),
        const SizedBox(height: AppMetrics.spaceSm),
        Semantics(
          label: label,
          child: TextFormField(
            controller: controller,
            readOnly: readOnly,
            minLines: minLines,
            maxLines: maxLines,
            autofocus: autofocus,
            textInputAction: textInputAction,
            validator: validator,
            inputFormatters: inputFormatters,
            onChanged: onChanged,
            style: theme.textTheme.bodyLarge,
            decoration: InputDecoration(hintText: hint),
          ),
        ),
      ],
    );
  }
}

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

/// 共用表单下拉样式；沿用系统菜单的键盘导航、滚动、选择及返回行为。
class AppDropdownFormField<T> extends StatelessWidget {
  const AppDropdownFormField({
    super.key,
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.decoration,
    this.style,
    this.isExpanded = true,
  });

  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final T? initialValue;
  final InputDecoration? decoration;
  final TextStyle? style;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      // 选项自己呈现内缩圆角反馈，避免默认整行方形焦点底与其重叠。
      data: theme.copyWith(
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: DropdownButtonFormField<T>(
        initialValue: initialValue,
        onChanged: onChanged,
        decoration: decoration,
        style: style ?? theme.textTheme.bodyLarge,
        isExpanded: isExpanded,
        dropdownColor: context.appColors.card,
        elevation: 2,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
        menuMaxHeight: 360,
        // 允许大字和长选项自然增高，菜单超出可用高度后滚动。
        itemHeight: null,
        icon: const Icon(Icons.keyboard_arrow_down_rounded),
        selectedItemBuilder: (_) => [for (final item in items) item.child],
        items: [
          for (final item in items)
            DropdownMenuItem<T>(
              value: item.value,
              enabled: item.enabled,
              onTap: item.onTap,
              child: AppSelectionOption(
                selected: item.value == initialValue,
                enabled: item.enabled,
                child: item.child,
              ),
            ),
        ],
      ),
    );
  }
}

/// 等分可用宽度的分类栏。标签允许换行，不把最后一项藏到横向滚动区。
class AppSegmentedControl<T> extends StatelessWidget {
  const AppSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.optionKey,
    this.pill = false,
    this.icons,
  });
  final Map<T, String> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final Key Function(T)? optionKey;

  /// 胶囊形态：与助手侧栏「规划 / 开发」切换共用同一套轨道、选中块和字重。
  final bool pill;

  /// 胶囊形态下的选项图标；宽度不足时自动隐藏，仅保留文字。
  final Map<T, IconData>? icons;
  @override
  Widget build(BuildContext context) {
    if (pill) return _buildPill(context);
    final theme = Theme.of(context);
    const itemRadius = AppMetrics.radiusMd;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppMetrics.radiusLg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppMetrics.spaceXs),
        child: Stack(
          children: [
            if (options.keys.contains(selected))
              Positioned.fill(
                child: AnimatedAlign(
                  key: ValueKey(MediaQuery.disableAnimationsOf(context)),
                  alignment: Alignment(
                    options.length <= 1
                        ? 0
                        : -1 +
                              2 *
                                  options.keys.toList().indexOf(selected) /
                                  (options.length - 1),
                    0,
                  ),
                  duration: AppMotion.resolve(context, AppMotion.standard),
                  curve: AppMotion.curve,
                  child: FractionallySizedBox(
                    widthFactor: 1 / options.length,
                    child: DecoratedBox(
                      key: const Key('segmented-selection-surface'),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(itemRadius),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            Row(
              children: [
                for (final entry in options.entries)
                  Expanded(
                    child: Semantics(
                      selected: selected == entry.key,
                      child: TextButton(
                        key: optionKey?.call(entry.key),
                        onPressed: () => onSelected(entry.key),
                        style:
                            TextButton.styleFrom(
                              foregroundColor: selected == entry.key
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                              backgroundColor: Colors.transparent,
                              minimumSize: const Size(
                                0,
                                AppMetrics.touchTargetMin,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppMetrics.spaceSm,
                                vertical: AppMetrics.spaceSm,
                              ),
                              textStyle: theme.textTheme.labelMedium,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  itemRadius,
                                ),
                              ),
                            ).copyWith(
                              animationDuration: AppMotion.resolve(
                                context,
                                AppMotion.quick,
                              ),
                            ),
                        child: Text(entry.value, textAlign: TextAlign.center),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPill(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final appColors = context.appColors;
    final scaler = MediaQuery.textScalerOf(context);
    const inset = AppMetrics.spaceXs;
    const verticalInset = 7.0;
    final hoveredLabel = Color.alphaBlend(
      colors.onSurface.withValues(alpha: .4),
      colors.onSurfaceVariant,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final icons = this.icons;
        final showIcons =
            icons != null && box.maxWidth >= 62 + 2 * scaler.scale(32);
        final keys = options.keys.toList();
        Widget option(T value, String label) {
          final selected = value == this.selected;
          final icon = icons?[value];
          return Expanded(
            child: Semantics(
              selected: selected,
              inMutuallyExclusiveGroup: true,
              child: AppPillButton(
                key: optionKey?.call(value),
                onPressed: () => onSelected(value),
                foreground: selected
                    ? appColors.primary
                    : colors.onSurfaceVariant,
                highlightForeground: selected
                    ? appColors.primary
                    : hoveredLabel,
                textStyle: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                hitPadding: const EdgeInsets.symmetric(
                  horizontal: inset,
                  vertical: verticalInset,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 30),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (showIcons && icon != null) ...[
                        Icon(icon, size: AppMetrics.iconMd),
                        const SizedBox(width: AppMetrics.spaceXs),
                      ],
                      Flexible(child: Text(label, textAlign: TextAlign.center)),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        final selectedIndex = keys.indexOf(selected);
        return Stack(
          children: [
            Positioned.fill(
              top: inset,
              bottom: inset,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: appColors.surfaceMuted,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
            if (selectedIndex >= 0)
              Positioned.fill(
                top: verticalInset,
                bottom: verticalInset,
                child: AnimatedAlign(
                  key: ValueKey(MediaQuery.disableAnimationsOf(context)),
                  alignment: Alignment(
                    keys.length <= 1
                        ? 0
                        : -1 + 2 * selectedIndex / (keys.length - 1),
                    0,
                  ),
                  duration: AppMotion.resolve(context, AppMotion.quick),
                  curve: AppMotion.curve,
                  child: FractionallySizedBox(
                    widthFactor: 1 / keys.length,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: inset),
                      child: DecoratedBox(
                        key: const Key('segmented-selection-surface'),
                        decoration: ShapeDecoration(
                          color: appColors.card,
                          shape: StadiumBorder(
                            side: BorderSide(color: appColors.hairline),
                          ),
                          shadows: [
                            BoxShadow(
                              color: appColors.shadow.withValues(alpha: .08),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            Row(
              children: [
                for (final entry in options.entries)
                  option(entry.key, entry.value),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// 将鼠标和键盘反馈限制在选项圆角内，勾选同时表达当前值。
class AppSelectionOption extends StatelessWidget {
  const AppSelectionOption({
    super.key,
    required this.selected,
    required this.enabled,
    required this.child,
  });

  final bool selected;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AppInteractiveSurface(
      selected: selected,
      enabled: enabled,
      child: Row(
        children: [
          Expanded(
            child: DefaultTextStyle.merge(
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: !enabled
                    ? context.appColors.onDisabled
                    : selected
                    ? context.appColors.primary
                    : context.appColors.textPrimary,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
              child: child,
            ),
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          SizedBox(
            width: AppMetrics.iconSm,
            child: selected
                ? Icon(
                    Icons.check_rounded,
                    size: AppMetrics.iconSm,
                    color: context.appColors.primary,
                  )
                : null,
          ),
        ],
      ),
    );
  }
}
