import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/assistant_settings.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/colors.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_top_bar.dart';

enum AssistantPersonaTextKind { role, replyStyle, skills }

/// 编辑角色定位、回答风格或个人技能，完成后交回设置草稿，由助手设置统一保存。
class AssistantPersonaTextPage extends StatefulWidget {
  const AssistantPersonaTextPage({
    super.key,
    required this.kind,
    required this.initialText,
  });

  final AssistantPersonaTextKind kind;
  final String initialText;

  @override
  State<AssistantPersonaTextPage> createState() =>
      _AssistantPersonaTextPageState();
}

class _AssistantPersonaTextPageState extends State<AssistantPersonaTextPage> {
  late final _text = TextEditingController(text: widget.initialText);
  bool _allowPop = false;
  bool _asking = false;

  AssistantPersonaTextKind get _kind => widget.kind;
  bool get _isRole => _kind == AssistantPersonaTextKind.role;
  bool get _isSkills => _kind == AssistantPersonaTextKind.skills;

  String get _title => switch (_kind) {
    AssistantPersonaTextKind.role => '角色定位',
    AssistantPersonaTextKind.replyStyle => '回答风格',
    AssistantPersonaTextKind.skills => '个人技能',
  };

  int get _maxLength => switch (_kind) {
    AssistantPersonaTextKind.role => AssistantPersona.maxRoleLength,
    AssistantPersonaTextKind.replyStyle =>
      AssistantPersona.maxInstructionLength,
    AssistantPersonaTextKind.skills => AssistantPersona.maxDocumentLength,
  };

  String get _summaryDescription => switch (_kind) {
    AssistantPersonaTextKind.role =>
      '此内容直接作为助手的核心角色提示词（支持 Markdown），你可以选预设起步、自由改写，或在对话中让助手帮你优化。',
    AssistantPersonaTextKind.replyStyle =>
      '设定回复语气、篇幅与表达结构。同样支持在对话中让助手根据你的反馈自动调整。',
    AssistantPersonaTextKind.skills =>
      '可选，助手按需加载的工作方法与流程（SKILLS.md），不占用常驻上下文。技能说明如何使用已有工具，不能新增系统权限。',
  };

  String get _hintText => switch (_kind) {
    AssistantPersonaTextKind.role => '写清希望助手扮演谁、职责重点、协作方式与取舍原则（支持 Markdown）。',
    AssistantPersonaTextKind.replyStyle => '写清语气、篇幅、回答结构，以及是否需要例子或避免哪些表达。',
    AssistantPersonaTextKind.skills => '# 教材学习计划\n先看目录，再按章节安排练习和复习。',
  };

  String get _example => switch (_kind) {
    AssistantPersonaTextKind.role =>
      '你是我的目标督促伙伴，重点盯住我每天的核心计划和关键截止时间。如果我出现拖延或任务过载，直接提醒并帮我砍掉低价值项，给出今天立刻能开始的一步。',
    AssistantPersonaTextKind.replyStyle =>
      '先给一句直截了当的结论，再列出最多三条可执行要点。不绕弯子、不堆客套话；如有风险或偏差，直接点明并给出调整动作。',
    AssistantPersonaTextKind.skills =>
      '# 教材学习计划\n1. 先读取教材目录和总页数。\n2. 结合我的目标日期拆分章节进度与复习节点。\n3. 每次只安排当前阶段可完成的练习，不一次堆满全书。',
  };

