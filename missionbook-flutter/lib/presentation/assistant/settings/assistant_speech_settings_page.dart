import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_speech.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../application/settings/app_settings_index.dart';
import '../../../application/platform/speech_model_store.dart';
import '../../../application/platform/platform_ports.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';
import '../entry/assistant_scope.dart';
import '../shared/assistant_display_widgets.dart';
import 'assistant_settings_form.dart';

/// 语音方式、离线模型与转写凭据的独立设置页。
class AssistantSpeechSettingsPage extends StatelessWidget {
  const AssistantSpeechSettingsPage({
    super.key,
    required this.controller,
    this.createVoiceTest,
  });
  final AssistantController controller;
  final AssistantVoiceController Function()? createVoiceTest;
  static AppSettingsRow entry(
    BuildContext context, {
    required Key key,
    required AssistantController controller,
    required bool enabled,
  }) => AppSettingsRow.link(
    context,
    AppSettingEntryId.assistantSpeechInput,
    key: key,
    icon: Icons.mic_outlined,
    value: controller.speechSettings.useTranscription ? '录音转写' : '离线识别',
    enabled: enabled,
    builder: (_) => AssistantSpeechSettingsPage(controller: controller),
  );

  @override
  Widget build(BuildContext context) => AssistantSettingsLoader(
    controller: controller,
    title: '语音输入',
    builder: (_) => _SpeechForm(
      controller: controller,
      createVoiceTest:
          createVoiceTest ?? AssistantScope.maybeOf(context)?.createVoiceTest,
    ),
  );
}

class _SpeechForm extends StatefulWidget {
  const _SpeechForm({required this.controller, this.createVoiceTest});
  final AssistantController controller;
  final AssistantVoiceController Function()? createVoiceTest;
  @override
  State<_SpeechForm> createState() => _SpeechFormState();
}

class _SpeechFormState extends State<_SpeechForm> {
  late final _speechEndpoint = TextEditingController(
    text: widget.controller.speechSettings.endpoint,
  );
  late final _speechModel = TextEditingController(
    text: widget.controller.speechSettings.model,
  );
  final _speechCredential = TextEditingController();
  late bool _transcription = widget.controller.speechSettings.useTranscription;
  bool _saving = false, _showKey = false;
  String? _result, _error;
  String? _validationError(AssistantSpeechSettings draft) {
    try {
      draft.validate();
      return null;
    } on ArgumentError catch (error) {
      return userErrorMessage(error, fallback: '请检查转写设置');
    }
  }

