import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:agent_core/agent_core.dart';
import 'package:uuid/uuid.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/assistant/assistant_model_catalog.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_sheets.dart';
import 'assistant_model_edit_page.dart';
import 'assistant_model_presentation.dart';
import 'assistant_settings_form.dart';
import 'assistant_model_picker.dart';

/// 单个服务及其模型的一次性编辑页：保存时才提交目录。
class AssistantProviderEditPage extends StatefulWidget {
  const AssistantProviderEditPage({
    super.key,
    required this.controller,
    this.provider,
  });

  final AssistantController controller;

  /// 为空表示新建服务。
  final ProviderConfig? provider;

  @override
  State<AssistantProviderEditPage> createState() =>
      _AssistantProviderEditPageState();
}

class _AssistantProviderEditPageState extends State<AssistantProviderEditPage> {
  late final String _providerId;
  String get _credentialRef =>
      _initialProvider?.credentialRef ??
      ProviderCatalog.credentialRefFor(_providerId);
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _credential;
  late ModelProtocol _protocol;
  late String _modelProvider;
  late ProviderCatalog _baseline;
  ProviderConfig? get _initialProvider => _baseline.findProvider(_providerId);
  late bool _requiresCredential;
  late bool _archived;
  final _models = <String, ProviderModel>{};

  bool _saving = false;
  bool get _fetching => _modelFetch != null;
  bool _showKey = false;
  bool _clearCredential = false;
  String? _error;
  String? _result;
  String? _modelsError;
  CancellationToken? _modelFetch;

  bool get _isNew => _initialProvider == null;
  bool get _busy => _saving || _fetching || widget.controller.isBusy;

