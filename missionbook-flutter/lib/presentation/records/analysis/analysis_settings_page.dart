import '../../../domain/entities/record_entities.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';
import '../shared/record_shared.dart';
import 'package:flutter/foundation.dart' show setEquals;


/// 各层总结共用分析服务的持久偏好，页面保存后立即约束后台取任务。
class AnalysisSettingsPage extends StatefulWidget {
  const AnalysisSettingsPage({super.key});
  @override
  State<AnalysisSettingsPage> createState() => _AnalysisSettingsPageState();
}

class _AnalysisSettingsPageState extends State<AnalysisSettingsPage> {
  static const labels = {
    AnalysisScope.mission: ('任务', '结束后的评价与完成情况总结'),
    AnalysisScope.node: ('节点', '节点任务与子节点的阶段摘要'),
    AnalysisScope.goal: ('目标', '目标整体进展与分层摘要'),
  };
  Set<AnalysisScope>? _scopes;
  bool _memoryEnabled = true, _savingMemory = false;
  bool _started = false, _saving = false, _allowPop = false;
  String? _error, _message;
  bool get changed =>
      _scopes != null &&
      !setEquals(
        _scopes,
        RecordScope.maybeOf(context)!.analysis.automaticScopes,
      );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      unawaited(load());
    }
  }

  Future<void> load() async {
    try {
      final analysis = RecordScope.maybeOf(context)!.analysis;
      await analysis.loadPreferences();
      if (mounted) {
        setState(() {
          _scopes = analysis.automaticScopes.toSet();
          _memoryEnabled = analysis.memoryExtractionEnabled;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '自动总结设置读取失败，请重试');
    }
  }

  Future<void> save() async {
    if (_saving || _scopes == null) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await RecordScope.maybeOf(
        context,
      )!.analysis.saveAutomaticScopes(_scopes!);
      if (mounted) setState(() => _message = '自动总结设置已保存');
    } catch (_) {
      if (mounted) setState(() => _message = '设置保存失败，当前选择已保留');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> toggleMemory(bool value) async {
    if (_savingMemory) return;
    setState(() {
      _savingMemory = true;
      _message = null;
    });
    try {
      await RecordScope.maybeOf(
        context,
      )!.analysis.saveMemoryExtractionEnabled(value);
      if (mounted) {
        setState(() {
          _memoryEnabled = value;
          _message = value ? '已恢复自动整理对话记忆' : '已暂停自动整理对话记忆';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = '记忆整理设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _savingMemory = false);
    }
  }

  Future<void> back() async {
    if (_saving) return;
    final leave =
        !changed ||
        await AppConfirmDialog.show(
          context: context,
          title: '放弃自动总结设置？',
          message: '尚未保存的开关修改会丢失。',
          cancelText: '继续编辑',
          confirmText: '放弃修改',
        );
    if (!leave || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop: _allowPop || (!_saving && !changed),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(back());
    },
    child: Scaffold(
      appBar: AppTopBar(
        title: '自动总结',
        maxContentWidth: AppLayout.settingsFormMaxWidth,
        useDashboardWidthWhenFullScreen: false,
        canGoBack: !_saving,
        onBack: back,
        actions: [
          IconButton(
            tooltip: '自动总结说明',
            icon: const Icon(Icons.info_outline),
            onPressed: () => showAppInfoSheet(
              context,
              '自动与手动总结',
              '关闭后不再自动生成该层总结，已有总结保留，可手动更新。对话记忆整理单独控制新记忆抽取，不影响已保存记忆。',
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.settingsFormMaxWidth,
            ),
            child: Column(
              children: [
                Expanded(
                  child: _scopes == null
                      ? _error == null
                            ? const Center(child: CircularProgressIndicator())
                            : AppEmptyState(
                                title: _error!,
                                actions: OutlinedButton(
                                  onPressed: load,
                                  child: const Text('重试'),
                                ),
                              )
                      : ListView(
                          padding: AppLayout.pagePadding(context),
                          children: [
                            AppSectionCard(
                              padding: EdgeInsets.zero,
                              child: Column(
                                children: [
                                  for (final entry in labels.entries)
                                    AppSettingsRow(
                                      icon: switch (entry.key) {
                                        AnalysisScope.mission => Icons.task_alt,
                                        AnalysisScope.node =>
                                          Icons.account_tree_outlined,
                                        _ => Icons.flag_outlined,
                                      },
                                      title: entry.value.$1,
                                      subtitle: entry.value.$2,
                                      enabled: !_saving,
                                      trailing: Switch(
                                        key: Key(
                                          'analysis-auto-${entry.key.name}',
                                        ),
                                        value: _scopes!.contains(entry.key),
                                        onChanged: _saving
                                            ? null
                                            : (value) => setState(() {
                                                if (value) {
                                                  _scopes!.add(entry.key);
                                                } else {
                                                  _scopes!.remove(entry.key);
                                                }
                                              }),
                                      ),
                                      onTap: () => setState(() {
                                        if (!_scopes!.remove(entry.key)) {
                                          _scopes!.add(entry.key);
                                        }
                                      }),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: AppMetrics.spaceLg),
                            AppSectionCard(
                              padding: EdgeInsets.zero,
                              child: AppSettingsRow(
                                icon: Icons.psychology_outlined,
                                title: '自动整理对话记忆',
                                subtitle: _memoryEnabled
                                    ? '自动从新对话提取偏好与事实'
                                    : '已暂停抽取，已有记忆仍可使用',
                                enabled: !_savingMemory,
                                trailing: Switch(
                                  key: const Key('analysis-auto-memory'),
                                  value: _memoryEnabled,
                                  onChanged: _savingMemory
                                      ? null
                                      : toggleMemory,
                                ),
                                onTap: () => toggleMemory(!_memoryEnabled),
                              ),
                            ),
                            if (_message != null)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: AppMetrics.spaceLg,
                                ),
                                child: Text(_message!),
                              ),
                          ],
                        ),
                ),
                PageFooterBar(
                  maxContentWidth: AppLayout.settingsFormMaxWidth,
                  useDashboardWidthWhenFullScreen: false,
                  child: AppSettingsFooterAction(
                    child: FilledButton(
                      key: const Key('analysis-save-settings'),
                      onPressed: _scopes == null || _saving ? null : save,
                      child: Text(_saving ? '正在保存…' : '保存设置'),
                    ),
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
