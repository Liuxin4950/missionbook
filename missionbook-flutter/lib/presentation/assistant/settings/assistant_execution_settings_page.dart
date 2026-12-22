import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_help_label.dart';
import '../../widgets/app_inputs.dart';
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

  List<int> _tokenOptions(List<int> presets, int current) =>
      presets.contains(current) ? presets : ([...presets, current]..sort());

  String _tokenLabel(int tokens) =>
      tokens % 1024 == 0 ? '${tokens ~/ 1024}k tokens' : '$tokens tokens';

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

  String get _presetKey {
    final draft = jsonEncode(_draft.toJson());
    if (draft == jsonEncode(AssistantExecutionPolicy.balanced.toJson())) {
      return 'balanced';
    }
    if (draft == jsonEncode(AssistantExecutionPolicy.longTask.toJson())) {
      return 'long';
    }
    if (draft == jsonEncode(AssistantExecutionPolicy.compact.toJson())) {
      return 'compact';
    }
    return '';
  }

  void _applyPresetKey(String key) {
    _applyPreset(switch (key) {
      'long' => AssistantExecutionPolicy.longTask,
      'compact' => AssistantExecutionPolicy.compact,
      _ => AssistantExecutionPolicy.balanced,
    });
  }

  @override
  Widget build(BuildContext context) {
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
            help: '快速套用整组策略；套用后仍可在下方逐项微调。',
            padding: const EdgeInsets.all(AppMetrics.spaceSm),
            child: AppSegmentedControl<String>(
              options: const {
                'balanced': '稳健默认',
                'long': '长任务创作',
                'compact': '紧凑保守',
              },
              selected: _presetKey,
              optionKey: (key) => Key('execution-preset-$key'),
              onSelected: enabled ? _applyPresetKey : (_) {},
            ),
          ),
          const SizedBox(height: AppMetrics.sectionGap),
          AppSettingsGrid(
            children: [
              AppSettingsSection(
                title: '工具循环与重复保护',
                help: '单轮步数、运行时长与重复调用保护',
                child: AppSettingsCardColumn(
                  children: [
                    _SettingBlock(
                      icon: Icons.format_list_numbered_outlined,
                      label: '单轮最大工具步数',
                      help: '选「不限」时由重复提醒、熔断阈值与整轮时限共同守护。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final option in const <int?>[
                            null,
                            32,
                            64,
                            128,
                            256,
                          ])
                            ChoiceChip(
                              key: Key(
                                'execution-max-steps-${option ?? "unlimited"}',
                              ),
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
                    _SliderSetting(
                      icon: Icons.timer_outlined,
                      label: '单轮最长运行时间',
                      help: '单轮任务运行超过该时长后停止。',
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
                    _SettingBlock(
                      icon: Icons.repeat_rounded,
                      label: '重复调用熔断',
                      help:
                          '连续重复且结果无变化时，先在第 ${_draft.repeatReminderThresholds.join(" / ")} 次分级提醒，到达阈值后暂停。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final option in const <int?>[6, 12, 20, null])
                            ChoiceChip(
                              key: Key(
                                'execution-repeat-pause-${option ?? "off"}',
                              ),
                              label: Text(option == null ? '仅提醒' : '$option 次'),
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
                    AppSettingsRow(
                      icon: Icons.block_outlined,
                      title: '拦截重复写入',
                      help: '同一轮重复提交完全相同的写入参数时保护；长文循环追加场景可关闭。',
                      trailing: Switch(
                        value: _draft.pauseOnDuplicateWrite,
                        onChanged: enabled
                            ? (value) => setState(
                                () => _draft = _draft.copyWith(
                                  pauseOnDuplicateWrite: value,
                                ),
                              )
                            : null,
                      ),
                    ),
                    _SliderSetting(
                      icon: Icons.flag_outlined,
                      label: '持续目标默认续轮预算',
                      help: '持续目标默认自动续轮次数。',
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
                        defaultTargetPlatform == TargetPlatform.windows)
                      AppSettingsRow(
                        key: const Key('execution-minimize-to-tray'),
                        icon: Icons.minimize_rounded,
                        title: '关闭时最小化到托盘',
                        help: '有活动任务或已启用定时任务时，关闭窗口隐藏到托盘；托盘菜单可彻底退出。',
                        trailing: Switch(
                          value: _draft.minimizeToTrayWhenActive,
                          onChanged: enabled
                              ? (value) => setState(
                                  () => _draft = _draft.copyWith(
                                    minimizeToTrayWhenActive: value,
                                  ),
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
              AppSettingsSection(
                title: '上下文自动压缩',
                help: '上下文接近窗口上限时自动压缩历史',
                child: AppSettingsCardColumn(
                  children: [
                    AppSettingsRow(
                      icon: Icons.compress_outlined,
                      title: '自动压缩历史上下文',
                      help: '优先裁剪历史超长工具输出，再生成摘要；失败时不中断未溢出的对话。',
                      trailing: Switch(
                        value: _draft.autoCompactionEnabled,
                        onChanged: enabled
                            ? (value) => setState(
                                () => _draft = _draft.copyWith(
                                  autoCompactionEnabled: value,
                                ),
                              )
                            : null,
                      ),
                    ),
                    _SliderSetting(
                      icon: Icons.water_drop_outlined,
                      label: '触发水位',
                      help: '上下文占用达到该比例时触发自动压缩。',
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
                                (trigger - 0.1)
                                    .clamp(0.25, 0.85)
                                    .toStringAsFixed(2),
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
                    _SliderSetting(
                      icon: Icons.compress_rounded,
                      label: '压缩后目标水位',
                      help: '压缩完成后保留的上下文占比。',
                      valueLabel:
                          '${(_draft.compactionTargetRatio * 100).round()}%',
                      value: _draft.compactionTargetRatio,
                      min: 0.25,
                      max: (_draft.compactionTriggerRatio - 0.05).clamp(
                        0.3,
                        0.85,
                      ),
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
                    _SettingBlock(
                      icon: Icons.summarize_outlined,
                      label: '摘要输出预算',
                      help:
                          '摘要模型的单次输出上限（含思考），与主回复预算独立；受摘要模型单次回复预算约束，遇到截断会自动放大重试。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final tokens in _tokenOptions(const [
                            4096,
                            8192,
                            16384,
                            32768,
                            65536,
                          ], _draft.summaryMaxTokens))
                            ChoiceChip(
                              key: Key('execution-summary-tokens-$tokens'),
                              label: Text(_tokenLabel(tokens)),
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
                    _SettingBlock(
                      icon: Icons.content_cut_outlined,
                      label: '历史工具输出裁剪',
                      help: '早于最近 2 轮的超长工具输出保留首尾摘要，仅影响模型视角，不删除原日志。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final chars in const [0, 8192, 12000, 24000])
                            ChoiceChip(
                              key: Key('execution-prune-chars-$chars'),
                              label: Text(
                                chars == 0
                                    ? '关闭'
                                    : '${(chars / 1000).round()}k 字',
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
              AppSettingsSection(
                title: '后台分析输出',
                help: '独立于主回复的摘要、监督评估、连接检查与资料分析',
                child: AppSettingsCardColumn(
                  children: [
                    _SettingBlock(
                      icon: Icons.analytics_outlined,
                      label: '后台分析输出预算',
                      help:
                          '后台分析、监督评估、会话摘要与连接检查的单次输出上限（含思考），与主回复预算独立；同时受各模型单次回复预算约束。',
                      child: Wrap(
                        spacing: AppMetrics.spaceSm,
                        runSpacing: AppMetrics.spaceSm,
                        children: [
                          for (final tokens in _tokenOptions(const [
                            2048,
                            4096,
                            8192,
                            16384,
                            32768,
                            65536,
                          ], _draft.backgroundAnalysisMaxTokens))
                            ChoiceChip(
                              key: Key(
                                'execution-background-analysis-tokens-$tokens',
                              ),
                              label: Text(_tokenLabel(tokens)),
                              selected:
                                  _draft.backgroundAnalysisMaxTokens == tokens,
                              onSelected: enabled
                                  ? (_) => setState(
                                      () => _draft = _draft.copyWith(
                                        backgroundAnalysisMaxTokens: tokens,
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

/// 设置卡片里的控制项：标题与说明收进问号提示，右侧显示当前值，下方放控件。
class _SettingBlock extends StatelessWidget {
  const _SettingBlock({
    required this.icon,
    required this.label,
    required this.help,
    required this.child,
    this.value,
  });

  final IconData icon;
  final String label;
  final String help;
  final String? value;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.appColors;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.rowHorizontalInset,
        vertical: AppMetrics.spaceSm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: AppMetrics.iconMd, color: colors.textSecondary),
              const SizedBox(width: AppMetrics.spaceMd),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: AppHelpLabel(
                    label: label,
                    message: help,
                    style: textTheme.titleSmall,
                  ),
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: AppMetrics.spaceSm),
                Text(
                  value!,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          child,
        ],
      ),
    );
  }
}

class _SliderSetting extends StatelessWidget {
  const _SliderSetting({
    required this.icon,
    required this.label,
    required this.help,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.enabled,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final String help;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final safeMax = max <= min ? min + 0.05 : max;
    final clamped = value.clamp(min, safeMax).toDouble();
    return _SettingBlock(
      icon: icon,
      label: label,
      help: help,
      value: valueLabel,
      child: Slider(
        value: clamped,
        min: min,
        max: safeMax,
        divisions: divisions,
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}
