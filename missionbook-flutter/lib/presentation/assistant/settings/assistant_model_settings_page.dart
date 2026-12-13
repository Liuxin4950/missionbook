import 'dart:async';

import 'package:flutter/material.dart';
import 'package:agent_core/agent_core.dart';

import '../../../application/assistant/assistant_controller.dart';
import '../../../application/errors/user_error_message.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_metrics.dart';
import '../../../core/theme/colors.dart';
import '../../../core/theme/app_motion.dart';
import '../../widgets/adaptive_columns.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';
import 'assistant_model_picker.dart';
import 'assistant_provider_edit_page.dart';
import 'assistant_settings_form.dart';
import '../../widgets/detail_pane.dart';


/// 服务目录总览：默认/摘要/当前会话模型与服务列表。
///
/// 本页的模型选择和接续偏好即时保存，服务与模型编辑由子页一次提交。
class AssistantModelSettingsPage extends StatelessWidget {
  const AssistantModelSettingsPage({super.key, required this.controller});
  final AssistantController controller;

  @override
  Widget build(BuildContext context) => AssistantSettingsLoader(
    controller: controller,
    title: 'AI 模型',
    builder: (_) => _ModelOverview(controller: controller),
  );
}

class _ModelOverview extends StatefulWidget {
  const _ModelOverview({required this.controller});
  final AssistantController controller;

  @override
  State<_ModelOverview> createState() => _ModelOverviewState();
}

class _ModelOverviewState extends State<_ModelOverview> {
  bool _busy = false;
  bool _testingConnection = false;
  String? _connectionResult;
  String? _connectionError;
  String? _error;
  String? _message;

