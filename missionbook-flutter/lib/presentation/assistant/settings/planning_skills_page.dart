import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';

import '../../../application/errors/user_error_message.dart';
import '../../../application/memory/assistant_knowledge_service.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../../domain/entities/assistant_knowledge.dart';
import '../../../domain/entities/goal_entities.dart';
import '../../records/shared/record_shared.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_inputs.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';
import '../shared/assistant_markdown.dart';

String _skillStatusLabel(SkillStatus status) => switch (status) {
  SkillStatus.trial => '试用中',
  SkillStatus.active => '已启用',
  SkillStatus.disabled => '已停用',
  SkillStatus.deleted => '已删除',
};

enum _SkillFilter { all, usable, disabled }

/// 规划技能管理页：展示独立可维护技能（用户与 AI 技能，支持查看变化、停用、锁定、回退与建议采纳）
/// 以及只读内置指南。
class PlanningSkillsPage extends StatefulWidget {
  const PlanningSkillsPage({super.key, required this.catalog, this.knowledge});

  final SkillCatalog catalog;
  final AssistantKnowledgeService? knowledge;

  @override
  State<PlanningSkillsPage> createState() => _PlanningSkillsPageState();
}

class _PlanningSkillsPageState extends State<PlanningSkillsPage> {
  final _search = TextEditingController();
  Future<List<AssistantSkill>>? _customSkillsFuture;
  Future<List<Goal>>? _goalsFuture;
  StreamSubscription<void>? _sub;
  StreamSubscription<void>? _goalSub;
  _SkillFilter _filter = _SkillFilter.all;
  String? _error;

  List<AgentSkill> get _builtinSkills => widget.catalog.skills.toList();

