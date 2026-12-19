import 'package:agent_core/agent_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import '../../widgets/app_top_bar.dart';

class PlanningSkillsPage extends StatelessWidget {
  const PlanningSkillsPage({super.key, required this.catalog});
  final SkillCatalog catalog;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const AppTopBar(title: '规划技能'),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            children: [
              for (final skill in catalog.skills)
                ExpansionTile(
                  title: Text(skill.description),
                  subtitle: Text(skill.name),
                  children: [_SkillBody(skill: skill)],
                ),
            ],
          ),
        ),
      ),
    ),
  );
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: FutureBuilder<String>(
      future: _document,
      builder: (_, snapshot) {
        if (snapshot.hasError) {
          return TextButton(
            onPressed: () => setState(() => _document = widget.skill.load()),
            child: const Text('指南读取失败，点击重试'),
          );
        }
        if (!snapshot.hasData) return const LinearProgressIndicator();
        return MarkdownBody(
          data: snapshot.data!.replaceFirst(
            RegExp(r'^---[\s\S]*?\n---\s*'),
            '',
          ),
          selectable: true,
        );
      },
    ),
  );
}
