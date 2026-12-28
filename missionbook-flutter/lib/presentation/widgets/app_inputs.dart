import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';
import 'app_common_widgets.dart';
import 'app_help_label.dart';

/// 表单字段共用的外置标签容器：统一字号、必填星号、问号说明与无障碍标签。
class AppLabeledField extends StatelessWidget {
  const AppLabeledField({
    super.key,
    required this.label,
    required this.child,
    this.isRequired = false,
    this.help,
    this.fieldSemantics = true,
  });

  final String label;
  final Widget child;
  final bool isRequired;
  final String? help;
  final bool fieldSemantics;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final caption = isRequired ? '$label *' : label;
    final trimmedHelp = help?.trim();
    final header = trimmedHelp != null && trimmedHelp.isNotEmpty
        ? AppHelpLabel(
            label: caption,
            message: trimmedHelp,
            style: text.titleSmall,
          )
        : Text(caption, style: text.titleSmall);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(child: header),
        const SizedBox(height: AppMetrics.spaceSm),
        if (fieldSemantics) Semantics(label: label, child: child) else child,
      ],
    );
  }
}

/// 统一表单输入框：完全继承 [AppTheme.inputDecorationTheme]，
/// 支持外置标签、内联标签、密码显隐、前后缀图标与紧凑密度。
class AppTextField extends StatefulWidget {
  const AppTextField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    this.fieldKey,
    this.inlineLabel = false,
    this.isRequired = false,
    this.help,
    this.helperText,
    this.errorText,
    this.prefixIcon,
    this.suffixIcon,
    this.suffixText,
    this.focusNode,
    this.enabled = true,
    this.readOnly = false,
    this.obscureText = false,
    this.obscureToggle = false,
    this.minLines = 1,
    this.maxLines = 3,
    this.maxLength,
    this.expands = false,
    this.textAlignVertical,
    this.autofocus = false,
    this.dense = false,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.validator,
    this.inputFormatters,
    this.style,
    this.onChanged,
    this.onSubmitted,
  });

  final String label;
  final String hint;
  final TextEditingController controller;
  final Key? fieldKey;
  final bool inlineLabel;
  final bool isRequired;
  final String? help;
  final String? helperText;
  final String? errorText;
  final Widget? prefixIcon;
  final Widget? suffixIcon;
  final String? suffixText;
  final FocusNode? focusNode;
  final bool enabled;
  final bool readOnly;
  final bool obscureText;
  final bool obscureToggle;
  final int? minLines;
  final int? maxLines;
  final int? maxLength;
  final bool expands;
  final TextAlignVertical? textAlignVertical;
  final bool autofocus;
  final bool dense;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final FormFieldValidator<String>? validator;
  final List<TextInputFormatter>? inputFormatters;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  late bool _obscured = widget.obscureText;

  @override
  void didUpdateWidget(covariant AppTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.obscureText != widget.obscureText && !widget.obscureToggle) {
      _obscured = widget.obscureText;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final suffix = widget.obscureToggle
        ? IconButton(
            tooltip: _obscured ? '显示密码' : '隐藏密码',
            onPressed: widget.enabled
                ? () => setState(() => _obscured = !_obscured)
                : null,
            icon: Icon(
              _obscured
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              size: AppMetrics.iconMd,
            ),
          )
        : widget.suffixIcon ??
              (widget.suffixText == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(right: AppMetrics.spaceMd),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          widget.suffixText!,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ));
    final field = TextFormField(
      key: widget.fieldKey,
      controller: widget.controller,
      focusNode: widget.focusNode,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      obscureText: widget.obscureToggle ? _obscured : widget.obscureText,
      minLines: widget.expands ? null : widget.minLines,
      maxLines: widget.expands
          ? null
          : ((widget.obscureToggle ? _obscured : widget.obscureText)
                ? 1
                : widget.maxLines),
      maxLength: widget.maxLength,
      expands: widget.expands,
      textAlignVertical: widget.textAlignVertical,
      autofocus: widget.autofocus,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      validator: widget.validator,
      inputFormatters: widget.inputFormatters,
      onChanged: widget.onChanged,
      onFieldSubmitted: widget.onSubmitted,
      style: widget.style ?? theme.textTheme.bodyLarge,
      decoration: InputDecoration(
        isDense: widget.dense,
        labelText: widget.inlineLabel ? widget.label : null,
        hintText: widget.hint,
        helperText: widget.helperText,
        errorText: widget.errorText,
        prefixIcon: widget.prefixIcon,
        suffixIcon: suffix,
        suffixIconConstraints: widget.suffixText != null
            ? const BoxConstraints(minWidth: 40)
            : null,
        contentPadding: widget.dense
            ? const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceMd,
                vertical: AppMetrics.spaceSm,
              )
            : null,
      ),
    );
    if (widget.inlineLabel || widget.label.isEmpty) return field;
    return AppLabeledField(
      label: widget.label,
      isRequired: widget.isRequired,
      help: widget.help,
      child: field,
    );
  }
}

