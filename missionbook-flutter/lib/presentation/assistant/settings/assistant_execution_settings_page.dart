import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_settings_widgets.dart';
import 'assistant_settings_form.dart';

/// 规划模式的工具循环、重复保护、自动压缩与持续目标预算设置页。
class AssistantExecutionSettingsPage extends StatelessWidget {
  const AssistantExecutionSettingsPage({super.key, required this.controller});

  final AssistantController controller;

  @override
  Widget build(BuildContext context) => AssistantSettingsLoader(
    controller: controller,
    title: '执行循环与上下文',
    builder: (_) => _ExecutionSettingsForm(controller: controller),
  );
}

class _ExecutionSettingsForm extends StatefulWidget {
  const _ExecutionSettingsForm({required this.controller});

  final AssistantController controller;

  @override
  State<_ExecutionSettingsForm> createState() => _ExecutionSettingsFormState();
}

class _ExecutionSettingsFormState extends State<_ExecutionSettingsForm> {
  late AssistantExecutionPolicy _draft = widget.controller.executionPolicy;
  late AssistantExecutionPolicy _synced = widget.controller.executionPolicy;
  bool _saving = false;
  String? _error;
  String? _result;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final latest = widget.controller.executionPolicy;
    if (jsonEncode(latest.toJson()) != jsonEncode(_synced.toJson())) {
      setState(() {
        _synced = latest;
        if (!_dirty) _draft = latest;
      });
    } else {
      setState(() {});
    }
  }

  bool get _dirty =>
      jsonEncode(_draft.toJson()) != jsonEncode(_synced.toJson());

  String? _validationError(AssistantExecutionPolicy policy) {
    try {
      policy.validate();
      return null;
    } on ArgumentError catch (error) {
      return userErrorMessage(error, fallback: '请检查执行与上下文参数');
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      await widget.controller.saveExecutionPolicy(_draft);
      if (!mounted) return;
      setState(() {
        _synced = widget.controller.executionPolicy;
        _draft = _synced;
        _result = '执行与上下文配置已保存';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '保存配置失败，请重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _applyPreset(AssistantExecutionPolicy preset) {
    setState(() {
      _draft = preset;
      _error = null;
      _result = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final enabled = !_saving && !widget.controller.isBusy;
    final validation = _validationError(_draft);

    return AssistantSettingsForm(
      title: '执行循环与上下文',
      changed: _dirty,
      busy: !enabled,
      error: _error ?? validation,
      message: _result,
      onSave: enabled && _dirty && validation == null ? _save : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSettingsSection(
            title: '推荐预设',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '快速套用整组策略，或在下方按需微调单轮步数、重复保护与自动压缩参数。',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    ChoiceChip(
                      key: const Key('execution-preset-balanced'),
                      label: const Text('稳健默认'),
                      selected:
                          jsonEncode(_draft.toJson()) ==
                          jsonEncode(AssistantExecutionPolicy.balanced.toJson()),
                      onSelected: enabled
                          ? (_) => _applyPreset(AssistantExecutionPolicy.balanced)
                          : null,
                    ),
                    ChoiceChip(
                      key: const Key('execution-preset-long-task'),
                      label: const Text('长任务创作'),
                      selected:
                          jsonEncode(_draft.toJson()) ==
                          jsonEncode(AssistantExecutionPolicy.longTask.toJson()),
                      onSelected: enabled
                          ? (_) => _applyPreset(AssistantExecutionPolicy.longTask)
                          : null,
                    ),
                    ChoiceChip(
                      key: const Key('execution-preset-compact'),
                      label: const Text('紧凑保守'),
                      selected:
                          jsonEncode(_draft.toJson()) ==
                          jsonEncode(AssistantExecutionPolicy.compact.toJson()),
                      onSelected: enabled
                          ? (_) => _applyPreset(AssistantExecutionPolicy.compact)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.sectionGap),
          AppSettingsGrid(
            children: [
              AppSettingsSection(
                title: '工具循环与重复保护',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _OptionGroup(
                      label: '单轮最大工具步数',
                      description: '选「不限」时由重复提醒、熔断阈值与整轮时限共同守护，不再硬性卡在 16 步。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final option in const <int?>[null, 32, 64, 128, 256])
                            ChoiceChip(
                              key: Key('execution-max-steps-${option ?? "unlimited"}'),
                              label: Text(option == null ? '不限' : '$option 步'),
                              selected: _draft.maxSteps == option,
                              onSelected: enabled
                                  ? (_) => setState(
                                      () => _draft = option == null
                                          ? _draft.copyWith(clearMaxSteps: true)
                                          : _draft.copyWith(maxSteps: option),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    _SliderSetting(
                      label: '单轮最长运行时间',
                      valueLabel: '${_draft.maxRunDurationMinutes} 分钟',
                      value: _draft.maxRunDurationMinutes.toDouble(),
                      min: 10,
                      max: 240,
                      divisions: 23,
                      enabled: enabled,
                      onChanged: (value) => setState(
                        () => _draft = _draft.copyWith(
                          maxRunDurationMinutes: value.round(),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    _OptionGroup(
                      label: '无进展重复调用熔断阈值',
                      description:
                          '连续重复且结果无变化时，先在第 ${_draft.repeatReminderThresholds.join(" / ")} 次向模型发出分级纠偏提醒，到达阈值才暂停。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final option in const <int?>[6, 12, 20, null])
                            ChoiceChip(
                              key: Key('execution-repeat-pause-${option ?? "off"}'),
                              label: Text(
                                option == null ? '仅提醒不暂停' : '$option 次后暂停',
                              ),
                              selected: _draft.repeatPauseThreshold == option,
                              onSelected: enabled
                                  ? (_) => setState(
                                      () => _draft = option == null
                                          ? _draft.copyWith(
                                              clearRepeatPauseThreshold: true,
                                            )
                                          : _draft.copyWith(
                                              repeatPauseThreshold: option,
                                            ),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('拦截完全相同的重复写入'),
                      subtitle: const Text(
                        '避免模型在同一轮里重复提交一模一样的写入参数；长文循环追加场景可关闭。',
                      ),
                      value: _draft.pauseOnDuplicateWrite,
                      onChanged: enabled
                          ? (value) => setState(
                              () => _draft = _draft.copyWith(
                                pauseOnDuplicateWrite: value,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    _SliderSetting(
                      label: '持续目标（Goal）默认续轮预算',
                      valueLabel: '${_draft.defaultMaxGoalRounds} 轮',
                      value: _draft.defaultMaxGoalRounds.toDouble(),
                      min: 5,
                      max: 128,
                      divisions: 123,
                      enabled: enabled,
                      onChanged: (value) => setState(
                        () => _draft = _draft.copyWith(
                          defaultMaxGoalRounds: value.round(),
                        ),
                      ),
                    ),
                    if (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.windows) ...[
                      const SizedBox(height: AppMetrics.spaceMd),
                      SwitchListTile(
                        key: const Key('execution-minimize-to-tray'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('有活动任务时关闭窗口最小化到托盘'),
                        subtitle: const Text(
                          '存在进行中的持续目标、开发委托或已启用定时任务时，点击关闭按钮隐藏到系统托盘；通过托盘菜单仍可彻底退出。',
                        ),
                        value: _draft.minimizeToTrayWhenActive,
                        onChanged: enabled
                            ? (value) => setState(
                                () => _draft = _draft.copyWith(
                                  minimizeToTrayWhenActive: value,
                                ),
                              )
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
              AppSettingsSection(
                title: '上下文自动压缩',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('上下文接近上限时自动压缩'),
                      subtitle: const Text(
                        '优先裁剪历史超长工具输出，再关闭思考执行摘要；预压缩失败时不中断未溢出的正常对话。',
                      ),
                      value: _draft.autoCompactionEnabled,
                      onChanged: enabled
                          ? (value) => setState(
                              () => _draft = _draft.copyWith(
                                autoCompactionEnabled: value,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    _SliderSetting(
                      label: '自动压缩触发水位',
                      valueLabel:
                          '${(_draft.compactionTriggerRatio * 100).round()}%',
                      value: _draft.compactionTriggerRatio,
                      min: 0.55,
                      max: 0.95,
                      divisions: 8,
                      enabled: enabled && _draft.autoCompactionEnabled,
                      onChanged: (value) {
                        final trigger = double.parse(value.toStringAsFixed(2));
                        final target = _draft.compactionTargetRatio >= trigger
                            ? double.parse(
                                (trigger - 0.1).clamp(0.25, 0.85).toStringAsFixed(2),
                              )
                            : _draft.compactionTargetRatio;
                        setState(
                          () => _draft = _draft.copyWith(
                            compactionTriggerRatio: trigger,
                            compactionTargetRatio: target,
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    _SliderSetting(
                      label: '压缩后目标水位',
                      valueLabel:
                          '${(_draft.compactionTargetRatio * 100).round()}%',
                      value: _draft.compactionTargetRatio,
                      min: 0.25,
                      max: (_draft.compactionTriggerRatio - 0.05).clamp(0.3, 0.85),
                      divisions: 12,
                      enabled: enabled && _draft.autoCompactionEnabled,
                      onChanged: (value) => setState(
                        () => _draft = _draft.copyWith(
                          compactionTargetRatio: double.parse(
                            value.toStringAsFixed(2),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    _OptionGroup(
                      label: '摘要输出预算上限',
                      description: '避免摘要过短被截断；遇到截断时还会自动放大重试。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final tokens in const [2048, 4096, 6144, 8192])
                            ChoiceChip(
                              key: Key('execution-summary-tokens-$tokens'),
                              label: Text('$tokens tokens'),
                              selected: _draft.summaryMaxTokens == tokens,
                              onSelected: enabled
                                  ? (_) => setState(
                                      () => _draft = _draft.copyWith(
                                        summaryMaxTokens: tokens,
                                      ),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceLg),
                    _OptionGroup(
                      label: '历史超长工具输出前置裁剪',
                      description: '早于最近 2 轮的超长工具返回保留首尾摘要，仅影响模型视角，不删原日志。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final chars in const [0, 8192, 12000, 24000])
                            ChoiceChip(
                              key: Key('execution-prune-chars-$chars'),
                              label: Text(
                                chars == 0 ? '关闭' : '${(chars / 1000).round()}k 字',
                              ),
                              selected: _draft.pruneToolResultChars == chars,
                              onSelected: enabled
                                  ? (_) => setState(
                                      () => _draft = _draft.copyWith(
                                        pruneToolResultChars: chars,
                                      ),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OptionGroup extends StatelessWidget {
  const _OptionGroup({
    required this.label,
    required this.description,
    required this.child,
  });

  final String label;
  final String description;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: textTheme.titleSmall),
        const SizedBox(height: AppMetrics.spaceXs),
        Text(
          description,
          style: textTheme.bodySmall?.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        child,
      ],
    );
  }
}

class _SliderSetting extends StatelessWidget {
  const _SliderSetting({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.appColors;
    final safeMax = max <= min ? min + 0.05 : max;
    final clamped = value.clamp(min, safeMax).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: Text(label, style: textTheme.titleSmall)),
            Text(
              valueLabel,
              style: textTheme.labelLarge?.copyWith(color: colors.primary),
            ),
          ],
        ),
        Slider(
          value: clamped,
          min: min,
          max: safeMax,
          divisions: divisions,
          onChanged: enabled ? onChanged : null,
        ),
      ],
    );
  }
}