  void _changedListener() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    for (final field in [_speechEndpoint, _speechModel, _speechCredential]) {
      field.addListener(_changedListener);
    }
    widget.controller.addListener(_changedListener);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changedListener);
    for (final field in [_speechEndpoint, _speechModel, _speechCredential]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = AssistantSpeechSettings(
      useTranscription: _transcription,
      endpoint: _speechEndpoint.text.trim(),
      model: _speechModel.text.trim(),
    );
    final saved = widget.controller.speechSettings;
    final changed =
        draft.useTranscription != saved.useTranscription ||
        draft.endpoint != saved.endpoint ||
        draft.model != saved.model ||
        _speechCredential.text.isNotEmpty;
    final validation = changed ? _validationError(draft) : null;
    return AssistantSettingsForm(
      title: '语音输入',
      changed: changed,
      busy: _saving || widget.controller.isBusy,
      error: _error ?? validation,
      message: _result,
      onSave: changed && validation == null ? () => _save(draft) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildSpeechSection(),
          if (widget.createVoiceTest != null) ...[
            const SizedBox(height: AppMetrics.spaceLg),
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: AppSettingsRow(
                key: const Key('assistant-speech-test'),
                icon: Icons.mic_outlined,
                title: '试用语音',
                help: changed ? '请先保存当前修改' : '录音并检查识别文字',
                enabled: !_saving && !widget.controller.isBusy && !changed,
                onTap: () => openDetailPane<void>(
                  context,
                  label: '试用语音',
                  builder: (_) => AssistantSpeechTestPage(
                    createVoice: widget.createVoiceTest!,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _save(
    AssistantSpeechSettings settings, {
    bool clearKey = false,
  }) async {
    if (_saving || widget.controller.isBusy) return;
    FocusScope.of(context).unfocus();
    final credential = _speechCredential.text.trim();
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      await widget.controller.saveSpeechSettings(
        settings,
        credential: clearKey
            ? ''
            : credential.isEmpty
            ? null
            : credential,
      );
      if (mounted) {
        _speechCredential.clear();
        setState(() => _result = clearKey ? '已清除转写 Key' : '设置已保存');
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(
            error,
            fallback: clearKey ? '清除失败，请重试' : '设置未保存，请重试',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearSpeechKey() async {
    final accepted = await AppConfirmDialog.show(
      context: context,
      title: '清除转写 Key？',
      message: '清除后，需认证的转写服务将无法使用。',
      cancelText: '保留 Key',
      confirmText: '清除 Key',
    );
    if (!accepted || !mounted) return;
    // 清除凭据不会顺带提交尚未保存的转写地址或模型草稿。
    await _save(widget.controller.speechSettings, clearKey: true);
  }

  Widget _buildSpeechSection() => AppSectionCard(
    padding: const EdgeInsets.all(AppMetrics.spaceLg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('语音输入', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: AppMetrics.spaceMd),
        AppDropdownFormField<bool>(
          key: const Key('assistant-speech-mode'),
          initialValue: _transcription,
          isExpanded: true,
          decoration: const InputDecoration(labelText: '识别方式'),
          items: const [
            DropdownMenuItem(value: false, child: Text('离线语音')),
            DropdownMenuItem(value: true, child: Text('录音转写服务')),
          ],
          onChanged: _saving || widget.controller.isBusy
              ? null
              : (value) => setState(() => _transcription = value ?? false),
        ),
        const SizedBox(height: AppMetrics.spaceMd),
        if (!_transcription) ...[
          if (kIsWeb) ...[
            Text(
              '网页端暂不支持离线语音模型，建议切换为「录音转写服务」并配置转写接口。',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: context.appColors.textSecondary,
              ),
            ),
            const SizedBox(height: AppMetrics.spaceSm),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                onPressed: _saving || widget.controller.isBusy
                    ? null
                    : () => setState(() => _transcription = true),
                child: const Text('切换到录音转写服务'),
              ),
            ),
          ] else
            const OfflineSpeechModelSection(),
        ] else ...[
          Text(
            '录音最长 50 秒；录音会发送到你配置的转写服务，使用独立 API Key。',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            controller: _speechEndpoint,
            enabled: !_saving && !widget.controller.isBusy,
            key: const Key('assistant-speech-endpoint'),
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '完整转写地址',
              hintText: 'https://服务地址/v1/audio/transcriptions',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            controller: _speechModel,
            enabled: !_saving && !widget.controller.isBusy,
            key: const Key('assistant-speech-model'),
            decoration: const InputDecoration(
              labelText: '转写模型名称',
              hintText: '填写服务支持的语音模型',
            ),
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            controller: _speechCredential,
            enabled: !_saving && !widget.controller.isBusy,
            key: const Key('assistant-speech-credential'),
            obscureText: !_showKey,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: '转写 API Key',
              suffixIcon: IconButton(
                tooltip: _showKey ? '隐藏 Key' : '显示 Key',
                onPressed: () => setState(() => _showKey = !_showKey),
                icon: Icon(
                  _showKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
              ),
              hintText: widget.controller.hasTranscriptionCredential
                  ? '已保存，留空保留'
                  : '本机免认证服务可留空',
            ),
          ),
          if (widget.controller.hasTranscriptionCredential)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _saving || widget.controller.isBusy
                    ? null
                    : _clearSpeechKey,
                child: const Text('清除转写 Key'),
              ),
            ),
          const SizedBox(height: AppMetrics.spaceSm),
          const Text('浏览器需服务允许 CORS；本机 HTTP 仅限 localhost。'),
        ],
      ],
    ),
  );
}

/// 用户主动下载离线模型；离开这一区域会取消尚未完成的下载。
class OfflineSpeechModelSection extends StatefulWidget {
  const OfflineSpeechModelSection({super.key, this.store});

  final SpeechModelStore? store;

  @override
  State<OfflineSpeechModelSection> createState() =>
      _OfflineSpeechModelSectionState();
}

class _OfflineSpeechModelSectionState extends State<OfflineSpeechModelSection> {
  late final SpeechModelStore _store =
      widget.store ?? PlatformPortsScope.of(context).speechModels;
  bool _checking = true;
  bool _installed = false;
  bool _downloading = false;
  bool _cancelling = false;
  int _received = 0;
  int _total = 0;
  String? _message;
  DateTime? _lastProgress;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    try {
      final installed =
          _store.supported && await _store.findInstalled() != null;
      if (mounted) setState(() => _installed = installed);
    } catch (_) {
      if (mounted) setState(() => _message = '无法检查模型文件，请稍后重试。');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _download() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _cancelling = false;
      _message = null;
      _received = 0;
      _total = _store.downloadBytes;
      _lastProgress = null;
    });
    try {
      await _store.download(
        onProgress: (received, total) {
          if (!mounted) return;
          final now = DateTime.now();
          if (received != total &&
              _lastProgress != null &&
              now.difference(_lastProgress!).inMilliseconds < 150) {
            return;
          }
          _lastProgress = now;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (mounted) setState(() => _installed = true);
    } on SpeechModelDownloadCancelled {
      if (mounted) setState(() => _message = '下载已取消，可随时重新下载。');
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on TimeoutException {
      if (mounted) setState(() => _message = '下载超时，请检查网络后重试。');
    } catch (_) {
      if (mounted) {
        setState(() => _message = '下载失败，请检查网络与可用存储空间后重试。');
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  void dispose() {
    _store.cancelDownload();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_store.supported) {
      return const Text('当前平台不支持离线语音。');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _checking
              ? '正在检查离线模型…'
              : _installed
              ? '离线模型已就绪 · 无网可用'
              : '离线模型未下载（可选）',
          key: const Key('offline-model-status'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: AppMetrics.spaceSm),
        const Text('中文离线识别（约 230 MB），下载后无需联网。'),
        if (_downloading) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          LinearProgressIndicator(
            value: _total > 0 ? _received / _total : null,
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            _cancelling
                ? '正在取消下载…'
                : _received == _total && _total > 0
                ? '正在校验模型…'
                : '${(_received / 1048576).toStringAsFixed(1)} / ${(_total / 1048576).toStringAsFixed(1)} MB',
            key: const Key('offline-model-progress'),
          ),
          TextButton(
            key: const Key('offline-model-cancel'),
            onPressed: _cancelling
                ? null
                : () {
                    setState(() => _cancelling = true);
                    _store.cancelDownload();
                  },
            child: const Text('取消下载'),
          ),
        ] else if (!_checking && !_installed) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          OutlinedButton.icon(
            key: const Key('offline-model-download'),
            onPressed: _download,
            icon: const Icon(Icons.download_outlined),
            label: const Text('下载离线模型（约 230 MB）'),
          ),
        ],
        if (_message != null) ...[
          const SizedBox(height: AppMetrics.spaceSm),
          Text(_message!, key: const Key('offline-model-message')),
        ],
      ],
    );
  }
}

/// 独立录音试用，只展示识别结果；不修改聊天草稿，不创建会话。
class AssistantSpeechTestPage extends StatefulWidget {
  const AssistantSpeechTestPage({super.key, required this.createVoice});
  final AssistantVoiceController Function() createVoice;
  @override
  State<AssistantSpeechTestPage> createState() =>
      _AssistantSpeechTestPageState();
}

class _AssistantSpeechTestPageState extends State<AssistantSpeechTestPage>
    with WidgetsBindingObserver {
  late final _voice = widget.createVoice();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_voice.cancel());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _voice.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '试用语音',
      maxContentWidth: AppLayout.settingsFormMaxWidth,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: pageContentMaxWidth(
              context,
              AppLayout.settingsFormMaxWidth,
            ),
          ),
          child: AnimatedBuilder(
            animation: _voice,
            builder: (context, _) => ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                AppSectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '使用已保存的识别方式与服务。转写服务会接收本次录音。',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      if (_voice.occupiedElsewhere)
                        const Text('其他语音输入正在使用麦克风，请结束后再试。')
                      else
                        AssistantVoiceStatus(
                          voice: _voice,
                          onCancel: _voice.active ? _voice.cancel : null,
                        ),
                      if (_voice.error != null) ...[
                        const SizedBox(height: AppMetrics.spaceSm),
                        Text(
                          _voice.error!,
                          key: const Key('speech-test-error'),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: context.appColors.error),
                        ),
                      ],
                      const SizedBox(height: AppMetrics.spaceLg),
                      if (_voice.text.isNotEmpty) ...[
                        SelectableText(
                          _voice.text,
                          key: const Key('speech-test-result'),
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                        const SizedBox(height: AppMetrics.spaceLg),
                      ],
                      FilledButton.icon(
                        key: const Key('speech-test-record'),
                        onPressed: _voice.busy
                            ? null
                            : _voice.listening
                            ? _voice.stop
                            : _voice.start,
                        icon: Icon(
                          _voice.listening
                              ? Icons.stop_rounded
                              : Icons.mic_outlined,
                        ),
                        label: Text(_voice.listening ? '停止并识别' : '开始录音'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
