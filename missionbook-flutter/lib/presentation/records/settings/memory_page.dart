import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/errors/user_error_message.dart';
import '../../../application/memory/assistant_knowledge_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/assistant_knowledge.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_date_picker.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../shared/record_shared.dart';

String _noteDateLabel(DateTime date) =>
    '${date.year}年${date.month}月${date.day}日';

String _originLabel(NoteOrigin origin) => switch (origin) {
  NoteOrigin.userStated => '用户明确',
  NoteOrigin.userManual => '手工维护',
  NoteOrigin.aiObserved => 'AI 观察',
};

/// 助手笔记管理页：展示个人与目标 Markdown 笔记、适用范围与简要依据，支持直接更正、忘记和学习开关控制。
class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key, this.clock = DateTime.now});
  final DateTime Function() clock;

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  final _search = TextEditingController();
  Future<List<AssistantNote>>? _notesFuture;
  Future<List<Goal>>? _goalsFuture;
  StreamSubscription<void>? _knowledgeSub;
  StreamSubscription<void>? _goalSub;
  KnowledgeScopeKind? _scopeFilter;
  String? _goalFilter;
  bool _showExpired = false;
  bool _autoLearning = true;
  bool _memoryContext = true;
  bool _savingToggle = false;
  String? _error;

  AssistantKnowledgeService? get _knowledge =>
      RecordScope.maybeOf(context)?.knowledge;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = RecordScope.maybeOf(context);
    if (scope == null) return;
    if (_goalsFuture == null && scope.goals != null) {
      final goals = scope.goals!;
      _goalsFuture = goals.reader.findGoals(filter: GoalFilter.all);
      _goalSub = goals.changes.listen((_) {
        if (mounted) {
          setState(() {
            _goalsFuture = goals.reader.findGoals(filter: GoalFilter.all);
          });
        }
      });
    }
    if (_notesFuture == null && scope.knowledge != null) {
      _load();
      _loadToggles();
      _knowledgeSub = scope.knowledge!.changes.listen((_) {
        if (mounted) {
          _load();
          _loadToggles();
        }
      });
    }
  }

  void _load() {
    final knowledge = _knowledge;
    if (!mounted || knowledge == null) return;
    setState(() {
      _notesFuture = knowledge.listNotes(
        scopeKind: _scopeFilter,
        goalId: _scopeFilter == KnowledgeScopeKind.goal ? _goalFilter : null,
        includeExpired: _showExpired,
        search: _search.text.trim().isEmpty ? null : _search.text.trim(),
      );
    });
  }

  Future<void> _loadToggles() async {
    final knowledge = _knowledge;
    if (knowledge == null) return;
    try {
      final autoLearn = await knowledge.isAutoLearningEnabled();
      final ctxEnabled = await knowledge.isMemoryContextEnabled();
      if (mounted) {
        setState(() {
          _autoLearning = autoLearn;
          _memoryContext = ctxEnabled;
        });
      }
    } catch (_) {
      // 保留当前界面显示值。
    }
  }

  @override
  void dispose() {
    _knowledgeSub?.cancel();
    _goalSub?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _toggleAutoLearning(bool value) async {
    final knowledge = _knowledge;
    if (knowledge == null || _savingToggle) return;
    setState(() {
      _savingToggle = true;
      _error = null;
    });
    try {
      await knowledge.saveAutoLearningEnabled(value);
      if (mounted) setState(() => _autoLearning = value);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '自动学习开关保存失败'),
        );
      }
    } finally {
      if (mounted) setState(() => _savingToggle = false);
    }
  }

  Future<void> _toggleMemoryContext(bool value) async {
    final knowledge = _knowledge;
    if (knowledge == null || _savingToggle) return;
    setState(() {
      _savingToggle = true;
      _error = null;
    });
    try {
      await knowledge.saveMemoryContextEnabled(value);
      if (mounted) setState(() => _memoryContext = value);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '记忆访问开关保存失败'),
        );
      }
    } finally {
      if (mounted) setState(() => _savingToggle = false);
    }
  }

  Future<void> _edit([AssistantNote? note]) async {
    final knowledge = _knowledge;
    if (knowledge == null) return;
    final goals = await (_goalsFuture ?? Future.value(const <Goal>[]));
    if (!mounted) return;
    final saved = await showAdaptiveSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => _NoteEditorSheet(
        knowledge: knowledge,
        goals: goals,
        note: note,
        clock: widget.clock,
      ),
    );
    if (saved == true && mounted) _load();
  }

  Future<void> _forget(AssistantNote note) async {
    final knowledge = _knowledge;
    if (knowledge == null) return;
    final confirmed = await AppConfirmDialog.show(
      context: context,
      title: '忘记这条笔记？',
      message:
          '「${note.title}」\n\n'
          '忘记后将清除标题、正文和来源引用，并使依赖它的自动推断、待处理上下文与派生试用技能失效，同时阻止旧请求或旧同步自动写回。'
          '不会删除原始任务、历史对话或已另存的导出文件。',
      cancelText: '保留',
      confirmText: '彻底忘记',
    );
    if (!confirmed || !mounted) return;
    setState(() => _error = null);
    try {
      await knowledge.forgetNote(
        id: note.id,
        actor: KnowledgeActor.userManual,
      );
      if (mounted) _load();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '忘记笔记失败，请重试'),
        );
      }
    }
  }

  Widget _buildControlsSection() => AppSettingsSection.rows(
    title: '学习与访问控制',
    children: [
      AppSettingsRow.toggle(
        icon: Icons.psychology_outlined,
        title: '允许自动学习',
        help: _autoLearning
            ? '助手可基于任务复盘自动更新观察笔记与试用技能'
            : '已关闭自动学习；你仍可手工新建、更正或忘记笔记',
        checked: _autoLearning,
        onChanged: _savingToggle ? null : _toggleAutoLearning,
      ),
      AppSettingsRow.toggle(
        icon: Icons.visibility_outlined,
        title: '允许模型读取笔记',
        help: _memoryContext
            ? '按作用域和预算随请求提供有效笔记'
            : '已禁止发送任何笔记与个人技能给模型',
        checked: _memoryContext,
        onChanged: _savingToggle ? null : _toggleMemoryContext,
      ),
    ],
  );

  Widget _buildFilterSection(List<Goal> goals) {
    final validGoalFilter = goals.any((g) => g.id == _goalFilter)
        ? _goalFilter
        : null;
    return AppSettingsSection(
      title: '检索与筛选',
      padding: const EdgeInsets.all(AppMetrics.spaceLg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSearchField(
            controller: _search,
            hintText: '搜索笔记标题或正文',
            onChanged: (_) => _load(),
            onClear: _load,
          ),
          const SizedBox(height: AppMetrics.spaceMd),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              ChoiceChip(
                label: const Text('全部'),
                selected: _scopeFilter == null,
                onSelected: (_) {
                  setState(() {
                    _scopeFilter = null;
                    _goalFilter = null;
                  });
                  _load();
                },
              ),
              ChoiceChip(
                label: const Text('个人笔记'),
                selected: _scopeFilter == KnowledgeScopeKind.personal,
                onSelected: (_) {
                  setState(() {
                    _scopeFilter = KnowledgeScopeKind.personal;
                    _goalFilter = null;
                  });
                  _load();
                },
              ),
              ChoiceChip(
                label: const Text('目标笔记'),
                selected: _scopeFilter == KnowledgeScopeKind.goal,
                onSelected: (_) {
                  setState(() {
                    _scopeFilter = KnowledgeScopeKind.goal;
                  });
                  _load();
                },
              ),
              FilterChip(
                label: const Text('显示已过期'),
                selected: _showExpired,
                onSelected: (v) {
                  setState(() => _showExpired = v);
                  _load();
                },
              ),
            ],
          ),
          if (_scopeFilter == KnowledgeScopeKind.goal && goals.isNotEmpty) ...[
            const SizedBox(height: AppMetrics.spaceMd),
            AppDropdownFormField<String?>(
              key: ValueKey('memory-goal-filter-$validGoalFilter'),
              initialValue: validGoalFilter,
              label: '按目标筛选',
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('全部目标'),
                ),
                for (final goal in goals)
                  DropdownMenuItem<String?>(
                    value: goal.id,
                    child: Text(goal.title),
                  ),
              ],
              onChanged: (value) {
                setState(() => _goalFilter = value);
                _load();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildNoteCard(
    BuildContext context,
    AssistantNote note,
    Map<String, String> goalTitles,
    DateTime now,
  ) {
    final text = Theme.of(context).textTheme;
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: AppMetrics.spaceXs),
                  child: Wrap(
                    spacing: AppMetrics.spaceXs,
                    runSpacing: AppMetrics.spaceXs,
                    children: [
                      AppStatusBadge(
                        label: note.scopeKind == KnowledgeScopeKind.personal
                            ? '个人'
                            : '目标 · ${goalTitles[note.goalId] ?? '已关联目标'}',
                        tone: AppBadgeTone.primary,
                      ),
                      AppStatusBadge(
                        label: _originLabel(note.origin),
                        tone: note.origin.isUserAuthority
                            ? AppBadgeTone.neutral
                            : AppBadgeTone.warning,
                      ),
                      AppStatusBadge(label: 'v${note.revision}'),
                      if (note.isExpiredAt(now))
                        const AppStatusBadge(
                          label: '已过期',
                          tone: AppBadgeTone.error,
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                onPressed: () => _edit(note),
                tooltip: '编辑笔记',
                icon: const Icon(Icons.edit_outlined, size: AppMetrics.iconMd),
              ),
              IconButton(
                onPressed: () => _forget(note),
                tooltip: '忘记笔记',
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: AppMetrics.iconMd,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(note.title, style: text.titleMedium),
          const SizedBox(height: AppMetrics.spaceXs),
          SelectableText(note.contentMd, style: text.bodyMedium),
          const SizedBox(height: AppMetrics.spaceSm),
          AppExpansionTile(
            title: const Text('来源与期限'),
            subtitle: Text('更新于 ${_noteDateLabel(note.updatedAt.toLocal())}'),
            insetHeader: false,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      note.expiresAt == null
                          ? '期限：长期有效'
                          : '期限：有效至 ${_noteDateLabel(note.expiresAt!.toLocal())}',
                      style: text.bodySmall?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                    if (note.sourceRefs.isNotEmpty) ...[
                      const SizedBox(height: AppMetrics.spaceXs),
                      Text(
                        '依据：${note.sourceRefs.join('、')}',
                        style: text.bodySmall?.copyWith(
                          color: context.appColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      appBar: AppTopBar(
        title: '助手笔记',
        maxContentWidth: AppLayout.settingsMaxWidth,
        actions: [
          IconButton(
            tooltip: '新增笔记',
            icon: const Icon(Icons.add_rounded, size: AppMetrics.iconMd),
            onPressed: _knowledge == null ? null : () => _edit(),
          ),
        ],
      ),
      body: PageContentFrame(
        maxWidth: AppLayout.settingsMaxWidth,
        child: _knowledge == null
            ? const AppEmptyState(title: '当前入口未启用助手笔记')
            : FutureBuilder<List<Goal>>(
                future: _goalsFuture,
                builder: (context, goalsSnap) {
                  final goals = goalsSnap.data ?? const <Goal>[];
                  final goalTitles = {for (final g in goals) g.id: g.title};
                  return ListView(
                    padding: AppLayout.scrollablePagePadding(context),
                    children: [
                      AppSettingsGrid(
                        minColumnWidth: 400,
                        children: [
                          _buildControlsSection(),
                          _buildFilterSection(goals),
                        ],
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: AppMetrics.spaceMd),
                        Text(
                          _error!,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: colors.error),
                        ),
                      ],
                      const SizedBox(height: AppMetrics.sectionGap),
                      FutureBuilder<List<AssistantNote>>(
                        future: _notesFuture,
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                                  ConnectionState.waiting &&
                              !snapshot.hasData) {
                            return const Center(
                              child: Padding(
                                padding: EdgeInsets.all(AppMetrics.spaceXl),
                                child: CircularProgressIndicator(),
                              ),
                            );
                          }
                          if (snapshot.hasError) {
                            return AppSectionCard(
                              child: AppEmptyState(
                                title: '笔记读取失败',
                                horizontalWhenWide: true,
                                actions: OutlinedButton(
                                  onPressed: _load,
                                  child: const Text('重试'),
                                ),
                              ),
                            );
                          }
                          final notes = snapshot.data ?? const [];
                          if (notes.isEmpty) {
                            return AppSectionCard(
                              child: AppEmptyState(
                                title: '暂无笔记',
                                horizontalWhenWide: true,
                                details: const Text(
                                  '你可以手工记录长期偏好，或在对话与任务复盘中由助手自动维护。',
                                ),
                                actions: FilledButton(
                                  onPressed: () => _edit(),
                                  child: const Text('新建笔记'),
                                ),
                              ),
                            );
                          }
                          final now = widget.clock().toUtc();
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AppSectionHeader(
                                '已记录笔记（${notes.length}）',
                                subtle: true,
                              ),
                              const SizedBox(height: AppMetrics.spaceSm),
                              AppSettingsGrid(
                                minColumnWidth: 380,
                                spacing: AppMetrics.spaceMd,
                                children: [
                                  for (final note in notes)
                                    _buildNoteCard(
                                      context,
                                      note,
                                      goalTitles,
                                      now,
                                    ),
                                ],
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

class _NoteEditorSheet extends StatefulWidget {
  const _NoteEditorSheet({
    required this.knowledge,
    required this.goals,
    this.note,
    required this.clock,
  });

  final AssistantKnowledgeService knowledge;
  final List<Goal> goals;
  final AssistantNote? note;
  final DateTime Function() clock;

  @override
  State<_NoteEditorSheet> createState() => _NoteEditorSheetState();
}

class _NoteEditorSheetState extends State<_NoteEditorSheet> {
  late KnowledgeScopeKind _scope =
      widget.note?.scopeKind ?? KnowledgeScopeKind.personal;
  late String? _goalId = widget.note?.goalId;
  late final _title = TextEditingController(text: widget.note?.title ?? '');
  late final _content = TextEditingController(
    text: widget.note?.contentMd ?? '',
  );
  late DateTime? _expiresAt = widget.note?.expiresAt;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final now = widget.clock();
    final picked = await showAppDatePicker(
      context: context,
      initialDate: _expiresAt?.toLocal() ?? now.add(const Duration(days: 7)),
      currentDate: now,
      firstDate: now,
      lastDate: DateTime(now.year + 5),
      title: '选择笔记有效期',
    );
    if (picked != null && mounted) {
      setState(
        () => _expiresAt = DateTime(
          picked.year,
          picked.month,
          picked.day,
          23,
          59,
          59,
        ).toUtc(),
      );
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.knowledge.writeNote(
        scopeKind: _scope,
        goalId: _scope == KnowledgeScopeKind.goal ? _goalId : null,
        title: _title.text,
        contentMd: _content.text,
        origin: NoteOrigin.userManual,
        actor: KnowledgeActor.userManual,
        sourceRefs: const ['manual_settings'],
        expiresAt: _expiresAt,
        expectedRevision: widget.note?.revision,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '笔记保存失败，请检查输入'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.note != null;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compactActions = constraints.maxWidth < 420;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              AppMetrics.spaceXl,
              AppMetrics.spaceLg,
              AppMetrics.spaceXl,
              MediaQuery.viewInsetsOf(context).bottom + AppMetrics.spaceXl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        editing ? '编辑笔记' : '新建笔记',
                        style: text.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: _saving ? null : () => Navigator.pop(context),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: AppMetrics.iconMd,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                if (!editing) ...[
                  AppLabeledField(
                    label: '适用范围',
                    fieldSemantics: false,
                    child: Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceSm,
                      children: [
                        ChoiceChip(
                          label: const Text('个人笔记'),
                          selected: _scope == KnowledgeScopeKind.personal,
                          onSelected: (_) => setState(() {
                            _scope = KnowledgeScopeKind.personal;
                            _goalId = null;
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('目标笔记'),
                          selected: _scope == KnowledgeScopeKind.goal,
                          onSelected: widget.goals.isEmpty
                              ? null
                              : (_) => setState(() {
                                  _scope = KnowledgeScopeKind.goal;
                                  _goalId ??= widget.goals.firstOrNull?.id;
                                }),
                        ),
                      ],
                    ),
                  ),
                  if (_scope == KnowledgeScopeKind.goal) ...[
                    const SizedBox(height: AppMetrics.spaceMd),
                    AppDropdownFormField<String>(
                      initialValue: _goalId,
                      label: '所属目标',
                      items: [
                        for (final goal in widget.goals)
                          DropdownMenuItem(
                            value: goal.id,
                            child: Text(goal.title),
                          ),
                      ],
                      onChanged: (value) => setState(() => _goalId = value),
                    ),
                  ],
                  const SizedBox(height: AppMetrics.spaceMd),
                ],
                AppTextField(
                  label: '标题',
                  hint: '例如：复盘时间、做题习惯（按标题定位段落）',
                  controller: _title,
                  isRequired: true,
                  readOnly: editing,
                  maxLines: 1,
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                AppTextField(
                  label: 'Markdown 正文',
                  hint: '写清需要助手记住的偏好、约束或观察',
                  controller: _content,
                  isRequired: true,
                  minLines: 4,
                  maxLines: 10,
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppMetrics.spaceSm,
                  runSpacing: AppMetrics.spaceXs,
                  children: [
                    Text(
                      _expiresAt == null
                          ? '期限：长期有效'
                          : '期限：至 ${_noteDateLabel(_expiresAt!.toLocal())}',
                      style: text.bodyMedium?.copyWith(
                        color: context.appColors.textSecondary,
                      ),
                    ),
                    Wrap(
                      spacing: AppMetrics.spaceXs,
                      children: [
                        TextButton(
                          onPressed: _saving ? null : _pickExpiry,
                          child: const Text('设置期限'),
                        ),
                        if (_expiresAt != null)
                          TextButton(
                            onPressed: _saving
                                ? null
                                : () => setState(() => _expiresAt = null),
                            child: const Text('改为长期'),
                          ),
                      ],
                    ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: AppMetrics.spaceSm),
                  Text(
                    _error!,
                    style: text.bodySmall?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
                ],
                const SizedBox(height: AppMetrics.spaceLg),
                if (compactActions)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text('取消'),
                        ),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      Expanded(
                        child: FilledButton(
                          onPressed: _saving ? null : _save,
                          child: Text(_saving ? '保存中…' : '保存'),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(_saving ? '保存中…' : '保存'),
                      ),
                    ],
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