  AssistantController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onController);
  }

  @override
  void dispose() {
    _controller.removeListener(_onController);
    super.dispose();
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  List<({ProviderConfig provider, ProviderModel model})> get _choices {
    final catalog = _controller.providerCatalog;
    return [
      for (final model in catalog.models)
        if (catalog.isSelectable(model.profileId))
          if (catalog.providerForProfile(model.profileId) case final provider?)
            (provider: provider, model: model),
    ];
  }

  String _describe(ProviderModel? model, ProviderConfig? provider) {
    if (model == null) return '未选择';
    final name = model.label;
    final service = provider?.displayName;
    return service == null ? name : '$name · $service';
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _controller.providerCatalog;
    final defaultModel = catalog.modelOfProfile(
      catalog.selection.defaultProfileId,
    );
    final summaryModel = catalog.modelOfProfile(
      catalog.selection.effectiveSummaryProfileId,
    );
    final providers = [...catalog.providers]
      ..sort((a, b) => (a.archived ? 1 : 0).compareTo(b.archived ? 1 : 0));
    final archivedModels = catalog.models
        .where((model) => model.archived)
        .toList();
    final sessionOpen = _controller.currentSessionId != null;
    final sessionModel = sessionOpen
        ? catalog.modelOfProfile(_controller.modelProfileId)
        : null;

    return Scaffold(
      appBar: AppTopBar(
        title: 'AI 模型',
        maxContentWidth: AppLayout.settingsMaxWidth,
        useDashboardWidthWhenFullScreen: false,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: double.infinity,
            ),
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                if (_controller.catalogWarning != null) ...[
                  AppSectionCard(
                    padding: const EdgeInsets.all(AppMetrics.spaceLg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '模型配置需要检查',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        const SizedBox(height: AppMetrics.spaceSm),
                        Text(
                          _controller.catalogWarning!,
                          style: TextStyle(color: context.appColors.error),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceLg),
                ],
                AdaptiveColumns(
                  minColumnWidth: AppLayout.paneLeftMin,
                  maxColumns: 2,
                  children: [
                    _labeled(
                      '模型选择',
                      AppSectionCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            AppSettingsRow(
                              key: const Key('assistant-default-model'),
                              icon: Icons.star_outline,
                              title: '新会话默认模型',
                              subtitle: _describe(
                                defaultModel,
                                catalog.providerForProfile(
                                  defaultModel?.profileId ?? '',
                                ),
                              ),
                              enabled: !_busy,
                              onTap: _chooseDefault,
                            ),
                            const Divider(height: 1),
                            AppSettingsRow(
                              key: const Key('assistant-summary-model'),
                              icon: Icons.summarize_outlined,
                              title: '摘要模型',
                              subtitle:
                                  '${catalog.selection.summaryProfileId == null ? '跟随默认 · ' : ''}${_describe(summaryModel, catalog.providerForProfile(summaryModel?.profileId ?? ''))}',
                              enabled: !_busy,
                              onTap: _chooseSummary,
                            ),
                            const Divider(height: 1),
                            AppSettingsRow(
                              icon: Icons.history,
                              title: '接续近期会话',
                              subtitle: '最多 3 个同范围会话',
                              enabled: !_busy && !_controller.isBusy,
                              trailing: Semantics(
                                label: '接续近期会话',
                                child: Switch(
                                  key: const Key('assistant-recent-summaries'),
                                  value:
                                      _controller.recentConversationSummaries,
                                  onChanged: _busy || _controller.isBusy
                                      ? null
                                      : (value) => _run(
                                          () => _controller
                                              .setRecentConversationSummaries(
                                                value,
                                              ),
                                        ),
                                ),
                              ),
                            ),
                            if (sessionOpen) ...[
                              const Divider(height: 1),
                              AppSettingsRow(
                                key: const Key('assistant-session-model'),
                                icon: Icons.chat_bubble_outline,
                                title: '当前会话模型',
                                subtitle: _describe(
                                  sessionModel,
                                  catalog.providerForProfile(
                                    sessionModel?.profileId ?? '',
                                  ),
                                ),
                                enabled: !_busy,
                                onTap: _chooseSessionModel,
                              ),
                            ],
                            const Divider(height: 1),
                            AppSettingsRow(
                              key: const Key('assistant-test-connection'),
                              icon: Icons.wifi_tethering,
                              title: '测试连接',
                              subtitle: _connectionSubtitle(catalog),
                              enabled: !_busy && !_testingConnection,
                              onTap: _busy || _testingConnection
                                  ? null
                                  : _testConnection,
                              trailing: _testingConnection
                                  ? const SizedBox.square(
                                      key: Key(
                                        'assistant-connection-progress',
                                      ),
                                      dimension: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : _connectionError != null
                                  ? Icon(
                                      Icons.error_outline,
                                      color: context.appColors.error,
                                    )
                                  : _connectionResult != null
                                  ? Icon(
                                      Icons.check_circle_outline,
                                      color: context.appColors.primary,
                                    )
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    ),
                    _labeled(
                      '服务与模型',
                      AppSectionCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            for (final provider in providers) ...[
                              AppSettingsRow(
                                key: Key(
                                  'assistant-provider-${provider.providerId}',
                                ),
                                icon: Icons.dns_outlined,
                                title: provider.displayName,
                                subtitle: [

                                  '${catalog.modelsOfProvider(provider.providerId, includeArchived: false).length} 个模型',
                                  if (provider.requiresCredential &&
                                      !_controller.providerHasCredential(
                                        provider.providerId,
                                      ))
                                    '未配置 Key',
                                  if (provider.archived) '已停用',
                                ].join(' · '),
                                enabled: !_busy,
                                onTap: () => _openProvider(provider),
                                trailing: IconButton(
                                  key: Key(
                                    'assistant-delete-provider-${provider.providerId}',
                                  ),
                                  tooltip: '删除服务：${provider.displayName}',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: _busy || _controller.isBusy
                                      ? null
                                      : () => _deleteProvider(provider),
                                ),
                              ),
                              const Divider(height: 1),
                            ],
                            AppSettingsRow(
                              key: const Key('assistant-add-provider'),
                              icon: Icons.add_rounded,
                              title: '添加服务',
                              enabled: !_busy,
                              onTap: _busy ? null : () => _openProvider(null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (archivedModels.isNotEmpty) ...[
                  const SizedBox(height: AppMetrics.spaceLg),
                  AppSectionCard(
                    padding: EdgeInsets.zero,
                    child: AppExpansionTile(
                      insetHeader: false,
                      leading: const Icon(Icons.pause_circle_outline),
                      title: Text('已停用模型 · ${archivedModels.length}'),
                      children: [
                        for (final model in archivedModels) ...[
                          AppSettingsRow(
                            icon: Icons.pause_circle_outline,
                            title: model.label,
                            subtitle: catalog
                                .providerForProfile(model.profileId)
                                ?.displayName,
                            trailing: TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _restoreModel(model),
                              child: const Text('恢复'),
                            ),
                          ),
                          const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_error != null || _message != null) ...[
                  const SizedBox(height: AppMetrics.spaceLg),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _error ?? _message!,
                      style: TextStyle(
                        color: _error != null
                            ? context.appColors.error
                            : context.appColors.primary,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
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

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '操作未完成，请重试'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openProvider(ProviderConfig? provider) async {
    await openDetailPane<void>(
      context,
      label: provider == null ? '新建服务' : '编辑服务',
      builder: (_) => AssistantProviderEditPage(
        controller: _controller,
        provider: provider,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _deleteProvider(ProviderConfig provider) async {
    if (_busy || _controller.isBusy) return;
    final catalog = _controller.providerCatalog;
    final clearsDefault =
        catalog.providerForProfile(_controller.defaultProfileId)?.providerId ==
        provider.providerId;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '删除服务',
      message:
          '将移除「${provider.displayName}」及其模型，历史聊天保留。'
          '${clearsDefault ? '删除后需重新选择默认模型。' : ''}',
      confirmText: '删除',
    );
    if (!confirmed || !mounted) return;
    await _run(() async {
      final result = await _controller.deleteProvider(provider.providerId);
      if (!mounted) return;
      final message = [
        '已删除「${provider.displayName}」',
        ...result.warnings,
      ].join('；');
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    });
  }

  Future<void> _chooseDefault() => _pickAndApply(
    title: '新会话默认模型',
    selectedProfileId: _controller.defaultProfileId,
    onApply: (profileId) => _controller.setDefaultModels(
      main: profileId,
      summary: _controller.providerCatalog.selection.summaryProfileId,
    ),
  );

  Future<void> _chooseSummary() => _pickAndApply(
    title: '摘要模型',
    followDefault: true,
    selectedProfileId: _controller.providerCatalog.selection.summaryProfileId,
    onApply: (profileId) => _controller.setDefaultModels(
      main: _controller.defaultProfileId,
      summary: profileId,
    ),
  );

  Future<void> _chooseSessionModel() => _pickAndApply(
    title: '当前会话模型',
    selectedProfileId: _controller.modelProfileId,
    onApply: _controller.selectSessionModel,
  );

  Future<void> _pickAndApply({
    required String title,
    required Future<void> Function(String profileId) onApply,
    String? selectedProfileId,
    bool followDefault = false,
  }) async {
    final selected = await showDialog<String>(
      context: context,
      animationStyle: AppMotion.overlayStyle(context),
      builder: (_) => AssistantModelChoicePicker(
        title: title,
        choices: _choices,
        selectedProfileId: selectedProfileId,
        followDefaultLabel: followDefault ? '跟随默认模型' : null,
      ),
    );
    if (!mounted || selected == null) return;
    if (selected.isEmpty) {
      await _run(
        () => _controller.setDefaultModels(main: _controller.defaultProfileId),
      );
      return;
    }
    await _run(() => onApply(selected));
    if (mounted && _error == null) setState(() => _message = '$title已更新');
  }

  Future<void> _restoreModel(ProviderModel model) => _run(() async {
    await _controller.setModelArchived(model.profileId, false);
    if (mounted) setState(() => _message = '已恢复 ${model.label}');
  });

  /// 连接检查始终使用当前生效模型，避免复制网关内的请求实现。
  String _connectionSubtitle(ProviderCatalog catalog) {
    final model = catalog.modelOfProfile(_controller.modelProfileId);
    final provider = catalog.providerForProfile(model?.profileId ?? '');
    if (_testingConnection) {
      return '正在连接 ${_describe(model, provider)}…';
    }
    if (_connectionError != null) return _connectionError!;
    if (_connectionResult != null) return '连接正常：$_connectionResult';
    return '测试当前模型连接';
  }

  Future<void> _testConnection() async {
    if (_busy || _testingConnection) return;
    setState(() {
      _testingConnection = true;
      _connectionResult = null;
      _connectionError = null;
      _error = null;
      _message = null;
    });
    try {
      final text = await _controller.testConnection();
      if (!mounted) return;
      final trimmed = text.trim();
      setState(() => _connectionResult = trimmed.isEmpty ? '连接成功' : trimmed);
    } catch (error) {
      if (mounted) setState(() => _connectionError = _connectionFailure(error));
    } finally {
      if (mounted) setState(() => _testingConnection = false);
    }
  }
}

/// 把连接检查失败拆成用户可判断的配置项，不展示响应正文、地址或凭据。
String _connectionFailure(Object error) => switch (error) {
  TimeoutException() => '连接超时：请检查服务地址、网络和模型响应速度',
  ModelException value =>
    value.statusCode == 401 || value.statusCode == 403
        ? 'API Key 无效或无访问权限，请检查服务中的 Key'
        : value.code == 'missing_credentials'
        ? '缺少 API Key，请在服务中填写后重试'
        : value.code == 'context_too_large' || value.statusCode == 402
        ? '预算不足：请检查模型上下文、输出预算或账户余额'
        : value.code == 'transport_error' || value.code == 'timeout'
        ? '无法连接服务地址，请检查地址填写与网络'
        : value.statusCode == 404
        ? '服务地址找不到模型接口，请检查地址路径与协议'
        : value.code == 'invalid_response' ||
              value.code == 'invalid_history' ||
              value.code == 'connection_test_failed'
        ? '服务响应与所选协议不一致，请检查请求协议（Chat Completions / Messages）'
        : value.code == 'rate_limit'
        ? '服务请求过于频繁，请稍后再试'
        : '连接测试失败，请检查地址、Key 与协议',
  StateError value => userErrorMessage(
    value,
    fallback: '当前没有可用模型，请先保存模型设置',
  ),
  _ => userErrorMessage(
    error,
    fallback: '连接测试失败，请检查服务地址、Key 与协议',
  ),
};
