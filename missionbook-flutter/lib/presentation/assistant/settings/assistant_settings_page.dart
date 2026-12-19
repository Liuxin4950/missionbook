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
import 'planning_skills_page.dart';
import 'assistant_settings_form.dart';
import 'assistant_supervision_page.dart';
import 'assistant_speech_settings_page.dart';
import 'assistant_planning_settings.dart';
import 'assistant_permission_setting_tile.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../assistant/settings/development_mode_settings_page.dart';
import '../../../application/assistant/development_mode_controller.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/pending_request_service.dart';
import '../../../domain/entities/pending_request.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/detail_pane.dart';

const _rowDivider = Divider(
  height: 1,
  indent: AppMetrics.spaceLg,
  endIndent: AppMetrics.spaceLg,
);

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
  late bool _customMode = _controller.persona.customMode;
  late final _roleDocument = TextEditingController(
    text: _controller.persona.roleMarkdown,
  );
  late final _skillsDocument = TextEditingController(
    text: _controller.persona.skillsMarkdown,
  );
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
  bool _pendingCapabilitySyncStarted = false;

  bool get _overlaySupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  Future<void> _loadOverlay() async {
    try {
      final enabled = await const MethodChannel(
        'mission_book/device',
      ).invokeMethod<bool>('assistantOverlayEnabled');
      if (mounted) {
        setState(() => _overlayEnabled = enabled ?? false);
        unawaited(_syncPendingCapabilities());
      }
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
      final enabled = await const MethodChannel(
        'mission_book/device',
      ).invokeMethod<bool>('toggleAssistantOverlay');
      if (mounted) {
        setState(() => _overlayEnabled = enabled ?? false);
        unawaited(_syncPendingCapabilities());
      }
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
    if (_overlaySupported) {
      unawaited(_loadOverlay());
    }
    for (final field in [
      _personaName,
      _userAddress,
      _roleDocument,
      _skillsDocument,
    ]) {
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
    if (_pendingCapabilitySyncStarted) return;
    _pendingCapabilitySyncStarted = true;
    unawaited(_syncPendingCapabilities());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_overlayBusy) {
      if (_overlaySupported) unawaited(_loadOverlay());
      unawaited(_syncPendingCapabilities());
    }
  }

  /// 把本机缺少的通知/悬浮能力登记为统一待处理请求；返回应用或切换开关后重新探测。
  Future<void> _syncPendingCapabilities() async {
    final scope = AssistantScope.maybeOf(context);
    final service = scope?.pendingRequests;
    final device = scope?.device;
    if (service == null || device == null) return;
    DeviceCapabilities capabilities;
    try {
      capabilities = await device.capabilities();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    _updatePendingCapability(
      service,
      id: 'capability:notifications',
      capability: 'notifications',
      denied: capabilities.notifications == false,
      summary: '系统通知未开启，待处理请求只能在应用内查看。',
    );
    if (_overlaySupported && _overlayEnabled != null) {
      _updatePendingCapability(
        service,
        id: 'capability:assistant_overlay',
        capability: 'assistant_overlay',
        denied: _overlayEnabled == false,
        summary: '跨应用悬浮窗未开启，应用外无法发现待处理请求。',
      );
    }
  }

  void _updatePendingCapability(
    PendingRequestService service, {
    required String id,
    required String capability,
    required bool denied,
    required String summary,
  }) {
    if (!denied) {
      service.removeManual(id);
      return;
    }
    final state = denied ? 'denied' : 'granted';
    service.putManual(
      PendingRequest(
        header: PendingRequestHeader(
          id: id,
          version: 'capability:$id:$state',
          kind: PendingRequestKind.capability,
          source: PendingRequestSource.platform,
          status: PendingRequestStatus.pending,
          summary: summary,
          createdAt: DateTime.now().millisecondsSinceEpoch,
          actions: const [
            PendingRequestActionSpec(
              action: PendingRequestAction.openSettings,
              label: '打开设置',
              requiresUi: true,
            ),
          ],
        ),
        content: CapabilityPendingContent(
          capability: capability,
          platformState: state,
        ),
      ),
    );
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
    _customMode = persona.customMode;
    _roleDocument.text = persona.roleMarkdown;
    _skillsDocument.text = persona.skillsMarkdown;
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
    customMode: _customMode,
    roleMarkdown: _roleDocument.text.trim(),
    skillsMarkdown: _skillsDocument.text.trim(),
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
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChanged);
    _roleDocument.dispose();
    _skillsDocument.dispose();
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
                      subtitle:
                          '${_controller.providerCatalog.modelOfProfile(_controller.defaultProfileId)?.label ?? '未选择默认模型'} · ${_controller.providerCatalog.providers.where((provider) => !provider.archived).length} 个服务',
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
                    _rowDivider,
                    AppSettingsRow(
                      icon: Icons.menu_book_outlined,
                      title: '规划技能',
                      subtitle: '查看助手可按需加载的操作指南',
                      onTap: () => openDetailPane<void>(
                        context,
                        label: '规划技能',
                        builder: (_) =>
                            PlanningSkillsPage(catalog: _controller.skills),
                      ),
                    ),
                    _rowDivider,
                    KeyedSubtree(
                      key: _speechEntry,
                      child: AppSettingsRow(
                        key: const Key('assistant-speech-settings-entry'),
                        icon: Icons.mic_outlined,
                        title: '语音输入',
                        subtitle:
                            widget
                                .page
                                .controller
                                .speechSettings
                                .useTranscription
                            ? '录音转写'
                            : '离线识别',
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
                    if (records != null) ...[
                      _rowDivider,
                      AppSettingsRow(
                        key: const Key('assistant-memory-entry'),
                        icon: Icons.psychology_outlined,
                        title: 'AI 日记本',
                        onTap: () => openDetailPane<void>(
                          context,
                          label: 'AI 日记本',
                          builder: (_) => const MemoryPage(),
                        ),
                      ),
                      if (records.web != null) ...[
                        _rowDivider,
                        AppSettingsRow(
                          key: const Key('assistant-web-settings-entry'),
                          icon: Icons.travel_explore,
                          title: '联网搜索',
                          onTap: () => openDetailPane<void>(
                            context,
                            label: '联网搜索',
                            builder: (_) => const WebSettingsPage(),
                          ),
                        ),
                      ],
                      _rowDivider,
                      AppSettingsRow(
                        key: const Key('assistant-analysis-settings-entry'),
                        icon: Icons.auto_awesome_outlined,
                        title: '自动总结',
                        subtitle: '记录 · 任务 · 节点 · 目标',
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
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppSectionHeader('权限', subtle: true),
                  const SizedBox(height: AppMetrics.spaceSm),
                  _buildPermissionSection(),
                  const SizedBox(height: AppMetrics.spaceMd),
                  AssistantPlanningSettings(
                    controller: _controller,
                    goals: scope?.goals,
                  ),
                  if (_controller.proactivePolicy case final policy?) ...[
                    const SizedBox(height: AppMetrics.spaceMd),
                    AppSectionCard(
                      padding: EdgeInsets.zero,
                      child: AppSettingsRow(
                        key: const Key('assistant-supervision-entry'),
                        icon: Icons.visibility_outlined,
                        title: '主动监督',
                        subtitle: '应用使用记录、智能监督、提醒频率与免提醒应用',
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => openDetailPane<void>(
                          context,
                          label: '主动监督',
                          builder: (_) => AssistantSupervisionPage(
                            preferences: policy.preferences,
                            usage: AssistantScope.maybeOf(context)?.usage,
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (_overlaySupported) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    const AppSectionHeader('设备', subtle: true),
                    const SizedBox(height: AppMetrics.spaceSm),
                    AppSectionCard(
                      padding: EdgeInsets.zero,
                      child: AppSettingsRow(
                        icon: Icons.open_in_new_rounded,
                        title: '跨应用悬浮窗',
                        subtitle: _overlayEnabled == null
                            ? '正在读取悬浮窗状态…'
                            : _overlayBusy
                            ? '正在切换悬浮窗…'
                            : defaultTargetPlatform == TargetPlatform.windows
                            ? '桌面快捷截图与提问'
                            : '离开应用后显示 AI 悬浮入口',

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
                      ),
                    ),
                  ],
                ],
              ),
              if (hasBackup)
                AppSettingsSection(
                  title: '数据与隐私',
                  padding: EdgeInsets.zero,
                  child: AppSettingsRow(
                    key: const Key('assistant-backup-entry'),
                    icon: Icons.archive_outlined,
                    title: '数据备份',
                    onTap: () => openDetailPane<void>(
                      context,
                      label: '数据备份',
                      builder: (_) => DataBackupPage(
                        backup: scope!.backup!,
                        device: scope.device!,
                      ),
                    ),
                  ),
                ),
              if (widget.page.development != null)
                AppSettingsSection(
                  title: '开发',
                  padding: EdgeInsets.zero,
                  child: AppSettingsRow(
                    key: const Key('assistant-development-mode-settings'),
                    icon: Icons.code_rounded,
                    title: '开发模式',
                    subtitle: widget.page.development!.isNativeDesktop
                        ? '本机 DSH 环境'
                        : '本机 Linux 环境',
                    onTap: () => openDetailPane<void>(
                      context,
                      label: '开发模式',
                      builder: (_) => DevelopmentModeSettingsPage(
                        controller: widget.page.development!,
                      ),
                    ),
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
    final isRole = kind == AssistantPersonaTextKind.role;
    final result = await openDetailPane<String>(
      context,
      label: isRole ? '编辑助手角色' : '编辑回复风格',
      builder: (_) => AssistantPersonaTextPage(
        kind: kind,
        initialText: isRole
            ? persona.roleInstruction
            : persona.replyStyleInstruction,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (isRole) {
        final preset = AssistantRole.values
            .where((value) => value.instruction == result)
            .firstOrNull;
        _role = preset ?? _role;
        _customRole = preset == null ? result : null;
      } else {
        final preset = AssistantReplyStyle.values
            .where((value) => value.instruction == result)
            .firstOrNull;
        _replyStyle = preset ?? _replyStyle;
        _customReplyStyle = preset == null ? result : null;
      }
    });
  }

  Widget _buildPersonaSection(AssistantPersona draft) => AppSectionCard(
    padding: EdgeInsets.zero,
    child: AppExpansionTile(
      key: const Key('assistant-persona-section'),
      insetHeader: false,
      headerVerticalPadding: AppMetrics.spaceMd,
      leading: AssistantPersonaAvatar(
        avatar: _avatar,
        customAvatarBase64: _customAvatarBase64,
        size: 48,
        color: context.appColors.primary,
      ),
      title: Text('角色与风格', style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(
        '${draft.name.isEmpty ? '书祺' : draft.name} · ${draft.customMode ? '自定义模式' : '${draft.roleLabel} · ${draft.replyStyleLabel}'}',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: context.appColors.textSecondary,
        ),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(
        AppMetrics.spaceLg,
        AppMetrics.spaceSm,
        AppMetrics.spaceLg,
        AppMetrics.spaceLg,
      ),
      children: [
        AdaptiveColumns(
          minColumnWidth: 240,
          maxColumns: 2,
          children: [
            TextField(
              key: const Key('assistant-persona-name'),
              controller: _personaName,
              style: Theme.of(context).textTheme.bodyLarge,
              enabled: !_saving && !_controller.isBusy,
              maxLength: 24,
              decoration: const InputDecoration(
                labelText: '角色名称',
                hintText: '例如：小书、阿青',
              ),
            ),
            TextField(
              key: const Key('assistant-user-address'),
              controller: _userAddress,
              style: Theme.of(context).textTheme.bodyLarge,
              enabled: !_saving && !_controller.isBusy,
              maxLength: 24,
              decoration: const InputDecoration(
                labelText: '对我的称呼',
                hintText: '例如：小刘；留空使用自然称呼',
              ),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceLg),
        SwitchListTile.adaptive(
          key: const Key('assistant-custom-mode'),
          contentPadding: EdgeInsets.zero,
          title: const Text('自定义模式'),
          subtitle: Text(
            _customMode
                ? 'ROLE.md 完整替代预设职责和风格。关闭后保留两份文档。'
                : '使用下方定位和风格。开启后可以改写全部角色提示词。',
          ),
          value: _customMode,
          onChanged: _saving || _controller.isBusy
              ? null
              : (enabled) {
                  if (enabled && _roleDocument.text.trim().isEmpty) {
                    _roleDocument.text = draft.roleTemplate;
                  }
                  setState(() => _customMode = enabled);
                },
        ),
        if (_customMode) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: const Key('assistant-load-preset-template'),
              onPressed: _saving || _controller.isBusy
                  ? null
                  : () async {
                      final ok =
                          _roleDocument.text.trim().isEmpty ||
                          await AppConfirmDialog.show(
                            context: context,
                            title: '从预设载入模板？',
                            message:
                                '这会用当前预设角色提示词覆盖编辑框中的 ROLE.md 草稿，保存前不会影响已生效设定。',
                            confirmText: '载入模板',
                          );
                      if (ok && mounted) {
                        setState(() => _roleDocument.text = draft.roleTemplate);
                      }
                    },
              icon: const Icon(
                Icons.description_outlined,
                size: AppMetrics.iconSm,
              ),
              label: const Text('从预设载入模板'),
            ),
          ),
          TextField(
            key: const Key('assistant-role-markdown'),
            controller: _roleDocument,
            enabled: !_saving && !_controller.isBusy,
            minLines: 6,
            maxLines: 16,
            maxLength: AssistantPersona.maxDocumentLength,
            decoration: const InputDecoration(
              labelText: 'ROLE.md · 身份、职责与表达',
              alignLabelWithHint: true,
            ),
          ),
        ] else ...[
          AppSettingsRow(
            key: const Key('assistant-persona-role'),
            icon: Icons.badge_outlined,
            title: '角色定位',
            subtitle: draft.roleLabel,
            onTap: _saving || _controller.isBusy
                ? null
                : () => _editPersonaText(AssistantPersonaTextKind.role),
          ),
          const Divider(height: 1),
          AppSettingsRow(
            key: const Key('assistant-reply-style'),
            icon: Icons.chat_bubble_outline_rounded,
            title: '回答风格',
            subtitle: draft.replyStyleLabel,
            onTap: _saving || _controller.isBusy
                ? null
                : () => _editPersonaText(AssistantPersonaTextKind.replyStyle),
          ),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('查看预设角色提示词'),
            children: [SelectableText(draft.roleTemplate)],
          ),
        ],
        if (_customMode) ...[
          const SizedBox(height: AppMetrics.spaceMd),
          TextField(
            key: const Key('assistant-skills-markdown'),
            controller: _skillsDocument,
            enabled: !_saving && !_controller.isBusy,
            minLines: 4,
            maxLines: 14,
            maxLength: AssistantPersona.maxDocumentLength,
            decoration: const InputDecoration(
              labelText: 'SKILLS.md · 个人技能',
              alignLabelWithHint: true,
              hintText: '# 教材学习计划\n先看目录，再按章节安排练习和复习。',
            ),
          ),
          Text(
            _controller.permissionMode == AssistantPermissionMode.full
                ? '可以直接让助手修改这两份文档。完全授权模式下修改会直接保存并在下一轮生效，个人技能由助手按需读取。技能可以说明如何使用已有工具，不能新增系统权限。'
                : '可以直接让助手修改这两份文档。确认后，角色在下一轮生效，个人技能由助手按需读取。技能可以说明如何使用已有工具，不能新增系统权限。',
          ),
        ] else
          ExpansionTile(
            key: const Key('assistant-skills-tile'),
            tilePadding: EdgeInsets.zero,
            title: const Text('SKILLS.md · 个人技能'),
            subtitle: Text(
              _skillsDocument.text.trim().isEmpty
                  ? '可选，自定义工作方法与流程'
                  : '已配置 · 助手按需读取',
            ),
            childrenPadding: const EdgeInsets.only(bottom: AppMetrics.spaceSm),
            children: [
              TextField(
                key: const Key('assistant-skills-markdown'),
                controller: _skillsDocument,
                enabled: !_saving && !_controller.isBusy,
                minLines: 4,
                maxLines: 14,
                maxLength: AssistantPersona.maxDocumentLength,
                decoration: const InputDecoration(
                  labelText: 'SKILLS.md · 个人技能',
                  alignLabelWithHint: true,
                  hintText: '# 教材学习计划\n先看目录，再按章节安排练习和复习。',
                ),
              ),
              Text(
                _controller.permissionMode == AssistantPermissionMode.full
                    ? '可以直接让助手修改这两份文档。完全授权模式下修改会直接保存并在下一轮生效，个人技能由助手按需读取。技能可以说明如何使用已有工具，不能新增系统权限。'
                    : '可以直接让助手修改这两份文档。确认后，角色在下一轮生效，个人技能由助手按需读取。技能可以说明如何使用已有工具，不能新增系统权限。',
              ),
            ],
          ),
        AppSettingsRow(
          icon: Icons.history,
          title: '角色版本历史',
          subtitle: '查看变更和恢复旧版本',
          onTap: _saving || _controller.isBusy ? null : _showRoleHistory,
        ),
        const Text('角色用于规划聊天、悬浮入口、总结、执行监督和主动提醒。'),
        const SizedBox(height: AppMetrics.spaceLg),
        Text('角色头像', style: Theme.of(context).textTheme.titleSmall),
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
      ],
    ),
  );

  Widget _buildAvatarChoice(AssistantAvatar? avatar, String label) {
    final enabled = !_saving && !_pickingAvatar && !_controller.isBusy;
    final custom = avatar == null;
    final selected = custom
        ? _customAvatarBase64 != null
        : _customAvatarBase64 == null && _avatar == avatar;
    return TextButton(
      key: Key('assistant-avatar-${avatar?.name ?? 'custom'}'),
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: context.appColors.hairline),
        ),
      ),
      onPressed: !enabled
          ? null
          : custom
          ? _pickCustomAvatar
          : () => setState(() {
              _avatar = avatar;
              _customAvatarBase64 = null;
            }),
      child: AppSelectionOption(
        selected: selected,
        enabled: enabled,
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
              const Icon(Icons.add_photo_alternate_outlined, size: 40)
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
      ('用户称呼', previous.userAddress, current.userAddress),
      (
        '角色来源',
        previous.customMode ? '自定义' : '预设',
        current.customMode ? '自定义' : '预设',
      ),
      ('ROLE.md', previous.roleMarkdown, current.roleMarkdown),
      ('SKILLS.md', previous.skillsMarkdown, current.skillsMarkdown),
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