  String get _generationPrompt => switch (_kind) {
    AssistantPersonaTextKind.role =>
      '请帮我编写可直接粘贴到 MissionBook 的助手角色定位。\n'
          '我的核心目标是【填写考试、工作、健身或长期目标】。\n'
          '我希望助手重点督促【填写需要盯住的事项】，并在我偷懒或偏离计划时采取【严格追责 / 温和陪伴 / 务实拆解】的方式。\n'
          '用三至五句话写清职责重点、监督方式与取舍原则。优先根据已知信息自主拆解与估时，只问影响方向和期限的问题。只输出定位正文。',
    AssistantPersonaTextKind.replyStyle =>
      '请帮我编写可直接粘贴到 MissionBook 的回答风格。\n'
          '我希望回复语气【填写偏好，例如：直接严格 / 克制温和】，篇幅【填写偏好，例如：简短精炼 / 条理清晰】，常用【填写：短清单 / 对话反馈】结构。\n'
          '我不喜欢【填写需要避免的表达，例如：空洞鼓励 / 长篇说教】。\n'
          '用三至五句话说明语气、篇幅与结构要求，风格与我的角色定义保持一致。只输出风格正文。',
    AssistantPersonaTextKind.skills =>
      '请帮我编写一份 MissionBook 个人技能文档（SKILLS.md）。\n'
          '我想固化的工作流程是【填写：教材拆解 / 晨间规划 / 每周复盘 / 项目推进】。\n'
          '请用清晰的 Markdown 标题和短步骤写出执行顺序、检查点以及什么情况需要先向我确认。只输出 Markdown 正文。',
  };

  List<({String label, String text})> get _presets => switch (_kind) {
    AssistantPersonaTextKind.role => [
      for (final value in AssistantRole.values)
        (label: value.label, text: value.instruction),
    ],
    AssistantPersonaTextKind.replyStyle => [
      for (final value in AssistantReplyStyle.values)
        (label: value.label, text: value.instruction),
    ],
    AssistantPersonaTextKind.skills => const [
      (
        label: '教材学习计划',
        text: '# 教材学习计划\n1. 先读取目录并核对总页数与章节结构。\n2. 结合目标期限拆分阶段节点和练习闭环。\n3. 引用章节和页码说明已读范围，不凭片段声称读完。',
      ),
      (
        label: '周复盘流程',
        text: '# 周复盘流程\n1. 先汇总本周已完成、延期和未开始任务。\n2. 区分真实记录事实、我的陈述和推断。\n3. 给出下周最多 3 条具体调整动作，不空泛鼓励。',
      ),
      (
        label: '晨间排期',
        text: '# 晨间排期\n1. 先查看今日固定日程和逾期任务。\n2. 选出 1–3 件核心必做项，留出缓冲时间。\n3. 明确每一项的第一步和预计耗时。',
      ),
    ],
  };

  String get _statusBadgeLabel {
    final trimmed = _text.text.trim();
    if (_isSkills) {
      return trimmed.isEmpty ? '未启用' : '已配置';
    }
    final match = _presets.where((preset) => preset.text == trimmed).firstOrNull;
    if (match != null) return '预设：${match.label}';
    return _isRole ? '自定义定位' : '自定义风格';
  }

  String? get _error {
    final value = _text.text;
    if (_isSkills) {
      if (value.runes.length > _maxLength ||
          RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(value)) {
        return 'SKILLS.md 最多 $_maxLength 字，不能包含控制字符';
      }
      return null;
    }
    try {
      AssistantPersona.validateInstruction(
        value,
        _title,
        maxLength: _maxLength,
      );
      return null;
    } on ArgumentError catch (error) {
      return error.message.toString();
    }
  }