/// 全项目统一的搜索框：支持紧凑（侧栏/弹窗）与常规（设置页）两种高度。
class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.hintText,
    this.fieldKey,
    this.clearKey,
    this.controller,
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.dense = true,
    this.showClear = true,
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.trailingAction,
  });

  final String hintText;
  final Key? fieldKey;
  final Key? clearKey;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final bool dense;
  final bool showClear;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
    final fieldStyle = dense ? text.bodyMedium : text.bodyLarge;

    Widget buildInput(Widget? clearButton) => TextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: enabled,
      style: fieldStyle,
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        isDense: dense,
        filled: true,
        fillColor: dense ? colors.surfaceMuted : null,
        hintText: hintText,
        hintStyle: fieldStyle?.copyWith(color: colors.textSecondary),
        contentPadding: dense
            ? const EdgeInsets.symmetric(
                horizontal: AppMetrics.spaceSm,
                vertical: AppMetrics.spaceXs + 2,
              )
            : null,
        border: dense
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                borderSide: BorderSide.none,
              )
            : null,
        enabledBorder: dense
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                borderSide: BorderSide.none,
              )
            : null,
        focusedBorder: dense
            ? OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                borderSide: BorderSide(
                  color: colors.primary,
                  width: AppMetrics.strokeFocus,
                ),
              )
            : null,
        prefixIcon: Icon(
          Icons.search_rounded,
          size: dense ? AppMetrics.iconSm : AppMetrics.iconMd,
        ),
        prefixIconConstraints: dense
            ? const BoxConstraints(
                minWidth: AppMetrics.searchFieldHeight,
                minHeight: AppMetrics.searchFieldHeight,
              )
            : null,
        suffixIcon: trailingAction ?? clearButton,
        suffixIconConstraints: dense
            ? const BoxConstraints(
                minWidth: AppMetrics.searchFieldHeight,
                minHeight: AppMetrics.searchFieldHeight,
              )
            : null,
      ),
    );

    if (trailingAction != null || !showClear) return buildInput(null);
    if (onClear != null && controller == null) {
      return buildInput(
        IconButton(
          key: clearKey,
          tooltip: '清空搜索',
          onPressed: enabled ? onClear : null,
          padding: EdgeInsets.zero,
          icon: Icon(
            Icons.close_rounded,
            size: dense ? AppMetrics.iconSm : AppMetrics.iconMd,
          ),
        ),
      );
    }
    final activeController = controller;
    if (activeController == null) return buildInput(null);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: activeController,
      builder: (context, value, _) {
        final clearButton = value.text.isEmpty
            ? null
            : IconButton(
                key: clearKey,
                tooltip: '清空搜索',
                onPressed: enabled
                    ? () {
                        if (onClear != null) {
                          onClear!();
                        } else {
                          activeController.clear();
                          onChanged?.call('');
                        }
                      }
                    : null,
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.close_rounded,
                  size: dense ? AppMetrics.iconSm : AppMetrics.iconMd,
                ),
              );
        return buildInput(clearButton);
      },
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
    this.label,
    this.isRequired = false,
    this.help,
    this.hint,
    this.prefixIcon,
    this.decoration,
    this.style,
    this.enabled = true,
    this.isExpanded = true,
    this.validator,
  });

  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final T? initialValue;
  final String? label;
  final bool isRequired;
  final String? help;
  final String? hint;
  final Widget? prefixIcon;
  final InputDecoration? decoration;
  final TextStyle? style;
  final bool enabled;
  final bool isExpanded;
  final FormFieldValidator<T>? validator;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final effectiveDecoration =
        decoration ??
        InputDecoration(
          hintText: hint,
          prefixIcon: prefixIcon,
          enabled: enabled,
        );
    final field = Theme(
      // 选项自己呈现内缩圆角反馈，避免默认整行方形焦点底与其重叠。
      data: theme.copyWith(
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: DropdownButtonFormField<T>(
        initialValue: initialValue,
        onChanged: enabled ? onChanged : null,
        decoration: effectiveDecoration,
        validator: validator,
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
    final fieldLabel = label;
    if (fieldLabel == null || fieldLabel.isEmpty) return field;
    return AppLabeledField(
      label: fieldLabel,
      isRequired: isRequired,
      help: help,
      child: field,
    );
  }
}

/// 统一点击弹出选择器字段（用于日期、时间、归属、范围等选择框），
/// 与 [AppTextField] / [AppDropdownFormField] 共享完全一致的圆角、底色、描边与触控高度。
class AppSelectorField extends StatelessWidget {
  const AppSelectorField({
    super.key,
    required this.value,
    this.placeholder,
    this.label,
    this.isRequired = false,
    this.help,
    this.prefixIcon,
    this.trailingIcon = Icons.keyboard_arrow_down_rounded,
    this.enabled = true,
    this.onTap,
  });

  final String value;
  final String? placeholder;
  final String? label;
  final bool isRequired;
  final String? help;
  final IconData? prefixIcon;
  final IconData? trailingIcon;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final showPlaceholder = value.trim().isEmpty && placeholder != null;
    final surface = enabled
        ? Color.alphaBlend(
            colors.surfaceMuted.withValues(alpha: .55),
            colors.card,
          )
        : colors.disabled.withValues(alpha: .45);
    final borderColor = enabled
        ? colors.hairline
        : colors.hairline.withValues(alpha: .6);
    final fg = !enabled
        ? colors.onDisabled
        : showPlaceholder
        ? colors.textSecondary
        : colors.textPrimary;
    final field = AppInteractiveSurface(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      baseColor: surface,
      borderRadius: AppMetrics.radiusMd,
      minHeight: AppMetrics.touchTargetMin,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        side: BorderSide(color: borderColor),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceMd,
      ),
      child: Row(
        children: [
          if (prefixIcon != null) ...[
            Icon(
              prefixIcon,
              size: AppMetrics.iconMd,
              color: enabled ? colors.textSecondary : colors.onDisabled,
            ),
            const SizedBox(width: AppMetrics.spaceSm),
          ],
          Expanded(
            child: Text(
              showPlaceholder ? placeholder! : value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.bodyLarge?.copyWith(color: fg),
            ),
          ),
          if (trailingIcon != null) ...[
            const SizedBox(width: AppMetrics.spaceSm),
            Icon(
              trailingIcon,
              size: AppMetrics.iconMd,
              color: enabled ? colors.textSecondary : colors.onDisabled,
            ),
          ],
        ],
      ),
    );
    final fieldLabel = label;
    if (fieldLabel == null || fieldLabel.isEmpty) return field;
    return AppLabeledField(
      label: fieldLabel,
      isRequired: isRequired,
      help: help,
      child: field,
    );
  }
}