  @override
  void initState() {
    super.initState();
    _baseline = widget.controller.providerCatalog;
    _providerId = widget.provider?.providerId ?? const Uuid().v4();
    final existing = _initialProvider;
    _name = TextEditingController(text: existing?.displayName ?? '');
    _address = TextEditingController(text: existing?.baseAddress ?? '');
    _protocol = existing?.protocol ?? ModelProtocol.chatCompletions;
    _modelProvider = existing?.modelProvider ?? 'custom';
    _requiresCredential = existing?.requiresCredential ?? true;
    _archived = existing?.archived ?? false;
    _credential = TextEditingController();
    if (existing != null) _loadModels();
    for (final field in [_name, _address, _credential]) {
      field.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    _modelFetch?.cancel();
    for (final field in [_name, _address, _credential]) {
      field.dispose();
    }
    super.dispose();
  }

  void _loadModels() {
    _models.clear();
    for (final model in _baseline.modelsOfProvider(_providerId)) {
      _models[model.profileId] = model;
    }
  }

  void _acceptSavedProvider(ProviderCatalog catalog) {
    _baseline = catalog;
    _archived = catalog.providerOf(_providerId).archived;
    _loadModels();
    _credential.clear();
    _clearCredential = false;
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  bool get _changed {
    final existing = _initialProvider;
    if (_isNew) {
      return _name.text.trim().isNotEmpty ||
          _address.text.trim().isNotEmpty ||
          _models.isNotEmpty ||
          _modelProvider != 'custom' ||
          _protocol != ModelProtocol.chatCompletions ||
          !_requiresCredential ||
          _credential.text.trim().isNotEmpty;
    }
    if (existing!.displayName != _name.text.trim() ||
        existing.baseAddress != _address.text.trim() ||
        existing.protocol != _protocol ||
        existing.modelProvider != _modelProvider ||
        existing.requiresCredential != _requiresCredential ||
        existing.archived != _archived ||
        _clearCredential ||
        _credential.text.trim().isNotEmpty) {
      return true;
    }
    if (_models.length != _baseline.modelsOfProvider(_providerId).length) {
      return true;
    }
    for (final model in _models.values) {
      final original = _baseline.modelOfProfile(model.profileId);
      if (identical(model, original)) continue;
      if (original == null || !model.sameConfiguration(original)) return true;
    }
    return false;
  }

  ProviderConfig _readProvider() => ProviderConfig(
    providerId: _providerId,
    displayName: _name.text.trim(),
    baseAddress: _address.text.trim(),
    protocol: _protocol,
    credentialRef: _credentialRef,
    modelProvider: _modelProvider,
    requiresCredential: _requiresCredential,
    archived: _archived,
  );

  @override
  Widget build(BuildContext context) {
    final changed = _changed;
    return AssistantSettingsForm(
      title: _isNew ? '添加服务' : (_archived ? '编辑服务 · 已停用' : '编辑服务'),
      changed: changed,
      busy: _busy,
      error: _error,
      message: _result,
      onSave: changed ? _save : null,
      maxContentWidth: AppLayout.settingsMaxWidth,
      saveLabel: '保存服务',
      actions: _isNew
          ? null
          : [
              PopupMenuButton<bool>(
                key: const Key('assistant-provider-archive-menu'),
                enabled: !_busy,
                tooltip: '服务操作',
                icon: Icon(
                  _archived
                      ? Icons.play_circle_outline
                      : Icons.pause_circle_outline,
                ),
                onSelected: (value) => setState(() => _archived = value),
                itemBuilder: (_) => [
                  CheckedPopupMenuItem<bool>(
                    key: const Key('assistant-provider-archive-toggle'),
                    value: !_archived,
                    checked: _archived,
                    child: Text(_archived ? '恢复服务' : '停用服务'),
                  ),
                ],
              ),
            ],
      child: AdaptiveColumns(
        minColumnWidth: AppLayout.paneLeftMin,
        maxColumns: 2,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const AppSectionHeader('连接', subtle: true),
              const SizedBox(height: AppMetrics.spaceSm),
              AppSectionCard(
                key: const Key('assistant-provider-connection-section'),
                padding: const EdgeInsets.all(AppMetrics.spaceLg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const Key('assistant-provider-name'),
                      enabled: !_busy,
                      controller: _name,
                      decoration: const InputDecoration(
                        labelText: '服务名称',
                        hintText: '本机 Ollama、公司网关',
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    AppDropdownFormField<ModelProtocol>(
                      key: ValueKey('assistant-provider-protocol-$_protocol'),
                      isExpanded: true,
                      initialValue: _protocol,
                      decoration: const InputDecoration(labelText: '请求协议'),
                      items: [
                        for (final protocol in const [
                          ModelProtocol.chatCompletions,
                          ModelProtocol.responses,
                          ModelProtocol.messages,
                        ])
                          DropdownMenuItem(
                            value: protocol,
                            child: Text(assistantProtocolLabel(protocol)),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                              _protocol = value ?? _protocol;
                              _modelsError = null;
                            }),
                    ),
                    const SizedBox(height: AppMetrics.spaceXs),
                    Text(
                      assistantProtocolDescription(_protocol),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceMd),
                    TextField(
                      key: const Key('assistant-provider-address'),
                      enabled: !_busy,
                      controller: _address,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        labelText: '服务地址',
                        hintText: assistantProtocolBaseUrlHint(_protocol),
                      ),
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    AppSettingsRow(
                      icon: Icons.key_outlined,
                      title: 'API Key 鉴权',
                      value: !_requiresCredential
                          ? '免鉴权'
                          : _hasSavedKey
                          ? '已保存'
                          : null,
                      enabled: !_busy,
                      trailing: Switch(
                        value: _requiresCredential,
                        onChanged: _busy
                            ? null
                            : (value) =>
                                  setState(() => _requiresCredential = value),
                      ),
                      onTap: _busy
                          ? null
                          : () => setState(
                              () => _requiresCredential = !_requiresCredential,
                            ),
                    ),
                    if (_requiresCredential) ...[
                      const SizedBox(height: AppMetrics.spaceSm),
                      TextField(
                        key: const Key('assistant-provider-credential'),
                        enabled: !_busy && !_clearCredential,
                        controller: _credential,
                        obscureText: !_showKey,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'API Key',
                          hintText: _clearCredential
                              ? '保存后清除'
                              : _hasSavedKey
                              ? '留空沿用，输入替换'
                              : '输入 API Key',
                          suffixIcon: IconButton(
                            tooltip: _showKey ? '隐藏 Key' : '显示 Key',
                            onPressed: _busy
                                ? null
                                : () => setState(() => _showKey = !_showKey),
                            icon: Icon(
                              _showKey
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                          ),
                        ),
                      ),
                      if (_hasSavedKey)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const Key(
                              'assistant-provider-clear-credential',
                            ),
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _clearCredential = !_clearCredential;
                                    if (_clearCredential) _credential.clear();
                                  }),
                            icon: const Icon(Icons.delete_outline),
                            label: Text(
                              _clearCredential ? '取消清除' : '清除已保存 Key',
                            ),
                          ),
                        ),
                    ],
                    const SizedBox(height: AppMetrics.spaceSm),
                    AppExpansionTile(
                      insetHeader: false,
                      headerVerticalPadding: 0,
                      title: const Text('高级协议兼容（可选）'),
                      subtitle: Text(
                        _modelProvider == 'deepseek'
                            ? '当前：DeepSeek 兼容规则'
                            : '当前：通用标准协议',
                      ),
                      childrenPadding: const EdgeInsets.only(
                        top: AppMetrics.spaceSm,
                      ),
                      children: [
                        AppDropdownFormField<String>(
                          key: ValueKey(
                            'assistant-provider-adapter-$_modelProvider',
                          ),
                          initialValue: _modelProvider,
                          decoration: const InputDecoration(labelText: '供应商适配'),
                          items: [
                            const DropdownMenuItem(
                              value: 'custom',
                              child: Text('通用协议'),
                            ),
                            const DropdownMenuItem(
                              value: 'deepseek',
                              child: Text('DeepSeek'),
                            ),
                            if (!['custom', 'deepseek'].contains(_modelProvider))
                              DropdownMenuItem(
                                value: _modelProvider,
                                child: Text(_modelProvider),
                              ),
                          ],
                          onChanged: _busy
                              ? null
                              : (value) => setState(() {
                                  _modelProvider = value ?? _modelProvider;
                                }),
                        ),
                        const SizedBox(height: AppMetrics.spaceXs),
                        Text(
                          'DeepSeek 适配会启用官方思考参数与图片限制规则；其他兼容服务请保持「通用协议」。',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: context.appColors.textSecondary),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppSectionHeader(
                '模型 · ${_models.values.where((m) => !m.archived).length}',
                subtle: true,
              ),
              const SizedBox(height: AppMetrics.spaceSm),
              AppSectionCard(
                key: const Key('assistant-provider-models-section'),
                padding: const EdgeInsets.all(AppMetrics.spaceLg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '能力与输入类型同步至开发模式',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: context.appColors.textSecondary,
                                ),
                          ),
                        ),
                        TextButton.icon(
                          key: const Key('assistant-provider-fetch-models'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(
                              0,
                              AppMetrics.touchTargetMin,
                            ),
                          ),
                          onPressed: _fetching
                              ? () => _modelFetch?.cancel()
                              : _busy
                              ? null
                              : _fetchModels,
                          icon: _fetching
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.cloud_download_outlined),
                          label: Text(_fetching ? '取消获取' : '获取列表'),
                        ),
                      ],
                    ),
                    if (_modelsError != null)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _modelsError!,
                          style: TextStyle(color: context.appColors.error),
                        ),
                      ),
                    if (_models.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: AppMetrics.spaceMd,
                        ),
                        child: Text('暂无模型', textAlign: TextAlign.center),
                      ),
                    for (final model in _models.values)
                      _ProviderModelRow(
                        model: model,
                        onEdit: _busy ? null : () => _editModel(model),
                        onToggle: _busy
                            ? null
                            : () => _toggleModelArchived(model),
                        onDelete: _busy ? null : () => _deleteModel(model),
                      ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    OutlinedButton.icon(
                      key: const Key('assistant-provider-add-model'),
                      onPressed: _busy ? null : () => _editModel(null),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('手动添加模型'),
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

  bool get _hasSavedKey =>
      _requiresCredential &&
      widget.controller.providerHasCredential(_providerId);

  Future<void> _save() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final ProviderConfig provider;
    try {
      provider = _readProvider();
    } on ArgumentError catch (error) {
      setState(() {
        _error = userErrorMessage(error, fallback: '设置无效，请检查输入');
      });
      return;
    }
    final seenModelIds = <String>{};
    for (final model in _models.values) {
      if (model.archived) continue;
      final id = model.modelId.trim();
      if (!seenModelIds.add(id)) {
        setState(() => _error = '模型编号「$id」重复，请修改或停用重复条目后再保存');
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      final receipt = await widget.controller.saveProvider(
        provider: provider,
        models: _models.values.toList(),
        baseline: _baseline,
        credential: _credential.text,
        clearCredential: _clearCredential,
      );
      if (!mounted) return;
      setState(() {
        _acceptSavedProvider(receipt.catalog);
        _result = [
          _archived ? '服务已停用，模型与历史引用保留' : '服务已保存',
          ...receipt.warnings,
        ].join('；');
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = userErrorMessage(error, fallback: '服务未保存，请重试');
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _fetchModels() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final token = CancellationToken();
    setState(() {
      _modelFetch = token;
      _modelsError = null;
    });
    try {
      final discovered = await widget.controller.fetchProviderModelDetails(
        address: _address.text,
        protocol: _protocol,
        credential: _requiresCredential ? _credential.text : '',
        credentialRef: _requiresCredential && !_clearCredential
            ? _credentialRef
            : null,
        cancellation: token,
      );
      if (!mounted) return;
      // 选择弹层打开前结束“获取中”，避免进度动画一直旋转并锁住表单。
      setState(() => _modelFetch = null);
      final selected = await showDialog<String>(
        context: context,
        animationStyle: AppMotion.overlayStyle(context),
        builder: (_) => AssistantModelPicker(
          models: [for (final item in discovered) item.id],
          discovered: discovered,
          selected: '',
        ),
      );
      if (!mounted || selected == null) return;
      final candidate = discovered
          .where((item) => item.id == selected)
          .firstOrNull;
      _addFetchedModel(selected, discovered: candidate);
    } on AgentCancelled {
      // 用户取消时保留表单与已添加模型。
    } catch (error) {
      if (mounted) {
        setState(
          () => _modelsError = userErrorMessage(
            error,
            fallback: '获取模型失败，请检查网络或服务地址后重试',
          ),
        );
      }
    } finally {
      if (mounted && identical(_modelFetch, token)) {
        setState(() => _modelFetch = null);
      }
    }
  }

  void _addFetchedModel(String modelId, {DiscoveredProviderModel? discovered}) {
    final existing = _models.values
        .where((model) => model.modelId == modelId)
        .firstOrNull;
    if (existing != null) {
      if (existing.archived) _toggleModelArchived(existing);
      return;
    }
    final discoveredMax = discovered?.maxTokens;
    final rawDefaultOutput = discoveredMax != null
        ? discoveredMax.clamp(4096, 32768)
        : (_modelProvider == 'deepseek'
              ? DeepSeekFlash.defaultOutputTokens
              : 16384);
    final rawContext = discovered?.contextWindow ?? 64000;
    final defaultOutput = rawContext > rawDefaultOutput
        ? rawDefaultOutput
        : (rawContext ~/ 2).clamp(1, rawDefaultOutput);
    final contextWindow =
        rawContext > defaultOutput ? rawContext : defaultOutput + 1024;
    final supportsImages = discovered?.inputModalities != null
        ? discovered!.supportsImages
        : _modelProvider == 'deepseek';
    final model = ProviderModel(
      profileId: _newProfileId(),
      providerId: _providerId,
      modelId: modelId,
      displayName: discovered?.name,
      contextWindowTokens: contextWindow,
      maxOutputTokens: defaultOutput,
      outputTokenLimit: discoveredMax,
      supportsImages: supportsImages,
    );
    setState(() => _models[model.profileId] = model);
    _editModel(model);
  }

  // 删除后不复用旧会话保存的模型编号。
  String _newProfileId() => 'model-${const Uuid().v4()}';

  Future<void> _editModel(ProviderModel? model) async {
    final result = await Navigator.of(context).push<ProviderModel>(
      MaterialPageRoute<ProviderModel>(
        builder: (_) => AssistantModelEditPage(
          providerId: _providerId,
          profileId: model?.profileId ?? _newProfileId(),
          protocol: _protocol,
          modelProvider: _modelProvider,
          initial: model,
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() => _models[result.profileId] = result);
  }

  void _toggleModelArchived(ProviderModel model) {
    if (_busy) return;
    setState(
      () =>
          _models[model.profileId] = model.copyWith(archived: !model.archived),
    );
  }

  Future<void> _deleteModel(ProviderModel model) async {
    final saved = _baseline.modelOfProfile(model.profileId) != null;
    if (saved &&
        !await AppConfirmDialog.show(
          context: context,
          title: '删除模型',
          message: '保存后将删除「${model.label}」的配置，历史聊天仍保留。',
          confirmText: '删除',
        )) {
      return;
    }
    if (!mounted || _busy) return;
    setState(() => _models.remove(model.profileId));
  }
}

extension on ProviderModel {
  /// 编辑后的模型只比较实际配置，推理档位的声明顺序不影响结果。
  bool sameConfiguration(ProviderModel other) =>
      profileId == other.profileId &&
      providerId == other.providerId &&
      modelId == other.modelId &&
      displayName == other.displayName &&
      contextWindowTokens == other.contextWindowTokens &&
      maxOutputTokens == other.maxOutputTokens &&
      outputTokenLimit == other.outputTokenLimit &&
      supportsImages == other.supportsImages &&
      reasoningEffort == other.reasoningEffort &&
      mapEquals(reasoningEfforts, other.reasoningEfforts) &&
      temperature == other.temperature &&
      outputLimitField == other.outputLimitField &&
      archived == other.archived;
}

class _ProviderModelRow extends StatelessWidget {
  const _ProviderModelRow({
    required this.model,
    this.onEdit,
    this.onToggle,
    this.onDelete,
  });

  final ProviderModel model;
  final VoidCallback? onEdit;
  final VoidCallback? onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    return AppInteractiveSurface(
      enabled: onEdit != null,
      onTap: onEdit,
      padding: const EdgeInsets.symmetric(
        horizontal: AppMetrics.rowHorizontalInset,
        vertical: AppMetrics.spaceSm,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.memory_outlined,
              size: AppMetrics.iconMd,
              color: onEdit != null ? colors.textSecondary : colors.onDisabled,
            ),
          ),
          const SizedBox(width: AppMetrics.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  model.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: onEdit != null
                        ? colors.textPrimary
                        : colors.onDisabled,
                  ),
                ),
                if (model.label != model.modelId) ...[
                  const SizedBox(height: 2),
                  Text(
                    model.modelId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: AppMetrics.spaceXs),
                AssistantModelCapabilityChips(model: model),
              ],
            ),
          ),
          const SizedBox(width: AppMetrics.spaceSm),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('assistant-provider-toggle-${model.profileId}'),
                tooltip: model.archived ? '恢复模型' : '停用模型',
                onPressed: onToggle,
                icon: Icon(
                  model.archived
                      ? Icons.play_circle_outline
                      : Icons.pause_circle_outline,
                ),
              ),
              IconButton(
                key: Key('assistant-provider-delete-${model.profileId}'),
                tooltip: '删除模型',
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