  @override
  void initState() {
    super.initState();
    _loadCustom();
    _sub = widget.knowledge?.changes.listen((_) {
      if (mounted) _loadCustom();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final goals = RecordScope.maybeOf(context)?.goals;
    if (_goalsFuture == null && goals != null) {
      _goalsFuture = goals.reader.findGoals(filter: GoalFilter.all);
      _goalSub = goals.changes.listen((_) {
        if (mounted) {
          setState(() {
            _goalsFuture = goals.reader.findGoals(filter: GoalFilter.all);
          });
        }
      });
    }
  }

  @override
  void didUpdateWidget(PlanningSkillsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.knowledge != widget.knowledge) {
      _sub?.cancel();
      _loadCustom();
      _sub = widget.knowledge?.changes.listen((_) {
        if (mounted) _loadCustom();
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _goalSub?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _loadCustom() {
    final knowledge = widget.knowledge;
    if (knowledge == null) {
      _customSkillsFuture = null;
      return;
    }
    final statuses = switch (_filter) {
      _SkillFilter.all => null,
      _SkillFilter.usable => const {SkillStatus.active, SkillStatus.trial},
      _SkillFilter.disabled => const {SkillStatus.disabled},
    };
    final query = _search.text.trim();
    setState(() {
      _customSkillsFuture = knowledge.listSkills(
        statuses: statuses,
        search: query.isEmpty ? null : query,
      );
    });
  }

  Future<void> _editSkill([AssistantSkill? skill]) async {
    final knowledge = widget.knowledge;
    if (knowledge == null) return;
    final goals = await (_goalsFuture ?? Future.value(const <Goal>[]));
    if (!mounted) return;
    final saved = await showAdaptiveSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (_) =>
          _SkillEditorSheet(knowledge: knowledge, goals: goals, skill: skill),
    );
    if (saved == true && mounted) _loadCustom();
  }

  Future<void> _toggleStatus(AssistantSkill skill) async {
    final knowledge = widget.knowledge;
    if (knowledge == null) return;
    final next = skill.status == SkillStatus.disabled
        ? SkillStatus.active
        : SkillStatus.disabled;
    try {
      await knowledge.updateSkillStatus(
        id: skill.id,
        status: next,
        actor: KnowledgeActor.userManual,
      );
      if (mounted) _loadCustom();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '更新技能状态失败'));
      }
    }
  }

  Future<void> _toggleLock(AssistantSkill skill) async {
    final knowledge = widget.knowledge;
    if (knowledge == null) return;
    try {
      await knowledge.setSkillLocked(id: skill.id, locked: !skill.locked);
      if (mounted) _loadCustom();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '更新锁定状态失败'));
      }
    }
  }

  Future<void> _showDiffAndRollback(AssistantSkill skill) async {
    final knowledge = widget.knowledge;
    final prev = skill.previousVersion;
    if (knowledge == null || prev == null) return;
    final rollback = await showAdaptiveSheet<bool>(
      context: context,
      constraints: const BoxConstraints(maxWidth: AppLayout.settingsFormMaxWidth),
      builder: (sheetContext) => _SkillDiffSheet(skill: skill, previous: prev),
    );
    if (rollback != true || !mounted) return;
    try {
      await knowledge.rollbackSkill(id: skill.id);
      if (mounted) _loadCustom();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '回退失败'));
      }
    }
  }

  Future<void> _resolveSuggestion(AssistantSkill skill, bool accept) async {
    final knowledge = widget.knowledge;
    if (knowledge == null) return;
    try {
      await knowledge.resolveSkillSuggestion(id: skill.id, accept: accept);
      if (mounted) _loadCustom();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '处理建议失败'));
      }
    }
  }

  Future<void> _deleteSkill(AssistantSkill skill) async {
    final knowledge = widget.knowledge;
    if (knowledge == null) return;
    final ok = await AppConfirmDialog.show(
      context: context,
      title: '删除技能「${skill.name}」？',
      message: '删除后该技能及其实测记录将被清除，不可恢复。',
      cancelText: '保留',
      confirmText: '删除',
    );
    if (!ok || !mounted) return;
    try {
      await knowledge.deleteSkill(
        id: skill.id,
        actor: KnowledgeActor.userManual,
      );
      if (mounted) _loadCustom();
    } catch (error) {
      if (mounted) {
        setState(() => _error = userErrorMessage(error, fallback: '删除技能失败'));
      }
    }
  }

  Widget _buildFilterToolbar() => AppSectionCard(
    padding: const EdgeInsets.all(AppMetrics.spaceLg),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final searchField = AppSearchField(
          controller: _search,
          hintText: '搜索技能名称、适用场景或正文',
          onChanged: (_) => _loadCustom(),
          onClear: _loadCustom,
        );
        final chips = Wrap(
          spacing: AppMetrics.spaceSm,
          runSpacing: AppMetrics.spaceSm,
          children: [
            ChoiceChip(
              label: const Text('全部'),
              selected: _filter == _SkillFilter.all,
              onSelected: (_) {
                setState(() => _filter = _SkillFilter.all);
                _loadCustom();
              },
            ),
            ChoiceChip(
              label: const Text('启用与试用'),
              selected: _filter == _SkillFilter.usable,
              onSelected: (_) {
                setState(() => _filter = _SkillFilter.usable);
                _loadCustom();
              },
            ),
            ChoiceChip(
              label: const Text('已停用'),
              selected: _filter == _SkillFilter.disabled,
              onSelected: (_) {
                setState(() => _filter = _SkillFilter.disabled);
                _loadCustom();
              },
            ),
          ],
        );
        if (constraints.maxWidth >= AppLayout.formTwoColumnMinWidth) {
          return Row(
            children: [
              Expanded(child: searchField),
              const SizedBox(width: AppMetrics.spaceMd),
              chips,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            searchField,
            const SizedBox(height: AppMetrics.spaceSm),
            chips,
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final builtins = _builtinSkills;
    return Scaffold(
      appBar: AppTopBar(
        title: '规划技能',
        maxContentWidth: AppLayout.settingsMaxWidth,
        actions: [
          if (widget.knowledge != null)
            IconButton(
              tooltip: '新建技能',
              icon: const Icon(Icons.add_rounded, size: AppMetrics.iconMd),
              onPressed: () => _editSkill(),
            ),
        ],
      ),
      body: PageContentFrame(
        maxWidth: AppLayout.settingsMaxWidth,
        child: FutureBuilder<List<Goal>>(
          future: _goalsFuture,
          builder: (context, goalsSnap) {
            final goalTitles = {
              for (final goal in goalsSnap.data ?? const <Goal>[])
                goal.id: goal.title,
            };
            return ListView(
              padding: AppLayout.scrollablePagePadding(context),
              children: [
                if (_error != null) ...[
                  Text(
                    _error!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.error,
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                ],
                if (_customSkillsFuture != null) ...[
                  const AppSectionHeader(
                    '独立方法技能',
                    subtle: true,
                    help:
                        '技能仅包含可复用的方法说明，不会执行脚本或扩大权限。你手写或锁定的技能只接收 AI 改进建议。',
                  ),
                  const SizedBox(height: AppMetrics.spaceSm),
                  _buildFilterToolbar(),
                  const SizedBox(height: AppMetrics.spaceMd),
                  FutureBuilder<List<AssistantSkill>>(
                    future: _customSkillsFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData) {
                        return const LinearProgressIndicator();
                      }
                      if (snapshot.hasError) {
                        return AppSectionCard(
                          child: AppEmptyState(
                            title: '独立技能读取失败',
                            horizontalWhenWide: true,
                            actions: OutlinedButton(
                              onPressed: _loadCustom,
                              child: const Text('重试'),
                            ),
                          ),
                        );
                      }
                      final custom = snapshot.data ?? const <AssistantSkill>[];
                      if (custom.isEmpty) {
                        final hasQuery =
                            _search.text.trim().isNotEmpty ||
                            _filter != _SkillFilter.all;
                        return AppSectionCard(
                          child: AppEmptyState(
                            title: hasQuery ? '没有匹配的技能' : '暂无独立技能',
                            horizontalWhenWide: true,
                            details: Text(
                              hasQuery
                                  ? '可清除搜索关键词或切换筛选条件查看全部技能。'
                                  : '可以手工创建方法，或让 Astra 在任务复盘中自行沉淀试用技能。',
                            ),
                            actions: hasQuery
                                ? OutlinedButton(
                                    onPressed: () {
                                      _search.clear();
                                      setState(() => _filter = _SkillFilter.all);
                                      _loadCustom();
                                    },
                                    child: const Text('重置筛选'),
                                  )
                                : FilledButton(
                                    onPressed: () => _editSkill(),
                                    child: const Text('新建技能'),
                                  ),
                          ),
                        );
                      }
                      return AppSettingsGrid(
                        minColumnWidth: 380,
                        spacing: AppMetrics.spaceMd,
                        children: [
                          for (final skill in custom)
                            _buildCustomSkillCard(context, skill, goalTitles),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: AppMetrics.sectionGap),
                ],
                const AppSectionHeader('内置指南（只读）', subtle: true),
                const SizedBox(height: AppMetrics.spaceSm),
                if (builtins.isEmpty)
                  const AppSectionCard(child: AppEmptyState(title: '暂无内置指南'))
                else
                  AppSettingsGrid(
                    minColumnWidth: 380,
                    spacing: AppMetrics.spaceMd,
                    children: [
                      for (final skill in builtins)
                        AppSectionCard(
                          padding: EdgeInsets.zero,
                          child: AppExpansionTile(
                            key: PageStorageKey('planning-skill-${skill.name}'),
                            leading: Icon(
                              Icons.auto_awesome_outlined,
                              size: AppMetrics.iconMd,
                              color: context.appColors.textSecondary,
                            ),
                            title: Text(skill.description),
                            subtitle: Text('${skill.name} · 只读'),
                            children: [_SkillBody(skill: skill)],
                          ),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCustomSkillCard(
    BuildContext context,
    AssistantSkill skill,
    Map<String, String> goalTitles,
  ) {
    final suggestion = skill.pendingSuggestion;
    final text = Theme.of(context).textTheme;
    final colors = context.appColors;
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
                        label: _skillStatusLabel(skill.status),
                        tone: switch (skill.status) {
                          SkillStatus.active => AppBadgeTone.primary,
                          SkillStatus.trial => AppBadgeTone.warning,
                          SkillStatus.disabled ||
                          SkillStatus.deleted => AppBadgeTone.neutral,
                        },
                      ),
                      AppStatusBadge(
                        label: skill.scopeKind == KnowledgeScopeKind.personal
                            ? '个人通用'
                            : '目标 · ${goalTitles[skill.goalId] ?? '已关联目标'}',
                      ),
                      AppStatusBadge(
                        label: skill.ownership == SkillOwnership.user
                            ? '用户编写'
                            : 'Astra',
                      ),
                      if (skill.locked)
                        const AppStatusBadge(
                          label: '已锁定',
                          icon: Icons.lock_outline,
                        ),
                      AppStatusBadge(label: 'v${skill.revision}'),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: skill.locked ? '取消锁定' : '锁定技能',
                icon: Icon(
                  skill.locked ? Icons.lock_outline : Icons.lock_open_outlined,
                  size: AppMetrics.iconMd,
                ),
                onPressed: () => _toggleLock(skill),
              ),
              IconButton(
                tooltip: '编辑技能',
                icon: const Icon(Icons.edit_outlined, size: AppMetrics.iconMd),
                onPressed: () => _editSkill(skill),
              ),
              IconButton(
                tooltip: '删除技能',
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: AppMetrics.iconMd,
                ),
                onPressed: () => _deleteSkill(skill),
              ),
            ],
          ),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(skill.name, style: text.titleMedium),
          const SizedBox(height: AppMetrics.spaceXs),
          Text(
            skill.description,
            style: text.bodySmall?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: AppMetrics.spaceSm),
          AppExpansionTile(
            title: const Text('展开正文与依据'),
            insetHeader: false,
            children: [
              AssistantMarkdown(text: skill.contentMd),
              if (skill.expectedOutcome != null) ...[
                const SizedBox(height: AppMetrics.spaceSm),
                Text(
                  '预期变化：${skill.expectedOutcome}',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
              if (skill.evidenceRefs.isNotEmpty) ...[
                const SizedBox(height: AppMetrics.spaceXs),
                Text(
                  '依据：${skill.evidenceRefs.join('、')}',
                  style: text.bodySmall?.copyWith(color: colors.textSecondary),
                ),
              ],
            ],
          ),
          if (suggestion != null) ...[
            const SizedBox(height: AppMetrics.spaceSm),
            Container(
              padding: const EdgeInsets.all(AppMetrics.spaceMd),
              decoration: BoxDecoration(
                color: colors.surfaceMuted,
                borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Astra 改进建议：${suggestion.reason}',
                    style: text.titleSmall,
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  SelectableText(suggestion.contentMd, style: text.bodyMedium),
                  const SizedBox(height: AppMetrics.spaceSm),
                  Wrap(
                    spacing: AppMetrics.spaceSm,
                    runSpacing: AppMetrics.spaceSm,
                    children: [
                      FilledButton(
                        onPressed: () => _resolveSuggestion(skill, true),
                        child: const Text('采纳建议'),
                      ),
                      OutlinedButton(
                        onPressed: () => _resolveSuggestion(skill, false),
                        child: const Text('忽略'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppMetrics.spaceSm),
          Wrap(
            spacing: AppMetrics.spaceSm,
            runSpacing: AppMetrics.spaceSm,
            children: [
              OutlinedButton(
                onPressed: () => _toggleStatus(skill),
                child: Text(
                  skill.status == SkillStatus.disabled ? '重新启用' : '停用技能',
                ),
              ),
              if (skill.previousVersion != null)
                TextButton(
                  onPressed: () => _showDiffAndRollback(skill),
                  child: const Text('查看变更与回退'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkillDiffSheet extends StatelessWidget {
  const _SkillDiffSheet({required this.skill, required this.previous});

  final AssistantSkill skill;
  final SkillPreviousVersion previous;

  Widget _versionPane(
    BuildContext context, {
    required String title,
    required AppBadgeTone tone,
    required String content,
  }) => Container(
    padding: const EdgeInsets.all(AppMetrics.spaceMd),
    decoration: BoxDecoration(
      color: context.appColors.surfaceMuted,
      borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppStatusBadge(label: title, tone: tone),
        const SizedBox(height: AppMetrics.spaceSm),
        SelectableText(content, style: Theme.of(context).textTheme.bodyMedium),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns =
              constraints.maxWidth >= AppLayout.formTwoColumnMinWidth;
          final compactActions = constraints.maxWidth < 420;
          final prevPane = _versionPane(
            context,
            title: '上一版（v${previous.revision}）',
            tone: AppBadgeTone.neutral,
            content: previous.contentMd,
          );
          final currentPane = _versionPane(
            context,
            title: '当前版（v${skill.revision}）',
            tone: AppBadgeTone.primary,
            content: skill.contentMd,
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppMetrics.spaceXl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '版本变化（v${previous.revision} → v${skill.revision}）',
                        style: text.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context, false),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: AppMetrics.iconMd,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                if (twoColumns)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: prevPane),
                      const SizedBox(width: AppMetrics.spaceMd),
                      Expanded(child: currentPane),
                    ],
                  )
                else ...[
                  prevPane,
                  const SizedBox(height: AppMetrics.spaceMd),
                  currentPane,
                ],
                const SizedBox(height: AppMetrics.spaceLg),
                if (compactActions)
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('关闭'),
                        ),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('回退到上一版'),
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('关闭'),
                      ),
                      const SizedBox(width: AppMetrics.spaceSm),
                      FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('回退到上一版'),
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

class _SkillEditorSheet extends StatefulWidget {
  const _SkillEditorSheet({
    required this.knowledge,
    required this.goals,
    this.skill,
  });

  final AssistantKnowledgeService knowledge;
  final List<Goal> goals;
  final AssistantSkill? skill;

  @override
  State<_SkillEditorSheet> createState() => _SkillEditorSheetState();
}

class _SkillEditorSheetState extends State<_SkillEditorSheet> {
  late KnowledgeScopeKind _scope =
      widget.skill?.scopeKind ?? KnowledgeScopeKind.personal;
  late String? _goalId = widget.skill?.goalId;
  late final _name = TextEditingController(text: widget.skill?.name ?? '');
  late final _description = TextEditingController(
    text: widget.skill?.description ?? '',
  );
  late final _content = TextEditingController(
    text: widget.skill?.contentMd ?? '',
  );
  late final _outcome = TextEditingController(
    text: widget.skill?.expectedOutcome ?? '',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _content.dispose();
    _outcome.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.knowledge.saveSkill(
        id: widget.skill?.id,
        name: _name.text,
        description: _description.text,
        contentMd: _content.text,
        scopeKind: _scope,
        goalId: _scope == KnowledgeScopeKind.goal ? _goalId : null,
        actor: KnowledgeActor.userManual,
        expectedOutcome: _outcome.text.trim().isEmpty
            ? null
            : _outcome.text.trim(),
        expectedRevision: widget.skill?.revision,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = userErrorMessage(error, fallback: '技能保存失败，请检查输入'),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.skill != null;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns =
              constraints.maxWidth >= AppLayout.formTwoColumnMinWidth;
          final compactActions = constraints.maxWidth < 420;
          final nameField = AppTextField(
            label: '技能名称',
            hint: '例如：渐退提示练习',
            controller: _name,
            isRequired: true,
            maxLines: 1,
          );
          final outcomeField = AppTextField(
            label: '预期变化（可选）',
            hint: '例如：下次无提示独立完成首步列式',
            controller: _outcome,
            maxLines: 1,
          );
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
                        editing ? '编辑技能' : '新建独立技能',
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
                          label: const Text('个人通用'),
                          selected: _scope == KnowledgeScopeKind.personal,
                          onSelected: (_) => setState(() {
                            _scope = KnowledgeScopeKind.personal;
                            _goalId = null;
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('目标专属'),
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
                if (twoColumns)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: nameField),
                      const SizedBox(width: AppMetrics.spaceMd),
                      Expanded(child: outcomeField),
                    ],
                  )
                else
                  nameField,
                const SizedBox(height: AppMetrics.spaceMd),
                AppTextField(
                  label: '适用场景简介',
                  hint: '用于目录发现与按需加载的一句话说明',
                  controller: _description,
                  isRequired: true,
                  maxLines: 2,
                ),
                const SizedBox(height: AppMetrics.spaceMd),
                AppTextField(
                  label: 'Markdown 方法正文',
                  hint: '写清适用条件、步骤、何时停止、预期看到什么变化',
                  controller: _content,
                  isRequired: true,
                  minLines: 5,
                  maxLines: 12,
                ),
                if (!twoColumns) ...[
                  const SizedBox(height: AppMetrics.spaceMd),
                  outcomeField,
                ],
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

class _SkillBody extends StatefulWidget {
  const _SkillBody({required this.skill});
  final AgentSkill skill;

  @override
  State<_SkillBody> createState() => _SkillBodyState();
}

class _SkillBodyState extends State<_SkillBody> {
  Future<String>? _document;

  @override
  void initState() {
    super.initState();
    _document = widget.skill.load();
  }

  @override
  void didUpdateWidget(_SkillBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.skill, widget.skill) ||
        oldWidget.skill.name != widget.skill.name) {
      _document = widget.skill.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _document,
      builder: (_, snapshot) {
        if (snapshot.hasError) {
          return Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _document = widget.skill.load()),
              child: const Text('指南读取失败，点击重试'),
            ),
          );
        }
        if (!snapshot.hasData) return const LinearProgressIndicator();
        return AssistantMarkdown(
          text: snapshot.data!.replaceFirst(
            RegExp(r'^---[\s\S]*?\n---\s*'),
            '',
          ),
        );
      },
    );
  }
}
