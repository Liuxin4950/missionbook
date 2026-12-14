import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:agent_core/agent_core.dart';
import 'package:uuid/uuid.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_settings_widgets.dart';
import '../shared/assistant_display_widgets.dart';
import 'assistant_model_edit_page.dart';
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
  ProviderConfig? _initialProvider;
  late bool _requiresCredential;
  late bool _archived;
  final _models = <String, ProviderModel>{};
  final _initialModels = <String, ProviderModel>{};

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
    final catalog = widget.controller.providerCatalog;
    final existing = widget.provider;
    _initialProvider = existing;
    _providerId = existing?.providerId ?? const Uuid().v4();
    _name = TextEditingController(text: existing?.displayName ?? '');
    _address = TextEditingController(text: existing?.baseAddress ?? '');
    _protocol = existing?.protocol ?? ModelProtocol.chatCompletions;
    _modelProvider = existing?.modelProvider ?? 'custom';
    _requiresCredential = existing?.requiresCredential ?? true;
    _archived = existing?.archived ?? false;
    _credential = TextEditingController();
    if (existing != null) _loadModels(catalog);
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

  void _loadModels(ProviderCatalog catalog) {
    _initialModels
      ..clear()
      ..addEntries(
        catalog
            .modelsOfProvider(_providerId)
            .map((model) => MapEntry(model.profileId, model)),
      );
    _models
      ..clear()
      ..addAll(_initialModels);
  }

  void _acceptSavedProvider() {
    final catalog = widget.controller.providerCatalog;
    final saved = catalog.providerOf(_providerId);
    _initialProvider = saved;
    _archived = saved.archived;
    _loadModels(catalog);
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
    if (_models.length != _initialModels.length) return true;
    for (final model in _models.values) {
      final original = _initialModels[model.profileId];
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
    archived: _initialProvider?.archived ?? false,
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
          _labeled(
            '连接',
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
                  TextField(
                    key: const Key('assistant-provider-address'),
                    enabled: !_busy,
                    controller: _address,
                    autocorrect: false,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: '服务地址',
                      hintText: _protocol == ModelProtocol.messages
                          ? 'http://localhost:11434/v1/messages'
                          : 'http://localhost:11434/v1',
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  AdaptiveColumns(
                    minColumnWidth:
                        (AppLayout.formTwoColumnMinWidth - AppMetrics.spaceMd) /
                        2,
                    maxColumns: 2,
                    spacing: AppMetrics.spaceMd,
                    children: [
                      AppDropdownFormField<ModelProtocol>(
                        key: ValueKey('assistant-provider-protocol-$_protocol'),
                        isExpanded: true,
                        initialValue: _protocol,
                        decoration: const InputDecoration(labelText: '请求协议'),
                        items: const [
                          DropdownMenuItem(
                            value: ModelProtocol.chatCompletions,
                            child: Text('Chat Completions'),
                          ),
                          DropdownMenuItem(
                            value: ModelProtocol.messages,
                            child: Text('Messages'),
                          ),
                        ],
                        onChanged: _busy
                            ? null
                            : (value) => setState(() {
                                _protocol = value ?? _protocol;
                                _modelsError = null;
                              }),
                      ),
                      AppDropdownFormField<String>(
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
                    ],
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppMetrics.spaceLg,
                    ),
                    title: const Text('API Key 鉴权'),
                    subtitle: !_requiresCredential
                        ? const Text('免鉴权')
                        : _hasSavedKey
                        ? const Text('已保存')
                        : null,
                    value: _requiresCredential,
                    onChanged: _busy
                        ? null
                        : (value) =>
                              setState(() => _requiresCredential = value),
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
                          key: const Key('assistant-provider-clear-credential'),
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _clearCredential = !_clearCredential;
                                  if (_clearCredential) _credential.clear();
                                }),
                          icon: const Icon(Icons.delete_outline),
                          label: Text(_clearCredential ? '取消清除' : '清除已保存 Key'),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
          _labeled(
            '模型 · ${_models.values.where((m) => !m.archived).length}',
            AppSectionCard(
              key: const Key('assistant-provider-models-section'),
              padding: const EdgeInsets.all(AppMetrics.spaceLg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: const Key('assistant-provider-fetch-models'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, AppMetrics.touchTargetMin),
                      ),
                      onPressed: _fetching
                          ? () => _modelFetch?.cancel()
                          : _busy
                          ? null
                          : _fetchModels,
                      icon: _fetching
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cloud_download_outlined),
                      label: Text(_fetching ? '取消获取' : '获取列表'),
                    ),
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
          ),
        ],
      ),
    );
  }

  /// 分区标签与卡片同列；窄屏堆叠时仍能看出每组内容。
  Widget _labeled(String title, Widget card) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AppSectionHeader(title, subtle: true),
      const SizedBox(height: AppMetrics.spaceSm),
      card,
    ],
  );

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
    var saved = false;
    final archiveRequested = _archived;
    final archiveChanged =
        _initialProvider != null &&
        archiveRequested != _initialProvider!.archived;
    setState(() {
      _saving = true;
      _error = null;
      _result = null;
    });
    try {
      final receipt = await widget.controller.saveProvider(
        provider: provider,
        models: _models.values.toList(),
        deletedProfileIds: _initialModels.keys.toSet().difference(
          _models.keys.toSet(),
        ),
        credential: _credential.text,
        clearCredential: _clearCredential,
      );
      saved = true;
      // 停用走既有目录事务，保留模型与历史引用并复用默认/会话模型校验。
      if (archiveChanged) {
        await widget.controller.setProviderArchived(
          _providerId,
          archiveRequested,
        );
      }
      if (!mounted) return;
      setState(() {
        _acceptSavedProvider();
        _result = [
          _archived ? '服务已停用，模型与历史引用保留' : '服务已保存',
          ...receipt.warnings,
        ].join('；');
      });
    } catch (error) {
      if (mounted) {
        // 仅当目录已经提交时回读。写入前失败保留用户的模型和凭据草稿。
        setState(() {
          if (saved) _acceptSavedProvider();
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
      final models = await widget.controller.fetchProviderModels(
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
        builder: (_) => AssistantModelPicker(models: models, selected: ''),
      );
      if (!mounted || selected == null) return;
      _addFetchedModel(selected);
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

  void _addFetchedModel(String modelId) {
    final existing = _models.values
        .where((model) => model.modelId == modelId)
        .firstOrNull;
    if (existing != null) {
      if (existing.archived) _toggleModelArchived(existing);
      return;
    }
    final model = ProviderModel(
      profileId: _newProfileId(),
      providerId: _providerId,
      modelId: modelId,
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
    final saved = _initialModels.containsKey(model.profileId);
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
  Widget build(BuildContext context) => AppSettingsRow(
    icon: Icons.memory_outlined,
    title: model.label,
    subtitle: [
      if (model.label != model.modelId) model.modelId,
      if (model.archived) '已停用',
      '上下文 ${model.contextWindowTokens} · 输出 ${model.maxOutputTokens}',
      if (model.offeredEfforts.isEmpty)
        '不思考'
      else
        '思考 ${model.offeredEfforts.map(assistantReasoningLabel).join('/')}',
      if (model.temperature != null) '温度 ${model.temperature}',
    ].join(' · '),
    onTap: onEdit,
    enabled: onEdit != null,
    trailing: Row(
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
  );
}
