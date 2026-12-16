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
import 'assistant_proactive_settings.dart';
import 'assistant_speech_settings_page.dart';
import 'assistant_planning_settings.dart';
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
  late String? _customRole = _controller.persona.customRole;
  late String? _customReplyStyle = _controller.persona.customReplyStyle;
  late AssistantAvatar _avatar = _controller.persona.avatar;
  late String? _customAvatarBase64 = _controller.persona.customAvatarBase64;
  bool _pickingAvatar = false;
  late AssistantPermissionMode _permission = _controller.permissionMode;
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
    for (final field in [_personaName, _userAddress]) {
      field.addListener(_fieldChanged);
    }
    _controller.addListener(_fieldChanged);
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

  void _fieldChanged() {
    if (mounted) setState(() {});
  }

  AssistantPersona _readPersona() => AssistantPersona(
    name: _personaName.text.trim(),
    userAddress: _userAddress.text.trim(),
    role: _role,
    replyStyle: _replyStyle,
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
    _controller.removeListener(_fieldChanged);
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
                  AppSectionHeader('权限与设备', subtle: true),
                  const SizedBox(height: AppMetrics.spaceSm),
                  _buildPermissionSection(),
                  const SizedBox(height: AppMetrics.spaceMd),
                  _buildPermissionEffect(),
                  const SizedBox(height: AppMetrics.spaceLg),
                  const AppSectionHeader('规划与授权', subtle: true),
                  const SizedBox(height: AppMetrics.spaceSm),
                  AssistantPlanningSettings(
                    controller: _controller,
                    goals: scope?.goals,
                  ),
                  if (!kIsWeb &&
                      defaultTargetPlatform == TargetPlatform.android) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
                    const _AssistantSupervisionSettings(),
                  ],
                  if (_overlaySupported) ...[
                    const SizedBox(height: AppMetrics.spaceLg),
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
              if (_controller.proactivePolicy case final policy?)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppSectionHeader('主动助手', subtle: true),
                    const SizedBox(height: AppMetrics.spaceSm),
                    AssistantProactiveSettings(preferences: policy.preferences),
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
      headerPadding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceMd,
      ),
      leading: AssistantPersonaAvatar(
        avatar: _avatar,
        customAvatarBase64: _customAvatarBase64,
        size: 48,
        color: context.appColors.primary,
      ),
      title: Text('角色与风格', style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(
        '${draft.name.isEmpty ? '书祺' : draft.name} · ${draft.roleLabel} · ${draft.replyStyleLabel}',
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

  Widget _buildPermissionSection() => AppSectionCard(
    padding: EdgeInsets.zero,
    child: AppExpansionTile(
      key: const Key('assistant-permission-section'),
      insetHeader: false,
      headerPadding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.spaceLg,
        vertical: AppMetrics.spaceSm,
      ),
      leading: Icon(
        Icons.shield_outlined,
        size: AppMetrics.iconMd,
        color: context.appColors.textSecondary,
      ),
      title: Text('操作权限', style: Theme.of(context).textTheme.titleSmall),
      subtitle: Text(
        _permission.label,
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
        for (final mode in AssistantPermissionMode.values)
          AppInteractiveSurface(
            key: Key('assistant-permission-${mode.name}'),
            semanticsLabel: mode.label,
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
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        mode.label,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        mode.description,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.appColors.textSecondary,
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

  /// 汇总当前权限、规划策略与授权的实际效果，避免用户误以为高权限会跳过计划审查。
  Widget _buildPermissionEffect() {
    final strategy = _controller.planningStrategy;
    final authorization = _controller.planningAuthorization;
    final authorizationText = authorization == null
        ? '未配置规划授权'
        : authorization.revoked
        ? '规划授权已撤销'
        : authorization.confirmed
        ? '规划授权已生效'
        : '规划授权待确认';
    final secondary = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: context.appColors.textSecondary,
    );
    return AppSectionCard(
      key: const Key('assistant-permission-effect'),
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('当前权限效果', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: AppMetrics.spaceSm),
          Text(
            '操作权限：${_controller.permissionMode.label} · '
            '规划策略：${strategy.label} · $authorizationText',
            style: secondary,
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            '规划提案（PLAN）始终需要核对后保存；即使权限为“完全”，也不会跳过计划提案审查。',
            style: secondary,
          ),
        ],
      ),
    );
  }

  Future<void> _save(AssistantPersona? persona) async {
    FocusScope.of(context).unfocus();
    final permission = _permission;
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      if (persona != null) await _controller.savePersona(persona);
      if (permission != _controller.permissionMode) {
        await _controller.setPermissionMode(permission);
      }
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

/// 管理本机的应用使用授权和运行状态，不配置模型。
class _AssistantSupervisionSettings extends StatefulWidget {
  const _AssistantSupervisionSettings();

  @override
  State<_AssistantSupervisionSettings> createState() =>
      _AssistantSupervisionSettingsState();
}

class _AssistantSupervisionSettingsState
    extends State<_AssistantSupervisionSettings>
    with WidgetsBindingObserver {
  static const _device = MethodChannel('mission_book/device');
  Map<String, Object?>? _state;
  String? _error;
  bool _busy = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ObservationController.instance.addListener(_onObservation);
    unawaited(_read());
    unawaited(ObservationController.instance.refresh());
  }

  void _onObservation() {
    if (!mounted) return;
    _revision++;
    setState(() => _state = ObservationController.instance.status);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_read());
  }

  Future<void> _read() async {
    final revision = ++_revision;
    try {
      final state = await _device.invokeMapMethod<String, Object?>(
        'observationStatus',
      );
      if (state != null) ObservationController.instance.update(state);
      if (mounted && revision == _revision) setState(() => _state = state);
    } catch (error) {
      if (mounted && revision == _revision && _state == null) {
        setState(() => _error = userErrorMessage(error, fallback: '无法读取授权状态'));
      }
    }
  }

  Future<void> _apply({
    bool? enabled,
    bool? paused,
    bool authorize = false,
  }) async {
    if (_busy) return;
    _revision++;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (enabled != null || paused != null) {
        final state = await _device.invokeMapMethod<String, Object?>(
          'configureObservation',
          {'enabled': ?enabled, 'paused': ?paused},
        );
        if (mounted) setState(() => _state = state);
      }
      if (mounted && authorize && _state?['granted'] != true) {
        await _device.invokeMethod<void>('requestUsageAccess');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '应用感知设置未生效'));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        unawaited(_read());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _state?['enabled'] == true;
    final granted = _state?['granted'] == true;
    final paused = _state?['paused'] == true;
    final running = _state?['running'] == true;
    final starting = _state?['starting'] == true;
    final error = _state?['error'] as String?;
    final ready = !_busy && _state != null;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: AppMetrics.spaceLg,
            ),
            secondary: const Icon(Icons.query_stats_rounded),
            title: const Text('应用使用情况'),
            subtitle: Text(
              !enabled
                  ? '记录前台应用与屏幕时长，供悬浮助手参考'
                  : paused
                  ? '已暂停记录'
                  : !granted
                  ? '等待系统授权'
                  : starting
                  ? '正在启动…'
                  : !running
                  ? '未运行，点击重试'
                  : '记录中',
            ),
            value: enabled,
            onChanged: ready
                ? (value) => _apply(enabled: value, authorize: value)
                : null,
          ),
          if (enabled)
            TextButton.icon(
              icon: Icon(
                !granted
                    ? Icons.lock_open
                    : paused
                    ? Icons.play_arrow_rounded
                    : Icons.pause,
              ),
              label: Text(
                !granted
                    ? '授权应用使用情况'
                    : paused
                    ? '恢复应用感知'
                    : '暂停应用感知',
              ),
              onPressed: ready
                  ? () => _apply(
                      authorize: !granted,
                      paused: granted ? !paused : null,
                    )
                  : null,
            ),
          if (error != null)
            Text(
              '启动失败：$error',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (_error case final error?)
            Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    ObservationController.instance.removeListener(_onObservation);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
