import '../../widgets/app_sheets.dart';
import '../../../application/errors/user_error_message.dart';
import 'dart:async';
import 'dart:convert';

import '../../../application/assistant/assistant_media.dart';
import '../../../application/platform/platform_ports.dart';

import '../../records/settings/memory_page.dart';
import '../../records/settings/web_settings_page.dart';
import '../../records/analysis/analysis_settings_page.dart';
import '../../records/shared/record_shared.dart';
import 'assistant_persona_text_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../shared/assistant_display_widgets.dart';
import '../entry/assistant_scope.dart';
import '../../me/data_backup_page.dart';
import 'assistant_model_settings_page.dart';
import 'assistant_execution_settings_page.dart';
import 'planning_schedules_page.dart';
import 'planning_skills_page.dart';
import 'assistant_settings_form.dart';
import 'assistant_supervision_page.dart';
import 'assistant_speech_settings_page.dart';
import 'assistant_call_settings_page.dart';
import 'assistant_voice_output_settings_page.dart';
import 'assistant_planning_settings.dart';
import 'assistant_permission_setting_tile.dart';
import '../../../application/settings/device_capability_service.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../assistant/settings/development_mode_settings_page.dart';
import '../../../application/assistant/development_mode_controller.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_ports.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/detail_pane.dart';

/// 助手设置页的初始定位分区；用于外壳一次性定位到语音设置，无需轮询扫描。
enum AssistantSettingsSection { general, speech }

class AssistantSettingsPage extends StatelessWidget {
  const AssistantSettingsPage({
    super.key,
    required this.controller,
    this.pickAvatar,
    this.development,
    this.initialSection,
  });

  final AssistantController controller;
  final Future<AssistantAttachment?> Function()? pickAvatar;

  /// 助手页或设置中心传入同一个开发模式状态所有者。
  ///
  /// 没有共享控制器（例如页面预览）时不显示开发入口，避免再创建一个
  /// 会与聊天页竞争原生进程的第二所有者。
  final DevelopmentModeController? development;

  /// 需要首次打开就定位到的分区；为空时保持页面顶部。
  final AssistantSettingsSection? initialSection;

  @override
  Widget build(BuildContext context) => AssistantSettingsLoader(
    key: ObjectKey(controller),
    controller: controller,
    title: '助手设置',
    builder: (_) => _GeneralSettings(this),
  );
}

class _GeneralSettings extends StatefulWidget {
  const _GeneralSettings(this.page);
  final AssistantSettingsPage page;

  @override
  State<_GeneralSettings> createState() => _AssistantSettingsPageState();
}

