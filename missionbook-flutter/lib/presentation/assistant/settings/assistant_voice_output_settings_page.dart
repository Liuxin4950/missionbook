import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_tts_engine.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/config/app_config.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../entry/assistant_scope.dart';
import 'assistant_settings_form.dart';

/// 朗读与扩展音色（TTS）设置页：
/// 统一配置聊天朗读与语音通话共用音色（系统语音 / DeepSeek / 云端预设 / OpenAI 兼容 / 自定义 HTTP），
/// 支持草稿即时试听与失败自动回退系统语音。
class AssistantVoiceOutputSettingsPage extends StatelessWidget {
  const AssistantVoiceOutputSettingsPage({
    super.key,
    required this.controller,
    this.voiceOutput,
  });

  final AssistantController controller;
  final ConfiguredAssistantVoiceOutput? voiceOutput;

  @override
  Widget build(BuildContext context) => AssistantSettingsLoader(
    controller: controller,
    title: '朗读与音色',
    builder: (_) => _VoiceOutputSettingsForm(
      controller: controller,
      voiceOutput: voiceOutput ?? AssistantScope.maybeOf(context)?.voiceOutput,
    ),
  );
}

class _VoiceOutputSettingsForm extends StatefulWidget {
  const _VoiceOutputSettingsForm({required this.controller, this.voiceOutput});

  final AssistantController controller;
  final ConfiguredAssistantVoiceOutput? voiceOutput;

  @override
  State<_VoiceOutputSettingsForm> createState() =>
      _VoiceOutputSettingsFormState();
}

class _VoiceOutputSettingsFormState extends State<_VoiceOutputSettingsForm> {
  late AssistantTtsSettings _draft = widget.controller.ttsSettings;
  late AssistantTtsSettings _synced = _draft;

  late final _systemVoiceController = TextEditingController(
    text: _draft.systemVoiceName,
  );
  late final _presetModelController = TextEditingController(
    text: _draft.presetModel,
  );
  late final _presetVoiceController = TextEditingController(
    text: _draft.presetVoice,
  );
  late final _presetInstructionsController = TextEditingController(
    text: _draft.presetInstructions,
  );
  late final _openAiUrlController = TextEditingController(
    text: _draft.openAiBaseUrl,
  );
  late final _openAiModelController = TextEditingController(
    text: _draft.openAiModel,
  );
  late final _openAiVoiceController = TextEditingController(
    text: _draft.openAiVoice,
  );
  late final _openAiInstructionsController = TextEditingController(
    text: _draft.openAiInstructions,
  );
  late final _customUrlController = TextEditingController(
    text: _draft.customUrl,
  );
  late final _customBodyController = TextEditingController(
    text: _draft.customBody,
  );
  late final _customContentTypeController = TextEditingController(
    text: _draft.customContentType,
  );
  late final _customFieldController = TextEditingController(
    text: _draft.customField,
  );
  final _credentialController = TextEditingController();
  final _customHeadersController = TextEditingController();
  final _previewTextController = TextEditingController(
    text: '你好，这是 MissionBook 当前朗读音色的试听效果。',
  );

