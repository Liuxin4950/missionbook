import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../application/assistant/assistant_settings.dart';
import '../../../core/layout/app_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../widgets/app_sheets.dart';
import '../../widgets/app_chrome.dart';
import '../../widgets/app_settings_widgets.dart';
import '../../widgets/app_top_bar.dart';


enum AssistantPersonaTextKind { role, replyStyle }

/// 编辑定位或回答风格，完成后交回设置草稿，由助手设置统一保存。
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
  bool get _isRole => widget.kind == AssistantPersonaTextKind.role;
  String get _title => _isRole ? '角色定位' : '回答风格';
  String get _example => _isRole
      ? '你是我的目标督促伙伴，重点盯住我每天的核心计划和关键截止时间。如果我出现拖延或任务过载，直接提醒并帮我砍掉低价值项，给出今天立刻能开始的一步。'
      : '先给一句直截了当的结论，再列出最多三条可执行要点。不绕弯子、不堆客套话；如有风险或偏差，直接点明并给出调整动作。';
  String get _generationPrompt => _isRole
      ? '请帮我编写可直接粘贴到 MissionBook 的助手角色定位。\n'
            '我的核心目标是【填写考试、工作、健身或长期目标】。\n'
            '我希望助手重点督促【填写需要盯住的事项】，并在我偷懒或偏离计划时采取【严格追责 / 温和陪伴 / 务实拆解】的方式。\n'
            '用三至五句话写清职责重点、监督方式与取舍原则。优先根据已知信息自主拆解与估时，只问影响方向和期限的问题。只输出定位正文。'
      : '请帮我编写可直接粘贴到 MissionBook 的回答风格。\n'
            '我希望回复语气【填写偏好，例如：直接严格 / 克制温和】，篇幅【填写偏好，例如：简短精炼 / 条理清晰】，常用【填写：短清单 / 对话反馈】结构。\n'
            '我不喜欢【填写需要避免的表达，例如：空洞鼓励 / 长篇说教】。\n'
            '用三至五句话说明语气、篇幅与结构要求，风格不得削弱主动监督与规划职责。只输出风格正文。';
  List<({String label, String text})> get _presets => _isRole
      ? [
          for (final value in AssistantRole.values)
            (label: value.label, text: value.instruction),
        ]
      : [
          for (final value in AssistantReplyStyle.values)
            (label: value.label, text: value.instruction),
        ];

  String? get _error {
    try {
      AssistantPersona.validateInstruction(_text.text, _title);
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
              Text('$_title怎么写', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppMetrics.spaceLg),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('参考示例', style: Theme.of(context).textTheme.titleMedium),
                  TextButton.icon(
                    onPressed: () => _copy(_example),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('复制示例'),
                  ),
                ],
              ),
              SelectableText(_example),
              const SizedBox(height: AppMetrics.spaceLg),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '让 AI 帮你写',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  TextButton.icon(
                    onPressed: () => _copy(_generationPrompt),
                    icon: const Icon(Icons.copy_outlined),
                    label: const Text('复制提示词'),
                  ),
                ],
              ),
              SelectableText(_generationPrompt),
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
  Widget build(BuildContext context) => PopScope<String>(
    canPop: _allowPop || _text.text.trim() == widget.initialText.trim(),
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _back();
    },
    child: Scaffold(
      appBar: AppTopBar(
        title: _title,
        maxContentWidth: AppLayout.settingsFormMaxWidth,
        useDashboardWidthWhenFullScreen: false,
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
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.settingsFormMaxWidth,
            ),
            child: ListView(
              padding: AppLayout.pagePadding(context),
              children: [
                Text(
                  _isRole ? '设定助手关注重点与身份。' : '设定回复语气与表达风格。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: AppMetrics.spaceLg),
                AppSectionCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '预设参考',
                        style: Theme.of(context).textTheme.titleSmall,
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
                      const SizedBox(height: AppMetrics.spaceLg),
                      TextField(
                        key: const Key('persona-text-input'),
                        controller: _text,
                        minLines: 5,
                        maxLines: 10,
                        maxLength: AssistantPersona.maxInstructionLength,
                        maxLengthEnforcement: MaxLengthEnforcement.none,
                        style: Theme.of(context).textTheme.bodyLarge,
                        decoration: InputDecoration(
                          labelText: _title,
                          alignLabelWithHint: true,
                          hintText: _isRole
                              ? '写清希望助手扮演谁、重点帮什么、怎样协作。'
                              : '写清语气、篇幅、回答结构，以及是否需要例子。',
                          errorText: _error,
                          errorMaxLines: 3,
                          counterText:
                              '${_text.text.trim().runes.length}/${AssistantPersona.maxInstructionLength}',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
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
            useDashboardWidthWhenFullScreen: false,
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