class _AssistantSettingsPageState extends State<_GeneralSettings>
    with WidgetsBindingObserver {
  final _speechEntry = GlobalKey();
  late final _controller = widget.page.controller;
  late final _personaName = TextEditingController(
    text: _controller.persona.name,
  );
  late final _userAddress = TextEditingController(
    text: _controller.persona.userAddress,
  );
  late AssistantRole _role = _controller.persona.role;
  late AssistantReplyStyle _replyStyle = _controller.persona.replyStyle;
  late String _skillsMarkdown = _controller.persona.skillsMarkdown;
  late String? _customRole = _controller.persona.customRole;
  late String? _customReplyStyle = _controller.persona.customReplyStyle;
  late AssistantAvatar _avatar = _controller.persona.avatar;
  late String? _customAvatarBase64 = _controller.persona.customAvatarBase64;
  bool _pickingAvatar = false;
  late AssistantPermissionMode _permission = _controller.permissionMode;
  late AssistantPersona _syncedPersona = _controller.persona;
  late AssistantPermissionMode _syncedPermission = _controller.permissionMode;
  bool _saving = false;
  String? _error;
  String? _result;
  bool? _overlayEnabled;
  bool _overlayBusy = false;
  DeviceCapabilityService? _capabilities;
  bool _overlayRequested = false;

  bool get _overlaySupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  void _onCapabilitiesChanged() {
    if (!mounted) return;
    final enabled = _capabilities?.overlayEnabled;
    if (enabled != _overlayEnabled) {
      setState(() => _overlayEnabled = enabled);
    }
  }

  Future<void> _loadOverlay() async {
    final capabilities = _capabilities;
    if (capabilities != null) {
      await capabilities.refresh();
      if (mounted) {
        setState(() => _overlayEnabled = capabilities.overlayEnabled);
      }
      return;
    }
    try {
      final enabled = await DeviceOverlayBridge.isAssistantOverlayEnabled();
      if (mounted) setState(() => _overlayEnabled = enabled);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '读取悬浮窗状态失败'));
      }
    } on MissingPluginException {
      if (mounted) setState(() => _error = '当前设备不支持悬浮窗');
    }
  }

  Future<void> _toggleOverlay() async {
    if (_overlayBusy) return;
    setState(() => _overlayBusy = true);
    try {
      final capabilities = _capabilities;
      final enabled = capabilities != null
          ? await capabilities.toggleAssistantOverlay()
          : await DeviceOverlayBridge.toggleAssistantOverlay();
      if (mounted) setState(() => _overlayEnabled = enabled);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '悬浮窗设置失败，请重试'),
        );
      }
    } finally {
      if (mounted) setState(() => _overlayBusy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    for (final field in [_personaName, _userAddress]) {
      field.addListener(_fieldChanged);
    }
    _controller.addListener(_onControllerChanged);
    if (widget.page.initialSection == AssistantSettingsSection.speech) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _speechEntry.currentContext;
        if (target != null) {
          Scrollable.ensureVisible(
            target,
            duration: AppMotion.standard,
            curve: AppMotion.curve,
            alignment: 0.2,
          );
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final capabilities = AssistantScope.maybeOf(context)?.deviceCapabilities;
    if (!identical(capabilities, _capabilities)) {
      _capabilities?.removeListener(_onCapabilitiesChanged);
      _capabilities = capabilities;
      _capabilities?.addListener(_onCapabilitiesChanged);
      if (capabilities != null) {
        _overlayEnabled = capabilities.overlayEnabled ?? _overlayEnabled;
        if (_overlaySupported) unawaited(capabilities.refresh());
      }
    }
    if (!_overlayRequested && _overlaySupported) {
      _overlayRequested = true;
      if (_capabilities == null) unawaited(_loadOverlay());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_overlayBusy) {
      if (_overlaySupported) unawaited(_loadOverlay());
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final latestPersona = _controller.persona;
    final latestPermission = _controller.permissionMode;
    final personaDirty = !mapEquals(
      _readPersona().toJson(),
      _syncedPersona.toJson(),
    );
    final permissionDirty = _permission != _syncedPermission;
    if (!personaDirty && !_syncedPersona.sameContent(latestPersona)) {
      _applyPersonaToForm(latestPersona);
    }
    if (!permissionDirty && _syncedPermission != latestPermission) {
      _permission = latestPermission;
      _syncedPermission = latestPermission;
    }
    setState(() {});
  }

  void _applyPersonaToForm(AssistantPersona persona) {
    _syncedPersona = persona;
    _personaName.text = persona.name;
    _userAddress.text = persona.userAddress;
    _role = persona.role;
    _replyStyle = persona.replyStyle;
    _skillsMarkdown = persona.skillsMarkdown;
    _customRole = persona.customRole;
    _customReplyStyle = persona.customReplyStyle;
    _avatar = persona.avatar;
    _customAvatarBase64 = persona.customAvatarBase64;
  }

  void _fieldChanged() {
    if (mounted) setState(() {});
  }

  AssistantPersona _readPersona() => AssistantPersona(
    name: _personaName.text.trim(),
    userAddress: _userAddress.text.trim(),
    role: _role,
    replyStyle: _replyStyle,
    skillsMarkdown: _skillsMarkdown.trim(),
    customRole: _customRole,
    customReplyStyle: _customReplyStyle,
    avatar: _avatar,
    customAvatarBase64: _customAvatarBase64,
  );
  String? _validationError(AssistantPersona draft) {
    try {
      draft.validate();
      return null;
    } on ArgumentError catch (error) {
      return userErrorMessage(error, fallback: '角色设置无效');
    }
  }

  @override
  void dispose() {
    _capabilities?.removeListener(_onCapabilitiesChanged);
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChanged);
    _personaName.dispose();
    _userAddress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = _readPersona();
    final personaChanged = !mapEquals(
      draft.toJson(),
      _controller.persona.toJson(),
    );
    final changed = personaChanged || _permission != _controller.permissionMode;
    final validation = changed ? _validationError(draft) : null;
    final scope = AssistantScope.maybeOf(context);
    final hasBackup = scope?.backup != null && scope?.device != null;
    final records = RecordScope.maybeOf(context);
    return AssistantSettingsForm(
      title: '助手设置',
      maxContentWidth: AppLayout.settingsMaxWidth,
      changed: changed,
      busy: _saving || _pickingAvatar,
      error: _error ?? validation,
      message: _result,
      onSave: _controller.isBusy || !changed || validation != null
          ? null
          : () => _save(personaChanged ? draft : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 角色是设置页首要内容：宽屏也置于顶部全宽，不与能力区并排下沉。
          AppSettingsSection(
            title: 'AI 助手',
            padding: EdgeInsets.zero,
            child: _buildPersonaSection(draft),
          ),
          const SizedBox(height: AppMetrics.sectionGap),
          AppSettingsGrid(
            children: [
              AppSettingsSection(
                title: 'AI 能力',
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    AppSettingsRow(
                      key: const Key('assistant-model-settings-entry'),
                      icon: Icons.auto_awesome_outlined,
                      title: 'AI 模型',
                      value:
                          _controller.providerCatalog
                              .modelOfProfile(_controller.defaultProfileId)
                              ?.label ??
                          '未选择默认模型',
                      help:
                          '当前已配置 ${_controller.providerCatalog.providers.where((provider) => !provider.archived).length} 个服务，点击管理默认模型、摘要模型与服务商',
                      onTap: _saving || _controller.isBusy
                          ? null
                          : () => openDetailPane<void>(
                              context,
                              label: 'AI 模型',
                              builder: (_) => AssistantModelSettingsPage(
                                controller: _controller,
                              ),
                            ),
                    ),
                    appSettingsRowDivider,
                    AppSettingsRow(
                      key: const Key('assistant-execution-settings-entry'),
                      icon: Icons.tune_outlined,
                      title: '执行循环与上下文',
                      value: _controller.executionPolicy.summaryLabel,
                      help: '配置单轮工具步数上限、重复提醒与熔断、自动压缩水位和持续目标续轮预算',
                      onTap: _saving || _controller.isBusy
                          ? null
                          : () => openDetailPane<void>(
                              context,
                              label: '执行循环与上下文',
                              builder: (_) => AssistantExecutionSettingsPage(
                                controller: _controller,
                              ),
                            ),
                    ),
                    appSettingsRowDivider,
                    AppSettingsRow(
                      icon: Icons.menu_book_outlined,
                      title: '规划技能',
                      help: '查看助手可按需加载的操作指南',
                      onTap: () => openDetailPane<void>(
                        context,
                        label: '规划技能',
                        builder: (_) =>
                            PlanningSkillsPage(catalog: _controller.skills),
                      ),
                    ),
                    if (_controller.planningSchedules != null) ...[
                      appSettingsRowDivider,
                      AppSettingsRow(
                        key: const Key('assistant-planning-schedules-entry'),
                        icon: Icons.schedule_send_outlined,
                        title: '定时任务',
                        value: () {
                          final activeCount = _controller
                              .planningSchedules!
                              .tasks
                              .where((t) => t.enabled)
                              .length;
                          return activeCount > 0 ? '$activeCount 个启用' : '未启用';
                        }(),
                        help: '管理规划模式与开发环境（DSH）的定时触发任务与投递历史',
                        onTap: () => openDetailPane<void>(
                          context,
                          label: '定时任务',
                          builder: (_) => PlanningSchedulesPage(
                            controller: _controller,
                            development: widget.page.development,
                          ),
                        ),
                      ),
                    ],
                    appSettingsRowDivider,
                    KeyedSubtree(
                      key: _speechEntry,
                      child: AppSettingsRow(
                        key: const Key('assistant-speech-settings-entry'),
                        icon: Icons.mic_outlined,
                        title: '语音输入',
                        value:
                            widget
                                .page
                                .controller
                                .speechSettings
                                .useTranscription
                            ? '录音转写'
                            : '离线识别',
                        help: '配置离线语音识别或在线录音转写服务',
                        onTap: _saving || _controller.isBusy
                            ? null
                            : () => openDetailPane<void>(
                                context,
                                label: '语音输入',
                                builder: (_) => AssistantSpeechSettingsPage(
                                  controller: _controller,
                                  createVoiceTest: scope?.createVoiceTest,
                                ),
                              ),
                      ),
                    ),
                    appSettingsRowDivider,
                    AppSettingsRow(
                      key: const Key('assistant-voice-output-settings-entry'),
                      icon: Icons.record_voice_over_outlined,
                      title: '朗读与音色',
                      value: _controller.ttsSettings.summaryLabel,
                      help: '选择系统音色或扩展 DeepSeek、小米 MiMo、OpenAI、硅基流动、百炼与自定义音色',
                      onTap: _saving || _controller.isBusy
                          ? null
                          : () => openDetailPane<void>(
                              context,
                              label: '朗读与音色',
                              builder: (_) => AssistantVoiceOutputSettingsPage(
                                controller: _controller,
                                voiceOutput: scope?.voiceOutput,
                              ),
                            ),
                    ),
                    appSettingsRowDivider,
                    AppSettingsRow(
                      key: const Key('assistant-call-settings-entry'),
                      icon: Icons.phone_in_talk_outlined,
                      title: '语音通话',
                      help: '配置通话的停顿判停、插话打断、口语化回答与语音播报',
                      onTap: _saving || _controller.isBusy
                          ? null
                          : () => openDetailPane<void>(
                              context,
                              label: '语音通话',
                              builder: (_) => AssistantCallSettingsPage(
                                controller: _controller,
                              ),
                            ),
                    ),
                    if (records != null) ...[
                      appSettingsRowDivider,
                      AppSettingsRow(
                        key: const Key('assistant-memory-entry'),
                        icon: Icons.psychology_outlined,
                        title: 'AI 日记本',
                        help: '查看与管理助手记录的偏好与事实',
                        onTap: () => openDetailPane<void>(
                          context,
                          label: 'AI 日记本',
                          builder: (_) => const MemoryPage(),
                        ),
                      ),
                      if (records.web != null) ...[
                        appSettingsRowDivider,
                        AppSettingsRow(
                          key: const Key('assistant-web-settings-entry'),
                          icon: Icons.travel_explore,
                          title: '联网搜索',
                          help: '配置 Tavily 搜索 Key 与每月本地额度',
                          onTap: () => openDetailPane<void>(
                            context,
                            label: '联网搜索',
                            builder: (_) => const WebSettingsPage(),
                          ),
                        ),
                      ],
                      appSettingsRowDivider,
                      AppSettingsRow(
                        key: const Key('assistant-analysis-settings-entry'),
                        icon: Icons.auto_awesome_outlined,
                        title: '自动总结',
                        help: '记录 · 任务 · 节点 · 目标',
                        onTap: () => openDetailPane<void>(
                          context,
                          label: '自动总结',
                          builder: (_) => const AnalysisSettingsPage(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              AppSettingsSection(
                title: '权限',
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildPermissionSection(),
                    appSettingsRowDivider,
                    AssistantPlanningSettings(
                      controller: _controller,
                      goals: scope?.goals,
                    ),
                    if (_controller.proactivePolicy case final policy?) ...[
                      appSettingsRowDivider,
                      AppSettingsRow(
                        key: const Key('assistant-supervision-entry'),
                        icon: Icons.visibility_outlined,
                        title: '主动监督',
                        help: '应用使用记录、智能监督、提醒频率与免提醒应用',
                        onTap: () => openDetailPane<void>(
                          context,
                          label: '主动监督',
                          builder: (_) => AssistantSupervisionPage(
                            preferences: policy.preferences,
                            usage: AssistantScope.maybeOf(context)?.usage,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_overlaySupported ||
                  widget.page.development != null ||
                  hasBackup)
                AppSettingsSection(
                  title: '设备与扩展',
                  padding: EdgeInsets.zero,
                  child: AppSettingsCardColumn(
                    children: [
                      if (_overlaySupported)
                        AppSettingsRow(
                          icon: Icons.open_in_new_rounded,
                          title: '跨应用悬浮窗',
                          help: defaultTargetPlatform == TargetPlatform.windows
                              ? '桌面快捷截图与提问'
                              : '离开应用后显示 AI 悬浮入口',
                          value: _overlayEnabled == null
                              ? '读取中…'
                              : _overlayBusy
                              ? '切换中…'
                              : null,
                          trailing: Semantics(
                            container: true,
                            label: '跨应用悬浮窗',
                            toggled: _overlayEnabled,
                            enabled: _overlayEnabled != null && !_overlayBusy,
                            excludeSemantics: true,
                            onTap: _overlayEnabled == null || _overlayBusy
                                ? null
                                : _toggleOverlay,
                            child: Switch(
                              value: _overlayEnabled ?? false,
                              onChanged: _overlayEnabled == null || _overlayBusy
                                  ? null
                                  : (_) => _toggleOverlay(),
                            ),
                          ),
                          onTap: _overlayEnabled == null || _overlayBusy
                              ? null
                              : _toggleOverlay,
                        ),
                      if (widget.page.development != null)
                        AppSettingsRow(
                          key: const Key('assistant-development-mode-settings'),
                          icon: Icons.code_rounded,
                          title: '开发模式',
                          value: widget.page.development!.isNativeDesktop
                              ? '本机 DSH 环境'
                              : '本机 Linux 环境',
                          help: '管理本机开发环境、运行方式、模型同步与工具互通',
                          onTap: () => openDetailPane<void>(
                            context,
                            label: '开发模式',
                            builder: (_) => DevelopmentModeSettingsPage(
                              controller: widget.page.development!,
                            ),
                          ),
                        ),
                      if (hasBackup)
                        AppSettingsRow(
                          key: const Key('assistant-backup-entry'),
                          icon: Icons.archive_outlined,
                          title: '数据备份',
                          help: '导出或恢复任务、记录、附件与助手会话',
                          onTap: () => openDetailPane<void>(
                            context,
                            label: '数据备份',
                            builder: (_) => DataBackupPage(
                              backup: scope!.backup!,
                              device: scope.device!,
                            ),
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

  Future<void> _editPersonaText(AssistantPersonaTextKind kind) async {
    final persona = _readPersona();
    final (label, initialText) = switch (kind) {
      AssistantPersonaTextKind.role => ('编辑角色定位', persona.roleInstruction),
      AssistantPersonaTextKind.replyStyle => (
        '编辑回答风格',
        persona.replyStyleInstruction,
      ),
      AssistantPersonaTextKind.skills => ('编辑个人技能', persona.skillsMarkdown),
    };
    final result = await openDetailPane<String>(
      context,
      label: label,
      builder: (_) =>
          AssistantPersonaTextPage(kind: kind, initialText: initialText),
    );
    if (!mounted || result == null) return;
    setState(() {
      switch (kind) {
        case AssistantPersonaTextKind.role:
          final preset = AssistantRole.values
              .where((value) => value.instruction == result)
              .firstOrNull;
          _role = preset ?? _role;
          _customRole = preset == null ? result : null;
        case AssistantPersonaTextKind.replyStyle:
          final preset = AssistantReplyStyle.values
              .where((value) => value.instruction == result)
              .firstOrNull;
          _replyStyle = preset ?? _replyStyle;
          _customReplyStyle = preset == null ? result : null;
        case AssistantPersonaTextKind.skills:
          _skillsMarkdown = result.trim();
      }
    });
  }

  String _previewSnippet(String text) {
    final compact = text
        .replaceAll(RegExp(r'^\s*#+\s*', multiLine: true), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (compact.isEmpty) return '';
    return compact;
  }

  Future<void> _previewPrompt(AssistantPersona draft) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final rolePrompt = assistantRoleContext(draft).trim();
    final hasSkills = draft.skillsMarkdown.trim().isNotEmpty;
    final copyText = hasSkills
        ? '$rolePrompt\n\n# 个人技能（按需读取：SKILLS.md）\n${draft.skillsMarkdown.trim()}'
        : rolePrompt;
    return showAdaptiveSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppMetrics.spaceXl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppMetrics.spaceSm,
                runSpacing: AppMetrics.spaceXs,
                children: [
                  Text('生效提示词预览', style: textTheme.titleLarge),
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await Clipboard.setData(ClipboardData(text: copyText));
                        if (!mounted) return;
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(const SnackBar(content: Text('已复制')));
                      } on PlatformException {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('复制失败，请重试')),
                        );
                      }
                    },
                    icon: const Icon(
                      Icons.copy_outlined,
                      size: AppMetrics.iconSm,
                    ),
                    label: const Text('复制'),
                  ),
                ],
              ),
              const SizedBox(height: AppMetrics.spaceXs),
              Text(
                '以下内容会注入对话、悬浮入口、总结、执行监督与主动提醒（工具权限始终由宿主决定）。',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              Container(
                padding: const EdgeInsets.all(AppMetrics.spaceMd),
                decoration: BoxDecoration(
                  color: colors.surfaceMuted,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                  border: Border.all(color: colors.hairline),
                ),
                child: SelectableText(rolePrompt, style: textTheme.bodyMedium),
              ),
              if (hasSkills) ...[
                const SizedBox(height: AppMetrics.spaceLg),
                Text('个人技能（按需读取）', style: textTheme.titleSmall),
                const SizedBox(height: AppMetrics.spaceXs),
                Container(
                  padding: const EdgeInsets.all(AppMetrics.spaceMd),
                  decoration: BoxDecoration(
                    color: colors.surfaceMuted,
                    borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                    border: Border.all(color: colors.hairline),
                  ),
                  child: SelectableText(
                    draft.skillsMarkdown.trim(),
                    style: textTheme.bodyMedium,
                  ),
                ),
              ],
              const SizedBox(height: AppMetrics.spaceLg),
              OutlinedButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('关闭'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPersonaGroupCard(List<Widget> children) {
    final colors = context.appColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        border: Border.all(color: colors.hairline),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  Widget _buildPersonaSection(AssistantPersona draft) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    final hasSkills = draft.skillsMarkdown.trim().isNotEmpty;
    final roleSnippet = _previewSnippet(draft.roleInstruction);
    final styleSnippet = _previewSnippet(draft.replyStyleInstruction);
    final skillsSnippet = _previewSnippet(draft.skillsMarkdown);
    final summaryParts = [
      draft.name.isEmpty ? '书祺' : draft.name,
      draft.roleLabel,
      draft.replyStyleLabel,
      if (hasSkills) '已配技能',
    ];
    final formEnabled = !_saving && !_controller.isBusy;

    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: AppExpansionTile(
        key: const Key('assistant-persona-section'),
        insetHeader: false,
        headerVerticalPadding: AppMetrics.spaceMd,
        leading: AssistantPersonaAvatar(
          avatar: _avatar,
          customAvatarBase64: _customAvatarBase64,
          size: 48,
          color: colors.primary,
        ),
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              flex: 2,
              child: Text(
                '角色与风格',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: AppMetrics.spaceSm),
            Flexible(
              flex: 3,
              child: Text(
                summaryParts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppMetrics.spaceLg,
          AppMetrics.spaceSm,
          AppMetrics.spaceLg,
          AppMetrics.spaceLg,
        ),
        children: [
          Text(
            '基础身份',
            style: textTheme.labelLarge?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          AdaptiveColumns(
            minColumnWidth: 240,
            maxColumns: 2,
            children: [
              TextField(
                key: const Key('assistant-persona-name'),
                controller: _personaName,
                style: textTheme.bodyLarge,
                enabled: formEnabled,
                maxLength: 24,
                buildCounter: (
                  context, {
                  required currentLength,
                  required isFocused,
                  required maxLength,
                }) => isFocused ? Text('$currentLength/$maxLength') : null,
                decoration: const InputDecoration(
                  labelText: '角色名称',
                  hintText: '例如：小书、阿青',
                ),
              ),
              TextField(
                key: const Key('assistant-user-address'),
                controller: _userAddress,
                style: textTheme.bodyLarge,
                enabled: formEnabled,
                maxLength: 24,
                buildCounter: (
                  context, {
                  required currentLength,
                  required isFocused,
                  required maxLength,
                }) => isFocused ? Text('$currentLength/$maxLength') : null,
                decoration: const InputDecoration(
                  labelText: '对我的称呼',
                  hintText: '例如：小刘；留空使用自然称呼',
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Text(
            '角色头像',
            style: textTheme.labelLarge?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          AdaptiveColumns(
            minColumnWidth: 104,
            maxColumns: AppLayout.windowClassOf(context) == WindowClass.compact
                ? 2
                : 4,
            spacing: AppMetrics.spaceSm,
            children: [
              for (final choice in [
                (AssistantAvatar.spark, '书祺'),
                (AssistantAvatar.book, '书页'),
                (AssistantAvatar.compass, '指南针'),
              ])
                _buildAvatarChoice(choice.$1, choice.$2),
              _buildAvatarChoice(null, _pickingAvatar ? '处理中' : '自定义'),
            ],
          ),
          if (_customAvatarBase64 != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('assistant-avatar-reset'),
                onPressed: _saving || _pickingAvatar || _controller.isBusy
                    ? null
                    : () => setState(() {
                        _customAvatarBase64 = null;
                        _avatar = AssistantAvatar.spark;
                      }),
                child: const Text('恢复默认头像'),
              ),
            ),
          const SizedBox(height: AppMetrics.spaceXl),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceXs,
            children: [
              Text(
                '提示词与技能',
                style: textTheme.labelLarge?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              TextButton.icon(
                key: const Key('assistant-preview-prompt'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppMetrics.spaceSm,
                    vertical: AppMetrics.spaceXs,
                  ),
                ),
                onPressed: () => _previewPrompt(draft),
                icon: const Icon(
                  Icons.visibility_outlined,
                  size: AppMetrics.iconSm,
                ),
                label: const Text('预览提示词'),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          _buildPersonaGroupCard([
            AppSettingsRow(
              key: const Key('assistant-persona-role'),
              icon: Icons.badge_outlined,
              title: '角色定位',
              value: draft.roleLabel,
              help: roleSnippet.isEmpty ? null : roleSnippet,
              enabled: formEnabled,
              onTap: formEnabled
                  ? () => _editPersonaText(AssistantPersonaTextKind.role)
                  : null,
            ),
            appSettingsRowDivider,
            AppSettingsRow(
              key: const Key('assistant-reply-style'),
              icon: Icons.chat_bubble_outline_rounded,
              title: '回答风格',
              value: draft.replyStyleLabel,
              help: styleSnippet.isEmpty ? null : styleSnippet,
              enabled: formEnabled,
              onTap: formEnabled
                  ? () => _editPersonaText(AssistantPersonaTextKind.replyStyle)
                  : null,
            ),
            appSettingsRowDivider,
            AppSettingsRow(
              key: const Key('assistant-persona-skills'),
              icon: Icons.auto_stories_outlined,
              title: '个人技能',
              value: hasSkills ? '已配置' : '未配置',
              help: hasSkills ? skillsSnippet : '可选 · 自定义工作方法与流程（按需读取）',
              enabled: formEnabled,
              onTap: formEnabled
                  ? () => _editPersonaText(AssistantPersonaTextKind.skills)
                  : null,
            ),
            appSettingsRowDivider,
            AppSettingsRow(
              key: const Key('assistant-persona-history'),
              icon: Icons.history_rounded,
              title: '角色版本历史',
              help: '查看变更记录与恢复旧版本',
              enabled: formEnabled,
              onTap: formEnabled ? _showRoleHistory : null,
            ),
          ]),
          const SizedBox(height: AppMetrics.spaceMd),
          Container(
            padding: const EdgeInsets.all(AppMetrics.spaceMd),
            decoration: BoxDecoration(
              color: colors.surfaceMuted,
              borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: AppMetrics.iconSm,
                  color: colors.textSecondary,
                ),
                const SizedBox(width: AppMetrics.spaceSm),
                Expanded(
                  child: Text(
                    _controller.permissionMode == AssistantPermissionMode.full
                        ? '用于规划聊天、悬浮入口、总结、执行监督和主动提醒。你也可以在对话中直接让助手优化定位、风格与个人技能，完全授权模式下会自动保存并在下一轮生效。'
                        : '用于规划聊天、悬浮入口、总结、执行监督和主动提醒。你也可以在对话中直接让助手优化定位、风格与个人技能，确认后在下一轮生效。',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAvatarChoice(AssistantAvatar? avatar, String label) {
    final enabled = !_saving && !_pickingAvatar && !_controller.isBusy;
    final custom = avatar == null;
    final selected = custom
        ? _customAvatarBase64 != null
        : _customAvatarBase64 == null && _avatar == avatar;
    return AppInteractiveSurface(
      key: Key('assistant-avatar-${avatar?.name ?? 'custom'}'),
      selected: selected,
      enabled: enabled,
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
        side: BorderSide(
          color: selected
              ? context.appColors.primary
              : context.appColors.hairline,
        ),
      ),
      onTap: !enabled
          ? null
          : custom
          ? _pickCustomAvatar
          : () => setState(() {
              _avatar = avatar;
              _customAvatarBase64 = null;
            }),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceSm,
              vertical: AppMetrics.spaceMd,
            ),
            child: SizedBox(
              width: double.infinity,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (custom && _pickingAvatar)
                    const SizedBox.square(
                      dimension: 40,
                      child: Padding(
                        padding: EdgeInsets.all(AppMetrics.spaceSm),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  else if (custom && !selected)
                    const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: AppMetrics.iconXl,
                    )
                  else
                    AssistantPersonaAvatar(
                      avatar: avatar ?? AssistantAvatar.spark,
                      customAvatarBase64: custom ? _customAvatarBase64 : null,
                      size: 40,
                      color: custom
                          ? null
                          : enabled
                          ? context.appColors.primary
                          : context.appColors.onDisabled,
                    ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Text(label, textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
          // 选中标记覆盖在卡片右上角，不占用内容宽度，避免卡片文字与头像偏移。
          if (selected)
            Positioned(
              top: AppMetrics.spaceXs,
              right: AppMetrics.spaceXs,
              child: Icon(
                Icons.check_rounded,
                size: AppMetrics.iconSm,
                color: context.appColors.primary,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showRoleHistory() async {
    try {
      final history = await _controller.readPersonaHistory();
      if (!mounted) return;
      final current = _controller.persona;
      final picked = await showDialog<AssistantPersona>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('角色版本历史（${history.length}）'),
          content: SizedBox(
            width: 560,
            child: history.isEmpty
                ? const Text('尚无历史版本')
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final revision in history)
                        ExpansionTile(
                          title: Text(
                            '${revision.persona.name} · '
                            '${switch (revision.source) {
                              'assistant' => '助手修改',
                              'rollback' => '回滚前备份',
                              _ => '手动保存',
                            }} · '
                            '${MaterialLocalizations.of(context).formatShortDate(revision.archivedAt)} '
                            '${TimeOfDay.fromDateTime(revision.archivedAt).format(context)}',
                          ),
                          children: [
                            ..._personaChanges(
                              context,
                              revision.persona,
                              current,
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(context, revision.persona),
                              child: const Text('恢复此版本'),
                            ),
                          ],
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
      if (picked == null || !mounted || _controller.isBusy) return;
      final dirty = !mapEquals(_readPersona().toJson(), current.toJson());
      if (dirty) {
        final overwrite = await AppConfirmDialog.show(
          context: context,
          title: '覆盖未保存的编辑？',
          message: '当前页面有未保存的角色修改，恢复历史版本将直接替换并保存。',
          confirmText: '确认恢复',
        );
        if (!overwrite || !mounted) return;
      }
      final restored = AssistantPersona.fromJson({
        ...picked.toJson(),
        'avatar': current.avatar.name,
        'customAvatarBase64': current.customAvatarBase64,
      });
      setState(() => _saving = true);
      try {
        await _controller.savePersona(restored, source: 'rollback');
        if (!mounted) return;
        setState(() {
          _applyPersonaToForm(restored);
          _result = '已恢复角色版本';
          _error = null;
        });
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '角色历史操作未完成'));
      }
    }
  }

  Iterable<Widget> _personaChanges(
    BuildContext context,
    AssistantPersona previous,
    AssistantPersona current,
  ) sync* {
    final changes = [
      ('助手名称', previous.name, current.name),
      ('对我的称呼', previous.userAddress, current.userAddress),
      ('角色定位', previous.roleInstruction, current.roleInstruction),
      ('回答风格', previous.replyStyleInstruction, current.replyStyleInstruction),
      ('个人技能', previous.skillsMarkdown, current.skillsMarkdown),
    ];
    var count = 0;
    for (final (name, old, now) in changes) {
      if (old == now) continue;
      count++;
      yield ListTile(
        title: Text(name),
        subtitle: _LineDiffView(before: old, after: now),
      );
    }
    if (count == 0) {
      yield const Padding(
        padding: EdgeInsets.all(AppMetrics.spaceMd),
        child: Text('与当前版本内容一致'),
      );
    }
  }

  Future<void> _pickCustomAvatar() async {
    if (_pickingAvatar || _saving || _controller.isBusy) return;
    setState(() => _pickingAvatar = true);
    try {
      final image = widget.page.pickAvatar != null
          ? await widget.page.pickAvatar!()
          : await PlatformPortsScope.of(context).attachments.pickImage(
              confirmButtonText: '选择头像',
              onOversizedImage: (name, bytes) async =>
                  AssistantAttachment.fromBytes(
                    'avatar.png',
                    base64Decode(await prepareAssistantAvatar(bytes)),
                  ),
            );
      if (image == null || !mounted) return;
      final avatar = await prepareAssistantAvatar(image.bytes);
      if (!mounted || _controller.isBusy) return;
      setState(() {
        _avatar = AssistantAvatar.spark;
        _customAvatarBase64 = avatar;
        _error = null;
        _result = null;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '头像读取失败，请重新选择'),
        );
      }
    } finally {
      if (mounted) setState(() => _pickingAvatar = false);
    }
  }

  Widget _buildPermissionSection() => AssistantPermissionSettingTile(
    key: const Key('assistant-permission-section'),
    icon: Icons.shield_outlined,
    title: '操作权限',
    summary: _permission.label,
    help: [
      for (final mode in AssistantPermissionMode.values)
        '${mode.label} · ${mode.description}',
      '规划提案始终由你核对后保存。',
    ].join('\n'),
    children: [
      for (final mode in AssistantPermissionMode.values)
        AppInteractiveSurface(
          key: Key('assistant-permission-${mode.name}'),
          selected: _permission == mode,
          enabled: !_saving && !_controller.isBusy,
          onTap: _saving || _controller.isBusy
              ? null
              : () => setState(() => _permission = mode),
          child: Row(
            children: [
              Icon(
                _permission == mode
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                size: AppMetrics.iconMd,
                color: _permission == mode
                    ? context.appColors.primary
                    : context.appColors.textSecondary,
              ),
              const SizedBox(width: AppMetrics.spaceSm),
              Expanded(child: Text(mode.label)),
            ],
          ),
        ),
    ],
  );

  Future<void> _save(AssistantPersona? persona) async {
    FocusScope.of(context).unfocus();
    final permission = _permission == _syncedPermission ? null : _permission;
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      if (persona != null) {
        await _controller.savePersona(persona);
        _syncedPersona = _controller.persona;
      }
      if (permission != null && permission != _controller.permissionMode) {
        await _controller.setPermissionMode(permission);
      }
      _permission = _syncedPermission = _controller.permissionMode;
      if (mounted) setState(() => _result = '设置已保存');
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '设置未保存，请重试'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

class _LineDiffView extends StatelessWidget {
  const _LineDiffView({required this.before, required this.after});
  final String before;
  final String after;

  @override
  Widget build(BuildContext context) {
    final oldLines = before.isEmpty ? const <String>[] : before.split('\n');
    final newLines = after.isEmpty ? const <String>[] : after.split('\n');
    final oldSet = oldLines.toSet();
    final newSet = newLines.toSet();
    final colors = context.appColors;
    final rows = <Widget>[];
    for (final line in oldLines) {
      if (newSet.contains(line)) {
        rows.add(Text('  $line', style: Theme.of(context).textTheme.bodySmall));
      } else {
        rows.add(
          Container(
            width: double.infinity,
            color: colors.errorSoft,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: Text(
              '- $line',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          ),
        );
      }
    }
    for (final line in newLines) {
      if (!oldSet.contains(line)) {
        rows.add(
          Container(
            width: double.infinity,
            color: colors.primarySoft,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            child: Text(
              '+ $line',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.primary),
            ),
          ),
        );
      }
    }
    if (rows.isEmpty) {
      return const Text('空');
    }
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}
