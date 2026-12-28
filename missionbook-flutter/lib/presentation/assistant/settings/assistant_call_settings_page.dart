import 'package:flutter/material.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_settings.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_help_label.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/detail_pane.dart';
import 'assistant_settings_form.dart';
import 'assistant_speech_settings_page.dart';
import 'assistant_voice_output_settings_page.dart';

/// 语音通话行为：停顿判停、插话打断、口语化回答与系统朗读。
class AssistantCallSettingsPage extends StatelessWidget {
  const AssistantCallSettingsPage({super.key, required this.controller});

  final AssistantController controller;

  @override
  Widget build(BuildContext context) => AssistantSettingsLoader(
    controller: controller,
    title: '语音通话',
    builder: (_) => _CallSettingsForm(controller: controller),
  );
}

class _CallSettingsForm extends StatefulWidget {
  const _CallSettingsForm({required this.controller});

  final AssistantController controller;

  @override
  State<_CallSettingsForm> createState() => _CallSettingsFormState();
}

class _CallSettingsFormState extends State<_CallSettingsForm> {
  late AssistantCallSettings _draft = widget.controller.callSettings;
  late AssistantCallSettings _synced = _draft;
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
    final latest = widget.controller.callSettings;
    if (latest == _synced) {
      setState(() {});
      return;
    }
    final dirty = _draft != _synced;
    setState(() {
      _synced = latest;
      if (!dirty) _draft = latest;
    });
  }

  bool get _changed => _draft != _synced;

  void _update(AssistantCallSettings next) {
    setState(() {
      _draft = next;
      _error = null;
      _result = null;
    });
  }

  Future<void> _save() async {
    if (_saving || widget.controller.isBusy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      await widget.controller.saveCallSettings(_draft);
      if (!mounted) return;
      setState(() {
        _synced = widget.controller.callSettings;
        _draft = _synced;
        _result = '通话设置已保存';
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '通话设置未保存，请重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_saving && !widget.controller.isBusy;
    return AssistantSettingsForm(
      title: '语音通话',
      changed: _changed,
      busy: !enabled,
      error: _error,
      message: _result,
      onSave: enabled && _changed ? _save : null,
      child: AppSettingsGrid(
        children: [
          AppSettingsSection(
            title: '对话行为',
            help: '通话中如何判断说完、何时允许插话以及助手的回答风格。',
            child: AppSettingsCardColumn(
              children: [
                _ChoiceBlock(
                  icon: Icons.timer_outlined,
                  label: '停顿多久算说完',
                  help: '静音达到设定时长后把这一句发给助手。容易被打断可选择更长的档位。',
                  child: AppSegmentedControl<AssistantCallPause>(
                    options: {
                      for (final pause in AssistantCallPause.values)
                        pause: pause.label,
                    },
                    selected: _draft.pause,
                    optionKey: (pause) => Key('call-pause-${pause.name}'),
                    onSelected: enabled
                        ? (pause) => _update(_draft.copyWith(pause: pause))
                        : (_) {},
                  ),
                ),
                AppSettingsRow(
                  key: const Key('call-barge-in'),
                  icon: Icons.record_voice_over_outlined,
                  title: '插话打断',
                  help: '播报期间开口可停止朗读并接管下一轮。回声消除效果未确认的设备会暂时关闭插话，可手动停止朗读。',
                  trailing: Switch(
                    value: _draft.bargeIn,
                    onChanged: enabled
                        ? (value) => _update(_draft.copyWith(bargeIn: value))
                        : null,
                  ),
                ),
                AppSettingsRow(
                  key: const Key('call-spoken'),
                  icon: Icons.short_text,
                  title: '口语化回答',
                  help: '通话第一条消息附带提示，请助手简短口语回答，少用 Markdown、列表或代码块。',
                  trailing: Switch(
                    value: _draft.spoken,
                    onChanged: enabled
                        ? (value) => _update(_draft.copyWith(spoken: value))
                        : null,
                  ),
                ),
              ],
            ),
          ),
          AppSettingsSection(
            title: '语音播报',
            help: '系统朗读的语速与默认出声方式。',
            child: AppSettingsCardColumn(
              children: [
                _ChoiceBlock(
                  icon: Icons.speed_outlined,
                  label: '朗读语速',
                  help: '调整系统语音引擎的播报速度，下一句起生效。',
                  child: AppSegmentedControl<AssistantCallSpeechRate>(
                    options: {
                      for (final rate in AssistantCallSpeechRate.values)
                        rate: rate.label,
                    },
                    selected: _draft.speechRate,
                    optionKey: (rate) => Key('call-rate-${rate.name}'),
                    onSelected: enabled
                        ? (rate) => _update(_draft.copyWith(speechRate: rate))
                        : (_) {},
                  ),
                ),
                AppSettingsRow(
                  key: const Key('call-speaker'),
                  icon: Icons.volume_up_outlined,
                  title: '默认免提',
                  help: '通话默认使用扬声器；连接耳机时优先耳机，通话中可随时切换免提与听筒。',
                  trailing: Switch(
                    value: _draft.speaker,
                    onChanged: enabled
                        ? (value) => _update(_draft.copyWith(speaker: value))
                        : null,
                  ),
                ),
                AppSettingsRow(
                  key: const Key('call-voice-output-entry'),
                  icon: Icons.record_voice_over_outlined,
                  title: '朗读与音色',
                  value: widget.controller.ttsSettings.summaryLabel,
                  help: '配置系统语音或 DeepSeek、小米 MiMo、OpenAI、硅基流动等扩展音色',
                  enabled: enabled,
                  onTap: () => openDetailPane<void>(
                    context,
                    label: '朗读与音色',
                    builder: (_) => AssistantVoiceOutputSettingsPage(
                      controller: widget.controller,
                    ),
                  ),
                ),
              ],
            ),
          ),
          AppSettingsSection(
            title: '语音识别',
            help: '通话与语音输入共用「语音输入」页中的离线模型或转写服务。',
            child: AppSettingsRow(
              key: const Key('call-speech-entry'),
              icon: Icons.mic_none_outlined,
              title: '识别方式',
              value: widget.controller.speechSettings.useTranscription
                  ? '录音转写'
                  : '离线识别',
              help: '配置离线语音模型或在线录音转写服务',
              enabled: enabled,
              onTap: () => openDetailPane<void>(
                context,
                label: '语音输入',
                builder: (_) =>
                    AssistantSpeechSettingsPage(controller: widget.controller),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 设置卡片里的控制项：标题与说明收进问号提示，下方放控件。
class _ChoiceBlock extends StatelessWidget {
  const _ChoiceBlock({
    required this.icon,
    required this.label,
    required this.help,
    required this.child,
  });

  final IconData icon;
  final String label;
  final String help;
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
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          child,
        ],
      ),
    );
  }
}