/// 统一弹层/设置选项行：共用圆角底色、图标、说明与勾选弹性过渡。
class AppSelectionTile extends StatelessWidget {
  const AppSelectionTile({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.description,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final String? description;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final duration = AppMotion.resolve(context, AppMotion.quick);
    final spatialCurve = AppMotion.spatialCurveOf(context);
    final curve = AppMotion.curveOf(context);
    return Material(
      animationDuration: duration,
      color: selected ? colors.primaryContainer : colors.surface,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
      child: ListTile(
        minTileHeight: AppMetrics.actionMinHeight,
        minLeadingWidth: AppMetrics.iconMd,
        horizontalTitleGap: AppMetrics.spaceSm,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        ),
        leading: Icon(icon, size: AppMetrics.iconMd),
        title: Text(label),
        subtitle: description == null
            ? null
            : Text(description!, style: Theme.of(context).textTheme.bodySmall),
        selected: selected,
        enabled: enabled,
        trailing: AnimatedScale(
          scale: selected ? 1 : .6,
          duration: duration,
          curve: spatialCurve,
          child: AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: duration,
            curve: curve,
            child: const ExcludeSemantics(
              child: Icon(Icons.check, size: AppMetrics.iconSm),
            ),
          ),
        ),
        onTap: enabled ? onTap : null,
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
                  curve: AppMotion.spatialCurveOf(context),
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
                  curve: AppMotion.spatialCurveOf(context),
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
