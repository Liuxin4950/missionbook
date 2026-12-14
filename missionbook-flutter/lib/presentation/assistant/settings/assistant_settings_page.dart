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
import 'assistant_settings_form.dart';
import 'assistant_proactive_settings.dart';
import 'assistant_speech_settings_page.dart';
import '../../../application/settings/device_settings_ports.dart';
import '../../assistant/settings/development_mode_settings_page.dart';
import '../../../application/assistant/development_mode_controller.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/detail_pane.dart';

const _rowDivider = Divider(
  height: 1,
  indent: AppMetrics.spaceLg,
  endIndent: AppMetrics.spaceLg,
);

/// 助手设置页的初始定位分区；用于外壳一次性定位到语音设置，无需轮询扫描。
enum AssistantSettingsSection { general, speech }

class AssistantSettingsPage extends StatefulWidget {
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
  State<AssistantSettingsPage> createState() => _AssistantSettingsPageState();
}

class _AssistantSettingsPageState extends State<AssistantSettingsPage>
    with WidgetsBindingObserver {
  late final _personaName = TextEditingController(
    text: widget.controller.persona.name,
  );
  late final _userAddress = TextEditingController(
    text: widget.controller.persona.userAddress,
  );
  late AssistantRole _role = widget.controller.persona.role;
  late AssistantReplyStyle _replyStyle = widget.controller.persona.replyStyle;
  late String? _customRole = widget.controller.persona.customRole;
  late String? _customReplyStyle = widget.controller.persona.customReplyStyle;
  late AssistantAvatar _avatar = widget.controller.persona.avatar;
  late String? _customAvatarBase64 =
      widget.controller.persona.customAvatarBase64;
  bool _pickingAvatar = false;
  late AssistantPermissionMode _permission = widget.controller.permissionMode;
  bool _saving = false;
  bool _ready = false;
  String? _loadError;
  String? _error;
  String? _result;
  bool? _overlayEnabled;
  bool _overlayBusy = false;
  bool _revealedSpeech = false;

  bool get _overlaySupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows);

  Future<void> _loadOverlay() async {
    try {
      final enabled = await const MethodChannel(
        'mission_book/device',
      ).invokeMethod<bool>('assistantOverlayEnabled');
      if (mounted) setState(() => _overlayEnabled = enabled ?? false);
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
      if (mounted) setState(() => _overlayEnabled = enabled ?? false);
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
    widget.controller.addListener(_fieldChanged);
    _ready = widget.controller.initialized;
    if (!_ready) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_prepare());
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_overlayBusy &&
        _overlaySupported) {
      unawaited(_loadOverlay());
    }
  }

  Future<void> _prepare() async {
    _loadError = null;
    try {
      await widget.controller.initialize();
    } catch (error) {
      if (mounted) {
        setState(
          () =>
              _loadError = userErrorMessage(error, fallback: '设置未保存，请检查输入或重试'),
        );
      }
      return;
    }
    if (!mounted) return;
    if (!widget.controller.initialized) {
      setState(
        () => _loadError = widget.controller.errorMessage ?? '助手设置未能加载，请重试。',
      );
      return;
    }
    _applyLoadedSettings();
    setState(() => _ready = true);
  }

  void _retryPrepare() {
    setState(() => _loadError = null);
    unawaited(_prepare());
  }

  /// 初始化会补读本机设置；先回填再开放表单，避免用过默认值覆盖已保存配置。
  void _applyLoadedSettings() {
    final controller = widget.controller;
    _permission = controller.permissionMode;
    _personaName.text = controller.persona.name;
    _userAddress.text = controller.persona.userAddress;
    _role = controller.persona.role;
    _replyStyle = controller.persona.replyStyle;
    _customRole = controller.persona.customRole;
    _customReplyStyle = controller.persona.customReplyStyle;
    _avatar = controller.persona.avatar;
    _customAvatarBase64 = controller.persona.customAvatarBase64;
  }

  void _fieldChanged() {
    if (mounted) setState(() {});
  }

  Widget _buildPrepareState(BuildContext context) => Scaffold(
    appBar: AppTopBar(
      title: '助手设置',
      maxContentWidth: AppLayout.settingsMaxWidth,
      useDashboardWidthWhenFullScreen: false,
    ),
    body: SafeArea(
      top: false,
      child: Center(
        child: _loadError == null
            ? const CircularProgressIndicator()
            : ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: AppLayout.pagePadding(context),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _loadError!,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: context.appColors.error,
                        ),
                      ),
                      const SizedBox(height: AppMetrics.spaceLg),
                      FilledButton(
                        key: const Key('assistant-settings-retry'),
                        onPressed: _retryPrepare,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    ),
  );

  bool get _changed =>
      _permission != widget.controller.permissionMode || _personaChanged;
  bool get _personaChanged =>
      _personaName.text.trim() != widget.controller.persona.name ||
      _userAddress.text.trim() != widget.controller.persona.userAddress ||
      _role != widget.controller.persona.role ||
      _replyStyle != widget.controller.persona.replyStyle ||
      _customRole != widget.controller.persona.customRole ||
      _customReplyStyle != widget.controller.persona.customReplyStyle ||
      _avatar != widget.controller.persona.avatar ||
      _customAvatarBase64 != widget.controller.persona.customAvatarBase64;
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
  String? get _validationError {
    try {
      _readPersona().validate();
      return null;
    } on ArgumentError catch (error) {
      return userErrorMessage(error, fallback: '角色设置无效');
    }
  }

  bool get _valid => _validationError == null;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_fieldChanged);
    _personaName.dispose();
    _userAddress.dispose();
    super.dispose();
  }

  /// 内容就绪后对语音设置入口执行一次定位；找不到目标时停留在页面顶部。
  void _revealInitialSection() {
    if (_revealedSpeech ||
        widget.initialSection != AssistantSettingsSection.speech) {
      return;
    }
    _revealedSpeech = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _elementByKey(
        context,
        const Key('assistant-speech-settings-entry'),
      );
      if (target == null || Scrollable.maybeOf(target) == null) return;
      Scrollable.ensureVisible(
        target,
        duration: AppMotion.standard,
        curve: AppMotion.curve,
        alignment: 0.2,
      );
    });
  }

  BuildContext? _elementByKey(BuildContext root, Key key) {
    Element? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget.key == key) {
        found = element;
        return;
      }
      element.visitChildren(visit);
    }

    if (root is Element) visit(root);
    return found;
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return _buildPrepareState(context);
    _revealInitialSection();
    final scope = AssistantScope.maybeOf(context);
    final hasBackup = scope?.backup != null && scope?.device != null;
    final records = RecordScope.maybeOf(context);
    return AssistantSettingsForm(
      title: '助手设置',
      maxContentWidth: AppLayout.settingsMaxWidth,
      changed: _changed,
      busy: _saving || _pickingAvatar,
      error: _error ?? (_changed ? _validationError : null),
      message: _result,
      onSave: widget.controller.isBusy || !_changed || !_valid ? null : _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 角色是设置页首要内容：宽屏也置于顶部全宽，不与能力区并排下沉。
          AppSettingsSection(
            title: 'AI 助手',
            padding: EdgeInsets.zero,
            child: _buildPersonaSection(),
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
                          '${widget.controller.providerCatalog.modelOfProfile(widget.controller.defaultProfileId)?.label ?? '未选择默认模型'} · ${widget.controller.providerCatalog.providers.where((provider) => !provider.archived).length} 个服务',
                      onTap: _saving || widget.controller.isBusy
                          ? null
                          : () => openDetailPane<void>(
                              context,
                              label: 'AI 模型',
                              builder: (_) => AssistantModelSettingsPage(
                                controller: widget.controller,
                              ),
                            ),
                    ),
                    _rowDivider,
                    AppSettingsRow(
                      key: const Key('assistant-speech-settings-entry'),
                      icon: Icons.mic_outlined,
                      title: '语音输入',
                      subtitle:
                          widget.controller.speechSettings.useTranscription
                          ? '录音转写'
                          : '离线识别',
                      onTap: _saving || widget.controller.isBusy
                          ? null
                          : () => openDetailPane<void>(
                              context,
                              label: '语音输入',
                              builder: (_) => AssistantSpeechSettingsPage(
                                controller: widget.controller,
                                createVoiceTest: scope?.createVoiceTest,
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
              if (widget.controller.proactivePolicy case final policy?)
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
              if (widget.development != null)
                AppSettingsSection(
                  title: '开发',
                  padding: EdgeInsets.zero,
                  child: AppSettingsRow(
                    key: const Key('assistant-development-mode-settings'),
                    icon: Icons.code_rounded,
                    title: '开发模式',
                    subtitle: widget.development!.isWindowsNative
                        ? '本机 DSH 环境'
                        : '本机 Linux 环境',
                    onTap: () => openDetailPane<void>(
                      context,
                      label: '开发模式',
                      builder: (_) => DevelopmentModeSettingsPage(
                        controller: widget.development!,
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

  Widget _buildPersonaSection() => AppSectionCard(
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
        '${_personaName.text.trim().isEmpty ? '书祺' : _personaName.text.trim()} · ${_readPersona().roleLabel} · ${_readPersona().replyStyleLabel}',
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
              enabled: !_saving && !widget.controller.isBusy,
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
              enabled: !_saving && !widget.controller.isBusy,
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
          subtitle: _readPersona().roleLabel,
          onTap: _saving || widget.controller.isBusy
              ? null
              : () => _editPersonaText(AssistantPersonaTextKind.role),
        ),
        const Divider(height: 1),
        AppSettingsRow(
          key: const Key('assistant-reply-style'),
          icon: Icons.chat_bubble_outline_rounded,
          title: '回答风格',
          subtitle: _readPersona().replyStyleLabel,
          onTap: _saving || widget.controller.isBusy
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
            _buildCustomAvatarChoice(),
          ],
        ),
        if (_customAvatarBase64 != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('assistant-avatar-reset'),
              onPressed: _saving || _pickingAvatar || widget.controller.isBusy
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

  Widget _buildAvatarChoice(AssistantAvatar avatar, String label) {
    final enabled = !_saving && !_pickingAvatar && !widget.controller.isBusy;
    return TextButton(
      key: Key('assistant-avatar-${avatar.name}'),
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: context.appColors.hairline),
        ),
      ),
      onPressed: enabled
          ? () => setState(() {
              _avatar = avatar;
              _customAvatarBase64 = null;
            })
          : null,
      child: AppSelectionOption(
        selected: _customAvatarBase64 == null && _avatar == avatar,
        enabled: enabled,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AssistantPersonaAvatar(
              avatar: avatar,
              size: 40,
              color: enabled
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

  Widget _buildCustomAvatarChoice() {
    final enabled = !_saving && !_pickingAvatar && !widget.controller.isBusy;
    return TextButton(
      key: const Key('assistant-avatar-custom'),
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
          side: BorderSide(color: context.appColors.hairline),
        ),
      ),
      onPressed: enabled ? _pickCustomAvatar : null,
      child: AppSelectionOption(
        selected: _customAvatarBase64 != null,
        enabled: enabled,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_pickingAvatar)
              const SizedBox.square(
                dimension: 40,
                child: Padding(
                  padding: EdgeInsets.all(AppMetrics.spaceSm),
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (_customAvatarBase64 != null)
              AssistantPersonaAvatar(
                avatar: AssistantAvatar.spark,
                customAvatarBase64: _customAvatarBase64,
                size: 40,
              )
            else
              const Icon(Icons.add_photo_alternate_outlined, size: 40),
            const SizedBox(height: AppMetrics.spaceSm),
            Text(_pickingAvatar ? '处理中' : '自定义', textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Future<void> _pickCustomAvatar() async {
    if (_pickingAvatar || _saving || widget.controller.isBusy) return;
    setState(() => _pickingAvatar = true);
    try {
      final image = widget.pickAvatar != null
          ? await widget.pickAvatar!()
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
      if (!mounted || widget.controller.isBusy) return;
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
            enabled: !_saving && !widget.controller.isBusy,
            onTap: _saving || widget.controller.isBusy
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

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final persona = _readPersona();
    final permission = _permission;
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      persona.validate();
      if (_personaChanged) await widget.controller.savePersona(persona);
      await widget.controller.setPermissionMode(permission);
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