  void _finish([String? result]) {
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(result);
    });
  }

  Future<void> _back() async {
    if (_asking) return;
    _asking = true;
    final leave =
        _text.text.trim() == widget.initialText.trim() ||
        await AppConfirmDialog.show(
          context: context,
          title: '放弃$_title修改？',
          message: '本次编辑尚未应用。',
          cancelText: '继续编辑',
          confirmText: '放弃修改',
        );
    _asking = false;
    if (mounted && leave) _finish();
  }

  Future<void> _copy(String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已复制')));
    } on PlatformException {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
    }
  }

  Future<void> _showHelp() {
    FocusScope.of(context).unfocus();
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return showAdaptiveSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppMetrics.spaceXl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('$_title怎么写', style: textTheme.titleLarge),
              const SizedBox(height: AppMetrics.spaceLg),
              _HelpBlock(
                title: '参考示例',
                content: _example,
                copyLabel: '复制示例',
                onCopy: () => _copy(_example),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              _HelpBlock(
                title: '让 AI 帮你写',
                content: _generationPrompt,
                copyLabel: '复制提示词',
                onCopy: () => _copy(_generationPrompt),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              Container(
                padding: const EdgeInsets.all(AppMetrics.spaceMd),
                decoration: BoxDecoration(
                  color: colors.surfaceMuted,
                  borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
                ),
                child: Text(
                  _isSkills
                      ? '留空保存即停用个人技能。你也可以在对话中直接让助手帮你整理或更新这份流程。'
                      : '你也可以在对话中直接告诉助手想怎么调整，助手会通过工具读取并更新此处内容。',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              OutlinedButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: const Text('知道了'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return PopScope<String>(
      canPop: _allowPop || _text.text.trim() == widget.initialText.trim(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppTopBar(
          title: _title,
          maxContentWidth: AppLayout.settingsFormMaxWidth,
          onBack: _back,
          actions: [
            IconButton(
              key: const Key('persona-text-help'),
              tooltip: '写法参考',
              onPressed: _showHelp,
              icon: const Icon(Icons.help_outline_rounded),
            ),
          ],
        ),
        body: PageContentFrame(
          maxWidth: AppLayout.settingsFormMaxWidth,
          child: ListView(
            padding: AppLayout.pagePadding(context),
            children: [
              Text(
                _summaryDescription,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppMetrics.spaceLg),
              AppSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _isSkills ? '常用模板' : '预设参考',
                            style: textTheme.titleSmall,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppMetrics.spaceSm,
                            vertical: AppMetrics.spaceXs,
                          ),
                          decoration: BoxDecoration(
                            color: colors.primarySoft,
                            borderRadius: BorderRadius.circular(
                              AppMetrics.radiusPill,
                            ),
                          ),
                          child: Text(
                            _statusBadgeLabel,
                            style: textTheme.labelSmall?.copyWith(
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    Wrap(
                      spacing: AppMetrics.spaceSm,
                      runSpacing: AppMetrics.spaceSm,
                      children: [
                        for (final preset in _presets)
                          ChoiceChip(
                            label: Text(preset.label),
                            selected: _text.text.trim() == preset.text,
                            onSelected: (_) =>
                                setState(() => _text.text = preset.text),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceXl),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _isSkills ? 'SKILLS.md 正文（可选）' : '$_title正文',
                            style: textTheme.titleSmall,
                          ),
                        ),
                        if (_isSkills && _text.text.trim().isNotEmpty)
                          TextButton(
                            key: const Key('persona-text-clear'),
                            onPressed: () => setState(() => _text.clear()),
                            child: const Text('清空'),
                          ),
                      ],
                    ),
                    const SizedBox(height: AppMetrics.spaceSm),
                    TextField(
                      key: const Key('persona-text-input'),
                      controller: _text,
                      minLines: _isRole ? 7 : 5,
                      maxLines: _isRole ? 16 : 12,
                      maxLength: _maxLength,
                      maxLengthEnforcement: MaxLengthEnforcement.none,
                      style: textTheme.bodyLarge,
                      decoration: InputDecoration(
                        hintText: _hintText,
                        errorText: _error,
                        errorMaxLines: 3,
                        counterText: '${_text.text.trim().runes.length}/$_maxLength',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SafeArea(
            top: false,
            child: PageFooterBar(
              maxContentWidth: AppLayout.settingsFormMaxWidth,
              child: AppSettingsFooterAction(
                child: FilledButton(
                  key: const Key('persona-text-done'),
                  onPressed: _error == null
                      ? () => _finish(_text.text.trim())
                      : null,
                  child: const Text('完成'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HelpBlock extends StatelessWidget {
  const _HelpBlock({
    required this.title,
    required this.content,
    required this.copyLabel,
    required this.onCopy,
  });

  final String title;
  final String content;
  final String copyLabel;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(title, style: textTheme.titleMedium),
            TextButton.icon(
              onPressed: onCopy,
              icon: const Icon(Icons.copy_outlined, size: AppMetrics.iconSm),
              label: Text(copyLabel),
            ),
          ],
        ),
        const SizedBox(height: AppMetrics.spaceXs),
        Container(
          padding: const EdgeInsets.all(AppMetrics.spaceMd),
          decoration: BoxDecoration(
            color: colors.surfaceMuted,
            borderRadius: BorderRadius.circular(AppMetrics.radiusMd),
            border: Border.all(color: colors.hairline),
          ),
          child: SelectableText(content, style: textTheme.bodyMedium),
        ),
      ],
    );
  }
}
