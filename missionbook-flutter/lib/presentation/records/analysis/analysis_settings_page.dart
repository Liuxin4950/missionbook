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

/// 各层总结共用分析服务的持久偏好；自动学习与记忆访问开关独立受控。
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
  bool _autoLearningEnabled = true;
  bool _memoryContextEnabled = true;
  bool _savingLearning = false;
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
      final scope = RecordScope.maybeOf(context)!;
      await scope.analysis.loadPreferences();
      final autoLearning =
          await scope.knowledge?.isAutoLearningEnabled() ?? true;
      final memoryContext =
          await scope.knowledge?.isMemoryContextEnabled() ?? true;
      if (mounted) {
        setState(() {
          _scopes = scope.analysis.automaticScopes.toSet();
          _autoLearningEnabled = autoLearning;
          _memoryContextEnabled = memoryContext;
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

  Future<void> toggleAutoLearning(bool value) async {
    final knowledge = RecordScope.maybeOf(context)?.knowledge;
    if (_savingLearning || knowledge == null) return;
    setState(() {
      _savingLearning = true;
      _message = null;
    });
    try {
      await knowledge.saveAutoLearningEnabled(value);
      if (mounted) {
        setState(() {
          _autoLearningEnabled = value;
          _message = value
              ? '已开启自动学习（允许助手更新笔记与试用技能）'
              : '已关闭自动学习（取消后台自动更新，你仍可手工维护）';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = '自动学习设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _savingLearning = false);
    }
  }

  Future<void> toggleMemoryContext(bool value) async {
    final knowledge = RecordScope.maybeOf(context)?.knowledge;
    if (_savingLearning || knowledge == null) return;
    setState(() {
      _savingLearning = true;
      _message = null;
    });
    try {
      await knowledge.saveMemoryContextEnabled(value);
      if (mounted) {
        setState(() {
          _memoryContextEnabled = value;
          _message = value ? '已允许模型按需读取笔记与个人技能' : '已禁止向模型发送任何笔记与个人技能';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = '记忆访问设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _savingLearning = false);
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
  Widget build(BuildContext context) {
    final hasKnowledge = RecordScope.maybeOf(context)?.knowledge != null;
    return PopScope<void>(
      canPop: _allowPop || (!_saving && !changed),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(back());
      },
      child: Scaffold(
        appBar: AppTopBar(
          title: '自动总结与学习',
          maxContentWidth: AppLayout.settingsFormMaxWidth,
          canGoBack: !_saving,
          onBack: back,
          actions: [
            IconButton(
              tooltip: '自动总结说明',
              icon: const Icon(Icons.info_outline),
              onPressed: () => showAppInfoSheet(
                context,
                '自动总结与学习控制',
                '自动总结、自动学习与记忆访问彼此独立。关闭自动学习后，助手不再自动更新笔记或试用技能，你仍可随时手工维护；关闭记忆访问后，任何笔记与个人技能都不会随模型请求发送。',
              ),
            ),
          ],
        ),
        body: PageContentFrame(
          maxWidth: AppLayout.settingsFormMaxWidth,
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
                          AppSettingsSection(
                            title: '自动总结范围',
                            padding: EdgeInsets.zero,
                            child: AppSettingsCardColumn(
                              children: [
                                for (final entry in labels.entries)
                                  AppSettingsRow.toggle(
                                    icon: switch (entry.key) {
                                      AnalysisScope.mission => Icons.task_alt,
                                      AnalysisScope.node =>
                                        Icons.account_tree_outlined,
                                      _ => Icons.flag_outlined,
                                    },
                                    title: entry.value.$1,
                                    help: entry.value.$2,
                                    switchKey: Key(
                                      'analysis-auto-${entry.key.name}',
                                    ),
                                    checked: _scopes!.contains(entry.key),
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
                              ],
                            ),
                          ),
                          if (hasKnowledge) ...[
                            const SizedBox(height: AppMetrics.spaceLg),
                            AppSettingsSection(
                              title: '自主学习与记忆访问',
                              padding: EdgeInsets.zero,
                              child: AppSettingsCardColumn(
                                children: [
                                  AppSettingsRow.toggle(
                                    icon: Icons.psychology_outlined,
                                    title: '允许助手自动学习',
                                    help: _autoLearningEnabled
                                        ? '助手可基于任务复盘更新观察笔记与试用技能'
                                        : '已暂停自动学习，已有内容仍可手工维护',
                                    switchKey: const Key('analysis-auto-memory'),
                                    checked: _autoLearningEnabled,
                                    onChanged: _savingLearning
                                        ? null
                                        : toggleAutoLearning,
                                  ),
                                  appSettingsRowDivider,
                                  AppSettingsRow.toggle(
                                    icon: Icons.visibility_outlined,
                                    title: '允许模型读取笔记与个人技能',
                                    help: _memoryContextEnabled
                                        ? '按当前目标和预算向模型提供有效笔记与技能'
                                        : '已禁止发送任何个人笔记与独立技能',
                                    switchKey: const Key(
                                      'analysis-memory-context',
                                    ),
                                    checked: _memoryContextEnabled,
                                    onChanged: _savingLearning
                                        ? null
                                        : toggleMemoryContext,
                                  ),
                                ],
                              ),
                            ),
                          ],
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
    );
  }
}
