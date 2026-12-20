import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_common_widgets.dart';
import '../../widgets/app_expansion.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';

class PlanningSkillsPage extends StatefulWidget {
  const PlanningSkillsPage({super.key, required this.catalog});
  final SkillCatalog catalog;

  @override
  State<PlanningSkillsPage> createState() => _PlanningSkillsPageState();
}

class _PlanningSkillsPageState extends State<PlanningSkillsPage> {
  int _selected = 0;

  List<AgentSkill> get _skills => widget.catalog.skills.toList();

  @override
  void didUpdateWidget(PlanningSkillsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_skills.isEmpty) {
      _selected = 0;
    } else if (_selected >= _skills.length) {
      _selected = _skills.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(
      title: '规划技能',
      maxContentWidth: AppLayout.settingsMaxWidth,
    ),
    body: PageContentFrame(
      maxWidth: AppLayout.settingsMaxWidth,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final skills = _skills;
          if (skills.isEmpty) {
            return ListView(
              padding: AppLayout.pagePadding(context),
              children: const [
                AppSectionCard(child: AppEmptyState(title: '暂无规划技能')),
              ],
            );
          }
          final split =
              constraints.maxWidth >=
              AppLayout.expandedBreakpoint *
                  MediaQuery.textScalerOf(context).scale(1);
          return split ? _buildSplit(context, skills) : _buildList(skills);
        },
      ),
    ),
  );

  Widget _buildList(List<AgentSkill> skills) => ListView(
    padding: AppLayout.pagePadding(context),
    children: [
      AppSettingsGrid(
        children: [
          for (final skill in skills)
            AppSectionCard(
              padding: EdgeInsets.zero,
              child: AppExpansionTile(
                key: PageStorageKey('planning-skill-${skill.name}'),
                leading: _skillIcon(context),
                title: Text(skill.description),
                subtitle: Text(skill.name),
                children: [_SkillBody(skill: skill)],
              ),
            ),
        ],
      ),
    ],
  );

  Widget _buildSplit(BuildContext context, List<AgentSkill> skills) {
    final selected = skills[_selected.clamp(0, skills.length - 1)];
    return Padding(
      key: const Key('planning-skills-split'),
      padding: AppLayout.pagePadding(context),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 300,
            child: AppSectionCard(
              padding: const EdgeInsets.symmetric(vertical: AppMetrics.spaceSm),
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (var i = 0; i < skills.length; i++)
                    _SkillDirectoryItem(
                      key: ValueKey('planning-skill-item-${skills[i].name}'),
                      skill: skills[i],
                      selected: i == _selected,
                      onTap: () => setState(() => _selected = i),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppMetrics.spaceLg),
          Expanded(
            child: AppSectionCard(
              padding: EdgeInsets.zero,
              child: ListView(
                padding: const EdgeInsets.all(AppMetrics.spaceXl),
                children: [
                  Text(
                    selected.description,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: AppMetrics.spaceXs),
                  Text(
                    selected.name,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppMetrics.spaceMd),
                  const Divider(height: 1),
                  const SizedBox(height: AppMetrics.spaceMd),
                  _SkillBody(
                    key: ValueKey('planning-skill-preview-${selected.name}'),
                    skill: selected,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _skillIcon(BuildContext context) => Icon(
    Icons.auto_awesome_outlined,
    size: AppMetrics.iconMd,
    color: context.appColors.textSecondary,
  );
}

class _SkillDirectoryItem extends StatelessWidget {
  const _SkillDirectoryItem({
    super.key,
    required this.skill,
    required this.selected,
    required this.onTap,
  });

  final AgentSkill skill;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = selected
        ? theme.colorScheme.primary
        : context.appColors.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppMetrics.spaceSm),
      child: AppInteractiveSurface(
        selected: selected,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(
          horizontal: AppMetrics.rowHorizontalInset,
          vertical: AppMetrics.spaceSm,
        ),
        child: Row(
          children: [
            Icon(Icons.auto_awesome_outlined, size: AppMetrics.iconMd, color: accent),
            const SizedBox(width: AppMetrics.spaceMd),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    skill.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: selected ? theme.colorScheme.primary : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    skill.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: context.appColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SkillBody extends StatefulWidget {
  const _SkillBody({super.key, required this.skill});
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
    final theme = Theme.of(context);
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
        return MarkdownBody(
          data: snapshot.data!.replaceFirst(
            RegExp(r'^---[\s\S]*?\n---\s*'),
            '',
          ),
          selectable: true,
          styleSheet: MarkdownStyleSheet.fromTheme(theme),
        );
      },
    );
  }
}
