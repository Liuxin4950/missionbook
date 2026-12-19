import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:agent_core/agent_core.dart';

import '../../../application/assistant/assistant_provider_catalog.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_settings_widgets.dart';
import '../shared/assistant_display_widgets.dart';
import 'assistant_model_presentation.dart';
import 'assistant_settings_form.dart';

/// 单个模型的参数页：模型、思考与能力、额度及生成参数。
///
/// 思考档位由模型自己声明（可多选），聊天输入区只显示这里声明过的档位；
/// 每个档位在协议里发送的拼写可以单独覆盖。离开时由共享表单保护未保存草稿。
class AssistantModelEditPage extends StatefulWidget {
  const AssistantModelEditPage({
    super.key,
    required this.providerId,
    required this.profileId,
    required this.protocol,
    required this.modelProvider,
    this.initial,
  });

  final String providerId;
  final String profileId;
  final ModelProtocol protocol;

  /// 供应商适配身份；决定新模型首次打开思考时预选哪些档位。
  final String modelProvider;
  final ProviderModel? initial;

  @override
  State<AssistantModelEditPage> createState() => _AssistantModelEditPageState();
}

class _AssistantModelEditPageState extends State<AssistantModelEditPage> {
  static const _contextPresets = <int, String>{
    4000: '4K',
    8000: '8K',
    16000: '16K',
    32000: '32K',
    64000: '64K',
    128000: '128K',
    200000: '200K',
    256000: '256K',
    512000: '512K',
    1000000: '1M',
  };

  /// 单次回复预算快捷值，沿用 token 习惯的二进制档位。
  static const _outputPresets = <int, String>{
    4096: '4K',
    8192: '8K',
    16384: '16K',
    32768: '32K',
    65536: '64K',
    131072: '128K',
    262144: '256K',
    393216: '384K',
  };

  late final TextEditingController _modelId;
  late final TextEditingController _label;
  late final TextEditingController _contextWindow;
  late final TextEditingController _outputBudget;
  late final TextEditingController _outputLimit;
  late final TextEditingController _temperature;
  late final Map<ReasoningEffort, TextEditingController> _spellings;
  late bool _images;
  late bool _thinking;
  late bool _offersOff;
  late Set<ReasoningEffort> _levels;
  late ReasoningEffort _defaultEffort;
  late OutputLimitField _outputLimitField;
  String? _error;
  bool _dirty = false;

  /// 只有 Chat Completions 能在 max_tokens 与 max_completion_tokens 之间选择。
  bool get _canChooseOutputField =>
      widget.protocol == ModelProtocol.chatCompletions;