  bool _clearCredential = false;
  bool _clearCustomHeaders = false;
  bool _saving = false;
  bool _previewing = false;
  bool _loadingVoices = false;
  List<AssistantSystemVoiceInfo> _systemVoices = const [];
  String? _error;
  String? _message;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    unawaited(_loadSystemVoices());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    for (final c in [
      _systemVoiceController,
      _presetModelController,
      _presetVoiceController,
      _presetInstructionsController,
      _openAiUrlController,
      _openAiModelController,
      _openAiVoiceController,
      _openAiInstructionsController,
      _customUrlController,
      _customBodyController,
      _customContentTypeController,
      _customFieldController,
      _credentialController,
      _customHeadersController,
      _previewTextController,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final latest = widget.controller.ttsSettings;
    if (latest == _synced) {
      setState(() {});
      return;
    }
    final dirty = _changed;
    setState(() {
      _synced = latest;
      if (!dirty) {
        _draft = latest;
        _syncControllersFromDraft();
      }
    });
  }

  void _syncControllersFromDraft() {
    _systemVoiceController.text = _draft.systemVoiceName;
    _presetModelController.text = _draft.presetModel;
    _presetVoiceController.text = _draft.presetVoice;
    _presetInstructionsController.text = _draft.presetInstructions;
    _openAiUrlController.text = _draft.openAiBaseUrl;
    _openAiModelController.text = _draft.openAiModel;
    _openAiVoiceController.text = _draft.openAiVoice;
    _openAiInstructionsController.text = _draft.openAiInstructions;
    _customUrlController.text = _draft.customUrl;
    _customBodyController.text = _draft.customBody;
    _customContentTypeController.text = _draft.customContentType;
    _customFieldController.text = _draft.customField;
  }

  bool get _changed =>
      _draft != _synced ||
      _credentialController.text.trim().isNotEmpty ||
      _clearCredential ||
      _customHeadersController.text.trim().isNotEmpty ||
      _clearCustomHeaders;

  void _updateDraft(AssistantTtsSettings next, {bool resetCredential = false}) {
    setState(() {
      _draft = next;
      if (resetCredential) {
        _credentialController.clear();
        _clearCredential = false;
      }
      _error = null;
      _message = null;
    });
  }

  Future<void> _loadSystemVoices() async {
    final output = widget.voiceOutput;
    if (output == null || _loadingVoices) return;
    setState(() => _loadingVoices = true);
    try {
      final voices = await output.listSystemVoices();
      if (!mounted) return;
      setState(() => _systemVoices = voices);
    } finally {
      if (mounted) setState(() => _loadingVoices = false);
    }
  }

  Future<void> _save() async {
    if (_saving || widget.controller.isBusy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
      _message = null;
    });
    try {
      final credRef = _draft.activeCredentialRef;
      final isCustom = _draft.source == AssistantTtsSource.custom;
      await widget.controller.saveTtsSettings(
        _draft,
        credentialRef: isCustom ? null : credRef,
        credentialValue: isCustom ? null : _credentialController.text.trim(),
        clearCredential: !isCustom && _clearCredential,
        customHeaders: isCustom ? _customHeadersController.text.trim() : null,
        clearCustomHeaders: isCustom && _clearCustomHeaders,
      );
      if (!mounted) return;
      setState(() {
        _synced = widget.controller.ttsSettings;
        _draft = _synced;
        _credentialController.clear();
        _customHeadersController.clear();
        _clearCredential = false;
        _clearCustomHeaders = false;
        _message = '朗读与音色设置已保存';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '音色设置未保存，请检查配置'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _togglePreview() async {
    final output = widget.voiceOutput;
    if (output == null) {
      setState(() => _error = '当前平台暂不支持朗读试听');
      return;
    }
    if (_previewing) {
      await output.stopSpeaking();
      if (mounted) setState(() => _previewing = false);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _previewing = true;
      _error = null;
      _message = null;
    });
    try {
      final sample = _previewTextController.text.trim().isEmpty
          ? '你好，这是 MissionBook 当前朗读音色的试听效果。'
          : _previewTextController.text.trim();
      final isCustom = _draft.source == AssistantTtsSource.custom;
      final overrideKey = !isCustom && _credentialController.text.trim().isNotEmpty
          ? _credentialController.text.trim()
          : null;
      final overrideHeaders =
          isCustom && _customHeadersController.text.trim().isNotEmpty
          ? _customHeadersController.text.trim()
          : null;
      await output.preview(
        settings: _draft,
        text: sample,
        rate: widget.controller.callSettings.speechRate.rate,
        overrideCredential: overrideKey,
        overrideCustomHeaders: overrideHeaders,
      );
      if (mounted) setState(() => _message = '试听播放完成');
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '试听失败，请检查音色配置与密钥'),
        );
      }
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_saving && !widget.controller.isBusy;
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return AssistantSettingsForm(
      title: '朗读与音色',
      changed: _changed,
      busy: !enabled,
      error: _error,
      message: _message,
      onSave: enabled && _changed ? _save : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSettingsSection(
            title: '语音来源',
            help: '聊天朗读与语音通话共用此处选择的音色；所有 TTS 密钥仅存本机安全存储，不参与本地备份或云端同步。',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前音色：${_draft.summaryLabel}',
                  key: const Key('tts-current-summary'),
                  style: text.titleSmall,
                ),
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  _draft.source.description,
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    for (final source in AssistantTtsSource.values)
                      ChoiceChip(
                        key: Key('tts-source-${source.name}'),
                        label: Text(source.label),
                        selected: _draft.source == source,
                        onSelected: enabled
                            ? (_) => _updateDraft(
                                _draft.copyWith(source: source),
                                resetCredential: true,
                              )
                            : null,
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppMetrics.sectionGap),
          _buildSourceConfigSection(context, enabled: enabled),
          const SizedBox(height: AppMetrics.sectionGap),
          AppSettingsSection(
            title: '试听与容错',
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_draft.source != AssistantTtsSource.system) ...[
                  AppSettingsRow(
                    key: const Key('tts-fallback-switch'),
                    icon: Icons.health_and_safety_outlined,
                    title: '失败时自动回退系统语音',
                    help: '当云端音色欠费、网络波动或认证失败时，自动改用设备离线语音朗读，不中断对话与通话。',
                    enabled: enabled,
                    onTap: enabled
                        ? () => _updateDraft(
                            _draft.copyWith(
                              fallbackToSystem: !_draft.fallbackToSystem,
                            ),
                          )
                        : null,
                    trailing: Switch(
                      value: _draft.fallbackToSystem,
                      onChanged: enabled
                          ? (value) => _updateDraft(
                              _draft.copyWith(fallbackToSystem: value),
                            )
                          : null,
                    ),
                  ),
                  appSettingsRowDivider,
                ],
                Padding(
                  padding: const EdgeInsets.all(AppMetrics.spaceLg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        key: const Key('tts-preview-text'),
                        controller: _previewTextController,
                        enabled: enabled,
                        maxLines: 2,
                        decoration: const InputDecoration(
                          labelText: '试听文本',
                          hintText: '输入一句用于试听当前音色的话',
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceMd),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.tonalIcon(
                          key: const Key('tts-preview-button'),
                          onPressed:
                              widget.voiceOutput == null ||
                                  (_saving && !_previewing)
                              ? null
                              : _togglePreview,
                          icon: Icon(
                            _previewing
                                ? Icons.stop_rounded
                                : Icons.play_arrow_rounded,
                            size: AppMetrics.iconMd,
                          ),
                          label: Text(_previewing ? '停止试听' : '试听当前音色'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceConfigSection(
    BuildContext context, {
    required bool enabled,
  }) => switch (_draft.source) {
    AssistantTtsSource.system => _buildSystemSection(context, enabled: enabled),
    AssistantTtsSource.deepseek => _buildDeepSeekSection(
      context,
      enabled: enabled,
    ),
    AssistantTtsSource.preset => _buildPresetSection(context, enabled: enabled),
    AssistantTtsSource.openai => _buildOpenAiSection(context, enabled: enabled),
    AssistantTtsSource.custom => _buildCustomSection(context, enabled: enabled),
  };

  Widget _buildSystemSection(BuildContext context, {required bool enabled}) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final visibleVoices = _systemVoices.take(24).toList(growable: false);
    return AppSettingsSection(
      title: '设备系统音色',
      help: '留空即跟随系统默认语音；可在下方选择本机已安装的离线或系统音色（Android TTS / Windows 语音）。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _loadingVoices
                      ? '正在读取设备已安装音色…'
                      : visibleVoices.isEmpty
                      ? '未检测到可选音色列表，将使用系统默认语音'
                      : '已检测到 ${_systemVoices.length} 个设备音色',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ),
              if (widget.voiceOutput != null)
                TextButton.icon(
                  onPressed: _loadingVoices ? null : _loadSystemVoices,
                  icon: const Icon(
                    Icons.refresh_rounded,
                    size: AppMetrics.iconSm,
                  ),
                  label: const Text('刷新'),
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              ChoiceChip(
                key: const Key('tts-system-voice-default'),
                label: const Text('系统默认'),
                selected: _draft.systemVoiceName.trim().isEmpty,
                onSelected: enabled
                    ? (_) {
                        _systemVoiceController.text = '';
                        _updateDraft(_draft.copyWith(systemVoiceName: ''));
                      }
                    : null,
              ),
              for (final voice in visibleVoices)
                ChoiceChip(
                  label: Text(voice.displayLabel),
                  selected: _draft.systemVoiceName.trim() == voice.name,
                  onSelected: enabled
                      ? (_) {
                          _systemVoiceController.text = voice.name;
                          _updateDraft(
                            _draft.copyWith(systemVoiceName: voice.name),
                          );
                        }
                      : null,
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-system-voice-input'),
            controller: _systemVoiceController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(systemVoiceName: value)),
            decoration: const InputDecoration(
              labelText: '系统音色名（留空跟随默认）',
              hintText: '例如 Microsoft Huihui Desktop 或系统语音包名',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDeepSeekSection(BuildContext context, {required bool enabled}) {
    final hasSavedKey = widget.controller.hasTtsCredential(
      AppStorageKeys.ttsDeepSeekApiKeyRef,
    );
    return AppSettingsSection(
      title: 'DeepSeek 语音配置',
      help: '直连 DeepSeek 官方语音合成接口，默认封装 24kHz 高清人声。',
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppMetrics.spaceLg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceSm,
                  children: [
                    for (final voice in deepSeekTtsVoices)
                      ChoiceChip(
                        key: Key('tts-deepseek-voice-${voice.id}'),
                        label: Text(
                          voice.note == null
                              ? voice.label
                              : '${voice.label} · ${voice.note}',
                        ),
                        selected: _draft.effectiveDeepSeekVoice == voice.id,
                        onSelected: enabled
                            ? (_) => _updateDraft(
                                _draft.copyWith(deepSeekVoice: voice.id),
                              )
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                _buildSecretInput(
                  context,
                  fieldKey: const Key('tts-deepseek-key'),
                  label: 'DeepSeek 语音独立 API Key（可选）',
                  hasSaved: hasSavedKey,
                  enabled: enabled,
                ),
              ],
            ),
          ),
          appSettingsRowDivider,
          AppSettingsRow(
            key: const Key('tts-deepseek-reuse-key'),
            icon: Icons.key_outlined,
            title: '未填独立 Key 时复用 DeepSeek 模型 Key',
            help: '仅在主动开启后才允许语音引擎读取你在「AI 模型」中配置的 DeepSeek 密钥。',
            enabled: enabled,
            onTap: enabled
                ? () => _updateDraft(
                    _draft.copyWith(
                      reuseDeepSeekModelKey: !_draft.reuseDeepSeekModelKey,
                    ),
                  )
                : null,
            trailing: Switch(
              value: _draft.reuseDeepSeekModelKey,
              onChanged: enabled
                  ? (value) => _updateDraft(
                      _draft.copyWith(reuseDeepSeekModelKey: value),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPresetSection(BuildContext context, {required bool enabled}) {
    final preset = _draft.preset;
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    final hasSavedKey = widget.controller.hasTtsCredential(
      preset.credentialRef,
    );
    return AppSettingsSection(
      title: '云端预设音色',
      help: '每个预设服务各自保存独立 API Key，互不干扰。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              for (final item in assistantTtsPresets)
                ChoiceChip(
                  key: Key('tts-preset-${item.id}'),
                  label: Text(item.name),
                  selected: preset.id == item.id,
                  onSelected: enabled
                      ? (_) {
                          _presetModelController.text = '';
                          _presetVoiceController.text = '';
                          _presetInstructionsController.text = '';
                          _updateDraft(
                            _draft.copyWith(
                              presetId: item.id,
                              presetModel: '',
                              presetVoice: '',
                              presetInstructions: '',
                            ),
                            resetCredential: true,
                          );
                        }
                      : null,
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            preset.description,
            style: text.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Text('选择音色', style: text.titleSmall),
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              for (final voice in preset.voices)
                ChoiceChip(
                  key: Key('tts-preset-voice-${voice.id}'),
                  label: Text(
                    voice.note == null
                        ? voice.label
                        : '${voice.label} · ${voice.note}',
                  ),
                  selected: _draft.effectivePresetVoice == voice.id,
                  onSelected: enabled
                      ? (_) {
                          _presetVoiceController.text = voice.id;
                          _updateDraft(_draft.copyWith(presetVoice: voice.id));
                        }
                      : null,
                ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-preset-voice-input'),
            controller: _presetVoiceController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(presetVoice: value)),
            decoration: InputDecoration(
              labelText: '音色 ID（留空使用预设默认：${preset.defaultVoice}）',
              hintText: preset.customVoiceHint ?? '可选择上方音色或直接输入自定义音色 ID',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-preset-model-input'),
            controller: _presetModelController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(presetModel: value)),
            decoration: InputDecoration(
              labelText: '模型名称（留空使用默认：${preset.defaultModel}）',
            ),
          ),
          if (preset.supportsInstructions) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            TextField(
              key: const Key('tts-preset-instructions'),
              controller: _presetInstructionsController,
              enabled: enabled,
              onChanged: (value) =>
                  _updateDraft(_draft.copyWith(presetInstructions: value)),
              decoration: InputDecoration(
                labelText: '说话语气 / 风格提示（可选）',
                hintText: preset.instructionHint,
              ),
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),
          _buildSecretInput(
            context,
            fieldKey: const Key('tts-preset-key'),
            label: '${preset.name} API Key',
            hasSaved: hasSavedKey,
            enabled: enabled,
          ),
        ],
      ),
    );
  }

  Widget _buildOpenAiSection(BuildContext context, {required bool enabled}) {
    final hasSavedKey = widget.controller.hasTtsCredential(
      AppStorageKeys.ttsOpenAiApiKeyRef,
    );
    return AppSettingsSection(
      title: 'OpenAI 兼容语音服务',
      help: '支持标准 `/audio/speech` 接口；公网地址须为 HTTPS，本机回环（localhost / 127.0.0.1）允许 HTTP 且免密钥。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('tts-openai-url'),
            controller: _openAiUrlController,
            enabled: enabled,
            keyboardType: TextInputType.url,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(openAiBaseUrl: value)),
            decoration: const InputDecoration(
              labelText: '接口地址（Base URL）',
              hintText: 'https://api.example.com/v1 或 http://127.0.0.1:8880/v1',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-openai-model'),
            controller: _openAiModelController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(openAiModel: value)),
            decoration: const InputDecoration(
              labelText: '模型名称',
              hintText: '例如 gpt-4o-mini-tts / kokoro / fish-speech',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-openai-voice'),
            controller: _openAiVoiceController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(openAiVoice: value)),
            decoration: const InputDecoration(
              labelText: '音色名称',
              hintText: '例如 coral / zf_xiaoxiao',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-openai-instructions'),
            controller: _openAiInstructionsController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(openAiInstructions: value)),
            decoration: const InputDecoration(
              labelText: '风格指令（可选）',
              hintText: '部分兼容服务支持的语气或朗读提示',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          _buildSecretInput(
            context,
            fieldKey: const Key('tts-openai-key'),
            label: _draft.openAiAllowsAnonymous
                ? 'API Key（本机回环可留空）'
                : 'API Key',
            hasSaved: hasSavedKey,
            enabled: enabled,
          ),
        ],
      ),
    );
  }

  Widget _buildCustomSection(BuildContext context, {required bool enabled}) {
    final hasSavedHeaders = widget.controller.hasTtsCredential(
      AppStorageKeys.ttsCustomHeadersRef,
    );
    final isPost = _draft.customMethod.toUpperCase() != 'GET';
    return AppSettingsSection(
      title: '自定义 HTTP 语音接口',
      help: '支持返回裸音频字节或 JSON（填写点分路径如 `output.audio.url` / `data.audio` 提取链接或 Base64）。',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSegmentedControl<String>(
            options: const {'POST': 'POST', 'GET': 'GET'},
            selected: isPost ? 'POST' : 'GET',
            onSelected: enabled
                ? (method) =>
                      _updateDraft(_draft.copyWith(customMethod: method))
                : (_) {},
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-custom-url'),
            controller: _customUrlController,
            enabled: enabled,
            keyboardType: TextInputType.url,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(customUrl: value)),
            decoration: InputDecoration(
              labelText: '接口 URL',
              hintText: isPost
                  ? 'https://tts.example.com/synthesize'
                  : 'https://tts.example.com/say?text={text}',
            ),
          ),
          if (isPost) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            TextField(
              key: const Key('tts-custom-content-type'),
              controller: _customContentTypeController,
              enabled: enabled,
              onChanged: (value) =>
                  _updateDraft(_draft.copyWith(customContentType: value)),
              decoration: const InputDecoration(
                labelText: 'Content-Type',
                hintText: 'application/json',
              ),
            ),
            const SizedBox(height: AppMetrics.spaceMd),
            TextField(
              key: const Key('tts-custom-body'),
              controller: _customBodyController,
              enabled: enabled,
              maxLines: 3,
              onChanged: (value) =>
                  _updateDraft(_draft.copyWith(customBody: value)),
              decoration: const InputDecoration(
                labelText: '请求体模板（用 {text} 表示朗读文本）',
                hintText: '{"input": "{text}"}',
              ),
            ),
          ],
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-custom-field'),
            controller: _customFieldController,
            enabled: enabled,
            onChanged: (value) =>
                _updateDraft(_draft.copyWith(customField: value)),
            decoration: const InputDecoration(
              labelText: 'JSON 音频字段路径（直接返回二进制音频时留空）',
              hintText: '例如 data.audio 或 output.audio.url',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('tts-custom-headers'),
            controller: _customHeadersController,
            enabled: enabled,
            maxLines: 3,
            onChanged: (_) => setState(() {
              _clearCustomHeaders = false;
              _error = null;
              _message = null;
            }),
            decoration: InputDecoration(
              labelText: '自定义请求头（每行一项 Header: Value，安全存储不进备份）',
              hintText: hasSavedHeaders && !_clearCustomHeaders
                  ? '已保存自定义请求头，留空保持不变'
                  : 'Authorization: Bearer ...',
            ),
          ),
          if (hasSavedHeaders && !_clearCustomHeaders) ...[
            const SizedBox(height: AppMetrics.spaceXs),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: enabled
                    ? () => setState(() {
                        _customHeadersController.clear();
                        _clearCustomHeaders = true;
                      })
                    : null,
                child: const Text('清除已保存请求头'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSecretInput(
    BuildContext context, {
    required Key fieldKey,
    required String label,
    required bool hasSaved,
    required bool enabled,
  }) {
    final colors = context.appColors;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: fieldKey,
          controller: _credentialController,
          enabled: enabled,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => setState(() {
            _clearCredential = false;
            _error = null;
            _message = null;
          }),
          decoration: InputDecoration(
            labelText: label,
            hintText: hasSaved && !_clearCredential
                ? '已保存，留空保持不变'
                : '输入后点击保存，仅存本机安全存储',
          ),
        ),
        if (hasSaved && !_clearCredential)
          Padding(
            padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
            child: Row(
              children: [
                Text(
                  '已配置本机密钥',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                TextButton(
                  onPressed: enabled
                      ? () => setState(() {
                          _credentialController.clear();
                          _clearCredential = true;
                        })
                      : null,
                  child: const Text('清除密钥'),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