  /// 新模型首次打开思考时预选的档位：DeepSeek 适配用官方三档，其余用 OpenAI 常用三档。
  Set<ReasoningEffort> get _presetLevels => widget.modelProvider == 'deepseek'
      ? const {ReasoningEffort.low, ReasoningEffort.high, ReasoningEffort.max}
      : const {
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        };

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final declared = initial?.reasoningEfforts;
    _modelId = TextEditingController(text: initial?.modelId ?? '');
    _label = TextEditingController(text: initial?.displayName ?? '');
    _contextWindow = TextEditingController(
      text:
          '${initial?.contextWindowTokens ?? ProviderModel.defaultContextWindowTokens}',
    );
    _outputBudget = TextEditingController(
      text:
          '${initial?.maxOutputTokens ?? ProviderModel.defaultMaxOutputTokens}',
    );
    _outputLimit = TextEditingController(
      text: initial?.outputTokenLimit?.toString() ?? '',
    );
    _temperature = TextEditingController(
      text: initial?.temperature?.toString() ?? '',
    );
    _images = initial?.supportsImages ?? (widget.modelProvider == 'deepseek');
    _outputLimitField = initial?.outputLimitField ?? OutputLimitField.maxTokens;
    // 新建时默认关闭；已有模型未声明档位时使用原有四档。
    _thinking = initial != null && (declared?.isNotEmpty ?? true);
    _offersOff = declared?.containsKey(ReasoningEffort.off) ?? true;
    _levels = {if (_thinking) ...(declared?.keys ?? legacyReasoningEfforts)}
      ..remove(ReasoningEffort.off);
    _defaultEffort = initial?.reasoningEffort ?? ReasoningEffort.off;
    _spellings = {
      for (final effort in ReasoningEffort.values)
        effort: TextEditingController(text: declared?[effort] ?? ''),
    };
    for (final field in _fields) {
      field.addListener(_markDirty);
    }
  }

  List<TextEditingController> get _fields => [
    _modelId,
    _label,
    _contextWindow,
    _outputBudget,
    _outputLimit,
    _temperature,
    ..._spellings.values,
  ];

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  void _markDirty() {
    if (_dirty || !mounted) return;
    setState(() => _dirty = true);
  }

  /// 当前声明的档位，按强度递增；模型不思考时为空。
  List<ReasoningEffort> get _declaredEfforts => [
    if (_thinking) ...[
      if (_offersOff) ReasoningEffort.off,
      for (final effort in assistantSelectableEfforts)
        if (_levels.contains(effort)) effort,
    ],
  ];

  /// 档位在协议里发送的拼写；留空时非 off 用档位名，off 不发送参数。
  String? _spellingOf(ReasoningEffort effort) {
    final text = _spellings[effort]!.text.trim();
    if (text.isNotEmpty) return text;
    return effort == ReasoningEffort.off ? null : effort.name;
  }

  /// 写回目录的声明；旧模型保持未声明时仍写 null，不改写既有拼写。
  Map<ReasoningEffort, String?>? _declaration() {
    if (!_thinking) return const {};
    final declared = {
      for (final effort in _declaredEfforts) effort: _spellingOf(effort),
    };
    if (widget.initial?.reasoningEfforts == null &&
        mapEquals(declared, const {
          ReasoningEffort.off: null,
          ReasoningEffort.low: 'low',
          ReasoningEffort.high: 'high',
          ReasoningEffort.max: 'max',
        })) {
      return null;
    }
    return declared;
  }

  /// 关闭思考时没有默认档位。开启时保留已有选择，禁止提交只有 off 的空配置。
  void _changeEfforts(VoidCallback change) {
    setState(() {
      change();
      final offered = _declaredEfforts;
      if (!offered.contains(_defaultEffort)) {
        _defaultEffort = offered.firstOrNull ?? ReasoningEffort.off;
      }
      _dirty = true;
    });
  }

  void _setThinking(bool value) => _changeEfforts(() {
    _thinking = value;
    if (value && _levels.isEmpty) _levels.addAll(_presetLevels);
  });

  void _toggleLevel(ReasoningEffort effort) => _changeEfforts(() {
    if (!_levels.remove(effort)) _levels.add(effort);
  });

  void _submit() {
    final contextWindow = int.tryParse(_contextWindow.text.trim());
    final output = int.tryParse(_outputBudget.text.trim());
    final limitText = _outputLimit.text.trim();
    final limit = limitText.isEmpty ? null : int.tryParse(limitText);
    final temperatureText = _temperature.text.trim();
    final temperature = temperatureText.isEmpty
        ? null
        : double.tryParse(temperatureText);
    try {
      if (_thinking && _levels.isEmpty) {
        throw ArgumentError('开启思考时至少要勾选一个档位');
      }
      if (limitText.isNotEmpty && limit == null) {
        throw ArgumentError('输出硬上限需填写正整数');
      }
      if (temperatureText.isNotEmpty && temperature == null) {
        throw ArgumentError('采样温度需填写 0 到 2 之间的数字');
      }
      if (contextWindow != null &&
          output != null &&
          contextWindow > output &&
          contextWindow - output <= ProviderModel.minContextHeadroomTokens) {
        throw ArgumentError(
          '上下文窗口需至少比单次回复预算大 ${ProviderModel.minContextHeadroomTokens + 1} token，为输入与系统余量留出空间',
        );
      }
      final model = ProviderModel(
        profileId: widget.profileId,
        providerId: widget.providerId,
        modelId: _modelId.text.trim(),
        displayName: _label.text.trim().isEmpty ? null : _label.text.trim(),
        contextWindowTokens: contextWindow ?? 0,
        maxOutputTokens: output ?? 0,
        outputTokenLimit: limit,
        supportsImages: _images,
        reasoningEffort: _defaultEffort,
        reasoningEfforts: _declaration(),
        temperature: temperature,
        outputLimitField: _canChooseOutputField
            ? _outputLimitField
            : OutputLimitField.maxTokens,
        archived: widget.initial?.archived ?? false,
      );
      Navigator.of(context).pop(model);
    } on ArgumentError catch (error) {
      setState(
        () => _error = userErrorMessage(error, fallback: '模型设置无效，请检查输入'),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AssistantSettingsForm(
    title: widget.initial == null ? '添加模型' : '编辑模型',
    changed: _dirty,
    busy: false,
    error: _error,
    onSave: _submit,
    maxContentWidth: AppLayout.settingsFormMaxWidth,
    saveLabel: '确定',
    saveKey: const Key('assistant-model-save'),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSettingsSection(
          title: '模型',
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AdaptiveColumns(
                minColumnWidth:
                    (AppLayout.formTwoColumnMinWidth - AppMetrics.spaceMd) / 2,
                maxColumns: 2,
                spacing: AppMetrics.spaceMd,
                children: [
                  TextField(
                    key: const Key('assistant-model-id'),
                    controller: _modelId,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: '模型编号',
                      hintText: '供应商要求的 model id',
                    ),
                  ),
                  TextField(
                    controller: _label,
                    decoration: const InputDecoration(
                      labelText: '显示名称（可选）',
                      hintText: '聊天页展示用',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              Wrap(
                spacing: AppMetrics.spaceXs,
                runSpacing: AppMetrics.spaceXs,
                children: [
                  AssistantCapabilityChip(
                    icon: Icons.cable_outlined,
                    label: assistantProtocolShortLabel(widget.protocol),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXl),
        AppSettingsSection(
          title: '能力与推理',
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AssistantModelInputTypesField(
                supportsImages: _images,
                onChanged: (value) => setState(() {
                  _images = value;
                  _dirty = true;
                }),
              ),
              const Divider(height: AppMetrics.spaceXl),
              AppSettingsRow(
                key: const Key('assistant-model-thinking'),
                icon: Icons.psychology_outlined,
                title: '推理等级（思考）',
                help: _thinking ? '聊天输入区可以选择下列档位' : '该模型不思考，请求不带推理参数',
                trailing: Switch(
                  value: _thinking,
                  onChanged: _setThinking,
                ),
                onTap: () => _setThinking(!_thinking),
              ),
              if (_thinking) ...[
                appSettingsRowDivider,
                AppSettingsRow(
                  key: const Key('assistant-model-off'),
                  icon: Icons.bolt_outlined,
                  title: '提供「不思考」',
                  help: _offersOff ? '可在不思考与各档位之间切换' : '该模型总是思考',
                  trailing: Switch(
                    value: _offersOff,
                    onChanged: (value) =>
                        _changeEfforts(() => _offersOff = value),
                  ),
                  onTap: () => _changeEfforts(() => _offersOff = !_offersOff),
                ),
                const SizedBox(height: AppMetrics.spaceSm),
                Text('可选档位', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: AppMetrics.spaceXs),
                for (final effort in assistantSelectableEfforts)
                  _levelRow(effort),
                const SizedBox(height: AppMetrics.spaceMd),
                Text('默认档位', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: AppMetrics.spaceSm),
                _defaultPicker(),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXl),
        AppSettingsSection(
          title: '额度',
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Builder(
            builder: (context) {
              final parsedContext = int.tryParse(_contextWindow.text.trim());
              final parsedOutput = int.tryParse(_outputBudget.text.trim());
              final parsedLimit = int.tryParse(_outputLimit.text.trim());
              final availableInput =
                  parsedContext != null && parsedOutput != null
                  ? parsedContext -
                        parsedOutput -
                        ProviderModel.minContextHeadroomTokens
                  : null;
              final overLimit =
                  parsedOutput != null &&
                  parsedLimit != null &&
                  parsedOutput > parsedLimit;
              final noInputSpace = availableInput != null && availableInput <= 0;
              final summaryText = overLimit
                  ? '单次回复预算超过输出硬上限，请调小预算或清空硬上限。'
                  : noInputSpace
                  ? '上下文窗口扣除单次回复预算与 ${ProviderModel.minContextHeadroomTokens} 系统余量后无可用输入空间，请调整额度。'
                  : availableInput != null
                  ? '可用输入空间约 ${assistantFormatTokens(availableInput)}（已扣除单次回复预算与 ${ProviderModel.minContextHeadroomTokens} 系统余量）· 上下文窗口与单次回复预算会同步至开发模式。'
                  : '上下文窗口与单次回复预算会同步至开发模式。';
              final summaryColor = (overLimit || noInputSpace)
                  ? context.appColors.error
                  : context.appColors.textSecondary;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AdaptiveColumns(
                    // 宽屏里三个字段等宽并排，中等宽度回落为两列，手机单列。
                    minColumnWidth: 260,
                    maxColumns: 3,
                    spacing: AppMetrics.spaceMd,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            key: const Key('assistant-model-context-window'),
                            controller: _contextWindow,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() => _dirty = true),
                            decoration: const InputDecoration(
                              labelText: '上下文窗口',
                              suffixText: 'token',
                            ),
                          ),
                          const SizedBox(height: AppMetrics.spaceSm),
                          Wrap(
                            spacing: AppMetrics.spaceXs,
                            runSpacing: AppMetrics.spaceXs,
                            children: [
                              for (final entry in _contextPresets.entries)
                                ChoiceChip(
                                  key: Key(
                                    'assistant-model-context-preset-${entry.key}',
                                  ),
                                  label: Text(entry.value),
                                  selected:
                                      _contextWindow.text.trim() ==
                                      '${entry.key}',
                                  onSelected: (_) => setState(() {
                                    _contextWindow.text = '${entry.key}';
                                    _dirty = true;
                                  }),
                                ),
                            ],
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            key: const Key('assistant-model-output-budget'),
                            controller: _outputBudget,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() => _dirty = true),
                            decoration: const InputDecoration(
                              labelText: '单次回复预算',
                              suffixText: 'token',
                            ),
                          ),
                          const SizedBox(height: AppMetrics.spaceSm),
                          Wrap(
                            spacing: AppMetrics.spaceXs,
                            runSpacing: AppMetrics.spaceXs,
                            children: [
                              for (final entry in _outputPresets.entries)
                                ChoiceChip(
                                  key: Key(
                                    'assistant-model-output-preset-${entry.key}',
                                  ),
                                  label: Text(entry.value),
                                  selected:
                                      _outputBudget.text.trim() ==
                                      '${entry.key}',
                                  onSelected:
                                      ((parsedContext != null &&
                                              entry.key >=
                                                  parsedContext -
                                                      ProviderModel
                                                          .minContextHeadroomTokens) ||
                                          (parsedLimit != null &&
                                              entry.key > parsedLimit))
                                      ? null
                                      : (_) => setState(() {
                                          _outputBudget.text = '${entry.key}';
                                          _dirty = true;
                                        }),
                                ),
                            ],
                          ),
                        ],
                      ),
                      TextField(
                        controller: _outputLimit,
                        keyboardType: TextInputType.number,
                        onChanged: (_) => setState(() => _dirty = true),
                        decoration: const InputDecoration(
                          labelText: '输出硬上限（可选）',
                          helperText: '服务商允许的最大输出，留空不额外限制',
                          suffixText: 'token',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Text(
                    summaryText,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: summaryColor,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: AppMetrics.spaceXl),
        AppSettingsSection(
          title: '生成与高级参数',
          padding: const EdgeInsets.all(AppMetrics.spaceLg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('assistant-model-temperature'),
                controller: _temperature,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: '采样温度（可选）',
                  hintText: '0–2，留空使用服务默认值',
                  helperText: '仅规划模式生效，留空使用服务默认值',
                ),
              ),
              if (_canChooseOutputField || _thinking) ...[
                const SizedBox(height: AppMetrics.spaceMd),
                AppExpansionTile(
                  key: const Key('assistant-model-advanced'),
                  insetHeader: false,
                  headerVerticalPadding: 0,
                  title: const Text('特殊模型选项'),
                  subtitle: const Text('协议兼容开关（仅特殊网关报错时调整，默认无需修改）'),
                  childrenPadding: const EdgeInsets.only(
                    top: AppMetrics.spaceSm,
                  ),
                  children: [
                    if (_canChooseOutputField) ...[
                      Text(
                        '输出上限写法',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: AppMetrics.spaceSm),
                      AppSegmentedControl<OutputLimitField>(
                        key: const Key('assistant-model-output-field'),
                        options: const {
                          OutputLimitField.maxTokens: '通用模型',
                          OutputLimitField.maxCompletionTokens: 'OpenAI 推理模型',
                        },
                        selected: _outputLimitField,
                        optionKey: (field) =>
                            Key('assistant-model-output-field-${field.name}'),
                        onSelected: (field) => setState(() {
                          _outputLimitField = field;
                          _dirty = true;
                        }),
                      ),
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        'OpenAI o 系列 / GPT-5 等推理模型需选右侧；此项会同步至开发模式。',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                    ],
                    if (_thinking) ...[
                      if (_canChooseOutputField)
                        const SizedBox(height: AppMetrics.spaceMd),
                      AppExpansionTile(
                        key: const Key('assistant-model-spellings'),
                        insetHeader: false,
                        headerVerticalPadding: 0,
                        title: const Text('思考档位映射（可选）'),
                        subtitle: const Text('默认使用档位名，特殊服务需要时再改'),
                        childrenPadding: const EdgeInsets.only(
                          top: AppMetrics.spaceSm,
                        ),
                        children: [
                          for (final effort in _declaredEfforts)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppMetrics.spaceMd,
                              ),
                              child: TextField(
                                key: Key(
                                  'assistant-model-spelling-${effort.name}',
                                ),
                                controller: _spellings[effort],
                                autocorrect: false,
                                decoration: InputDecoration(
                                  labelText: assistantReasoningLabel(effort),
                                  hintText: effort == ReasoningEffort.off
                                      ? '留空不发送参数'
                                      : '默认 ${effort.name}',
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  /// 一个可选档位：整行点按即勾选或取消。
  Widget _levelRow(ReasoningEffort effort) {
    final selected = _levels.contains(effort);
    return AppInteractiveSurface(
      key: Key('assistant-model-effort-${effort.name}'),
      selected: selected,
      onTap: () => _toggleLevel(effort),
      child: Row(
        children: [
          Icon(
            selected
                ? Icons.check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            size: AppMetrics.iconMd,
            color: selected
                ? context.appColors.primary
                : context.appColors.textSecondary,
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(assistantReasoningLabel(effort)),
                Text(
                  assistantReasoningDescription(effort),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.appColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 默认档位：档位少时用块状点选，档位多时改用下拉。
  Widget _defaultPicker() {
    final declared = _declaredEfforts;
    if (declared.isEmpty) return const Text('请至少选择一个思考档位');
    if (declared.length <= 4) {
      return AppSegmentedControl<ReasoningEffort>(
        key: const Key('assistant-model-default-effort'),
        options: {
          for (final effort in declared)
            effort: assistantReasoningLabel(effort),
        },
        selected: _defaultEffort,
        optionKey: (effort) =>
            Key('assistant-model-default-effort-${effort.name}'),
        onSelected: (effort) => setState(() {
          _defaultEffort = effort;
          _dirty = true;
        }),
      );
    }
    return AppDropdownFormField<ReasoningEffort>(
      key: ValueKey('assistant-model-default-effort-$_defaultEffort'),
      isExpanded: true,
      initialValue: _defaultEffort,
      decoration: const InputDecoration(labelText: '默认档位'),
      items: [
        for (final effort in declared)
          DropdownMenuItem(
            value: effort,
            child: Text(assistantReasoningLabel(effort)),
          ),
      ],
      onChanged: (value) => setState(() {
        _defaultEffort = value ?? _defaultEffort;
        _dirty = true;
      }),
    );
  }
}
